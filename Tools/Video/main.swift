// Development tool: renders a realistic demo video. The real simulation, renderer and Bobert run on a
// full-size screen (1512x982 points, a 33 point menu bar, as on a 14 inch MacBook) with made-up dark
// mode windows, and a fixed region of it is recorded at 2x, like a region screen recording. All text
// on screen is invented here. Nothing is read from the real screen or from files.
// Build and run with Tools/video.sh <output-folder>.
//
// MODE=still  one frame of the region, plus the whole screen and phone-size previews
// MODE=video  the scripted take as demo-real.mp4 (30 fps), plus a contact sheet
import AppKit
import AVFoundation
import ImageIO
import Metal
import UniformTypeIdentifiers

let environment = ProcessInfo.processInfo.environment
let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    print("usage: video <output-folder>")
    exit(1)
}
let outputFolder = URL(fileURLWithPath: arguments[1], isDirectory: true)
try? FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
let mode = environment["MODE"] ?? "still"

let screenW: CGFloat = 1512
let screenH: CGFloat = 982
let menuBar: CGFloat = 33
let scale: CGFloat = 2
/// The recorded region, in points.
let region = CGRect(x: 792, y: 0, width: 720, height: 450)
let outW = Int(region.width * scale)
let outH = Int(region.height * scale)
let screenRect = CGRect(x: 0, y: 0, width: screenW, height: screenH)
let dt = 1.0 / 60
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

func ns(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}

/// A bitmap of `size` points at 2x, drawn with y growing down in points, with AppKit text drawing set up.
func makeImage(_ size: CGSize, _ draw: (CGContext) -> Void) -> CGImage {
    let g = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                      bytesPerRow: 0, space: space, bitmapInfo: bitmapInfo)!
    g.translateBy(x: 0, y: size.height * scale)
    g.scaleBy(x: scale, y: -scale)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
    draw(g)
    NSGraphicsContext.restoreGraphicsState()
    return g.makeImage()!
}

func text(_ string: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular,
          color: NSColor, mono: Bool = false) {
    let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
    NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color]).draw(at: CGPoint(x: x, y: y))
}

func textWidth(_ string: String, size: CGFloat, weight: NSFont.Weight = .regular) -> CGFloat {
    NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).size().width
}

// MARK: - Wallpaper and menu bar

