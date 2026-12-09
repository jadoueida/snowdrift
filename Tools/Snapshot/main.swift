// Development tool: runs the real simulation and renderer against made-up windows, offscreen, and
// writes PNG previews. Needs no screen recording permission and never touches the real screen.
// Build and run with Tools/snapshot.sh <output-folder>.
import AppKit
import ImageIO
import Metal
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    print("usage: snapshot <output-folder>")
    exit(1)
}
let outputFolder = URL(fileURLWithPath: arguments[1], isDirectory: true)

let width: Float = 1512
let height: Float = 982
let menuBar: Float = 33
let pixelScale = 2
let screenRect = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))

// Front to back. The front window covers part of the back window's top edge, and the dark window
// hangs 20 points above it, so both occlusion and the low ceiling get exercised.
let front = TrackedWindow(id: 1, frame: CGRect(x: 180, y: 200, width: 520, height: 340))
let dark = TrackedWindow(id: 2, frame: CGRect(x: 900, y: 120, width: 450, height: 160))
let back = TrackedWindow(id: 3, frame: CGRect(x: 560, y: 300, width: 600, height: 420))
// In front of everything, its top 6 points below the back window's top, over that window's right
// corner: the snow wrapping that corner must hide behind it.
let corner = TrackedWindow(id: 4, frame: CGRect(x: 1150, y: 306, width: 300, height: 250))
var windows = [corner, front, dark, back]
let darkIDs: Set<CGWindowID> = [2]

guard let context = MetalContext() else {
    print("Metal unavailable")
    exit(1)
}
let renderer = SnowRenderer(context: context)
let scene = SnowScene(width: width, height: height, menuBarHeight: menuBar)
let config = SnowConfig(snowing: true, intensity: .heavy, groundSnow: true, depositBoost: 1)
let dt = 1.0 / 60

func run(seconds: Double) {
    for _ in 0..<Int(seconds * 60) { scene.step(dt: dt, config: config) }
}

func drawBackground(_ g: CGContext, windows: [TrackedWindow]) {
    let colors = [CGColor(red: 0.16, green: 0.24, blue: 0.42, alpha: 1),
                  CGColor(red: 0.42, green: 0.36, blue: 0.52, alpha: 1)] as CFArray
    if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors,
                                 locations: [0, 1]) {
        g.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: CGFloat(height)), options: [])
    }
    g.setFillColor(CGColor(red: 0.85, green: 0.86, blue: 0.9, alpha: 0.75))
    g.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(menuBar)))
    g.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
    g.addPath(CGPath(roundedRect: CGRect(x: 456, y: 910, width: 600, height: 64), cornerWidth: 18,
                     cornerHeight: 18, transform: nil))
    g.fillPath()

    for window in windows.reversed() {
        let isDark = darkIDs.contains(window.id)
        let path = CGPath(roundedRect: window.frame, cornerWidth: 17, cornerHeight: 17, transform: nil)
        g.saveGState()
        g.setShadow(offset: CGSize(width: 0, height: 8), blur: 24, color: CGColor(gray: 0, alpha: 0.45))
        g.setFillColor(isDark ? CGColor(gray: 0.16, alpha: 1) : CGColor(gray: 0.985, alpha: 1))
        g.addPath(path)
        g.fillPath()
        g.restoreGState()
        g.saveGState()
        g.addPath(path)
        g.clip()
        g.setFillColor(isDark ? CGColor(gray: 0.23, alpha: 1) : CGColor(gray: 0.93, alpha: 1))
        g.fill(CGRect(x: window.frame.minX, y: window.frame.minY, width: window.frame.width, height: 28))
        g.restoreGState()
    }
}

