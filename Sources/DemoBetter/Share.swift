import AVFoundation
import AppKit

// The share link. Web copy export, the sharing server API, and the saved name/link map.
// Sharing is optional: it is off until the folder has both a `demo-server` file (the server address) and a `demo-key` file.

// MARK: - Saved links (links.json, keyed by recording file name)

struct LinkEntry: Codable {
    var name: String
    var slug: String?
    var url: String?
    var uploaded: Bool = false
    var duration: Int = 0
    var created: Double = Date().timeIntervalSince1970
}

enum LinkStore {
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Demo Better")
    static var file: URL { folder.appendingPathComponent("links.json") }
    static var keyFile: URL { folder.appendingPathComponent("demo-key") }
    static var serverFile: URL { folder.appendingPathComponent("demo-server") }

    static func load() -> [String: LinkEntry] {
        guard let data = try? Data(contentsOf: file),
              let map = try? JSONDecoder().decode([String: LinkEntry].self, from: data) else { return [:] }
        return map
    }

    static func save(_ map: [String: LinkEntry]) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(map) { try? data.write(to: file, options: .atomic) }
    }
}

// MARK: - Server

struct ShareError: LocalizedError {
    let text: String
    var errorDescription: String? { text }
    static let noKey = ShareError(text: "Sharing isn't switched on (the server address or key is missing), so the video is saved on your Mac only. The README explains how to turn it on.")
}

struct RemotePlay { var ts: Date?; var seconds: Double }

struct RemoteDemo {
    var slug: String
    var url: String
    var live: Bool
    var duration: Double?
    var plays: [RemotePlay]
}

enum ShareAPI {
    /// The address of your own sharing server, read from the `demo-server` file. Nil means sharing is off.
    static func serverBase() -> String? {
        guard let s = try? String(contentsOf: LinkStore.serverFile, encoding: .utf8) else { return nil }
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while t.hasSuffix("/") { t.removeLast() }
        guard let u = URL(string: t), let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http", u.host != nil else { return nil }
        return t
    }

    static var base: String { serverBase() ?? "" }

    /// The take-down route lives here only. If the server turns out to want `POST /api/demo/delete {"slug"}`,
    /// change this one function.
    static func deleteRequest(slug: String, key: String) -> URLRequest {
        var r = request("/api/demo/\(slug)", method: "DELETE", key: key)
        r.timeoutInterval = 30
        return r
    }

    /// The sharing key, or nil when sharing is off (no server address, or no key).
    static func key() -> String? {
        guard serverBase() != nil else { return nil }
        guard let s = try? String(contentsOf: LinkStore.keyFile, encoding: .utf8) else { return nil }
        let k = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return k.isEmpty ? nil : k
    }

    static func request(_ path: String, method: String, key: String) -> URLRequest {
        var r = URLRequest(url: URL(string: base + path)!)
        r.httpMethod = method
        r.setValue(key, forHTTPHeaderField: "x-demo-key")
        r.timeoutInterval = 30
        return r
    }

    private static func check(_ resp: URLResponse, _ data: Data = Data(), allow404: Bool = false) throws {
        guard let http = resp as? HTTPURLResponse else { throw ShareError(text: "No answer from the server.") }
        if (200..<300).contains(http.statusCode) || (allow404 && http.statusCode == 404) { return }
        if http.statusCode == 401 || http.statusCode == 403 { throw ShareError(text: "The server didn't accept the sharing key.") }
        throw ShareError(text: "The server answered \(http.statusCode).")
    }

    private static func friendly(_ error: Error) -> Error {
        if error is ShareError { return error }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain { return ShareError(text: "Couldn't reach \(URL(string: base)?.host ?? "the sharing server"). Check the internet and try again.") }
        return ShareError(text: error.localizedDescription)
    }