func drawWallpaper(_ g: CGContext) {
    let base = CGGradient(colorsSpace: space, colors: [rgb(0.06, 0.09, 0.20), rgb(0.16, 0.20, 0.42),
                                                       rgb(0.30, 0.27, 0.52)] as CFArray, locations: [0, 0.55, 1])!
    g.drawLinearGradient(base, start: CGPoint(x: 0, y: 0), end: CGPoint(x: screenW * 0.3, y: screenH),
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let glows: [(CGPoint, CGFloat, CGColor)] = [
        (CGPoint(x: 1250, y: 220), 520, rgb(0.33, 0.55, 0.85, 0.35)),
        (CGPoint(x: 300, y: 760), 600, rgb(0.55, 0.36, 0.78, 0.30)),
        (CGPoint(x: 820, y: 980), 480, rgb(0.20, 0.62, 0.78, 0.22)),
    ]
    for (center, radius, color) in glows {
        let glow = CGGradient(colorsSpace: space, colors: [color, color.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
        g.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }
}

func drawSnowflakeSymbol(at center: CGPoint, color: NSColor) {
    let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
    guard let image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) else { return }
    let s = image.size
    image.draw(in: CGRect(x: center.x - s.width / 2, y: center.y - s.height / 2, width: s.width, height: s.height),
               from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

/// The transparent menu bar of recent macOS: white text and icons straight on the wallpaper.
func drawMenuBar(_ g: CGContext) {
    let white = NSColor.white
    let mid = menuBar / 2
    var x: CGFloat = 22
    for (i, item) in ["Editor", "File", "Edit", "Selection", "View", "Go", "Window", "Help"].enumerated() {
        text(item, x, mid - 8.5, size: 13.5, weight: i == 0 ? .bold : .medium, color: white)
        x += textWidth(item, size: 13.5, weight: i == 0 ? .bold : .medium) + 21
    }
    let clock = "Wed 9 Dec  6:12 PM"
    var right = screenW - 18 - textWidth(clock, size: 13.5, weight: .medium)
    text(clock, right, mid - 8.5, size: 13.5, weight: .medium, color: white)

    g.setStrokeColor(rgb(1, 1, 1))
    g.setFillColor(rgb(1, 1, 1))
    // Two toggles, drawn by hand.
    right -= 34
    for dy: CGFloat in [-3.2, 3.2] {
        g.setLineWidth(1.4)
        g.addPath(CGPath(roundedRect: CGRect(x: right, y: mid + dy - 2.6, width: 15, height: 5.2), cornerWidth: 2.6,
                         cornerHeight: 2.6, transform: nil))
        g.strokePath()
        g.fillEllipse(in: CGRect(x: dy < 0 ? right + 1.2 : right + 9.6, y: mid + dy - 1.9, width: 3.8, height: 3.8))
    }
    // Wi-Fi: three arcs and a dot.
    right -= 30
    let wifi = CGPoint(x: right + 9, y: mid + 5.5)
    g.setLineCap(.round)
    for (radius, width) in [(CGFloat(11), CGFloat(1.9)), (7.3, 1.9), (3.6, 1.9)] {
        g.setLineWidth(width)
        g.addArc(center: wifi, radius: radius, startAngle: -.pi * 0.77, endAngle: -.pi * 0.23, clockwise: false)
        g.strokePath()
    }
    g.fillEllipse(in: CGRect(x: wifi.x - 1.3, y: wifi.y - 1.3, width: 2.6, height: 2.6))
    // Battery.
    right -= 38
    g.setLineWidth(1.1)
    g.setStrokeColor(rgb(1, 1, 1, 0.55))
    g.addPath(CGPath(roundedRect: CGRect(x: right, y: mid - 5.5, width: 24, height: 11), cornerWidth: 3.2,
                     cornerHeight: 3.2, transform: nil))
    g.strokePath()
    g.setFillColor(rgb(1, 1, 1, 0.55))
    g.fill(CGRect(x: right + 25, y: mid - 2, width: 1.6, height: 4))
    g.setFillColor(rgb(1, 1, 1))
    g.addPath(CGPath(roundedRect: CGRect(x: right + 2, y: mid - 3.5, width: 15, height: 7), cornerWidth: 1.6,
                     cornerHeight: 1.6, transform: nil))
    g.fillPath()
    // Snowdrift's own snowflake.
    right -= 26
    drawSnowflakeSymbol(at: CGPoint(x: right + 8, y: mid), color: white)
}

let wallpaper = makeImage(CGSize(width: screenW, height: screenH)) { g in
    drawWallpaper(g)
    drawMenuBar(g)
}

// MARK: - Windows (dark mode)

enum Kind { case terminal, editor, notes }

struct Mock {
    let id: CGWindowID
    var frame: CGRect
    let kind: Kind
}

let windowPad: CGFloat = 70
let radius: CGFloat = 17
let chrome = ns(0.17, 0.17, 0.19)
let body = ns(0.12, 0.12, 0.13)
let dim = ns(1, 1, 1, 0.45)
let soft = ns(1, 1, 1, 0.82)

func trafficLights(_ g: CGContext, _ f: CGRect, y: CGFloat) {
    for (i, color) in [rgb(1, 0.37, 0.34), rgb(1, 0.74, 0.18), rgb(0.16, 0.79, 0.25)].enumerated() {
        g.setFillColor(color)
        g.fillEllipse(in: CGRect(x: f.minX + 16 + CGFloat(i) * 20, y: y - 6, width: 12, height: 12))
    }
}

func drawTerminal(_ g: CGContext, _ f: CGRect) {
    g.setFillColor(body.cgColor)
    g.fill(f)
    g.setFillColor(chrome.cgColor)
    g.fill(CGRect(x: f.minX, y: f.minY, width: f.width, height: 30))
    trafficLights(g, f, y: f.minY + 15)
    let title = "snowdrift - zsh"
    text(title, f.midX - textWidth(title, size: 12.5, weight: .semibold) / 2, f.minY + 7, size: 12.5, weight: .semibold,
         color: dim)
    let green = ns(0.45, 0.85, 0.48)
    let lines: [(String, NSColor)] = [
        ("% ./install.sh", soft),
        ("Built build/Snowdrift.app", dim),
        ("Installed /Applications/Snowdrift.app", dim),
        ("and opened it.", dim),
        ("% git log --oneline", soft),
        ("bf7c247 Add a demo animation", dim),
        ("e5d537d Snowdrift 1.0", dim),
        ("%", soft),
    ]
    var y = f.minY + 44
    for (line, color) in lines {
        if line.hasPrefix("%") {
            text("%", f.minX + 14, y, size: 12.5, color: green, mono: true)
            text(String(line.dropFirst()), f.minX + 22, y, size: 12.5, color: color, mono: true)
        } else {
            text(line, f.minX + 14, y, size: 12.5, color: color, mono: true)
        }
        y += 18
    }
    g.setFillColor(rgb(1, 1, 1, 0.7))
    g.fill(CGRect(x: f.minX + 36, y: y - 16, width: 7.5, height: 15))
}

let keyword = ns(0.99, 0.37, 0.64)
let type = ns(0.36, 0.85, 1.0)
let call = ns(0.40, 0.72, 1.0)
let number = ns(0.85, 0.79, 0.49)
let comment = ns(0.47, 0.53, 0.59)
let plain = ns(0.90, 0.90, 0.92)

let code: [[(String, NSColor)]] = [
    [("/// Picks a pile with enough snow and walks there.", comment)],
    [("func ", keyword), ("think", call), ("(scene: ", plain), ("SnowScene", type), (") {", plain)],
    [("    guard ", keyword), ("let ", keyword), ("here = footing ", plain), ("else ", keyword), ("{", plain)],
    [("        ", plain), ("return ", keyword), ("route(scene)", plain)],
    [("    }", plain)],
    [("    ", plain), ("if ", keyword), ("let ", keyword), ("drift = scene.", plain), ("deepest", call),
     ("(on: here, start: ", plain), ("digStart", type), (") {", plain)],
    [("        ", plain), ("dig", call), ("(drift)", plain)],
    [("    } ", plain), ("else if ", keyword), ("let ", keyword), ("next = ", plain), ("bestTrip", call),
     ("(scene) {", plain)],
    [("        ", plain), ("travel", call), ("(to: next)", plain)],
    [("    } ", plain), ("else ", keyword), ("{", plain)],
    [("        ", plain), ("wander", call), ("(scene)", plain)],
    [("    }", plain)],
    [("}", plain)],
    [("", plain)],
    [("let ", keyword), ("shovelful", plain), (": ", plain), ("Float", type), (" = ", plain), ("16", number)],
    [("let ", keyword), ("walkSpeed", plain), (": ", plain), ("Float", type), (" = ", plain), ("24", number)],
    [("let ", keyword), ("maxClimb", plain), (": ", plain), ("Float", type), (" = ", plain), ("520", number)],
    [("", plain)],
    [("/// Throws a shovelful off the front of the window.", comment)],
    [("func ", keyword), ("toss", call), ("(", plain), ("_ ", keyword), ("pile: ", plain), ("Pile", type),
     (", scene: ", plain), ("SnowScene", type), (") {", plain)],
    [("    scene.", plain), ("fling", call), ("(amount: shovelful, from: pile, vx: facing * ", plain),
     ("90", number), (")", plain)],
    [("}", plain)],
]

func drawEditor(_ g: CGContext, _ f: CGRect) {
    let sidebarW: CGFloat = 190
    g.setFillColor(body.cgColor)
    g.fill(f)
    g.setFillColor(ns(0.15, 0.15, 0.17).cgColor)
    g.fill(CGRect(x: f.minX, y: f.minY, width: sidebarW, height: f.height))
    g.setFillColor(chrome.cgColor)
    g.fill(CGRect(x: f.minX + sidebarW, y: f.minY, width: f.width - sidebarW, height: 38))
    trafficLights(g, f, y: f.minY + 19)
    // Tabs.
    g.setFillColor(body.cgColor)
    g.fill(CGRect(x: f.minX + sidebarW, y: f.minY + 4, width: 128, height: 34))
    text("Bobert.swift", f.minX + sidebarW + 16, f.minY + 12, size: 12.5, weight: .medium, color: soft)
    text("SnowScene.swift", f.minX + sidebarW + 146, f.minY + 12, size: 12.5, color: dim)
    // Files.
    text("SNOWDRIFT", f.minX + 16, f.minY + 50, size: 10.5, weight: .bold, color: dim)
    let files = ["Sources", "AppController.swift", "Bobert.swift", "Overlay.swift", "Renderer.swift", "Settings.swift",
                 "SnowScene.swift", "Sprite.swift", "Tools", "Resources", "README.md", "install.sh"]
    var y = f.minY + 72
    for name in files {
        let isFolder = !name.contains(".")
        let indent: CGFloat = isFolder ? 16 : 32
        if name == "Bobert.swift" {
            g.setFillColor(rgb(0.25, 0.42, 0.85, 0.45))
            g.addPath(CGPath(roundedRect: CGRect(x: f.minX + 8, y: y - 3, width: sidebarW - 16, height: 21),
                             cornerWidth: 5, cornerHeight: 5, transform: nil))
            g.fillPath()
        }
        text(isFolder ? "\u{25BE} " + name : name, f.minX + indent, y, size: 12.5, weight: .regular,
             color: name == "Bobert.swift" ? .white : soft)
        y += 23
    }
    // Code.
    y = f.minY + 54
    for (i, runs) in code.enumerated() where y < f.maxY - 20 {
        let number = "\(i + 41)"
        text(number, f.minX + sidebarW + 40 - CGFloat(number.count) * 7.5, y, size: 12, color: ns(1, 1, 1, 0.28), mono: true)
        let line = NSMutableAttributedString()
        for (piece, color) in runs {
            line.append(NSAttributedString(string: piece, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular), .foregroundColor: color]))
        }
        line.draw(at: CGPoint(x: f.minX + sidebarW + 56, y: y))
        y += 19
    }
}

func drawNotes(_ g: CGContext, _ f: CGRect) {
    g.setFillColor(ns(0.14, 0.14, 0.15).cgColor)
    g.fill(f)
    g.setFillColor(chrome.cgColor)
    g.fill(CGRect(x: f.minX, y: f.minY, width: f.width, height: 38))
    trafficLights(g, f, y: f.minY + 19)
    text("Snow day", f.minX + 24, f.minY + 58, size: 22, weight: .bold, color: .white)
    text("Today at 5:40 PM", f.minX + 24, f.minY + 90, size: 12, color: dim)
    let items: [(String, Bool)] = [("Find the good shovel", true), ("Hot chocolate", true),
                                   ("Clear the steps before 8", false), ("Snowman with real carrot", false),
                                   ("Check on the neighbours", false)]
    var y = f.minY + 120
    for (item, done) in items {
        let box = CGRect(x: f.minX + 24, y: y + 2, width: 15, height: 15)
        if done {
            g.setFillColor(rgb(1, 0.72, 0.15))
            g.fillEllipse(in: box)
            g.setStrokeColor(rgb(0.1, 0.1, 0.1))
            g.setLineWidth(1.8)
            g.move(to: CGPoint(x: box.minX + 4, y: box.midY))
            g.addLine(to: CGPoint(x: box.minX + 6.6, y: box.maxY - 4))
            g.addLine(to: CGPoint(x: box.maxX - 3.6, y: box.minY + 4))
            g.strokePath()
        } else {
            g.setStrokeColor(rgb(1, 1, 1, 0.4))
            g.setLineWidth(1.3)
            g.strokeEllipse(in: box.insetBy(dx: 0.6, dy: 0.6))
        }
        text(item, f.minX + 50, y, size: 14, color: done ? dim : soft)
        y += 30
    }
}

/// One window with its shadow, as an image `windowPad` points larger on every side.
func windowImage(_ mock: Mock) -> CGImage {
    let size = CGSize(width: mock.frame.width + windowPad * 2, height: mock.frame.height + windowPad * 2)
    return makeImage(size) { g in
        let f = CGRect(origin: CGPoint(x: windowPad, y: windowPad), size: mock.frame.size)
        let outline = CGPath(roundedRect: f, cornerWidth: radius, cornerHeight: radius, transform: nil)
        g.saveGState()
        g.setShadow(offset: CGSize(width: 0, height: 22 * scale), blur: 50 * scale, color: rgb(0, 0, 0, 0.55))
        g.addPath(outline)
        g.setFillColor(rgb(0.1, 0.1, 0.1))
        g.fillPath()
        g.restoreGState()
        g.saveGState()
        g.addPath(outline)
        g.clip()
        switch mock.kind {
        case .terminal: drawTerminal(g, f)
        case .editor: drawEditor(g, f)
        case .notes: drawNotes(g, f)
        }
        g.restoreGState()
        // The hairline edge dark windows have.
        g.addPath(CGPath(roundedRect: f.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius - 0.5, cornerHeight: radius - 0.5,
                         transform: nil))
        g.setStrokeColor(rgb(1, 1, 1, 0.16))
        g.setLineWidth(1)
        g.strokePath()
    }
}

let startMocks: [Mock] = [ // front to back
    Mock(id: 1, frame: CGRect(x: 1162, y: 118, width: 322, height: 290), kind: .notes),
    Mock(id: 2, frame: CGRect(x: 884, y: 296, width: 620, height: 440), kind: .editor),
    Mock(id: 3, frame: CGRect(x: 808, y: 150, width: 330, height: 250), kind: .terminal),
]
var windowImages: [CGWindowID: CGImage] = [:]
for mock in startMocks { windowImages[mock.id] = windowImage(mock) }

// MARK: - Cursor

/// The macOS arrow: black with a white edge and a soft shadow. Its tip is at `p`.
func drawCursor(_ g: CGContext, at p: CGPoint) {
    let shape: [CGPoint] = [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 16.4), CGPoint(x: 3.9, y: 12.7),
                            CGPoint(x: 6.5, y: 18.6), CGPoint(x: 9.1, y: 17.5), CGPoint(x: 6.6, y: 11.8),
                            CGPoint(x: 11.8, y: 11.8)]
    let path = CGMutablePath()
    path.addLines(between: shape.map { CGPoint(x: p.x + $0.x, y: p.y + $0.y) })
    path.closeSubpath()
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -1.5 * scale), blur: 3 * scale, color: rgb(0, 0, 0, 0.45))
    g.setStrokeColor(rgb(1, 1, 1))
    g.setLineWidth(2.6)
    g.setLineJoin(.round)
    g.addPath(path)
    g.strokePath()
    g.restoreGState()
    g.setFillColor(rgb(1, 1, 1))
    g.setStrokeColor(rgb(1, 1, 1))
    g.setLineWidth(2.6)
    g.setLineJoin(.round)
    g.addPath(path)
    g.drawPath(using: .fillStroke)
    g.setFillColor(rgb(0, 0, 0))
    g.addPath(path)
    g.fillPath()
}

