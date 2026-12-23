// Draws the Artifact Hub app icon: "To Do" on a diagonal, Gator orange on Gator blue
// (the reverse of Float's orange-with-blue "PIN").
// Usage: swift make_icon.swift <output.iconset>  or  swift make_icon.swift --layer <file.png>

import Cocoa

let blue = NSColor(srgbRed: 0x00 / 255, green: 0x21 / 255, blue: 0xA5 / 255, alpha: 1)    // Gator blue
let orange = NSColor(srgbRed: 0xFA / 255, green: 0x46 / 255, blue: 0x16 / 255, alpha: 1)  // Gator orange

func draw(px: Int, background: Bool = true) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)

    // macOS icon grid: 824/1024 body with ~22% corner radius, centered.
    let inset = s * 100 / 1024
    let body = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = body.width * 0.225
    if background {
        blue.setFill()
        NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius).fill()
    }

    // "To Do" rotated 45 degrees up-right, sized to sit inside the body.
    let font = NSFont.systemFont(ofSize: s * 0.27, weight: .black)
    let text = NSAttributedString(string: "To Do", attributes: [.font: font, .foregroundColor: orange])
    let size = text.size()
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.translateBy(x: s / 2, y: s / 2)
    ctx.rotate(by: .pi / 4)
    text.draw(at: NSPoint(x: -size.width / 2, y: -size.height / 2 - font.descender / 2))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

// "--layer file.png": the lettering alone on transparent, for an Icon Composer .icon layer.
if CommandLine.arguments[1] == "--layer" {
    try! draw(px: 1024, background: false).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
    try! draw(px: pt).write(to: out.appendingPathComponent("icon_\(pt)x\(pt).png"))
    try! draw(px: pt * 2).write(to: out.appendingPathComponent("icon_\(pt)x\(pt)@2x.png"))
}
