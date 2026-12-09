// Development tool: renders the demo media (README animation, a video for sharing). Runs the real
// simulation, renderer and Bobert over a made-up desktop drawn here, offscreen: no real windows, text,
// files or screen are involved. Build and run with Tools/demo.sh <output-folder>.
//
// MODE=still  one frame, demo.png
// MODE=probe  two seconds of GIF, to measure the size per frame
// MODE=gif    the scripted take as demo.gif (20 fps), plus a contact sheet
// MODE=mp4    the scripted take as demo.mp4 (30 fps), plus a contact sheet
// SCALE=1|2   pixels per point (the GIF uses 1, the video 2)
import AppKit
import AVFoundation
import ImageIO
import Metal
import UniformTypeIdentifiers

let environment = ProcessInfo.processInfo.environment
let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    print("usage: demo <output-folder>")
    exit(1)
}
let outputFolder = URL(fileURLWithPath: arguments[1], isDirectory: true)
try? FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)

let width: Float = 800
let height: Float = 450
let menuBar: Float = 24
let screenRect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
let scale = max(1, min(2, Int(environment["SCALE"] ?? "") ?? 1))
let mode = environment["MODE"] ?? "still"
let dt = 1.0 / 60
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

// MARK: - The made-up desktop

struct Mock {
    let id: CGWindowID
    var frame: CGRect
    let dark: Bool
    let sidebar: Bool
}

let startMocks: [Mock] = [ // front to back
    Mock(id: 1, frame: CGRect(x: 50, y: 150, width: 320, height: 215), dark: false, sidebar: true),
    Mock(id: 2, frame: CGRect(x: 430, y: 105, width: 310, height: 175), dark: true, sidebar: false),
    Mock(id: 3, frame: CGRect(x: 270, y: 300, width: 380, height: 125), dark: false, sidebar: false),
]

func bar(_ g: CGContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: CGColor) {
    g.setFillColor(color)
    g.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: h / 2, cornerHeight: h / 2,
                     transform: nil))
    g.fillPath()
}

func drawSnowflakeSymbol(_ g: CGContext, center: CGPoint) {
    let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(srgbRed: 0.16, green: 0.17, blue: 0.22, alpha: 1)]))
    guard let image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) else { return }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
    let s = image.size
    image.draw(in: CGRect(x: center.x - s.width / 2, y: center.y - s.height / 2, width: s.width, height: s.height),
               from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    NSGraphicsContext.restoreGraphicsState()
}

/// Flat colours only (a smooth gradient would dither in a GIF). y grows down, in points.
func drawDesktop(_ g: CGContext, mocks: [Mock]) {
    let w = CGFloat(width), h = CGFloat(height)
    g.setFillColor(rgb(0.13, 0.17, 0.32))
    g.fill(CGRect(x: 0, y: 0, width: w, height: h))
    g.setFillColor(rgb(0.90, 0.92, 0.97))
    g.fillEllipse(in: CGRect(x: 748, y: 44, width: 30, height: 30))
    g.setFillColor(rgb(0.13, 0.17, 0.32))
    g.fillEllipse(in: CGRect(x: 757, y: 39, width: 30, height: 30))

    let far = CGMutablePath()
    far.move(to: CGPoint(x: 0, y: 300))
    far.addCurve(to: CGPoint(x: 330, y: 270), control1: CGPoint(x: 110, y: 250), control2: CGPoint(x: 220, y: 300))
    far.addCurve(to: CGPoint(x: w, y: 250), control1: CGPoint(x: 480, y: 230), control2: CGPoint(x: 650, y: 290))
    far.addLine(to: CGPoint(x: w, y: h))
    far.addLine(to: CGPoint(x: 0, y: h))
    far.closeSubpath()
    g.setFillColor(rgb(0.17, 0.22, 0.40))
    g.addPath(far)
    g.fillPath()

    let near = CGMutablePath()
    near.move(to: CGPoint(x: 0, y: 380))
    near.addCurve(to: CGPoint(x: 420, y: 370), control1: CGPoint(x: 150, y: 340), control2: CGPoint(x: 280, y: 400))
    near.addCurve(to: CGPoint(x: w, y: 350), control1: CGPoint(x: 560, y: 340), control2: CGPoint(x: 700, y: 380))
    near.addLine(to: CGPoint(x: w, y: h))
    near.addLine(to: CGPoint(x: 0, y: h))
    near.closeSubpath()
    g.setFillColor(rgb(0.21, 0.27, 0.48))
    g.addPath(near)
    g.fillPath()

    // Menu bar: placeholders, no text, and the app's own snowflake.
    g.setFillColor(rgb(0.80, 0.82, 0.89))
    g.fill(CGRect(x: 0, y: 0, width: w, height: CGFloat(menuBar)))
    var x: CGFloat = 16
    for (i, length) in [CGFloat(38), 30, 36, 28, 44].enumerated() {
        bar(g, x, 8.5, length, 7, i == 0 ? rgb(0.25, 0.27, 0.33) : rgb(0.45, 0.47, 0.54))
        x += length + 16
    }
    bar(g, w - 16 - 58, 8.5, 58, 7, rgb(0.45, 0.47, 0.54))
    bar(g, w - 16 - 58 - 30, 7, 16, 10, rgb(0.45, 0.47, 0.54))
    bar(g, w - 16 - 58 - 58, 7, 16, 10, rgb(0.45, 0.47, 0.54))
    drawSnowflakeSymbol(g, center: CGPoint(x: w - 16 - 58 - 86, y: 12))

    for mock in mocks.reversed() { drawWindow(g, mock) }
}