// MARK: - Rendering a frame of the region

guard let metal = MetalContext() else {
    print("Metal unavailable")
    exit(1)
}
let renderer = SnowRenderer(context: metal)
let textureDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(screenW * scale),
                                                                 height: Int(screenH * scale), mipmapped: false)
textureDescriptor.usage = [.renderTarget, .shaderRead]
textureDescriptor.storageMode = .shared
let texture = metal.device.makeTexture(descriptor: textureDescriptor)!

/// Renders `area` of the screen (points) at 2x: wallpaper, windows back to front, snow, then the cursor.
func frame(_ scene: SnowScene, mocks: [Mock], sprite: SpriteDrawing?, cursor: CGPoint?, area: CGRect = region) -> CGImage {
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].storeAction = .store
    let commands = metal.queue.makeCommandBuffer()!
    guard renderer.encode(scene, sprites: sprite.map { [$0] } ?? [], pass: pass, commands: commands,
                          viewport: SIMD2(Float(screenW), Float(screenH))) else { fatalError("render failed") }
    commands.commit()
    commands.waitUntilCompleted()
    let pw = Int(area.width * scale), ph = Int(area.height * scale)
    var bytes = [UInt8](repeating: 0, count: pw * ph * 4)
    texture.getBytes(&bytes, bytesPerRow: pw * 4,
                     from: MTLRegionMake2D(Int(area.minX * scale), Int(area.minY * scale), pw, ph), mipmapLevel: 0)
    let snow = CGImage(width: pw, height: ph, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: pw * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                       provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)!
    let g = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: bitmapInfo)!
    /// Pixel rectangle (origin bottom left) for something at `rect` points on the screen.
    func place(_ rect: CGRect) -> CGRect {
        CGRect(x: (rect.minX - area.minX) * scale, y: CGFloat(ph) - (rect.maxY - area.minY) * scale,
               width: rect.width * scale, height: rect.height * scale)
    }
    g.draw(wallpaper, in: place(screenRect))
    for mock in mocks.reversed() {
        g.draw(windowImages[mock.id]!, in: place(mock.frame.insetBy(dx: -windowPad, dy: -windowPad)))
    }
    g.draw(snow, in: CGRect(x: 0, y: 0, width: pw, height: ph))
    if let cursor {
        g.saveGState()
        g.translateBy(x: 0, y: CGFloat(ph))
        g.scaleBy(x: scale, y: -scale)
        g.translateBy(x: -area.minX, y: -area.minY)
        drawCursor(g, at: cursor)
        g.restoreGState()
    }
    return g.makeImage()!
}

