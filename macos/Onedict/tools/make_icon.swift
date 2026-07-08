// Generates the Onedict app icon (macOS icon grid: rounded-rect body inset for
// shadow) into an AppIcon.appiconset. Run: swift make_icon.swift <out_dir>
import AppKit

extension NSColor {
    convenience init(hex: Int) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

func drawIcon(_ size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    let s = size
    // macOS icon grid: body inset ~10% each side leaves room for the shadow.
    let inset = s * 0.086
    let body = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = body.width * 0.2237 // Apple continuous-corner ratio
    let squircle = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)

    // 1) Drop shadow cast by the body.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.028,
                  color: NSColor.black.withAlphaComponent(0.22).cgColor)
    NSColor(hex: 0xF6F5F1).setFill()
    squircle.fill()
    ctx.restoreGState()

    // 2) Warm-cream vertical gradient (paper feel), clipped to the body.
    ctx.saveGState()
    squircle.addClip()
    let grad = NSGradient(colors: [NSColor(hex: 0xFCFBF8), NSColor(hex: 0xF1F0EC)])!
    grad.draw(in: body, angle: -90)

    // Hairline top highlight for a subtle bevel.
    NSColor.white.withAlphaComponent(0.5).setStroke()
    let hl = NSBezierPath(roundedRect: body.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius)
    hl.lineWidth = s * 0.004
    hl.stroke()

    // 3) The 典 glyph — serif (宋体), ink, centered.
    let glyphSize = body.height * 0.55
    let font = NSFont(name: "Songti SC", size: glyphSize)
        ?? NSFont(name: "STSongti-SC-Bold", size: glyphSize)
        ?? NSFont(name: "STSong", size: glyphSize)
        ?? NSFont.systemFont(ofSize: glyphSize, weight: .semibold)
    let para = NSMutableParagraphStyle(); para.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font, .foregroundColor: NSColor(hex: 0x1A1A1A), .paragraphStyle: para,
    ]
    let glyph = NSAttributedString(string: "典", attributes: attrs)
    let gs = glyph.size()
    // Optical centering: nudge up slightly.
    let gx = body.midX - gs.width / 2
    let gy = body.midY - gs.height / 2 + s * 0.06 // nudge up for balance with the seal
    glyph.draw(at: NSPoint(x: gx, y: gy))
    ctx.restoreGState()

    // 4) Cinnabar seal (朱砂/朱笔传统), bottom-right — a small rounded square with
    //    a hairline inner keyline, like a name stamp on calligraphy.
    let sealSide = body.width * 0.155
    let sealMargin = body.width * 0.10
    let seal = CGRect(x: body.maxX - sealMargin - sealSide,
                      y: body.minY + sealMargin,
                      width: sealSide, height: sealSide)
    let sealR = sealSide * 0.24
    let sealPath = NSBezierPath(roundedRect: seal, xRadius: sealR, yRadius: sealR)
    NSColor(hex: 0xC7442E).setFill()
    sealPath.fill()
    NSColor(hex: 0xFCFBF8).withAlphaComponent(0.85).setStroke()
    let keyline = NSBezierPath(roundedRect: seal.insetBy(dx: sealSide * 0.14, dy: sealSide * 0.14),
                              xRadius: sealR * 0.6, yRadius: sealR * 0.6)
    keyline.lineWidth = max(1, s * 0.004)
    keyline.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func writePNG(_ rep: NSBitmapImageRep, to url: URL) {
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

let out = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : URL(fileURLWithPath: "AppIcon.appiconset")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

// One DISTINCT file per icon slot (size@scale) at its exact pixel dimension.
// Sharing a filename across slots makes actool drop sizes → a broken .icns.
let variants: [(String, CGFloat)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in variants {
    writePNG(drawIcon(px), to: out.appendingPathComponent("\(name).png"))
}

// Contents.json — canonical macOS AppIcon layout (10 unique files).
let contents = """
{
  "images" : [
    { "idiom":"mac", "size":"16x16", "scale":"1x", "filename":"icon_16x16.png" },
    { "idiom":"mac", "size":"16x16", "scale":"2x", "filename":"icon_16x16@2x.png" },
    { "idiom":"mac", "size":"32x32", "scale":"1x", "filename":"icon_32x32.png" },
    { "idiom":"mac", "size":"32x32", "scale":"2x", "filename":"icon_32x32@2x.png" },
    { "idiom":"mac", "size":"128x128", "scale":"1x", "filename":"icon_128x128.png" },
    { "idiom":"mac", "size":"128x128", "scale":"2x", "filename":"icon_128x128@2x.png" },
    { "idiom":"mac", "size":"256x256", "scale":"1x", "filename":"icon_256x256.png" },
    { "idiom":"mac", "size":"256x256", "scale":"2x", "filename":"icon_256x256@2x.png" },
    { "idiom":"mac", "size":"512x512", "scale":"1x", "filename":"icon_512x512.png" },
    { "idiom":"mac", "size":"512x512", "scale":"2x", "filename":"icon_512x512@2x.png" }
  ],
  "info" : { "version":1, "author":"onedict" }
}
"""
try! contents.write(to: out.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
print("wrote icon set to \(out.path)")