func drawWindow(_ g: CGContext, _ mock: Mock) {
    let f = mock.frame
    let outline = CGPath(roundedRect: f, cornerWidth: 17, cornerHeight: 17, transform: nil)
    g.setFillColor(rgb(0, 0, 0, 0.28))
    g.addPath(CGPath(roundedRect: f.offsetBy(dx: 0, dy: 6), cornerWidth: 17, cornerHeight: 17, transform: nil))
    g.fillPath()
    g.saveGState()
    g.addPath(outline)
    g.clip()
    g.setFillColor(mock.dark ? rgb(0.12, 0.13, 0.16) : rgb(0.97, 0.97, 0.98))
    g.fill(f)
    g.setFillColor(mock.dark ? rgb(0.17, 0.18, 0.22) : rgb(0.86, 0.87, 0.90))
    g.fill(CGRect(x: f.minX, y: f.minY, width: f.width, height: 28))
    for (i, color) in [rgb(1, 0.37, 0.34), rgb(1, 0.74, 0.18), rgb(0.16, 0.79, 0.25)].enumerated() {
        g.setFillColor(color)
        g.fillEllipse(in: CGRect(x: f.minX + 14 + CGFloat(i) * 19, y: f.minY + 8.5, width: 11, height: 11))
    }
    if mock.dark {
        let colors = [rgb(0.38, 0.55, 0.93), rgb(0.75, 0.47, 0.85), rgb(0.55, 0.72, 0.45), rgb(0.42, 0.44, 0.52)]
        let indents: [CGFloat] = [0, 1, 1, 2, 2, 2, 1, 0, 0, 1]
        let lengths: [CGFloat] = [120, 90, 150, 70, 110, 60, 40, 20, 140, 100]
        var y = f.minY + 44
        var i = 0
        while y + 7 < f.maxY - 10 {
            let x = f.minX + 18 + indents[i % indents.count] * 18
            bar(g, x, y, 34, 7, colors[(i + 1) % colors.count])
            bar(g, x + 40, y, lengths[i % lengths.count], 7, colors[i % colors.count])
            y += 17
            i += 1
        }
    } else {
        var left = f.minX + 18
        if mock.sidebar {
            g.setFillColor(rgb(0.93, 0.93, 0.95))
            g.fill(CGRect(x: f.minX, y: f.minY + 28, width: 88, height: f.height - 28))
            for (i, length) in [CGFloat(52), 44, 58, 40, 50, 46, 36].enumerated() where f.minY + 46 + CGFloat(i) * 20 < f.maxY - 14 {
                bar(g, f.minX + 16, f.minY + 46 + CGFloat(i) * 20, length, 7, rgb(0.80, 0.81, 0.85))
            }
            left = f.minX + 88 + 20
        }
        let room = f.maxX - 20 - left
        bar(g, left, f.minY + 44, room * 0.55, 10, rgb(0.78, 0.79, 0.84))
        var y = f.minY + 66
        for fraction in [CGFloat(0.92), 0.84, 0.95, 0.6, 0.88, 0.75, 0.9, 0.5] where y + 7 < f.maxY - 12 {
            bar(g, left, y, room * fraction, 7, rgb(0.87, 0.88, 0.91))
            y += 18
        }
    }
    g.restoreGState()
}

