import AppKit

// Demo Better icon options, in the Pace / Edit Better / Flow Better / Notetaker family:
// navy squircle, gray/white bars, one glowing gold element (here: the camera bubble).
let N: CGFloat = 1024
let gold = CGColor(red: 0.988, green: 0.737, blue: 0.016, alpha: 1)
func gray(_ w: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(gray: w, alpha: a) }
let navyTop = CGColor(red: 0.07, green: 0.12, blue: 0.24, alpha: 1)
let navyBottom = CGColor(red: 0.01, green: 0.02, blue: 0.06, alpha: 1)
let navyMid = CGColor(red: 0.04, green: 0.07, blue: 0.15, alpha: 1)

func squircle(_ ctx: CGContext) -> CGPath {
    let r = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = CGPath(roundedRect: r, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: gray(0, 0.45))
    ctx.addPath(path); ctx.setFillColor(navyBottom); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState(); ctx.addPath(path); ctx.clip()
    let g = CGGradient(colorsSpace: nil, colors: [navyTop, navyBottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
    ctx.restoreGState()
    return path
}
func bar(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: CGColor, glow: CGFloat = 0) {
    ctx.saveGState()
    if glow > 0 { ctx.setShadow(offset: .zero, blur: glow, color: c) }
    ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: min(w, h)/2, cornerHeight: min(w, h)/2, transform: nil))
    ctx.setFillColor(c); ctx.fillPath()
    ctx.restoreGState()
}
func screenFrame(_ ctx: CGContext, _ r: CGRect) {
    let p = CGPath(roundedRect: r, cornerWidth: 44, cornerHeight: 44, transform: nil)
    ctx.addPath(p); ctx.setFillColor(gray(1, 0.08)); ctx.fillPath()
    ctx.addPath(p); ctx.setStrokeColor(gray(1, 0.45)); ctx.setLineWidth(6); ctx.strokePath()
}
/// The camera bubble: glowing gold disc with a navy head-and-shoulders cut in.
func faceBubble(_ ctx: CGContext, c: CGPoint, r: CGFloat) {
    let disc = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
    ctx.saveGState(); ctx.setShadow(offset: .zero, blur: 34, color: gold)
    ctx.addEllipse(in: disc); ctx.setFillColor(gold); ctx.fillPath(); ctx.restoreGState()
    ctx.saveGState(); ctx.addEllipse(in: disc); ctx.clip()
    let hr = r * 0.30
    ctx.addEllipse(in: CGRect(x: c.x - hr, y: c.y - r * 0.02, width: 2 * hr, height: 2 * hr))
    ctx.setFillColor(navyMid); ctx.fillPath()
    let sw = r * 1.15
    ctx.addPath(CGPath(roundedRect: CGRect(x: c.x - sw / 2, y: c.y - r * 1.05, width: sw, height: r * 0.95), cornerWidth: sw * 0.45, cornerHeight: sw * 0.45, transform: nil))
    ctx.fillPath(); ctx.restoreGState()
}
/// The camera bubble as a ring only.
func ringBubble(_ ctx: CGContext, c: CGPoint, r: CGFloat, w: CGFloat = 26) {
    ctx.saveGState(); ctx.setShadow(offset: .zero, blur: 30, color: gold)
    ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    ctx.setStrokeColor(gold); ctx.setLineWidth(w); ctx.strokePath(); ctx.restoreGState()
}
func pointer(_ ctx: CGContext, tip: CGPoint, s: CGFloat) {
    let p = CGMutablePath()
    let pts: [(CGFloat, CGFloat)] = [(0, 0), (0, -1.0), (0.26, -0.76), (0.44, -1.12), (0.58, -1.05), (0.40, -0.70), (0.74, -0.70)]
    p.move(to: CGPoint(x: tip.x, y: tip.y))
    for (dx, dy) in pts.dropFirst() { p.addLine(to: CGPoint(x: tip.x + dx * s, y: tip.y + dy * s)) }
    p.closeSubpath()
    ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: gray(0, 0.6))
    ctx.addPath(p); ctx.setFillColor(gray(1)); ctx.fillPath(); ctx.restoreGState()
    ctx.addPath(p); ctx.setStrokeColor(navyBottom); ctx.setLineWidth(8); ctx.setLineJoin(.round); ctx.strokePath()
}