func render(_ name: String, windows: [TrackedWindow], sprites: [SpriteDrawing] = [],
            background: ((CGContext) -> Void)? = nil, in renderScene: SnowScene = scene) throws {
    let pixelWidth = Int(width) * pixelScale
    let pixelHeight = Int(height) * pixelScale
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pixelWidth,
                                                              height: pixelHeight, mipmapped: false)
    descriptor.usage = [.renderTarget, .shaderRead]
    descriptor.storageMode = .shared
    guard let texture = context.device.makeTexture(descriptor: descriptor),
          let commands = context.queue.makeCommandBuffer() else { throw CocoaError(.featureUnsupported) }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].storeAction = .store
    guard renderer.encode(renderScene, sprites: sprites, pass: pass, commands: commands,
                          viewport: SIMD2(width, height)) else {
        throw CocoaError(.featureUnsupported)
    }
    commands.commit()
    commands.waitUntilCompleted()

    var bytes = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
    texture.getBytes(&bytes, bytesPerRow: pixelWidth * 4,
                     from: MTLRegionMake2D(0, 0, pixelWidth, pixelHeight), mipmapLevel: 0)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    guard let provider = CGDataProvider(data: Data(bytes) as CFData),
          let snow = CGImage(width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bitsPerPixel: 32,
                             bytesPerRow: pixelWidth * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: info),
                             provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
          let canvas = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8,
                                 bytesPerRow: 0, space: space, bitmapInfo: info)
    else { throw CocoaError(.featureUnsupported) }

    canvas.saveGState()
    canvas.translateBy(x: 0, y: CGFloat(pixelHeight))
    canvas.scaleBy(x: CGFloat(pixelScale), y: -CGFloat(pixelScale))
    if let background { background(canvas) } else { drawBackground(canvas, windows: windows) }
    canvas.restoreGState()
    canvas.draw(snow, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

    guard let image = canvas.makeImage() else { throw CocoaError(.featureUnsupported) }
    let url = outputFolder.appendingPathComponent(name)
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    print("wrote \(url.path)")
}

func report(_ label: String) {
    let s = scene.stats()
    print(String(format: "%@: piles=%d flakes=%d clumps=%d snowOnWindows=%.0f snowOnGround=%.0f",
                 label, s.piles, s.flakes, s.clumps, s.windowSnow, s.groundSnow))
    for line in s.pileLines { print("  pile \(line)") }
}

if ProcessInfo.processInfo.environment["GALLERY"] == "1" {
    // Every pose of Bobert, magnified, then at real size on light and dark strips.
    try? FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
    let empty = SnowScene(width: width, height: height, menuBarHeight: 0)
    var sprites: [SpriteDrawing] = []
    var canvas = SpriteCanvas()
    for (index, (_, pose)) in Poses.gallery.enumerated() {
        canvas.draw(pose)
        let column = index % 7, row = index / 7
        let feetX = Float(110 + column * 205), feetY = Float(215 + row * 235)
        sprites.append(SpriteDrawing(canvas: canvas, feetX: feetX, feetY: feetY, facing: 1, pixel: 6,
                                     scale: Float(pixelScale)))
        let small = SpriteDrawing.pixelSize(scale: Float(pixelScale))
        let facing: Float = index % 2 == 0 ? 1 : -1
        sprites.append(SpriteDrawing(canvas: canvas, feetX: Float(40 + index * 75), feetY: 830, facing: facing,
                                     pixel: small, scale: Float(pixelScale)))
        sprites.append(SpriteDrawing(canvas: canvas, feetX: Float(40 + index * 75), feetY: 940, facing: facing,
                                     pixel: small, scale: Float(pixelScale)))
    }
    do {
        try render("gallery.png", windows: [], sprites: sprites, background: { g in
            g.setFillColor(CGColor(gray: 0.80, alpha: 1))
            g.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: 760))
            g.setFillColor(CGColor(gray: 0.97, alpha: 1))
            g.fill(CGRect(x: 0, y: 760, width: CGFloat(width), height: 110))
            g.setFillColor(CGColor(gray: 0.17, alpha: 1))
            g.fill(CGRect(x: 0, y: 870, width: CGFloat(width), height: 112))
        }, in: empty)
    } catch {
        print("failed: \(error)")
        exit(1)
    }
    exit(0)
}

let environment = ProcessInfo.processInfo.environment