func drawCursor(_ g: CGContext, at p: CGPoint) {
    let points: [CGPoint] = [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 17), CGPoint(x: 4, y: 13.2), CGPoint(x: 7, y: 19.8),
                             CGPoint(x: 9.6, y: 18.7), CGPoint(x: 6.7, y: 12.3), CGPoint(x: 12.1, y: 12.1)]
    let path = CGMutablePath()
    path.addLines(between: points.map { CGPoint(x: p.x + $0.x, y: p.y + $0.y) })
    path.closeSubpath()
    g.setFillColor(rgb(1, 1, 1))
    g.addPath(path)
    g.fillPath()
    g.setStrokeColor(rgb(0, 0, 0))
    g.setLineWidth(1.1)
    g.setLineJoin(.round)
    g.addPath(path)
    g.strokePath()
}

// MARK: - Rendering

guard let metal = MetalContext() else {
    print("Metal unavailable")
    exit(1)
}
let renderer = SnowRenderer(context: metal)
let pixelWidth = Int(width) * scale
let pixelHeight = Int(height) * scale
let textureDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pixelWidth,
                                                                 height: pixelHeight, mipmapped: false)
textureDescriptor.usage = [.renderTarget, .shaderRead]
textureDescriptor.storageMode = .shared
let texture = metal.device.makeTexture(descriptor: textureDescriptor)!
let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

func frame(_ scene: SnowScene, mocks: [Mock], sprite: SpriteDrawing?, cursor: CGPoint?) -> CGImage {
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].storeAction = .store
    let commands = metal.queue.makeCommandBuffer()!
    guard renderer.encode(scene, sprites: sprite.map { [$0] } ?? [], pass: pass, commands: commands,
                          viewport: SIMD2(width, height)) else { fatalError("render failed") }
    commands.commit()
    commands.waitUntilCompleted()
    var bytes = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
    texture.getBytes(&bytes, bytesPerRow: pixelWidth * 4, from: MTLRegionMake2D(0, 0, pixelWidth, pixelHeight),
                     mipmapLevel: 0)
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    let snow = CGImage(width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: pixelWidth * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let canvas = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
                           space: space, bitmapInfo: bitmapInfo)!
    canvas.saveGState()
    canvas.translateBy(x: 0, y: CGFloat(pixelHeight))
    canvas.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
    drawDesktop(canvas, mocks: mocks)
    canvas.restoreGState()
    canvas.draw(snow, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
    if let cursor {
        canvas.saveGState()
        canvas.translateBy(x: 0, y: CGFloat(pixelHeight))
        canvas.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        drawCursor(canvas, at: cursor)
        canvas.restoreGState()
    }
    return canvas.makeImage()!
}

func writePNG(_ image: CGImage, _ name: String) {
    let url = outputFolder.appendingPathComponent(name)
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("could not write \(name)") }
    print("wrote \(url.path)")
}

// MARK: - Output

protocol Sink {
    func add(_ image: CGImage)
    func finish()
}

final class GIFSink: Sink {
    let destination: CGImageDestination
    let delay: Double
    let url: URL
    init(_ url: URL, frames: Int, fps: Int) {
        self.url = url
        delay = 1 / Double(fps)
        destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames, nil)!
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [
            kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    }
    func add(_ image: CGImage) {
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyGIFDictionary: [
            kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary)
    }
    func finish() {
        guard CGImageDestinationFinalize(destination) else { fatalError("could not write GIF") }
    }
}

final class MP4Sink: Sink {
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
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: pixelWidth, AVVideoHeightKey: pixelHeight,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000,
                                              AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]])
        input.expectsMediaDataInRealTime = false
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: pixelWidth, kCVPixelBufferHeightKey as String: pixelHeight])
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
        let g = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: pixelWidth, height: pixelHeight,
                          bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                          bitmapInfo: bitmapInfo)!
        g.draw(image, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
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
}

// MARK: - The take

func ease(_ t: Double) -> Double {
    let c = min(max(t, 0), 1)
    return c * c * (3 - 2 * c)
}

func mix(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
    CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
}

let warmConfig = SnowConfig(snowing: true, intensity: .heavy, groundSnow: true, depositBoost: 5)
let realConfig = SnowConfig(snowing: true, intensity: .heavy, groundSnow: true, depositBoost: 1)

