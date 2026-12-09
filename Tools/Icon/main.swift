// Draws Snowdrift's app icon in code and writes Resources/AppIcon.icns (through iconutil).
// Run with Tools/icon.sh. Bobert is drawn from the same pixel art as in the app.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    print("usage: icon <iconset-folder> [preview.png]")
    exit(1)
}
let iconset = URL(fileURLWithPath: arguments[1], isDirectory: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

/// Draws the icon on a 1024 point canvas with y growing down. `size` is the output size in pixels,
/// so small icons can leave out detail that would turn to noise.
func drawIcon(_ g: CGContext, size: Int) {
    let detailed = size >= 64
    // Shadows are measured in output pixels with y up, whatever the drawing scale: convert from the
    // 1024 point canvas, pointing down.
    let k = CGFloat(size) / 1024
    func shadow(_ down: CGFloat, _ blur: CGFloat, _ color: CGColor) {
        g.setShadow(offset: CGSize(width: 0, height: -down * k), blur: blur * k, color: color)
    }
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

    g.saveGState()
    shadow(10, 20, rgb(0, 0, 0, 0.35))
    g.addPath(tilePath)
    g.setFillColor(rgb(0.12, 0.18, 0.36))
    g.fillPath()
    g.restoreGState()

    g.saveGState()
    g.addPath(tilePath)
    g.clip()
    let sky = CGGradient(colorsSpace: space, colors: [rgb(0.09, 0.14, 0.31), rgb(0.30, 0.36, 0.60)] as CFArray,
                         locations: [0, 1])!
    g.drawLinearGradient(sky, start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 924), options: [])

    if detailed {
        let flakes: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (190, 210, 9, 0.9), (300, 330, 6, 0.6), (420, 180, 11, 0.95), (560, 260, 7, 0.7), (690, 170, 10, 0.9),
            (800, 300, 8, 0.8), (240, 430, 7, 0.7), (850, 450, 11, 0.9), (640, 380, 5, 0.55), (360, 250, 4, 0.5),
            (760, 220, 5, 0.5), (170, 560, 8, 0.75), (880, 600, 6, 0.6), (500, 330, 5, 0.6),
        ]
        for (x, y, r, a) in flakes {
            g.setFillColor(rgb(1, 1, 1, a))
            g.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
        }
    }

    // A window, with snow piled along its top.
    let window = CGRect(x: 214, y: 540, width: 596, height: 300)
    let windowPath = CGPath(roundedRect: window, cornerWidth: 40, cornerHeight: 40, transform: nil)
    g.saveGState()
    shadow(14, 30, rgb(0, 0, 0, 0.45))
    g.addPath(windowPath)
    g.setFillColor(rgb(0.97, 0.97, 0.98))
    g.fillPath()
    g.restoreGState()
    g.saveGState()
    g.addPath(windowPath)
    g.clip()
    g.setFillColor(rgb(0.88, 0.89, 0.92))
    g.fill(CGRect(x: window.minX, y: window.minY, width: window.width, height: 62))
    if detailed {
        for (i, color) in [rgb(0.99, 0.37, 0.34), rgb(0.99, 0.74, 0.18), rgb(0.16, 0.79, 0.25)].enumerated() {
            g.setFillColor(color)
            g.fillEllipse(in: CGRect(x: window.minX + 34 + CGFloat(i) * 40, y: window.minY + 19, width: 24, height: 24))
        }
    }
    g.restoreGState()

    // The snow: a soft wavy top that wraps a little way around the rounded corners.
    let snow = CGMutablePath()
    let top = window.minY
    snow.move(to: CGPoint(x: window.minX - 4, y: top + 34))
    snow.addQuadCurve(to: CGPoint(x: window.minX + 26, y: top - 30), control: CGPoint(x: window.minX - 6, y: top - 18))
    var x = window.minX + 26
    let waves: [CGFloat] = [-44, -36, -48, -38, -46, -34, -42]
    let step = (window.width - 52) / CGFloat(waves.count)
    for (i, h) in waves.enumerated() {
        let next = x + step
        let end = i == waves.count - 1 ? top - 30 : top + h + 6
        snow.addQuadCurve(to: CGPoint(x: next, y: end), control: CGPoint(x: x + step / 2, y: top + h - 10))
        x = next
    }
    snow.addQuadCurve(to: CGPoint(x: window.maxX + 4, y: top + 34), control: CGPoint(x: window.maxX + 6, y: top - 18))
    snow.addLine(to: CGPoint(x: window.maxX - 14, y: top + 30))
    snow.addQuadCurve(to: CGPoint(x: window.maxX - 40, y: top + 2), control: CGPoint(x: window.maxX - 22, y: top + 8))
    snow.addLine(to: CGPoint(x: window.minX + 40, y: top + 2))
    snow.addQuadCurve(to: CGPoint(x: window.minX + 14, y: top + 30), control: CGPoint(x: window.minX + 22, y: top + 8))
    snow.closeSubpath()
    g.saveGState()
    shadow(4, 8, rgb(0.20, 0.28, 0.48, 0.35))
    g.addPath(snow)
    g.setFillColor(rgb(1, 1, 1))
    g.fillPath()
    g.restoreGState()
    g.saveGState()
    g.addPath(snow)
    g.clip()
    let shade = CGGradient(colorsSpace: space, colors: [rgb(1, 1, 1, 0), rgb(0.80, 0.86, 0.95, 0.9)] as CFArray,
                           locations: [0, 1])!
    g.drawLinearGradient(shade, start: CGPoint(x: 0, y: top - 40), end: CGPoint(x: 0, y: top + 34), options: [])
    g.restoreGState()

    // Bobert, standing on the snow with a shovelful.
    if detailed {
        var canvas = SpriteCanvas()
        canvas.draw(Poses.lift(loaded: true))
        // Drawn as one small image, one pixel per art pixel, then scaled up: no seams between pixels.
        let w = SpriteCanvas.width, h = SpriteCanvas.height
        let art = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for row in 0..<h {
            for col in 0..<w {
                let ink = canvas.pixels[row * w + col]
                guard ink != .none else { continue }
                let c = ink.color
                art.setFillColor(rgb(CGFloat(c.x), CGFloat(c.y), CGFloat(c.z), CGFloat(c.w)))
                // Canvas rows count up from the feet; the bitmap's rows count up from its bottom too.
                art.fill(CGRect(x: col, y: row, width: 1, height: 1))
            }
        }
        let pixel: CGFloat = 9
        let feetX: CGFloat = 420, feetY: CGFloat = top - 30
        let left = feetX - CGFloat(SpriteCanvas.originX) * pixel
        let bottom = feetY + CGFloat(SpriteCanvas.originY - 1) * pixel
        g.saveGState()
        g.interpolationQuality = pixel * k >= 3 ? .none : .high
        // The canvas y axis points up while this one points down: flip around the sprite.
        g.translateBy(x: left, y: bottom)
        g.scaleBy(x: pixel, y: -pixel)
        g.draw(art.makeImage()!, in: CGRect(x: 0, y: 0, width: w, height: h))
        g.restoreGState()
    }
    g.restoreGState()
}