    static func create(name: String, duration: Int, key: String) async throws -> (slug: String, url: String) {
        var r = request("/api/demo/create", method: "POST", key: key)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["name": name, "duration_s": duration])
        do {
            let (data, resp) = try await URLSession.shared.data(for: r)
            try check(resp, data)
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let slug = obj["slug"] as? String, let url = obj["url"] as? String
            else { throw ShareError(text: "The server's answer wasn't what Demo Better expected.") }
            return (slug, url)
        } catch { throw friendly(error) }
    }

    static func upload(slug: String, kind: String, file: URL, contentType: String, key: String) async throws {
        var comps = URLComponents(string: base + "/api/demo/upload")!
        comps.queryItems = [URLQueryItem(name: "slug", value: slug), URLQueryItem(name: "kind", value: kind)]
        var r = URLRequest(url: comps.url!)
        r.httpMethod = "PUT"
        r.setValue(key, forHTTPHeaderField: "x-demo-key")
        r.setValue(contentType, forHTTPHeaderField: "Content-Type")
        r.timeoutInterval = 600
        do {
            let (data, resp) = try await URLSession.shared.upload(for: r, fromFile: file)
            try check(resp, data)
        } catch { throw friendly(error) }
    }

    static func list(key: String) async throws -> [RemoteDemo] {
        do {
            let (data, resp) = try await URLSession.shared.data(for: request("/api/demo/list", method: "GET", key: key))
            try check(resp, data)
            guard let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
            return arr.compactMap { d in
                guard let slug = d["slug"] as? String else { return nil }
                let plays = (d["plays"] as? [[String: Any]] ?? []).map {
                    RemotePlay(ts: parseDate($0["ts"]), seconds: number($0["seconds"]) ?? 0)
                }
                return RemoteDemo(slug: slug, url: d["url"] as? String ?? "", live: (d["live"] as? Bool) ?? ((d["live"] as? NSNumber)?.boolValue ?? false),
                                  duration: number(d["duration_s"]), plays: plays)
            }
        } catch { throw friendly(error) }
    }

    static func delete(slug: String, key: String) async throws {
        do {
            let (data, resp) = try await URLSession.shared.data(for: deleteRequest(slug: slug, key: key))
            try check(resp, data, allow404: true)
        } catch { throw friendly(error) }
    }

    private static func number(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    /// Accepts epoch seconds or milliseconds, or an ISO 8601 string.
    static func parseDate(_ v: Any?) -> Date? {
        if let n = number(v) { return Date(timeIntervalSince1970: n > 1e11 ? n / 1000 : n) }
        if let s = v as? String {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = f.date(from: s) { return d }
            f.formatOptions = [.withInternetDateTime]
            return f.date(from: s)
        }
        return nil
    }
}

// MARK: - Web copy

enum WebCopy {
    struct Output { let video: URL; let poster: URL; let width: Int; let height: Int }

    static let cacheFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/Demo Better")

    /// Makes `<name>.mp4` (H.264 ~4 Mbps, max 1920 wide, AAC mono 96k, faststart) and `<name>.jpg` (1280 wide, frame near 1.5 s).
    static func make(from src: URL, into folder: URL = cacheFolder, reuse: Bool = true) async throws -> Output {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = src.deletingPathExtension().lastPathComponent
        let video = folder.appendingPathComponent(base + ".mp4")
        let poster = folder.appendingPathComponent(base + ".jpg")
        let asset = AVURLAsset(url: src)
        var dims: (Int, Int)
        if reuse, let t = try? FileManager.default.attributesOfItem(atPath: video.path)[.modificationDate] as? Date,
           let s = try? FileManager.default.attributesOfItem(atPath: src.path)[.modificationDate] as? Date, t > s,
           FileManager.default.fileExists(atPath: poster.path),
           let d = await videoSize(video) {
            dims = d
        } else {
            dims = try await exportVideo(asset: asset, to: video)
            try await makePoster(asset: asset, to: poster)
        }
        return Output(video: video, poster: poster, width: dims.0, height: dims.1)
    }

    static func videoSize(_ url: URL) async -> (Int, Int)? {
        let a = AVURLAsset(url: url)
        guard let t = try? await a.loadTracks(withMediaType: .video).first, let s = try? await t.load(.naturalSize) else { return nil }
        return (Int(s.width), Int(s.height))
    }