/// Runs one take. Returns nil, with the reason printed, when it does not show what it should.
func take(attempt: Int, seconds: Double, fps: Int, sink: Sink?, contact: inout [CGImage]) -> Bool {
    let scene = SnowScene(width: width, height: height, menuBarHeight: menuBar)
    var mocks = startMocks
    func sync() {
        scene.updateWindows(mocks.map { TrackedWindow(id: $0.id, frame: $0.frame) }, screenRect: screenRect,
                            quiet: false)
    }
    sync()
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
    // Start on the dark window: the snow shaken off it later shows up best.
    while !(bobert.activity == "shoveling" && bobert.standingOnWindow == 2) {
        tick(realConfig)
        waited += 1
        if waited > 120 * 60 {
            print("take \(attempt): Bobert never started shoveling on the dark window")
            return false
        }
    }
    let source = bobert.standingOnWindow!
    let target: CGWindowID = source == 1 ? 2 : 1
    let sourceIndex = mocks.firstIndex { $0.id == source }!
    let targetFrame = mocks.first { $0.id == target }!.frame

    // The script, in seconds from the start of the take.
    let grabAt = 1.1, liftUntil = 2.3, swingUntil = 2.9, releaseAt = 3.4
    let releasePoint = CGPoint(x: targetFrame.minX + (target == 2 ? 80 : 150), y: targetFrame.minY - 64)
    let throwVelocity = CGPoint(x: target == 2 ? 110 : -110, y: -50)
    let throwStart = CGPoint(x: releasePoint.x - throwVelocity.x * (releaseAt - swingUntil),
                             y: releasePoint.y - throwVelocity.y * (releaseAt - swingUntil))
    let dragStart = 5.2, dragUntil = 7.4
    let rest = CGPoint(x: CGFloat(width) - 120, y: CGFloat(height) - 70)

    var cursor = CGPoint(x: rest.x - 40, y: rest.y)
    var grabPoint = CGPoint.zero
    var liftStart = CGPoint.zero
    var lift: CGFloat = 46
    var carried = false
    var released = false
    var landedOnTarget = false
    var problemStreak = 0
    var windowStart = mocks[sourceIndex].frame.origin
    var titleGrab = CGPoint.zero
    var afterRelease = CGPoint.zero
    let framesEvery = 60 / fps
    let steps = Int(seconds * 60)

    for step in 0..<steps {
        let t = Double(step) * dt
        if t < grabAt {
            let center = bobert.lastDrawing?.bounds.map { CGPoint(x: $0.midX, y: $0.midY) } ?? cursor
            cursor = mix(CGPoint(x: rest.x - 40, y: rest.y), center, ease(t / grabAt))
        } else if !carried && !released {
            guard let b = bobert.lastDrawing?.bounds else { return false }
            grabPoint = CGPoint(x: b.midX, y: b.midY)
            bobert.grab(x: Float(grabPoint.x), y: Float(grabPoint.y), time: time)
            guard bobert.isCarried else {
                print("take \(attempt): the grab missed")
                return false
            }
            carried = true
            liftStart = grabPoint
            // Keep his hat below the menu bar.
            lift = max(0, min(46, grabPoint.y - CGFloat(menuBar) - 32))
            cursor = grabPoint
        } else if carried {
            if t < liftUntil {
                let k = (t - grabAt) / (liftUntil - grabAt)
                cursor = CGPoint(x: liftStart.x + 14 * sin(k * .pi * 3), y: liftStart.y - lift * ease(k * 1.4))
            } else if t < swingUntil {
                let from = CGPoint(x: liftStart.x + 14 * sin(.pi * 3), y: liftStart.y - lift)
                cursor = mix(from, throwStart, ease((t - liftUntil) / (swingUntil - liftUntil)))
            } else if t < releaseAt {
                let k = (t - swingUntil) / (releaseAt - swingUntil)
                cursor = mix(throwStart, releasePoint, k)
            } else {
                bobert.release(time: time, scene: scene)
                carried = false
                released = true
                afterRelease = cursor
            }
            if carried { bobert.drag(x: Float(cursor.x), y: Float(cursor.y), time: time, scene: scene) }
        } else {
            let title = CGPoint(x: windowStart.x + mocks[sourceIndex].frame.width * 0.62, y: windowStart.y + 14)
            if t < dragStart {
                cursor = mix(afterRelease, title, ease((t - releaseAt - 0.3) / (dragStart - releaseAt - 0.3)))
                titleGrab = title
            } else if t < dragUntil {
                // A drag with a shake: the snow on it falls off.
                let k = (t - dragStart) / (dragUntil - dragStart)
                let travel = CGPoint(x: (source == 1 ? 40 : -40) * ease(k), y: 26 * ease(k))
                let shake = 16 * sin(k * .pi * 6) * (1 - k)
                let offset = CGPoint(x: travel.x + shake, y: travel.y)
                cursor = CGPoint(x: titleGrab.x + offset.x, y: titleGrab.y + offset.y)
                if step % 2 == 0 { // the app checks window positions 30 times a second while they move
                    mocks[sourceIndex].frame.origin = CGPoint(x: windowStart.x + offset.x, y: windowStart.y + offset.y)
                    sync()
                }
            } else {
                let from = CGPoint(x: titleGrab.x + (source == 1 ? 40 : -40), y: titleGrab.y + 26)
                cursor = mix(from, rest, ease((t - dragUntil) / 1.4))
            }
        }
        if t < dragStart { windowStart = mocks[sourceIndex].frame.origin }

        tick(realConfig)
        if released, bobert.standingOnWindow == target { landedOnTarget = true }
        if let problem = bobert.consistencyProblem(scene) {
            problemStreak += 1
            if problemStreak >= 3 {
                print("take \(attempt): \(problem)")
                return false
            }
        } else {
            problemStreak = 0
        }
        if released, t > releaseAt + 2.5, !landedOnTarget {
            print("take \(attempt): Bobert did not land on the other window (he is \(bobert.activity))")
            return false
        }
        if let sink, step % framesEvery == 0 {
            let image = frame(scene, mocks: mocks, sprite: bobert.lastDrawing, cursor: cursor)
            sink.add(image)
            if step % 60 == 0 { contact.append(image) }
        }
    }
    guard bobert.standingOnWindow != nil else {
        print("take \(attempt): Bobert ended off the windows")
        return false
    }
    print("take \(attempt): ok, Bobert went from window \(source) to window \(target) and ended \(bobert.activity)")
    return true
}