func writePNG(_ image: CGImage, _ name: String) {
    let url = outputFolder.appendingPathComponent(name)
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("could not write \(name)") }
    print("wrote \(url.path)")
}

/// Scaled down copy, for judging how it reads on a phone.
func shrink(_ image: CGImage, toWidth w: Int) -> CGImage {
    let h = Int(CGFloat(image.height) * CGFloat(w) / CGFloat(image.width))
    let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: bitmapInfo)!
    g.interpolationQuality = .high
    g.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return g.makeImage()!
}

let warmConfig = SnowConfig(snowing: true, intensity: .heavy, groundSnow: true, depositBoost: 5)
let realConfig = SnowConfig(snowing: true, intensity: .heavy, groundSnow: true, depositBoost: 1)

func syncWindows(_ scene: SnowScene, _ mocks: [Mock]) {
    scene.updateWindows(mocks.map { TrackedWindow(id: $0.id, frame: $0.frame) }, screenRect: screenRect, quiet: false)
}

// MARK: - Video output

final class VideoSink {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
    let fps: Int32
    var index: Int64 = 0
    init(_ url: URL, fps: Int) {
        try? FileManager.default.removeItem(at: url)
        self.fps = Int32(fps)
        writer = try! AVAssetWriter(outputURL: url, fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: outW, AVVideoHeightKey: outH,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000,
                                              AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]])
        input.expectsMediaDataInRealTime = false
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: outW, kCVPixelBufferHeightKey as String: outH])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
    }
    func add(_ image: CGImage) {
        while !input.isReadyForMoreMediaData { usleep(2000) }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        guard let buffer else { fatalError("no pixel buffer") }
        CVPixelBufferLockBaseAddress(buffer, [])
        let g = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: outW, height: outH, bitsPerComponent: 8,
                          bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space, bitmapInfo: bitmapInfo)!
        g.draw(image, in: CGRect(x: 0, y: 0, width: outW, height: outH))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        adaptor.append(buffer, withPresentationTime: CMTime(value: index, timescale: fps))
        index += 1
    }
    func finish() {
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { fatalError("video failed: \(String(describing: writer.error))") }
    }
    func cancel() { writer.cancelWriting() }
}

