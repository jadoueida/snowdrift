import CoreGraphics
import simd

/// Bobert's palette.
enum Ink: UInt8 {
    case none = 0, outline, hat, hatShade, pompom, skin, skinShade, eye, cheek, scarf, scarfShade
    case coat, coatShade, mitten, boot, bootShade, trousers, handle, blade, bladeShade, snow

    var color: SIMD4<Float> {
        switch self {
        case .none: return [0, 0, 0, 0]
        case .outline: return [0.16, 0.13, 0.20, 1]
        case .hat: return [0.27, 0.58, 0.38, 1]
        case .hatShade: return [0.18, 0.42, 0.27, 1]
        case .pompom: return [0.97, 0.97, 0.95, 1]
        case .skin: return [0.96, 0.78, 0.63, 1]
        case .skinShade: return [0.85, 0.63, 0.49, 1]
        case .eye: return [0.16, 0.13, 0.20, 1]
        case .cheek: return [0.92, 0.52, 0.50, 1]
        case .scarf: return [0.95, 0.56, 0.18, 1]
        case .scarfShade: return [0.77, 0.41, 0.11, 1]
        case .coat: return [0.26, 0.46, 0.74, 1]
        case .coatShade: return [0.18, 0.33, 0.57, 1]
        case .mitten: return [0.80, 0.27, 0.24, 1]
        case .boot: return [0.45, 0.29, 0.17, 1]
        case .bootShade: return [0.30, 0.19, 0.11, 1]
        case .trousers: return [0.25, 0.23, 0.34, 1]
        case .handle: return [0.66, 0.46, 0.25, 1]
        case .blade: return [0.76, 0.79, 0.84, 1]
        case .bladeShade: return [0.55, 0.59, 0.65, 1]
        case .snow: return [1, 1, 1, 1]
        }
    }
}

enum ShovelHold { case held, onBack }

/// Where Bobert's limbs and shovel are, in art pixels: x points the way he faces, y up, feet at 0.
/// Hands move with the body (bodyY).
struct Pose {
    var bodyY: Float = 0
    var backFoot = SIMD2<Float>(-2, 0)
    var frontFoot = SIMD2<Float>(2, 0)
    var hand = SIMD2<Float>(5, 7)
    var backHand: SIMD2<Float>?
    /// Degrees: 0 points straight ahead, 90 straight up.
    var shovelAngle: Float = -32
    var handleLength: Float = 9
    var shovel = ShovelHold.held
    var bladeSnow = false
    var eyesClosed = false
    var scarfFlutter: Float = 0
}

/// A small grid of art pixels that a pose is drawn into. An outline is added around the silhouette.
struct SpriteCanvas {
    static let width = 40
    static let height = 36
    static let originX = 14
    static let originY = 4

    private(set) var pixels = [Ink](repeating: .none, count: width * height)
    private var scratch = [Ink](repeating: .none, count: width * height)
    /// Filled area in canvas indices: min x, min y, max x, max y.
    private(set) var filled = (0, 0, 0, 0)