func contactSheet(_ images: [CGImage], name: String) {
    guard !images.isEmpty else { return }
    let columns = 4
    let thumbW = 400, thumbH = 225
    let rows = (images.count + columns - 1) / columns
    let g = CGContext(data: nil, width: columns * thumbW, height: rows * thumbH, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: bitmapInfo)!
    g.interpolationQuality = .high
    for (i, image) in images.enumerated() {
        let x = (i % columns) * thumbW
        let y = (rows - 1 - i / columns) * thumbH
        g.draw(image, in: CGRect(x: x, y: y, width: thumbW, height: thumbH))
    }
    writePNG(g.makeImage()!, name)
}

switch mode {
case "still":
    let scene = SnowScene(width: width, height: height, menuBarHeight: menuBar)
    scene.updateWindows(startMocks.map { TrackedWindow(id: $0.id, frame: $0.frame) }, screenRect: screenRect,
                        quiet: false)
    let bobert = Bobert(scale: Float(scale))
    for step in 0..<(60 * 60) {
        scene.step(dt: dt, config: step < 40 * 60 ? warmConfig : realConfig)
        bobert.step(dt: dt, scene: scene, snowing: true)
        _ = bobert.drawing()
    }
    for _ in 0..<(60 * 60) where bobert.activity != "shoveling" {
        scene.step(dt: dt, config: realConfig)
        bobert.step(dt: dt, scene: scene, snowing: true)
        _ = bobert.drawing()
    }
    writePNG(frame(scene, mocks: startMocks, sprite: bobert.lastDrawing, cursor: nil), "demo@\(scale)x.png")
case "probe", "gif", "mp4":
    let fps = mode == "mp4" ? 30 : 20
    let seconds = mode == "probe" ? 2.0 : 9.5
    let name = mode == "mp4" ? "demo.mp4" : (mode == "probe" ? "probe.gif" : "demo.gif")
    let url = outputFolder.appendingPathComponent(name)
    for attempt in 1...12 {
        var contact: [CGImage] = []
        let frames = Int(seconds * 60) / (60 / fps)
        let sink: Sink = mode == "mp4" ? MP4Sink(url, fps: fps) : GIFSink(url, frames: frames, fps: fps)
        let ok = take(attempt: attempt, seconds: seconds, fps: fps, sink: sink, contact: &contact)
        if !ok, let video = sink as? MP4Sink { video.writer.cancelWriting() }
        if ok || mode == "probe" {
            sink.finish()
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            print(String(format: "wrote %@: %.2f MB, %d frames, %.0f KB per frame", url.path,
                         Double(bytes) / 1_048_576, frames, Double(bytes) / 1024 / Double(frames)))
            if mode != "probe" { contactSheet(contact, name: "contact-\(mode).png") }
            exit(0)
        }
    }
    print("no good take in 12 attempts")
    exit(2)
default:
    print("unknown MODE \(mode)")
    exit(1)
}