// A: "The Screen". A screen with content bars, your face bubble in the corner.
func optionA(_ ctx: CGContext) {
    let clip = squircle(ctx); ctx.saveGState(); ctx.addPath(clip); ctx.clip()
    screenFrame(ctx, CGRect(x: 196, y: 300, width: 632, height: 440))
    bar(ctx, 270, 640, 300, 40, gray(1, 0.55)); bar(ctx, 590, 640, 160, 40, gray(1, 0.35))
    bar(ctx, 460, 560, 290, 44, gray(1, 1))
    bar(ctx, 460, 484, 220, 40, gray(1, 0.45))
    faceBubble(ctx, c: CGPoint(x: 316, y: 362), r: 140)
    ctx.restoreGState()
}
// B: "Show and Tell". Gold bubble ring plus a pointer, no frame: you talking while you click.
func optionB(_ ctx: CGContext) {
    let clip = squircle(ctx); ctx.saveGState(); ctx.addPath(clip); ctx.clip()
    bar(ctx, 230, 720, 340, 44, gray(1, 0.5)); bar(ctx, 230, 640, 250, 44, gray(1, 1)); bar(ctx, 230, 560, 300, 44, gray(1, 0.35))
    faceBubble(ctx, c: CGPoint(x: 360, y: 340), r: 150)
    pointer(ctx, tip: CGPoint(x: 600, y: 610), s: 230)
    ctx.restoreGState()
}
// C: "Press Play". A screen with a play button, a gold ring bubble in the corner.
func optionC(_ ctx: CGContext) {
    let clip = squircle(ctx); ctx.saveGState(); ctx.addPath(clip); ctx.clip()
    screenFrame(ctx, CGRect(x: 196, y: 300, width: 632, height: 440))
    let t = CGMutablePath(); t.move(to: CGPoint(x: 462, y: 610)); t.addLine(to: CGPoint(x: 462, y: 430)); t.addLine(to: CGPoint(x: 612, y: 520)); t.closeSubpath()
    ctx.addPath(t); ctx.setFillColor(gray(1)); ctx.setLineJoin(.round); ctx.fillPath()
    ctx.addPath(t); ctx.setStrokeColor(gray(1)); ctx.setLineWidth(30); ctx.strokePath()
    bar(ctx, 290, 340, 444, 18, gray(1, 0.3)); bar(ctx, 290, 340, 170, 18, gray(1, 0.9))
    ringBubble(ctx, c: CGPoint(x: 740, y: 320), r: 96)
    faceBubble(ctx, c: CGPoint(x: 740, y: 320), r: 74)
    ctx.restoreGState()
}

func image(_ f: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: Int(N), height: Int(N), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    f(ctx); return ctx.makeImage()!
}
func save(_ img: CGImage, _ path: String) {
    try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
let dir = CommandLine.arguments[1]
let imgs = [image(optionA), image(optionB), image(optionC)]
for (i, img) in imgs.enumerated() { save(img, "\(dir)/icon\(["A", "B", "C"][i]).png") }
let extras = CommandLine.arguments.dropFirst(2).compactMap { NSImage(contentsOfFile: $0)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
let all = imgs + extras
let tile: CGFloat = 360, gap: CGFloat = 30
let sheet = CGContext(data: nil, width: Int(CGFloat(all.count) * (tile + gap) + gap), height: Int(tile + 2 * gap), bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
sheet.setFillColor(gray(0.93)); sheet.fill(CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height))
sheet.interpolationQuality = .high
for (i, img) in all.enumerated() { sheet.draw(img, in: CGRect(x: gap + CGFloat(i) * (tile + gap), y: gap, width: tile, height: tile)) }
save(sheet.makeImage()!, "\(dir)/sheet.png")
