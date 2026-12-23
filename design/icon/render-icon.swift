// Renders Strongroom's app icon (the door plate: a brass ring with two bolts and a keyhole on
// near-black green) to the three PNGs of App/Resources/AppIcon.icon. Flat colour, no textures.
// Run: swift design/icon/render-icon.swift <output folder>
import AppKit
import CoreGraphics

struct Palette { let ground: CGColor; let brass: CGColor }

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func drawIcon(_ ctx: CGContext, size: CGFloat, palette p: Palette) {
    let s = size / 1024
    ctx.setFillColor(p.ground)
    ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
    ctx.saveGState()
    ctx.scaleBy(x: s, y: s)
    // CoreGraphics is y-up; the artwork is designed y-down on a 1024 grid.
    ctx.translateBy(x: 0, y: 1024)
    ctx.scaleBy(x: 1, y: -1)
    ctx.setFillColor(p.brass)
    ctx.setStrokeColor(p.brass)

    // The ring: the door.
    ctx.setLineWidth(60)
    ctx.strokeEllipse(in: CGRect(x: 512 - 286, y: 512 - 286, width: 572, height: 572))
    // Two bolts, thrown: the door is locked.
    for x in [148.0, 816.0] {
        ctx.fill(CGRect(x: x, y: 512 - 34, width: 60, height: 68))
    }
    // Keyhole.
    ctx.fillEllipse(in: CGRect(x: 512 - 66, y: 446 - 66, width: 132, height: 132))
    let hole = CGMutablePath()
    hole.move(to: CGPoint(x: 512 - 30, y: 470))
    hole.addLine(to: CGPoint(x: 512 + 30, y: 470))
    hole.addLine(to: CGPoint(x: 512 + 58, y: 652))
    hole.addLine(to: CGPoint(x: 512 - 58, y: 652))
    hole.closeSubpath()
    ctx.addPath(hole)
    ctx.fillPath()
    ctx.restoreGState()
}

func write(_ name: String, palette: Palette, to folder: URL) throws {
    let size = 1024
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    drawIcon(ctx, size: CGFloat(size), palette: palette)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
try write("light.png", palette: Palette(ground: rgb(0x10261F), brass: rgb(0xC9A24A)), to: out)
try write("dark.png", palette: Palette(ground: rgb(0x08130F), brass: rgb(0xD4AE57)), to: out)
try write("tinted.png", palette: Palette(ground: rgb(0x000000), brass: rgb(0xE6E6E6)), to: out)
print("wrote", out.path)
