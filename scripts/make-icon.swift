// Renders the Alpine app icon (1024×1024 PNG). Usage: swift scripts/make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
// macOS icon grid: 824×824 rounded square centred in 1024.
let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: rect, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: c(0x0A1A40, 0.35))
ctx.addPath(shape); ctx.setFillColor(c(0x1E5BFF)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(shape); ctx.clip()
// Sun
ctx.setFillColor(c(0xFFFFFF, 0.9)); ctx.fillEllipse(in: CGRect(x: 610, y: 640, width: 120, height: 120))
func poly(_ pts: [(CGFloat, CGFloat)], _ color: CGColor) {
    ctx.beginPath(); ctx.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
    for p in pts.dropFirst() { ctx.addLine(to: CGPoint(x: p.0, y: p.1)) }
    ctx.closePath(); ctx.setFillColor(color); ctx.fillPath()
}
// Back ridge
poly([(100, 330), (330, 560), (450, 450), (640, 640), (924, 380), (924, 100), (100, 100)], c(0x5B8BFF))
// Main peak
poly([(150, 160), (430, 690), (560, 470), (640, 560), (874, 160)], c(0xFFFFFF))
// Shadow face
poly([(430, 690), (520, 160), (874, 160), (640, 560), (560, 470)], c(0xD6E2FF))
// Foreground band
poly([(100, 100), (100, 230), (360, 300), (620, 220), (924, 290), (924, 100)], c(0x14306E))
ctx.restoreGState()
let img = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, img, nil)
CGImageDestinationFinalize(dest)