func contactSheet(_ images: [CGImage], name: String) {
    guard !images.isEmpty else { return }
    let columns = 4, thumbW = 360, thumbH = 225
    let rows = (images.count + columns - 1) / columns
    let g = CGContext(data: nil, width: columns * thumbW, height: rows * thumbH, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: bitmapInfo)!
    g.interpolationQuality = .high
    for (i, image) in images.enumerated() {
        g.draw(image, in: CGRect(x: (i % columns) * thumbW, y: (rows - 1 - i / columns) * thumbH, width: thumbW,
                                 height: thumbH))
    }
    writePNG(g.makeImage()!, name)
}

// MARK: - Hand movement

func clamp01(_ t: Double) -> Double { min(max(t, 0), 1) }
func minJerk(_ t: Double) -> Double {
    let c = clamp01(t)
    return c * c * c * (10 - 15 * c + 6 * c * c)
}
func mix(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
    CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
}
func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }

/// How long a hand takes to point across `d` points.
func reachTime(_ d: CGFloat) -> Double { min(1.0, max(0.38, 0.30 + 0.0016 * Double(d))) }

/// A pointing movement: a slight curve, a quick start and a long slow-down onto the target.
func reach(_ a: CGPoint, _ b: CGPoint, _ tau: Double, bend: CGFloat) -> CGPoint {
    let t = minJerk(pow(clamp01(tau), 0.72))
    let d = CGPoint(x: b.x - a.x, y: b.y - a.y)
    let control = CGPoint(x: (a.x + b.x) / 2 - d.y * bend, y: (a.y + b.y) / 2 + d.x * bend)
    let u = CGFloat(t)
    return CGPoint(x: (1 - u) * (1 - u) * a.x + 2 * (1 - u) * u * control.x + u * u * b.x,
                   y: (1 - u) * (1 - u) * a.y + 2 * (1 - u) * u * control.y + u * u * b.y)
}

