import AppKit
import CoreGraphics

/// Pure screen math, kept apart so --selftest can check it without a screen.
/// "CG" rects: points, origin top-left of the main display (what SCWindow/CGWindowList use).
/// "Local" rects: points, origin top-left of one display (what SCStreamConfiguration.sourceRect uses).
/// "NS" rects: points, origin bottom-left of the main display (what NSWindow/NSScreen use).
enum Geometry {
    static let maxLongSide: CGFloat = 2560

    /// Pixel size of the video for an area of `points` on a display with `scale`: the area's shape,
    /// points x scale, long side capped at 2560, both sides even (rounded down), never below 2.
    static func outputSize(points: CGSize, scale: CGFloat) -> (width: Int, height: Int) {
        var w = max(points.width, 1) * scale
        var h = max(points.height, 1) * scale
        let long = max(w, h)
        if long > maxLongSide {
            let f = maxLongSide / long
            w *= f; h *= f
        }
        func even(_ v: CGFloat) -> Int { max(2, (Int(v.rounded(.down)) / 2) * 2) }
        return (even(w), even(h))
    }

    static func nsRect(fromCG r: CGRect, primaryHeight: CGFloat) -> NSRect {
        NSRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    /// A display-local rect (top-left origin) to the global CG space.
    static func cgRect(fromLocal r: CGRect, displayBounds: CGRect) -> CGRect {
        r.offsetBy(dx: displayBounds.minX, dy: displayBounds.minY)
    }

    /// A global CG rect to display-local, clipped to the display.
    static func local(fromCG r: CGRect, displayBounds: CGRect) -> CGRect {
        r.offsetBy(dx: -displayBounds.minX, dy: -displayBounds.minY)
            .intersection(CGRect(origin: .zero, size: displayBounds.size))
    }

    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    static func displayBounds(_ id: CGDirectDisplayID) -> CGRect { CGDisplayBounds(id) }

    /// The display that holds most of a global CG rect.
    static func display(for cg: CGRect) -> CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        var best: (CGDirectDisplayID, CGFloat)?
        for id in ids.prefix(Int(n)) {
            let i = CGDisplayBounds(id).intersection(cg)
            let area = i.isNull ? 0 : i.width * i.height
            if area > (best?.1 ?? 0) { best = (id, area) }
        }
        return best?.0
    }

    /// Live frame of a window (CG space), or nil if it is gone.
    static func windowBounds(_ id: CGWindowID) -> CGRect? {
        guard let arr = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]],
              let d = arr.first, let raw = d[kCGWindowBounds as String] else { return nil }
        return CGRect(dictionaryRepresentation: raw as! CFDictionary)
    }
}
