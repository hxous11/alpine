// Renders the DMG window background (660×400 pt) at 1× and 2×.
// Usage: swift scripts/make-dmg-background.swift <out-dir> <version>
import AppKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let version = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : ""
let W: CGFloat = 660, H: CGFloat = 400

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func render(scale: CGFloat, to path: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    // Work in top-left coordinates.
    let t = NSAffineTransform(); t.translateX(by: 0, yBy: H); t.scaleX(by: 1, yBy: -1); t.concat()

    color(0xF6F8FB).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()

    // Sun, behind the ridges
    color(0xDCE6FF).setFill(); NSBezierPath(ovalIn: NSRect(x: 520, y: 282, width: 50, height: 50)).fill()

    func poly(_ pts: [(CGFloat, CGFloat)], _ c: NSColor) {
        let p = NSBezierPath(); p.move(to: NSPoint(x: pts[0].0, y: pts[0].1))
        for q in pts.dropFirst() { p.line(to: NSPoint(x: q.0, y: q.1)) }
        p.close(); c.setFill(); p.fill()
    }
    // Mountain bands along the bottom, same palette as the app icon.
    poly([(0, 352), (90, 318), (170, 340), (270, 292), (360, 330), (450, 300), (560, 336), (660, 310), (660, 400), (0, 400)], color(0xC9D8FF))
    poly([(0, 372), (130, 340), (250, 366), (380, 334), (520, 368), (660, 344), (660, 400), (0, 400)], color(0x5B8BFF))
    poly([(0, 392), (200, 376), (420, 392), (660, 378), (660, 400), (0, 400)], color(0x14306E))

    func text(_ s: String, size: CGFloat, weight: NSFont.Weight, _ c: NSColor, y: CGFloat) {
        let style = NSMutableParagraphStyle(); style.alignment = .center
        let attr = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                              .foregroundColor: c, .paragraphStyle: style])
        // Text draws upright only in an unflipped context, so flip back locally.
        NSGraphicsContext.saveGraphicsState()
        let f = NSAffineTransform(); f.translateX(by: 0, yBy: y); f.scaleX(by: 1, yBy: -1); f.concat()
        attr.draw(in: NSRect(x: 0, y: -size * 1.3, width: W, height: size * 1.5))
        NSGraphicsContext.restoreGraphicsState()
    }
    text("Drag Alpine into Applications", size: 22, weight: .semibold, color(0x14161A), y: 44)
    text(version.isEmpty ? "Your Claude limits, in the menu bar" : "Version \(version) · your Claude limits, in the menu bar",
         size: 13, weight: .regular, color(0x4A5160), y: 74)

    // Arrow between the two icon slots (icons sit at x 170 and 490, y 168).
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 262, y: 168)); arrow.line(to: NSPoint(x: 392, y: 168))
    arrow.lineWidth = 3; arrow.lineCapStyle = .round
    color(0x1E5BFF).setStroke(); arrow.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 380, y: 158)); head.line(to: NSPoint(x: 396, y: 168)); head.line(to: NSPoint(x: 380, y: 178))
    head.lineWidth = 3; head.lineCapStyle = .round; head.lineJoinStyle = .round; head.stroke()

    text("First launch: System Settings › Privacy & Security › Open Anyway", size: 12, weight: .medium, color(0x4A5160), y: 266)

    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

render(scale: 1, to: "\(outDir)/background.png")
render(scale: 2, to: "\(outDir)/background@2x.png")