    mutating func draw(_ p: Pose) {
        for i in pixels.indices { pixels[i] = .none }
        let by = Int(p.bodyY.rounded())
        let lift = SIMD2<Float>(0, p.bodyY)

        if p.shovel == .onBack {
            // Strapped across his back, blade up behind his shoulder.
            line([-1, 4 + p.bodyY], [-5, 17 + p.bodyY], .handle)
            rect(-8, 17 + by, -5, 20 + by, .blade)
            rect(-8, 17 + by, -8, 20 + by, .bladeShade)
        }

        // Scarf tail, behind the neck, streaming back when he moves.
        let flutter = Int(p.scarfFlutter.rounded())
        put(-5, 11 + by, .scarf)
        put(-6, 11 + by - (flutter > 0 ? 0 : 1), .scarf)
        if flutter > 0 { put(-7, 11 + by - (flutter > 1 ? 0 : 1), .scarfShade) }
        if flutter > 1 { put(-8, 11 + by, .scarfShade) }
        if flutter == 0 { put(-6, 9 + by, .scarfShade) }

        if let back = p.backHand {
            let hand = back + lift
            line([-2, 10 + p.bodyY], hand, .coatShade, thick: true)
            let hx = Int(hand.x.rounded()), hy = Int(hand.y.rounded())
            rect(hx, hy - 1, hx + 1, hy, .mitten)
        }

        // Legs and boots, the far one first.
        for (foot, near) in [(p.backFoot, false), (p.frontFoot, true)] {
            let hip = SIMD2<Float>(near ? 1 : -2, 5 + p.bodyY)
            line(hip, [foot.x, foot.y + 2], .trousers, thick: true)
            let fx = Int(foot.x.rounded()), fy = Int(foot.y.rounded())
            rect(fx - 1, fy, fx + 1, fy + 1, near ? .boot : .bootShade)
            put(fx + 2, fy, near ? .boot : .bootShade)
            rect(fx - 1, fy, fx + 2, fy, .bootShade)
        }

        // Coat with a flared hem, shaded at the back, two buttons.
        rect(-5, 5 + by, 4, 5 + by, .coat)
        rect(-4, 6 + by, 3, 11 + by, .coat)
        put(-5, 5 + by, .coatShade)
        for y in 6...11 { put(-4, y + by, .coatShade) }
        put(1, 7 + by, .coatShade)
        put(1, 9 + by, .coatShade)

        // Scarf round the neck.
        rect(-4, 11 + by, 4, 12 + by, .scarf)
        rect(-4, 11 + by, -2, 11 + by, .scarfShade)

        // Head.
        rect(-3, 13 + by, 3, 13 + by, .skin)
        rect(-4, 14 + by, 4, 18 + by, .skin)
        for y in 14...17 { put(-4, y + by, .skinShade) }
        put(5, 16 + by, .skin)
        if p.eyesClosed {
            rect(1, 16 + by, 2, 16 + by, .eye)
        } else {
            rect(2, 16 + by, 2, 17 + by, .eye)
        }
        put(3, 15 + by, .cheek)

        // Knit hat with a folded brim and a pompom.
        rect(-5, 18 + by, 5, 18 + by, .hatShade)
        rect(-4, 19 + by, 4, 20 + by, .hat)
        rect(-3, 21 + by, 3, 21 + by, .hat)
        rect(-1, 22 + by, 1, 22 + by, .hat)
        put(-4, 19 + by, .hatShade)
        put(-3, 21 + by, .hatShade)
        rect(-1, 23 + by, 0, 24 + by, .pompom)

        // Near arm.
        let hand = p.hand + lift
        line([1, 10 + p.bodyY], hand, .coat, thick: true)

        if p.shovel == .held {
            let angle = p.shovelAngle * .pi / 180
            let dir = SIMD2<Float>(cos(angle), sin(angle))
            let side = SIMD2<Float>(-dir.y, dir.x)
            let grip = hand - dir * 3
            let bladeStart = hand + dir * p.handleLength
            line(grip, bladeStart, .handle)
            put(grip + side, .handle)
            put(grip - side, .handle)
            for i in stride(from: Float(0), through: 3, by: 0.5) {
                for j in stride(from: Float(-1), through: 1, by: 0.5) {
                    put(bladeStart + dir * i + side * j, j < -0.5 ? .bladeShade : .blade)
                }
            }
            if p.bladeSnow {
                for i in stride(from: Float(0), through: 3, by: 0.5) { put(bladeStart + dir * i + side * 2, .snow) }
                for i in stride(from: Float(0.5), through: 2.5, by: 0.5) { put(bladeStart + dir * i + side * 3, .snow) }
            }
        }

        let hx = Int(hand.x.rounded()), hy = Int(hand.y.rounded())
        rect(hx, hy - 1, hx + 1, hy, .mitten)

        addOutline()
    }

    // MARK: - Drawing helpers (art coordinates)

    private mutating func put(_ x: Int, _ y: Int, _ ink: Ink) {
        let cx = x + SpriteCanvas.originX, cy = y + SpriteCanvas.originY
        guard cx >= 0, cx < SpriteCanvas.width, cy >= 0, cy < SpriteCanvas.height else { return }
        pixels[cy * SpriteCanvas.width + cx] = ink
    }

    private mutating func put(_ p: SIMD2<Float>, _ ink: Ink) {
        put(Int(p.x.rounded(.down)), Int(p.y.rounded(.down)), ink)
    }

    private mutating func rect(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ ink: Ink) {
        for y in min(y0, y1)...max(y0, y1) {
            for x in min(x0, x1)...max(x0, x1) { put(x, y, ink) }
        }
    }