// MARK: - The take

/// One scripted take. Returns false, with the reason printed, if it does not show what it should.
func take(attempt: Int, sink: VideoSink, contact: inout [CGImage]) -> Bool {
    let scene = SnowScene(width: Float(screenW), height: Float(screenH), menuBarHeight: Float(menuBar))
    var mocks = startMocks
    syncWindows(scene, mocks)
    let bobert = Bobert(scale: Float(scale))
    var time = 0.0
    func tick(_ config: SnowConfig) {
        time += dt
        scene.step(dt: dt, config: config)
        bobert.step(dt: dt, scene: scene, snowing: true)
        _ = bobert.drawing()
    }
    // Unrecorded warm-up: snow builds faster here only, so the take opens with snow already down.
    for _ in 0..<(40 * 60) { tick(warmConfig) }
    for _ in 0..<(4 * 60) { tick(realConfig) }
    var waited = 0
    while !((bobert.activity == "shoveling" || bobert.activity == "walking")
            && (bobert.standingOnWindow == 2 || bobert.standingOnWindow == 3) && bobert.x > 840 && bobert.x < 1110) {
        tick(realConfig)
        waited += 1
        if waited > 150 * 60 {
            print("take \(attempt): Bobert never got busy on the terminal or editor in view")
            return false
        }
    }
    let source = bobert.standingOnWindow!
    let notes = mocks.first { $0.id == 1 }!.frame

    // Timings in seconds from the start of the take.
    let approachAt = 1.6
    let holdFor = 1.1, backswingFor = 0.42, swingFor = 0.38
    let release = CGPoint(x: notes.minX - 36, y: notes.minY - 28)
    let throwVelocity = CGPoint(x: 230, y: -170)
    let swingStart = CGPoint(x: release.x - throwVelocity.x * swingFor / 2, y: release.y - throwVelocity.y * swingFor / 2)
    let duration = 12.5

    enum Phase { case resting, approaching, pausing, holding, backswing, swinging, following, waiting, toTitle,
                      pausing2, dragging, leaving, done }
    var phase = Phase.resting
    var phaseStart = 0.0
    var from = CGPoint(x: 1052, y: 404)
    var cursor = from
    var target = from
    var bend: CGFloat = 0.08
    var reachFor = 0.6
    var grabbed = CGPoint.zero
    var lift: CGFloat = 0
    var heldEnd = CGPoint.zero
    var landedAt: Double?
    var dragStartFrame = CGRect.zero
    var titlePoint = CGPoint.zero
    var problemStreak = 0
    func enter(_ next: Phase, _ t: Double) {
        phase = next
        phaseStart = t
        from = cursor
    }

    let steps = Int(duration * 60)
    for step in 0..<steps {
        let t = Double(step) * dt
        let local = t - phaseStart
        let center = bobert.lastDrawing?.bounds.map { CGPoint(x: $0.midX, y: $0.midY + 4) } ?? cursor
        switch phase {
        case .resting:
            if t >= approachAt {
                enter(.approaching, t)
                reachFor = reachTime(distance(cursor, center))
                bend = -0.10
            }
        case .approaching:
            cursor = reach(from, center, local / reachFor, bend: bend)
            if local >= reachFor { enter(.pausing, t) }
        case .pausing:
            cursor = center
            if local >= 0.18 {
                bobert.grab(x: Float(cursor.x), y: Float(cursor.y), time: time)
                guard bobert.isCarried else {
                    print("take \(attempt): the press missed Bobert")
                    return false
                }
                grabbed = cursor
                lift = max(0, min(30, grabbed.y - menuBar - 34))
                enter(.holding, t)
            }
        case .holding:
            let k = local / holdFor
            let wobble = CGPoint(x: 6 * sin(2 * .pi * 1.3 * local) + 2.5 * sin(2 * .pi * 2.9 * local + 1),
                                 y: 3 * sin(2 * .pi * 1.7 * local + 0.5))
            let ramp = CGFloat(minJerk(k * 3))
            cursor = CGPoint(x: grabbed.x + wobble.x * ramp, y: grabbed.y - lift * CGFloat(minJerk(k * 1.8)) + wobble.y * ramp)
            if local >= holdFor {
                heldEnd = cursor
                enter(.backswing, t)
            }
        case .backswing:
            cursor = mix(heldEnd, swingStart, minJerk(local / backswingFor))
            if local >= backswingFor { enter(.swinging, t) }
        case .swinging:
            let k = clamp01(local / swingFor)
            cursor = mix(swingStart, release, k * k)
            if local >= swingFor {
                bobert.drag(x: Float(cursor.x), y: Float(cursor.y), time: time, scene: scene)
                bobert.release(time: time, scene: scene)
                enter(.following, t)
            }
        case .following:
            // The hand carries on a little after letting go, slowing down.
            let carry = 1 - exp(-local / 0.11)
            cursor = CGPoint(x: release.x + throwVelocity.x * 0.11 * carry, y: release.y + throwVelocity.y * 0.11 * carry)
            if local >= 0.45 { enter(.waiting, t) }
        case .waiting:
            if let landed = landedAt, t >= max(landed + 0.6, phaseStart + 0.5) {
                let frame = mocks.first { $0.id == source }!.frame
                titlePoint = CGPoint(x: frame.minX + frame.width * (source == 3 ? 0.30 : 0.42), y: frame.minY + 14)
                target = titlePoint
                reachFor = reachTime(distance(cursor, target))
                bend = 0.09
                enter(.toTitle, t)
            }
        case .toTitle:
            cursor = reach(from, target, local / reachFor, bend: bend)
            if local >= reachFor { enter(.pausing2, t) }
        case .pausing2:
            if local >= 0.16 {
                // Pressing a title bar brings that window to the front.
                if let index = mocks.firstIndex(where: { $0.id == source }) {
                    let raised = mocks.remove(at: index)
                    mocks.insert(raised, at: 0)
                    syncWindows(scene, mocks)
                }
                dragStartFrame = mocks[0].frame
                enter(.dragging, t)
            }
        case .dragging:
            let k = local / 1.25
            let shake = 20 * sin(2 * .pi * 3 * k) * pow(1 - clamp01(k), 1.4)
            let travel = CGPoint(x: -34 * minJerk(k), y: 30 * minJerk(k))
            let offset = CGPoint(x: travel.x + CGFloat(shake), y: travel.y + CGFloat(shake) * 0.15)
            cursor = CGPoint(x: titlePoint.x + offset.x, y: titlePoint.y + offset.y)
            if step % 2 == 0 { // the app checks window positions 30 times a second while they move
                mocks[0].frame.origin = CGPoint(x: dragStartFrame.minX + offset.x, y: dragStartFrame.minY + offset.y)
                syncWindows(scene, mocks)
            }
            if local >= 1.25 {
                target = CGPoint(x: cursor.x + 70, y: cursor.y + 150)
                reachFor = reachTime(distance(cursor, target))
                bend = -0.06
                enter(.leaving, t)
            }
        case .leaving:
            cursor = reach(from, target, local / reachFor, bend: bend)
            if local >= reachFor { enter(.done, t) }
        case .done:
            break
        }

        if bobert.isCarried, phase == .holding || phase == .backswing || phase == .swinging {
            bobert.drag(x: Float(cursor.x), y: Float(cursor.y), time: time, scene: scene)
        }
        tick(realConfig)
        if phase == .following || phase == .waiting || phase == .toTitle, landedAt == nil, bobert.standingOnWindow == 1 {
            landedAt = t
        }
        if let problem = bobert.consistencyProblem(scene) {
            problemStreak += 1
            if problemStreak >= 3 {
                print("take \(attempt): \(problem)")
                return false
            }
        } else {
            problemStreak = 0
        }
        if phase == .waiting, landedAt == nil, local > 2.0 {
            print("take \(attempt): Bobert did not land on the notes window (he is \(bobert.activity))")
            return false
        }
        if let b = bobert.lastDrawing?.bounds, !region.insetBy(dx: -2, dy: -2).contains(b) {
            print("take \(attempt): Bobert went out of view while \(bobert.activity)")
            return false
        }
        if step % 2 == 0 {
            let image = frame(scene, mocks: mocks, sprite: bobert.lastDrawing, cursor: cursor)
            sink.add(image)
            if step % 60 == 0 { contact.append(image) }
        }
    }
    guard phase == .done, bobert.standingOnWindow != nil else {
        print("take \(attempt): the script did not finish (\(phase)) or Bobert ended off the windows")
        return false
    }
    print("take \(attempt): ok, Bobert went from window \(source) to the notes and ended \(bobert.activity)")
    return true
}