func render(size: Int) -> CGImage {
    let g = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.interpolationQuality = .high
    g.translateBy(x: 0, y: CGFloat(size))
    g.scaleBy(x: CGFloat(size) / 1024, y: -CGFloat(size) / 1024)
    drawIcon(g, size: size)
    return g.makeImage()!
}

func write(_ image: CGImage, to url: URL) {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        print("could not write \(url.path)")
        exit(1)
    }
}

try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    write(render(size: base), to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    write(render(size: base * 2), to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
if arguments.count >= 3 {
    // A preview strip: 1024, 128, 64, 32 and 16 pixels, each shown at its real pixel size.
    let sizes = [512, 128, 64, 32, 16]
    let width = sizes.reduce(0, +) + 40 * sizes.count + 40
    let g = CGContext(data: nil, width: width, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.setFillColor(rgb(0.93, 0.93, 0.95))
    g.fill(CGRect(x: 0, y: 0, width: width, height: 300))
    g.setFillColor(rgb(0.15, 0.15, 0.17))
    g.fill(CGRect(x: 0, y: 300, width: width, height: 300))
    var x = 40
    for size in sizes {
        let image = render(size: size)
        let draw = min(size, 260)
        g.draw(image, in: CGRect(x: x, y: 20, width: draw, height: draw))
        g.draw(image, in: CGRect(x: x, y: 320, width: draw, height: draw))
        x += draw + 40
    }
    write(g.makeImage()!, to: URL(fileURLWithPath: arguments[2]))
}
print("wrote \(iconset.path)")