if environment["SNOW_TIMING"] == "1" {
    // How long until window tops show a visible layer (2 points on average), with and without the
    // fast first layer, at normal speed (no boost).
    for intensity in [Intensity.light, .medium, .heavy] {
        var results: [String] = []
        for fast in [false, true] {
            let timing = SnowScene(width: width, height: height, menuBarHeight: menuBar)
            timing.fastStart = fast
            timing.updateWindows([dark, back], screenRect: screenRect, quiet: false)
            let normal = SnowConfig(snowing: true, intensity: intensity, groundSnow: true, depositBoost: 1)
            var marks: [Float: Double] = [:]
            var elapsed = 0.0
            while elapsed < 900, marks.count < 3 {
                timing.step(dt: dt, config: normal)
                elapsed += dt
                var held: Float = 0, columns: Float = 0
                for pile in timing.piles.values {
                    for c in 0..<pile.count where pile.visible[c] && pile.caps[c] >= 4 {
                        held += pile.heights[c]
                        columns += 1
                    }
                }
                let average = columns > 0 ? held / columns : 0
                for mark: Float in [1, 2, 3] where marks[mark] == nil && average >= mark { marks[mark] = elapsed }
            }
            let text = [Float(1), 2, 3].map { mark in marks[mark].map { String(format: "%.0f s", $0) } ?? ">900 s" }
            results.append("\(fast ? "fast first layer" : "before") 1/2/3 pt: \(text.joined(separator: " / "))")
        }
        print("\(intensity.title): " + results.joined(separator: "   "))
    }
    exit(0)
}

