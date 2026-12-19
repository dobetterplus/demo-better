import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

struct RecorderError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

/// One take: ScreenCaptureKit (screen + microphone, same clock) into an AVAssetWriter.
///
/// - Fixed-size canvas @ 30 fps (size chosen per take, see Geometry.outputSize); a crop (window or area)
///   is cut with sourceRect from the whole DISPLAY, so the bubble window stays in the picture. If the
///   crop's shape changes mid-take it is scaled to fit and letterboxed on navy.
/// - Warm-up: the stream starts at the countdown but nothing is written until `arm()`.
/// - Pause: samples inside a pause are dropped and every later timestamp is shifted back by the
///   paused time, so the file has no gap and no frozen stretch.
/// - Mic comes from SCStream itself (host-time stamps, same as the screen frames), so sync
///   needs no manual offset.
final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    static let fps = 30
    /// Held in a static because SCStreamConfiguration does not retain it.
    static let navy = CGColor(srgbRed: 4 / 255, green: 17 / 255, blue: 42 / 255, alpha: 1)

    /// Called (on an arbitrary queue) if the stream dies on its own.
    var onFailure: ((Error) -> Void)?

    private let queue = DispatchQueue(label: "com.chriscordon.demobetter.recorder", qos: .userInitiated)
    private let lock = NSLock()
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var sessionStart: CMTime?          // touched only on `queue`
    private var finishing = false              // under lock
    private var armed = false                  // under lock; samples are dropped until true
    private var config: SCStreamConfiguration?
    private var gaps: [(start: Double, end: Double)] = []   // under lock; open pause has end = .infinity
    private(set) var url: URL?

    // MARK: Start

    /// Starts the stream (so any system permission box shows up now) but writes nothing until `arm()`.
    func prepare(display: SCDisplay, excluding: [SCWindow], sourceRect: CGRect?, outputWidth: Int, outputHeight: Int,
                 micID: String?, outputURL: URL) async throws {
        try? FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: outputURL)

        let w = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outputWidth,
            AVVideoHeightKey: outputHeight,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 10_000_000,
                AVVideoMaxKeyFrameIntervalKey: Self.fps * 2,
                AVVideoExpectedSourceFrameRateKey: Self.fps,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        v.expectsMediaDataInRealTime = true
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 128_000,
        ])
        a.expectsMediaDataInRealTime = true
        w.add(v)
        w.add(a)
        w.movieFragmentInterval = CMTime(seconds: 10, preferredTimescale: 600)

        let config = SCStreamConfiguration()
        config.width = outputWidth
        config.height = outputHeight
        if let sourceRect { config.sourceRect = sourceRect }
        config.scalesToFit = true
        config.preservesAspectRatio = true
        config.backgroundColor = Self.navy
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(Self.fps))
        config.showsCursor = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 6
        config.captureResolution = .best
        config.capturesAudio = false                 // no system audio
        config.captureMicrophone = true
        if let micID { config.microphoneCaptureDeviceID = micID }
        config.sampleRate = 48_000
        config.channelCount = 1

        lock.withLock {
            writer = w; videoInput = v; audioInput = a
            gaps = []; finishing = false; armed = false
            url = outputURL
            self.config = config
        }
        queue.sync { sessionStart = nil }

        let filter = SCContentFilter(display: display, excludingWindows: excluding)
        let s = SCStream(filter: filter, configuration: config, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try s.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
        try await s.startCapture()
        lock.withLock { stream = s }
    }

    /// Start writing: the first screen frame after this call becomes time zero of the file.
    func arm() { lock.withLock { armed = true } }

    // MARK: Pause / resume

    private static func hostSeconds() -> Double {
        CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
    }

    func pause() {
        lock.withLock {
            if gaps.last?.end != .infinity { gaps.append((Self.hostSeconds(), .infinity)) }
        }
    }

    func resume() {
        lock.withLock {
            if let last = gaps.last, last.end == .infinity {
                gaps[gaps.count - 1].end = Self.hostSeconds()
            }
        }
    }

    // MARK: Live changes (window moved, display changed, new window to exclude)

    /// `display` + `excluding` replace the filter when given; `sourceRect` replaces the crop when given.
    func update(display: SCDisplay?, excluding: [SCWindow], sourceRect: CGRect?) async throws {
        let (s, c): (SCStream?, SCStreamConfiguration?) = lock.withLock { (stream, config) }
        guard let s else { return }
        if let display { try await s.updateContentFilter(SCContentFilter(display: display, excludingWindows: excluding)) }
        if let sourceRect, let c {
            c.sourceRect = sourceRect
            try await s.updateConfiguration(c)
        }
    }

    // MARK: Stop / cancel

    /// Finish the file and return its URL.
    func stop() async throws -> URL {
        let s: SCStream? = lock.withLock { finishing = true; let x = stream; stream = nil; return x }
        if let s { try? await s.stopCapture() }
        let taken = await takeWriter()
        guard let (w, v, a, out, started) = taken else { throw RecorderError("Nothing was recorded.") }
        guard started, w.status == .writing else {
            w.cancelWriting()
            throw RecorderError(w.error?.localizedDescription ?? "No video frames arrived.")
        }
        v.markAsFinished()
        a.markAsFinished()
        await w.finishWriting()
        guard w.status == .completed else {
            throw RecorderError(w.error?.localizedDescription ?? "The video could not be saved.")
        }
        return out
    }

    /// Throw the take away (Start Over, Esc, quit).
    func cancel() async {
        let s: SCStream? = lock.withLock { finishing = true; let x = stream; stream = nil; return x }
        if let s { try? await s.stopCapture() }
        if let (w, _, _, out, _) = await takeWriter() {
            w.cancelWriting()
            try? FileManager.default.removeItem(at: out)
        }
    }

    private func takeWriter() async -> (AVAssetWriter, AVAssetWriterInput, AVAssetWriterInput, URL, Bool)? {
        await withCheckedContinuation { cont in
            queue.async { [self] in
                let r: (AVAssetWriter, AVAssetWriterInput, AVAssetWriterInput, URL, Bool)? = lock.withLock {
                    guard let w = writer, let v = videoInput, let a = audioInput, let u = url else { return nil }
                    writer = nil; videoInput = nil; audioInput = nil
                    return (w, v, a, u, sessionStart != nil)
                }
                cont.resume(returning: r)
            }
        }
    }

    // MARK: Samples (all on `queue`)

    private enum Verdict { case drop, keep(shift: Double) }

    private func verdict(for seconds: Double) -> Verdict {
        lock.withLock {
            if finishing { return .drop }
            var shift = 0.0
            for g in gaps {
                if seconds >= g.start && seconds < g.end { return .drop }
                if g.end <= seconds { shift += g.end - g.start }
            }
            return .keep(shift: shift)
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sb.isValid, CMSampleBufferGetNumSamples(sb) > 0, lock.withLock({ armed }) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sb)
        guard case .keep(let shift) = verdict(for: CMTimeGetSeconds(pts)) else { return }
        let (w, v, a): (AVAssetWriter?, AVAssetWriterInput?, AVAssetWriterInput?) = lock.withLock { (writer, videoInput, audioInput) }
        guard let w, let v, let a else { return }

        switch type {
        case .screen:
            // Only "complete" frames carry new pixels.
            guard let atts = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let status = atts.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
                  CMSampleBufferGetImageBuffer(sb) != nil,
                  let out = shifted(sb, by: shift) else { return }
            if sessionStart == nil {
                guard w.startWriting() else {
                    onFailure?(w.error ?? RecorderError("The video could not start."))
                    return
                }
                let t = CMSampleBufferGetPresentationTimeStamp(out)
                w.startSession(atSourceTime: t)
                sessionStart = t
            }
            if w.status == .writing, v.isReadyForMoreMediaData { v.append(out) }
        case .microphone:
            guard let start = sessionStart, w.status == .writing,
                  let out = shifted(sb, by: shift),
                  CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(out), start) >= 0 else { return }
            if a.isReadyForMoreMediaData { a.append(out) }
        default:
            break
        }
    }

    private func shifted(_ sb: CMSampleBuffer, by seconds: Double) -> CMSampleBuffer? {
        guard seconds > 0 else { return sb }
        var count = 0
        CMSampleBufferGetSampleTimingInfoArray(sb, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        guard count > 0 else { return nil }
        var infos = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        CMSampleBufferGetSampleTimingInfoArray(sb, entryCount: count, arrayToFill: &infos, entriesNeededOut: &count)
        let delta = CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
        for i in 0..<infos.count {
            infos[i].presentationTimeStamp = CMTimeSubtract(infos[i].presentationTimeStamp, delta)
            if infos[i].decodeTimeStamp.isValid { infos[i].decodeTimeStamp = CMTimeSubtract(infos[i].decodeTimeStamp, delta) }
        }
        var copy: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sb,
                                              sampleTimingEntryCount: count, sampleTimingArray: &infos,
                                              sampleBufferOut: &copy)
        return copy
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let wasFinishing = lock.withLock { let f = finishing; self.stream = nil; return f }
        if !wasFinishing { onFailure?(error) }
    }
}