    private mutating func line(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ ink: Ink, thick: Bool = false) {
        let d = b - a
        let steps = max(1, Int(max(abs(d.x), abs(d.y)).rounded(.up)) * 2)
        let mostlyVertical = abs(d.y) > abs(d.x)
        for i in 0...steps {
            let p = a + d * (Float(i) / Float(steps))
            let x = Int(p.x.rounded(.down)), y = Int(p.y.rounded(.down))
            put(x, y, ink)
            if thick { mostlyVertical ? put(x + 1, y, ink) : put(x, y + 1, ink) }
        }
    }

    private mutating func addOutline() {
        let w = SpriteCanvas.width, h = SpriteCanvas.height
        for i in pixels.indices { scratch[i] = pixels[i] }
        var minX = w, minY = h, maxX = 0, maxY = 0
        for y in 0..<h {
            for x in 0..<w {
                let index = y * w + x
                if pixels[index] == .none {
                    let touches = (x > 0 && pixels[index - 1] != .none) || (x < w - 1 && pixels[index + 1] != .none)
                        || (y > 0 && pixels[index - w] != .none) || (y < h - 1 && pixels[index + w] != .none)
                    guard touches else { continue }
                    scratch[index] = .outline
                }
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        for i in pixels.indices { pixels[i] = scratch[i] }
        filled = minX <= maxX ? (minX, minY, maxX, maxY) : (0, 0, 0, 0)
    }
}

/// A drawn pose placed in a scene: feet position snapped to whole device pixels, facing, art-pixel size.
/// The one place that maps canvas cells to scene points, for drawing, bounds and hit testing.
struct SpriteDrawing {
    struct Z {
        var x: Float
        var y: Float
        var big: Bool
        var alpha: Float
    }

    var canvas: SpriteCanvas
    var x: Float
    var y: Float
    var facing: Float
    var pixel: Float
    var sleepZs: [Z] = []

    /// The art-pixel size for a display: 1.5 points on Retina (3 device pixels), 2 points otherwise.
    static func pixelSize(scale: Float) -> Float {
        let devicePixels = max(1, (1.5 * max(scale, 1)).rounded())
        return devicePixels / max(scale, 1)
    }

    init(canvas: SpriteCanvas, feetX: Float, feetY: Float, facing: Float, pixel: Float, scale: Float) {
        self.canvas = canvas
        let s = max(scale, 1)
        x = (feetX * s).rounded() / s
        y = (feetY * s).rounded() / s
        self.facing = facing >= 0 ? 1 : -1
        self.pixel = pixel
    }

    /// Scene rectangle of a run of cells in one canvas row. The outline row under the feet rests on the
    /// surface, so art row 0 (the soles) sits one art pixel above it.
    func rect(row: Int, from col0: Int, to col1: Int) -> (x0: Float, y0: Float, x1: Float, y1: Float) {
        let top = y - Float(row - SpriteCanvas.originY + 2) * pixel
        let a = Float(col0 - SpriteCanvas.originX), b = Float(col1 - SpriteCanvas.originX + 1)
        if facing > 0 { return (x + a * pixel, top, x + b * pixel, top + pixel) }
        return (x - b * pixel, top, x - a * pixel, top + pixel)
    }

    /// The drawn area in scene coordinates (y down), or nil when nothing is drawn.
    var bounds: CGRect? {
        let (minX, minY, maxX, maxY) = canvas.filled
        guard maxX >= minX else { return nil }
        let low = rect(row: minY, from: minX, to: maxX)
        let high = rect(row: maxY, from: minX, to: maxX)
        return CGRect(x: CGFloat(low.x0), y: CGFloat(high.y0), width: CGFloat(low.x1 - low.x0),
                      height: CGFloat(low.y1 - high.y0))
    }

    /// True if a scene point falls on a drawn pixel.
    func contains(x px: Float, y py: Float) -> Bool {
        let colOffset = facing > 0 ? (px - x) / pixel : (x - px) / pixel
        let rowOffset = (y - py) / pixel
        let col = Int(colOffset.rounded(.down)) + SpriteCanvas.originX
        let row = Int(rowOffset.rounded(.down)) + SpriteCanvas.originY - 1
        guard col >= 0, col < SpriteCanvas.width, row >= 0, row < SpriteCanvas.height else { return false }
        return canvas.pixels[row * SpriteCanvas.width + col] != .none
    }
}

/// Bobert's poses, facing right.
enum Poses {
    static func walk(_ frame: Int) -> Pose {
        var p = Pose()
        switch frame & 3 {
        case 0: p.backFoot = [-2, 0]; p.frontFoot = [2, 0]
        case 1: p.backFoot = [-1, 1]; p.frontFoot = [1, 0]; p.bodyY = 1
        case 2: p.backFoot = [2, 0]; p.frontFoot = [-2, 0]
        default: p.backFoot = [1, 0]; p.frontFoot = [-1, 1]; p.bodyY = 1
        }
        p.scarfFlutter = frame & 1 == 0 ? 0 : 1
        return p
    }

    static var dig: Pose {
        var p = Pose()
        p.bodyY = -1
        p.backFoot = [-2, 0]; p.frontFoot = [3, 0]
        p.hand = [6, 6]; p.backHand = [2, 7]
        p.shovelAngle = -18
        return p
    }

    static func lift(loaded: Bool) -> Pose {
        var p = Pose()
        p.hand = [5, 9]; p.backHand = [1, 8]
        p.shovelAngle = 12
        p.bladeSnow = loaded
        return p
    }

    static var toss: Pose {
        var p = Pose()
        p.bodyY = 1
        p.backFoot = [-3, 0]; p.frontFoot = [2, 0]
        p.hand = [4, 12]; p.backHand = [1, 10]
        p.shovelAngle = 58
        p.scarfFlutter = 1
        return p
    }

    static var idle: Pose {
        var p = Pose()
        p.hand = [6, 11]
        p.shovelAngle = -90
        p.handleLength = 8
        return p
    }

    static func fall(_ frame: Int) -> Pose {
        var p = Pose()
        p.backFoot = frame & 1 == 0 ? [-3, 1] : [-2, 2]
        p.frontFoot = frame & 1 == 0 ? [3, 0] : [3, 1]
        p.hand = [3, 15]; p.backHand = [-3, 14]
        p.shovelAngle = 75
        p.scarfFlutter = 2
        return p
    }

    static var air: Pose {
        var p = Pose()
        p.backFoot = [-2, 2]; p.frontFoot = [2, 3]
        p.hand = [4, 13]; p.backHand = [-2, 13]
        p.shovelAngle = 45
        p.scarfFlutter = 2
        return p
    }

    static var crouch: Pose {
        var p = Pose()
        p.bodyY = -2
        p.backFoot = [-3, 0]; p.frontFoot = [3, 0]
        p.hand = [5, 6]
        p.shovelAngle = -40
        return p
    }

    static func kick(_ frame: Int) -> Pose {
        var p = Pose()
        p.backFoot = frame & 1 == 0 ? [-2, 0] : [-3, 3]
        p.frontFoot = frame & 1 == 0 ? [3, 3] : [2, 0]
        p.hand = [5, 9]; p.backHand = [-3, 15]
        p.shovelAngle = -70
        p.scarfFlutter = Float(frame & 1)
        return p
    }

    /// Facing the wall he climbs, which is just in front of him.
    static func climb(_ frame: Int) -> Pose {
        var p = Pose()
        p.shovel = .onBack
        p.backFoot = frame & 1 == 0 ? [3, 3] : [4, 0]
        p.frontFoot = frame & 1 == 0 ? [4, 0] : [3, 3]
        p.hand = frame & 1 == 0 ? [5, 20] : [5, 15]
        p.backHand = frame & 1 == 0 ? [5, 15] : [5, 20]
        return p
    }

    static func sit(asleep: Bool) -> Pose {
        var p = Pose()
        p.bodyY = -4
        p.backFoot = [3, 0]; p.frontFoot = [5, 0]
        p.hand = [7, 12]
        p.shovelAngle = -90
        p.handleLength = 5
        p.eyesClosed = asleep
        return p
    }

    /// Every pose, for the preview tool.
    static var gallery: [(String, Pose)] {
        var all: [(String, Pose)] = (0..<4).map { ("walk \($0)", walk($0)) }
        all += [("dig", dig), ("lift", lift(loaded: true)), ("toss", toss), ("idle", idle), ("fall", fall(0)),
                ("air", air), ("crouch", crouch), ("carried", kick(0)), ("carried 2", kick(1)),
                ("climb", climb(0)), ("climb 2", climb(1)), ("sit", sit(asleep: false)), ("nap", sit(asleep: true))]
        return all
    }
}