/// Bobert over the usual made-up windows: a few frames of him at work, plus a fuzz test that moves,
/// resizes, closes, opens and reorders windows under him, and carries and throws him.
if environment["BOBERT"] == "1" || environment["BOBERT_FUZZ"] == "1" {
    try? FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
    let fuzz = environment["BOBERT_FUZZ"] == "1"
    let minutes = Double(environment["MINUTES"] ?? "") ?? 10
    let bobertScene = SnowScene(width: width, height: height, menuBarHeight: menuBar)
    let bobert = Bobert(scale: Float(pixelScale))
    var live = fuzz ? [front, dark, back] : windows
    var nextID: CGWindowID = 50
    bobertScene.updateWindows(live, screenRect: screenRect, quiet: false)
    let chosenIntensity = Intensity(rawValue: Int(environment["INTENSITY"] ?? "") ?? 2) ?? .heavy
    let boost = Float(environment["BOOST"] ?? "") ?? (fuzz ? 3 : 4)
    let snowy = SnowConfig(snowing: true, intensity: chosenIntensity, groundSnow: true, depositBoost: boost)
    var activityTime: [String: Double] = [:]
    var problems: [String: Int] = [:]
    var streak = 0
    var worstStreak = 0
    var onWindowTime = 0.0
    var time = 0.0
    var nextEvent = 3.0
    var drag: (index: Int, dx: CGFloat, dy: CGFloat, left: Int)?
    var ride: (id: CGWindowID, kept: Bool)?
    var ridesStarted = 0
    var ridesKept = 0
    var spaceAwayUntil: Double?
    var carry: (x: Float, y: Float, vx: Float, vy: Float, left: Int)?
    var nextCarry = 25.0
    var events: [String: Int] = [:]
    var shots = 0
    var firstToss: Double?
    var nextShot = 75.0

    func clampTop(_ frame: CGRect) -> CGRect {
        var f = frame
        f.origin.x = min(max(f.origin.x, -100), CGFloat(width) - 120)
        f.origin.y = min(max(f.origin.y, CGFloat(menuBar)), CGFloat(height) - 120)
        return f
    }

    let steps = Int(minutes * 60 * 60)
    for frame in 0..<steps {
        time += dt
        var changed = false
        if fuzz {
            if let d = drag, frame % 2 == 0 {
                if d.index < live.count {
                    let w = live[d.index]
                    live[d.index] = TrackedWindow(id: w.id, frame: clampTop(w.frame.offsetBy(dx: d.dx, dy: d.dy)))
                    changed = true
                }
                drag = d.left > 1 ? (d.index, d.dx, d.dy, d.left - 1) : nil
                if drag == nil, let r = ride {
                    if r.kept { ridesKept += 1 }
                    ride = nil
                }
            }
            if let until = spaceAwayUntil, time >= until {
                spaceAwayUntil = nil
                changed = true
            }
            if time >= nextEvent, drag == nil, spaceAwayUntil == nil {
                nextEvent = time + Double.random(in: 1...6)
                let roll = Int.random(in: 0..<100)
                let index = Int.random(in: 0..<live.count)
                // Prefer the window he is standing on, to test riding along and falling off.
                let target = live.firstIndex { $0.id == bobert.standingOnWindow } ?? index
                switch roll {
                case 0..<30:
                    drag = (target, CGFloat.random(in: -14...14), CGFloat.random(in: -8...8), Int.random(in: 10...40))
                    events["drag", default: 0] += 1
                    if let standing = bobert.standingOnWindow, standing == live[target].id {
                        ride = (standing, true)
                        ridesStarted += 1
                    }
                case 30..<42:
                    let w = live[target]
                    var f = w.frame
                    f.size.width = max(160, f.width + CGFloat.random(in: -150...150))
                    live[target] = TrackedWindow(id: w.id, frame: clampTop(f))
                    changed = true
                    events["resize", default: 0] += 1
                case 42..<52 where live.count > 2:
                    live.remove(at: target)
                    changed = true
                    events["close", default: 0] += 1
                case 52..<64 where live.count < 8:
                    let f = CGRect(x: .random(in: 0...1200), y: .random(in: 60...700), width: .random(in: 200...600),
                                   height: .random(in: 120...400))
                    live.insert(TrackedWindow(id: nextID, frame: clampTop(f)), at: 0)
                    nextID += 1
                    changed = true
                    events["open", default: 0] += 1
                case 64..<80:
                    let w = live.remove(at: index)
                    live.insert(w, at: 0)
                    changed = true
                    events["raise", default: 0] += 1
                case 80..<86:
                    spaceAwayUntil = time + 2
                    bobertScene.updateWindows([], screenRect: screenRect, quiet: true)
                    events["space switch", default: 0] += 1
                default:
                    break
                }
            }
            if time >= nextCarry, carry == nil {
                nextCarry = time + Double.random(in: 15...40)
                if let d = bobert.lastDrawing, let b = d.bounds {
                    bobert.grab(x: Float(b.midX), y: Float(b.midY), time: time)
                    carry = (Float(b.midX), Float(b.midY), .random(in: -900...900), .random(in: -700...300),
                             Int.random(in: 10...40))
                    events["carry and throw", default: 0] += 1
                }
            }
            if var c = carry {
                c.x += c.vx * Float(dt)
                c.y += c.vy * Float(dt)
                c.left -= 1
                bobert.drag(x: c.x, y: c.y, time: time, scene: bobertScene)
                if c.left <= 0 {
                    bobert.release(time: time, scene: bobertScene)
                    carry = nil
                } else {
                    carry = c
                }
            }
        }
        if changed && spaceAwayUntil == nil {
            bobertScene.updateWindows(live, screenRect: screenRect, quiet: false)
        }
        bobertScene.step(dt: dt, config: snowy)
        bobert.step(dt: dt, scene: bobertScene, snowing: true)
        _ = bobert.drawing()
        if let r = ride, r.kept, bobert.standingOnWindow != r.id, !bobert.isCarried { ride = (r.id, false) }
        activityTime[bobert.activity, default: 0] += dt
        if firstToss == nil, bobert.tossCount > 0 { firstToss = time }
        if bobert.standingOnWindow != nil { onWindowTime += dt }
        if let problem = bobert.consistencyProblem(bobertScene) {
            streak += 1
            if streak >= 3 { problems[problem, default: 0] += 1 }
        } else {
            worstStreak = max(worstStreak, streak)
            streak = 0
        }
        if !fuzz, time >= nextShot, shots < 6, bobert.activity == "shoveling" || shots >= 3 {
            shots += 1
            nextShot = time + (shots == 3 ? 20 : 0.35)
            if let d = bobert.lastDrawing {
                try? render("bobert-\(shots).png", windows: live, sprites: [d], in: bobertScene)
                if let b = d.bounds { print(String(format: "shot %d: %@ at %.0f,%.0f", shots, bobert.activity, b.midX, b.midY)) }
            }
        }
    }
    print(String(format: "simulated %.0f minutes; tosses=%d jumps=%d climbs=%d; on a window %.0f%% of the time",
                 minutes, bobert.tossCount, bobert.jumpCount, bobert.climbCount, onWindowTime / time * 100))
    print(String(format: "first shovelful after %.0f s", firstToss ?? -1))
    print("activities: " + activityTime.sorted { $0.value > $1.value }
        .map { String(format: "%@ %.0f%%", $0.key, $0.value / time * 100) }.joined(separator: ", "))
    print("watchdog trips: \(bobert.watchdogTrips)" + (bobert.watchdogTrips > 0 ? " (last: \(bobert.lastWatchdog))" : ""))
    if fuzz {
        print("rode along on \(ridesKept) of \(ridesStarted) drags of the window he stood on (the rest he fell off,"
              + " was covered, or was picked up)")
    }
    if fuzz { print("window events: " + events.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")) }
    print(problems.isEmpty ? "no problems (longest one-frame blip streak: \(worstStreak))"
                           : "PROBLEMS: \(problems)")
    exit(problems.isEmpty && (fuzz || bobert.watchdogTrips == 0) ? 0 : 2)
}

if environment["TALL"] == "1" {
    // Bobert starts on the ground under one window. Too tall to climb: he must walk off and drop back in.
    // Short enough: he climbs it.
    var failed = false
    for (label, frame) in [("too tall to climb", CGRect(x: 400, y: 100, width: 700, height: 800)),
                           ("climbable", CGRect(x: 400, y: 460, width: 700, height: 490))] {
        let tallScene = SnowScene(width: width, height: height, menuBarHeight: menuBar)
        let bobert = Bobert(scale: Float(pixelScale))
        tallScene.updateWindows([TrackedWindow(id: 9, frame: frame)], screenRect: screenRect, quiet: false)
        let config = SnowConfig(snowing: true, intensity: .medium, groundSnow: true, depositBoost: 3)
        var time = 0.0
        var placed = false
        var backOn: Double?
        var traced = false
        while time < 240, backOn == nil {
            time += dt
            tallScene.step(dt: dt, config: config)
            bobert.step(dt: dt, scene: tallScene, snowing: true)
            _ = bobert.drawing()
            if !placed, time > 0.5 {
                // Carry him down to the ground beside the window and let go.
                bobert.grab(x: bobert.x, y: bobert.y, time: time)
                bobert.drag(x: 200, y: height - 2, time: time + 0.2, scene: tallScene)
                bobert.release(time: time + 0.5, scene: tallScene)
                placed = true
            } else if placed, time > 2, bobert.standingOnWindow == 9 {
                backOn = time
            }
            if environment["TRACE"] == "1", placed, !traced, bobert.activity == "walking" {
                traced = true
                print("  trace: " + bobert.debugState.prefix(110) + " | moves: " + bobert.debugMoves(tallScene))
            }
        }
        let ok = backOn != nil && bobert.watchdogTrips == 0
        failed = failed || !ok
        print(String(format: "%@: %@ after %.0f s; climbs=%d jumps=%d watchdog trips=%d %@", label,
                     backOn != nil ? "back on the window" : "NOT back on the window", backOn ?? time,
                     bobert.climbCount, bobert.jumpCount, bobert.watchdogTrips, bobert.lastWatchdog))
    }
    exit(failed ? 2 : 0)
}

if environment["RIDE"] == "1" {
    // One window, ordinary drags while he stands on it: he must ride along every time.
    let rideScene = SnowScene(width: width, height: height, menuBarHeight: menuBar)
    let bobert = Bobert(scale: Float(pixelScale))
    var frame = CGRect(x: 500, y: 300, width: 520, height: 300)
    rideScene.updateWindows([TrackedWindow(id: 5, frame: frame)], screenRect: screenRect, quiet: false)
    let config = SnowConfig(snowing: true, intensity: .medium, groundSnow: true, depositBoost: 3)
    var tries = 0, kept = 0, frameIndex = 0
    var lost: [String] = []
    func tick() {
        rideScene.step(dt: dt, config: config)
        bobert.step(dt: dt, scene: rideScene, snowing: true)
        _ = bobert.drawing()
        frameIndex += 1
    }
    while tries < 30, frameIndex < 60 * 60 * 20 {
        tick()
        guard bobert.standingOnWindow == 5, frameIndex % 240 == 0 else { continue }
        tries += 1
        let target = CGRect(x: .random(in: 40...900), y: .random(in: 120...560), width: frame.width, height: frame.height)
        let steps = Int.random(in: 10...40)
        var stayed = true
        for k in 1...steps {
            let t = CGFloat(k) / CGFloat(steps)
            let f = CGRect(x: frame.minX + (target.minX - frame.minX) * t, y: frame.minY + (target.minY - frame.minY) * t,
                           width: frame.width, height: frame.height)
            rideScene.updateWindows([TrackedWindow(id: 5, frame: f)], screenRect: screenRect, quiet: false)
            tick()
            tick()
            if bobert.standingOnWindow != 5 && stayed {
                stayed = false
                lost.append(bobert.debugState.prefix(90) + "")
            }
        }
        frame = target
        if stayed { kept += 1 }
    }
    print("rode along on \(kept) of \(tries) drags" + (lost.isEmpty ? "" : "; lost: \(lost)"))
    exit(kept == tries && tries > 0 ? 0 : 2)
}

if environment["THIN"] == "1" {
    // What the first layer looks like on light and dark windows: Medium at 10 and 30 s, Heavy at 3 and 6 s.
    try? FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
    for (intensity, times) in [(Intensity.medium, [10.0, 30.0]), (.heavy, [3.0, 6.0])] {
        let thinScene = SnowScene(width: width, height: height, menuBarHeight: menuBar)
        thinScene.updateWindows(windows, screenRect: screenRect, quiet: false)
        let config = SnowConfig(snowing: true, intensity: intensity, groundSnow: true, depositBoost: 1)
        var elapsed = 0.0
        for mark in times {
            while elapsed < mark {
                thinScene.step(dt: dt, config: config)
                elapsed += dt
            }
            try? render("thin-\(intensity.title.lowercased())-\(Int(mark))s.png", windows: windows, in: thinScene)
        }
    }
    exit(0)
}

if environment["LONG_RUN"] == "1" {
    // An hour at normal speed and medium snowfall over eight windows: do piles fill, and how often
    // do corners slide?
    let normal = SnowConfig(snowing: true, intensity: .medium, groundSnow: true, depositBoost: 1)
    var many: [TrackedWindow] = []
    for i in 0..<8 {
        let x = CGFloat(40 + (i % 4) * 365), y = CGFloat(120 + (i / 4) * 330 + (i % 2) * 40)
        many.append(TrackedWindow(id: CGWindowID(100 + i), frame: CGRect(x: x, y: y, width: 330, height: 200)))
    }
    let longScene = SnowScene(width: width, height: height, menuBarHeight: menuBar)
    longScene.updateWindows(many, screenRect: screenRect, quiet: false)
    var lastSlides = 0
    for minute in 1...60 {
        for _ in 0..<3600 { longScene.step(dt: dt, config: normal) }
        if minute % 5 == 0 {
            var fill: [Float] = []
            for pile in longScene.piles.values {
                var held: Float = 0, room: Float = 0
                for c in 0..<pile.count where pile.visible[c] { held += pile.heights[c]; room += pile.caps[c] }
                fill.append(room > 0 ? held / room : 0)
            }
            let slides = longScene.slideCount - lastSlides
            lastSlides = longScene.slideCount
            print(String(format: "minute %2d: pile fill min %.0f%% avg %.0f%% max %.0f%%, corner slides in last 5 min: %d (16 corners)",
                         minute, (fill.min() ?? 0) * 100, fill.reduce(0, +) / Float(max(fill.count, 1)) * 100,
                         (fill.max() ?? 0) * 100, slides))
        }
    }
    exit(0)
}

do {
    try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
    scene.updateWindows(windows, screenRect: screenRect, quiet: false)
    run(seconds: 20)
    report("after 20 s")
    try render("1-falling.png", windows: windows)
    run(seconds: 220)
    report("after 4 min")
    try render("2-settled.png", windows: windows)

    // Drag the back window right: its snow should fly off in clumps.
    windows[3] = TrackedWindow(id: 3, frame: CGRect(x: 680, y: 300, width: 600, height: 420))
    scene.updateWindows(windows, screenRect: screenRect, quiet: false)
    run(seconds: 0.25)
    report("0.25 s after moving the back window")
    try render("3-window-moved.png", windows: windows)
} catch {
    print("failed: \(error)")
    exit(1)
}