    static func makePoster(asset: AVAsset, to dst: URL) async throws {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1280, height: 1280)
        gen.requestedTimeToleranceBefore = .positiveInfinity
        gen.requestedTimeToleranceAfter = .positiveInfinity
        let dur = try await asset.load(.duration).seconds
        let t = CMTime(seconds: min(1.5, max(0, dur / 2)), preferredTimescale: 600)
        let (cg, _) = try await gen.image(at: t)
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else {
            throw ShareError(text: "Couldn't make the preview picture.")
        }
        try data.write(to: dst, options: .atomic)
    }

    static func exportVideo(asset: AVURLAsset, to dst: URL) async throws -> (Int, Int) {
        guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else { throw ShareError(text: "That recording has no picture.") }
        let natural = try await vTrack.load(.naturalSize)
        let transform = try await vTrack.load(.preferredTransform)
        var w = Int(natural.width), h = Int(natural.height)
        if w > 1920 { h = Int((Double(h) * 1920 / Double(w)).rounded()); w = 1920 }
        w &= ~1; h &= ~1
        try? FileManager.default.removeItem(at: dst)

        let reader = try AVAssetReader(asset: asset)
        let vOut = AVAssetReaderTrackOutput(track: vTrack, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        reader.add(vOut)
        let writer = try AVAssetWriter(outputURL: dst, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 4_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: 60,
            ]])
        vIn.transform = transform
        vIn.expectsMediaDataInRealTime = false
        writer.add(vIn)

        var pairs: [(AVAssetWriterInput, AVAssetReaderOutput)] = [(vIn, vOut)]
        if let aTrack = try await asset.loadTracks(withMediaType: .audio).first {
            let aOut = AVAssetReaderTrackOutput(track: aTrack, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
                AVNumberOfChannelsKey: 1, AVSampleRateKey: 48000])
            reader.add(aOut)
            let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48000, AVEncoderBitRateKey: 96000])
            aIn.expectsMediaDataInRealTime = false
            writer.add(aIn)
            pairs.append((aIn, aOut))
        }

        guard reader.startReading() else { throw reader.error ?? ShareError(text: "Couldn't read the recording.") }
        guard writer.startWriting() else { throw writer.error ?? ShareError(text: "Couldn't start the web copy.") }
        writer.startSession(atSourceTime: .zero)

        let group = DispatchGroup()
        for (i, p) in pairs.enumerated() {
            let (input, output) = p
            let queue = DispatchQueue(label: "demobetter.webcopy.\(i)")
            group.enter()
            input.requestMediaDataWhenReady(on: queue) {
                while input.isReadyForMoreMediaData {
                    if let sb = output.copyNextSampleBuffer(), input.append(sb) { continue }
                    input.markAsFinished()
                    group.leave()
                    return
                }
            }
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            group.notify(queue: .global()) { c.resume() }
        }
        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? ShareError(text: "Couldn't read the recording.") }
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? ShareError(text: "Couldn't finish the web copy.") }
        return (w, h)
    }

    /// True when the `moov` box comes before `mdat` (the file starts playing before it finishes downloading).
    static func isFaststart(_ url: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        var offset: UInt64 = 0
        let end = (try? fh.seekToEnd()) ?? 0
        while offset + 8 <= end {
            try? fh.seek(toOffset: offset)
            guard let head = try? fh.read(upToCount: 8), head.count == 8 else { return false }
            var size = UInt64(head[0]) << 24 | UInt64(head[1]) << 16 | UInt64(head[2]) << 8 | UInt64(head[3])
            let type = String(decoding: head[4..<8], as: UTF8.self)
            if type == "moov" { return true }
            if type == "mdat" { return false }
            if size == 1, let ext = try? fh.read(upToCount: 8), ext.count == 8 {
                size = ext.reduce(0) { $0 << 8 | UInt64($1) }
            }
            if size < 8 { return false }
            offset += size
        }
        return false
    }
}
