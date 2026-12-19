import Foundation

/// `DemoBetter --selftest`: checks the output-size math without a screen or any permission.
enum SelfTest {
    /// Makes a web copy of a real recording (nothing is uploaded) and checks size, shape, faststart and the poster.
    static func webCopyCheck() -> Int {
        guard let i = CommandLine.arguments.firstIndex(of: "--webcopy"), i + 1 < CommandLine.arguments.count else {
            print("skip web copy (add --webcopy <a recording.mp4> to test one)"); return 0
        }
        let src = URL(fileURLWithPath: CommandLine.arguments[i + 1])
        guard FileManager.default.fileExists(atPath: src.path) else { print("skip web copy (that file does not exist)"); return 0 }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("demobetter-selftest-webcopy")
        try? FileManager.default.removeItem(at: folder)
        var out: WebCopy.Output?
        var err: Error?
        let sem = DispatchSemaphore(value: 0)
        let t0 = Date()
        Task.detached {
            do { out = try await WebCopy.make(from: src, into: folder, reuse: false) } catch { err = error }
            sem.signal()
        }
        sem.wait()
        guard let o = out else { print("FAIL web copy:", err?.localizedDescription ?? "?"); return 1 }
        var bad = 0
        func report(_ ok: Bool, _ text: String) { print(ok ? "ok  " : "FAIL", text); if !ok { bad += 1 } }
        let size = (try? FileManager.default.attributesOfItem(atPath: o.video.path)[.size] as? Int) ?? 0
        let mb = Double(size) / 1_048_576
        report(o.width <= 1920 && o.width > 0, "web copy \(o.width)x\(o.height) (max 1920 wide)")
        report(WebCopy.isFaststart(o.video), "web copy is faststart (moov before mdat)")
        report(size > 100_000 && mb < 40, String(format: "web copy size %.1f MB (source %.1f MB), %.0f s to make", mb,
               Double((try? FileManager.default.attributesOfItem(atPath: src.path)[.size] as? Int) ?? 0) / 1_048_576, Date().timeIntervalSince(t0)))
        let posterSize = (try? FileManager.default.attributesOfItem(atPath: o.poster.path)[.size] as? Int) ?? 0
        report(posterSize > 1000, "poster jpeg \(posterSize / 1024) KB")
        return bad
    }

    static func run() -> Int32 {
        var failures = 0
        func check(_ name: String, _ w: CGFloat, _ h: CGFloat, scale: CGFloat, expect: (Int, Int)) {
            let got = Geometry.outputSize(points: CGSize(width: w, height: h), scale: scale)
            let ok = got.width == expect.0 && got.height == expect.1
            print(ok ? "ok  " : "FAIL", name, "->", "\(got.width)x\(got.height)", ok ? "" : "(expected \(expect.0)x\(expect.1))")
            if !ok { failures += 1 }
        }
        // 2x display (the 5K: 2560x1440 points)
        check("whole 5K screen, 2x", 2560, 1440, scale: 2, expect: (2560, 1440))
        check("area 1280x720 on 2x", 1280, 720, scale: 2, expect: (2560, 1440))
        check("area 800x600 on 2x", 800, 600, scale: 2, expect: (1600, 1200))
        check("tall area 600x900 on 2x", 600, 900, scale: 2, expect: (1200, 1800))
        check("big tall area 1000x2000 on 2x", 1000, 2000, scale: 2, expect: (1280, 2560))
        // 1x display
        check("whole 1080p screen, 1x", 1920, 1080, scale: 1, expect: (1920, 1080))
        check("area 801x451 on 1x (odd rounds down)", 801, 451, scale: 1, expect: (800, 450))
        // 21:9 area
        check("21:9 area 3440x1440, 1x", 3440, 1440, scale: 1, expect: (2560, 1070))
        check("21:9 area 1720x720 on 2x", 1720, 720, scale: 2, expect: (2560, 1071 / 2 * 2))
        // geometry
        let nsr = Geometry.nsRect(fromCG: CGRect(x: 100, y: 200, width: 300, height: 400), primaryHeight: 1000)
        let okNS = nsr == NSRect(x: 100, y: 400, width: 300, height: 400)
        print(okNS ? "ok  " : "FAIL", "CG -> NS rect", nsr)
        if !okNS { failures += 1 }
        let loc = Geometry.local(fromCG: CGRect(x: 2600, y: 100, width: 400, height: 300),
                                 displayBounds: CGRect(x: 2560, y: 0, width: 1920, height: 1080))
        let okLoc = loc == CGRect(x: 40, y: 100, width: 400, height: 300)
        print(okLoc ? "ok  " : "FAIL", "CG -> display-local", loc)
        if !okLoc { failures += 1 }
        failures += webCopyCheck()
        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }
}