switch mode {
case "still":
    let scene = SnowScene(width: Float(screenW), height: Float(screenH), menuBarHeight: Float(menuBar))
    syncWindows(scene, startMocks)
    let bobert = Bobert(scale: Float(scale))
    for step in 0..<(50 * 60) {
        scene.step(dt: dt, config: step < 40 * 60 ? warmConfig : realConfig)
        bobert.step(dt: dt, scene: scene, snowing: true)
        _ = bobert.drawing()
    }
    for _ in 0..<(90 * 60) where !(bobert.activity == "shoveling" && bobert.standingOnWindow != nil) {
        scene.step(dt: dt, config: realConfig)
        bobert.step(dt: dt, scene: scene, snowing: true)
        _ = bobert.drawing()
    }
    print("Bobert is \(bobert.activity) on window \(bobert.standingOnWindow.map(String.init) ?? "none")")
    let regionImage = frame(scene, mocks: startMocks, sprite: bobert.lastDrawing, cursor: CGPoint(x: 1040, y: 380))
    writePNG(regionImage, "real-region.png")
    writePNG(shrink(regionImage, toWidth: 400), "real-region-phone.png")
    let whole = frame(scene, mocks: startMocks, sprite: bobert.lastDrawing, cursor: nil, area: screenRect)
    writePNG(shrink(whole, toWidth: 1512), "real-screen.png")
    writePNG(shrink(whole, toWidth: 400), "real-screen-phone.png")
case "video":
    let url = outputFolder.appendingPathComponent("demo-real.mp4")
    for attempt in 1...16 {
        let sink = VideoSink(url, fps: 30)
        var contact: [CGImage] = []
        if take(attempt: attempt, sink: sink, contact: &contact) {
            sink.finish()
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            print(String(format: "wrote %@: %.2f MB", url.path, Double(bytes) / 1_048_576))
            contactSheet(contact, name: "contact-real.png")
            exit(0)
        }
        sink.cancel()
    }
    print("no good take in 16 attempts")
    exit(2)
default:
    print("unknown MODE \(mode)")
    exit(1)
}
