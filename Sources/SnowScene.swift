import CoreGraphics
import Foundation

// All scene coordinates are in points, local to one screen: origin at its top-left, y growing downward.

/// One falling snowflake.
struct Flake {
    var x: Float
    var y: Float
    var vx: Float
    var vy: Float
    var radius: Float
    var alpha: Float
    var phase: Float
    var frequency: Float
    var sway: Float
    /// 0 is far away, 1 is close. Close flakes are bigger, faster, and settle on windows.
    var depth: Float
    var lands: Bool
}

/// A lump of settled snow that is falling, for example after its window moved.
struct Clump {
    var x: Float
    var y: Float
    var vx: Float
    var vy: Float
    /// Amount of snow carried, in square points.
    var area: Float
    /// The window it fell from. It never lands back on that window.
    var source: CGWindowID?

    var radius: Float { min(max((area / .pi).squareRoot(), 1.2), 4.5) }
}

/// Snow lying along one horizontal edge: the top of a window, or the bottom of the screen.
final class Pile {
    static let columnWidth: Float = 2
    /// Corner radius of macOS windows. Measured at 17 points on macOS 27 for plain, toolbar and
    /// full-size-content windows. Apps that draw their own frame may differ.
    static let cornerRadius: Float = 17

    static func columnCount(for width: Float) -> Int {
        max(1, Int((max(width, 0) / columnWidth).rounded(.up)))
    }

    /// The edge the snow sits on.
    private(set) var edgeY: Float
    private(set) var x0: Float
    private(set) var width: Float
    /// Snow height per column.
    var heights: [Float]
    /// Room per column: limited by the maximum pile height, the menu bar, and windows hanging just above.
    var caps: [Float]
    /// False where a window in front covers the edge. Snow there is kept but not drawn or added to.
    var visible: [Bool]
    /// How far below the edge the window's top surface sits at each column: 0 along the flat top,
    /// following the curve of the rounded corners at the ends.
    private(set) var drops: [Float]
    /// True once a column has had a visible layer. The fast first layer only helps columns that have not,
    /// so a path Bobert shovels fills back in at the normal rate. Cleared when the column melts bare.
    var established: [Bool]
    /// True where the pile ends at a real window corner, so snow wraps around it. False at a screen edge.
    var leftIsEnd = true
    var rightIsEnd = true
    /// The window this snow sits on, or nil for the bottom of the screen.
    let owner: CGWindowID?
    /// Steepest height difference between neighboring columns before snow slumps.
    let maxStep: Float
    /// How uneven a full pile's top is, 0...1.
    private let unevenness: Float
    private let seed: Float

    init(edgeY: Float, x0: Float, width: Float, owner: CGWindowID?) {
        self.edgeY = edgeY
        self.x0 = x0
        self.width = width
        self.owner = owner
        maxStep = Pile.columnWidth * (owner == nil ? 0.35 : 0.7)
        unevenness = owner == nil ? 0.45 : 0.16
        seed = Float((owner ?? 7) % 997) * 0.37
        let count = Pile.columnCount(for: width)
        heights = Array(repeating: 0, count: count)
        caps = Array(repeating: 0, count: count)
        visible = Array(repeating: true, count: count)
        drops = Array(repeating: 0, count: count)
        established = Array(repeating: false, count: count)
    }

    var count: Int { heights.count }

    var area: Float { heights.reduce(0, +) * Pile.columnWidth }

    var isEmpty: Bool { !heights.contains { $0 > 0.02 } }

    /// Moves the pile to a new edge and clears it.
    func reshape(edgeY: Float, x0: Float, width: Float) {
        self.edgeY = edgeY
        self.x0 = x0
        self.width = width
        let count = Pile.columnCount(for: width)
        heights = Array(repeating: 0, count: count)
        caps = Array(repeating: 0, count: count)
        visible = Array(repeating: true, count: count)
        drops = Array(repeating: 0, count: count)
        established = Array(repeating: false, count: count)
    }

    /// Changes the width while keeping the left end and the snow that still fits.
    func resize(width newWidth: Float) {
        let newCount = Pile.columnCount(for: newWidth)
        if newCount < count {
            heights.removeLast(count - newCount)
            caps.removeLast(caps.count - newCount)
            visible.removeLast(visible.count - newCount)
            drops.removeLast(drops.count - newCount)
            established.removeLast(established.count - newCount)
        } else if newCount > count {
            let extra = newCount - count
            heights.append(contentsOf: repeatElement(0, count: extra))
            caps.append(contentsOf: repeatElement(0, count: extra))
            visible.append(contentsOf: repeatElement(true, count: extra))
            drops.append(contentsOf: repeatElement(0, count: extra))
            established.append(contentsOf: repeatElement(false, count: extra))
        }
        width = newWidth
    }

    /// Shape of a full pile at a column, 0...1: gently uneven along the top, thinning around the
    /// corners as they get steeper, because snow cannot hold on a steep slope.
    func profile(column c: Int) -> Float {
        let x = x0 + (Float(c) + 0.5) * Pile.columnWidth
        let wave = 0.6 * sin(x * 0.021 + seed) + 0.4 * sin(x * 0.057 + seed * 1.7)
        return corner(column: c).hold * ((1 - unevenness) + unevenness * (0.5 + 0.5 * wave))
    }

    /// The rounded corner under a column: how far the surface drops, and how much snow it holds (0...1).
    func corner(column c: Int) -> (drop: Float, hold: Float) {
        let radius = Pile.cornerRadius
        let offset = (Float(c) + 0.5) * Pile.columnWidth
        var fromEnd = Float.infinity
        if leftIsEnd { fromEnd = offset }
        if rightIsEnd { fromEnd = min(fromEnd, width - offset) }
        guard fromEnd < radius else { return (0, 1) }
        // On a circle of the corner radius: slope angle theta, with sin(theta) = (radius - fromEnd) / radius.
        let sine = (radius - max(fromEnd, 0)) / radius
        let cosine = (1 - sine * sine).squareRoot()
        let t = min(max((cosine - 0.3) / 0.65, 0), 1)
        return (radius * (1 - cosine), t * t * (3 - 2 * t))
    }

    /// Recomputes the corner drops after the ends or width change.
    func updateDrops() {
        for c in 0..<count { drops[c] = corner(column: c).drop }
    }

    /// Height of the snow surface at a column, in scene coordinates.
    @inline(__always)
    func surface(column c: Int) -> Float { edgeY + drops[c] - heights[c] }

    /// Column index under a horizontal position, or nil if outside the pile.
    @inline(__always)
    func column(at x: Float) -> Int? {
        let position = (x - x0) / Pile.columnWidth
        guard position >= 0, position < Float(count) else { return nil }
        return Int(position)
    }
}

final class SnowScene {
    static let maxPileHeight: Float = 16
    static let maxGroundHeight: Float = 10
    static let maxClumps = 1500
    static let dormantLifetime: Double = 1800

    let width: Float
    let height: Float
    let menuBarHeight: Float

    private(set) var flakes: [Flake] = []
    private(set) var clumps: [Clump] = []
    private(set) var piles: [CGWindowID: Pile] = [:]
    let ground: Pile

    /// Piles of windows that left the screen together, for example on a Space switch or when an app
    /// was hidden. They come back if the same window returns to the same place.
    private var dormant: [CGWindowID: (pile: Pile, since: Double)] = [:]
    /// The latest windows in this scene's coordinates, front to back.
    private(set) var windowFrames: [(id: CGWindowID, frame: CGRect)] = []
    /// Goes up every time the windows are updated, so Bobert knows when to look again.
    private(set) var windowsVersion = 0
    /// Bare edges gain snow faster until a visible layer forms. Off only for the timing comparison.
    var fastStart = true

    private var time: Double = 0
    private var wind: Float = 0
    private var groundEnabled: Bool?
    /// Corner slides so far, for --debug and the preview tool.
    private(set) var slideCount = 0
    private var lastWindowUpdate: Double = 0

    init(width: Float, height: Float, menuBarHeight: Float) {
        self.width = width
        self.height = height
        self.menuBarHeight = menuBarHeight
        ground = Pile(edgeY: height, x0: 0, width: width, owner: nil)
        ground.leftIsEnd = false
        ground.rightIsEnd = false
    }

    var isEmpty: Bool {
        flakes.isEmpty && clumps.isEmpty && dormant.isEmpty && ground.isEmpty
            && piles.values.allSatisfy { $0.isEmpty }
    }

    // MARK: - Simulation

    func step(dt rawDt: Double, config: SnowConfig) {
        let dt = Float(min(max(rawDt, 0), 1.0 / 20))
        time += Double(dt)
        let t = Float(time.truncatingRemainder(dividingBy: 100_000))
        wind = 9 * sin(t * 0.11) + 6 * sin(t * 0.37 + 1.3) + 3 * sin(t * 1.1 + 0.4)

        if groundEnabled != config.groundSnow {
            groundEnabled = config.groundSnow
            for c in 0..<ground.count {
                ground.caps[c] = config.groundSnow ? SnowScene.maxGroundHeight * ground.profile(column: c) : 0
            }
        }

        let target = config.snowing ? Int(width * height * config.intensity.density) : 0
        if flakes.count < target {
            // Reach the target over a few seconds, starting at the top, so snowfall begins naturally.
            let batch = min(target - flakes.count, max(1, Int(Float(target) * dt / 2.5)))
            for _ in 0..<batch { flakes.append(makeFlake()) }
        }

        updateFlakes(dt: dt, target: target, boost: config.buildUp)
        updateClumps(dt: dt)

        let melt: Float = config.snowing ? 0.0015 : 0.25
        for pile in piles.values { settle(pile, dt: dt, melt: melt) }
        settle(ground, dt: dt, melt: melt)
        if !dormant.isEmpty {
            for (id, entry) in dormant {
                meltOnly(entry.pile, amount: melt * dt)
                if entry.pile.isEmpty || time - entry.since > SnowScene.dormantLifetime {
                    dormant.removeValue(forKey: id)
                }
            }
        }
    }

    private func makeFlake() -> Flake {
        let depth = Float.random(in: 0.25...1)
        let radius = 0.8 + 2.2 * depth
        let margin = abs(wind) * 4 + 20
        return Flake(
            x: .random(in: -margin...(width + margin)),
            y: -radius - .random(in: 0...30),
            vx: wind * depth,
            vy: (20 + 48 * depth) * .random(in: 0.85...1.15),
            radius: radius,
            alpha: 0.35 + 0.6 * depth,
            phase: .random(in: 0...(2 * .pi)),
            frequency: .random(in: 0.6...1.8),
            sway: .random(in: 4...14) * depth,
            depth: depth,
            lands: depth > 0.55
        )
    }

    private func updateFlakes(dt: Float, target: Int, boost: Float) {
        var index = 0
        while index < flakes.count {
            var flake = flakes[index]
            let previousY = flake.y
            flake.phase += flake.frequency * dt
            if flake.phase > 2 * .pi { flake.phase -= 2 * .pi }
            flake.vx += (wind * flake.depth - flake.vx) * min(1, dt * 1.2)
            flake.x += (flake.vx + cos(flake.phase) * flake.sway) * dt
            flake.y += flake.vy * dt

            var finished = false
            // A window edge is a thin ledge: some flakes pass in front of it and keep falling.
            if flake.lands, let hit = landing(x: flake.x, from: previousY, to: flake.y, ignoring: nil),
               hit.pile.owner == nil || Float.random(in: 0..<1) < 0.6 {
                deposit(into: hit.pile, column: hit.column,
                        area: .pi * flake.radius * flake.radius * 0.25 * boost, spread: 2, fastStart: fastStart)
                finished = true
            } else if flake.y - flake.radius > height || flake.x < -80 || flake.x > width + 80 {
                finished = true
            }

            if finished {
                if flakes.count > target {
                    flakes.swapAt(index, flakes.count - 1)
                    flakes.removeLast()
                    continue
                }
                flake = makeFlake()
            }
            flakes[index] = flake
            index += 1
        }
    }

    private func updateClumps(dt: Float) {
        var index = 0
        while index < clumps.count {
            var clump = clumps[index]
            let previousY = clump.y
            clump.vy = min(clump.vy + 520 * dt, 700)
            clump.vx *= 1 - min(1, 0.8 * dt)
            clump.x += clump.vx * dt
            clump.y += clump.vy * dt

            var finished = false
            if let hit = landing(x: clump.x, from: previousY, to: clump.y, ignoring: clump.source) {
                let spread = Int(min(max(clump.area / 12, 3), 12))
                deposit(into: hit.pile, column: hit.column, area: clump.area, spread: spread)
                finished = true
            } else if clump.y - clump.radius > height || clump.x < -120 || clump.x > width + 120 {
                finished = true
            }

            if finished {
                clumps.swapAt(index, clumps.count - 1)
                clumps.removeLast()
            } else {
                clumps[index] = clump
                index += 1
            }
        }
    }

    /// The highest snow surface crossed while moving down from y0 to y1 at x.
    private func landing(x: Float, from y0: Float, to y1: Float,
                         ignoring source: CGWindowID?) -> (pile: Pile, column: Int)? {
        guard x.isFinite, y1 >= y0 else { return nil }
        var best: (pile: Pile, column: Int)?
        var bestSurface = Float.infinity
        func test(_ pile: Pile) {
            if let source, pile.owner == source { return }
            guard let column = pile.column(at: x), pile.visible[column], pile.caps[column] > 0.5 else { return }
            let surface = pile.surface(column: column)
            if y0 <= surface, y1 >= surface, surface < bestSurface {
                best = (pile, column)
                bestSurface = surface
            }
        }
        for pile in piles.values { test(pile) }
        test(ground)
        return best
    }

    /// Adds snow around a column. With fastStart, a bare or thinly covered edge gains snow several times
    /// faster, so a visible cap forms soon after snow starts; deeper drifts then build at the normal rate.
    private func deposit(into pile: Pile, column: Int, area: Float, spread: Int, fastStart: Bool = false) {
        let low = max(0, column - spread)
        let high = min(pile.count - 1, column + spread)
        var weightSum: Float = 0
        for index in low...high where pile.visible[index] && pile.caps[index] > pile.heights[index] {
            weightSum += Float(spread + 1 - abs(index - column))
        }
        guard weightSum > 0 else { return }
        let perWeight = area / Pile.columnWidth / weightSum
        for index in low...high where pile.visible[index] && pile.caps[index] > pile.heights[index] {
            var added = perWeight * Float(spread + 1 - abs(index - column))
            if fastStart && !pile.established[index] { added *= 1 + 8 * max(0, 1 - pile.heights[index] / 5) }
            pile.heights[index] = min(pile.caps[index], pile.heights[index] + added)
            if pile.heights[index] >= 3 { pile.established[index] = true }
        }
    }

    /// Lets snow slump into a soft mound, melt a little, and respect each column's room. Snow never
    /// moves into a column that is already full, so nothing leaks away at the corners.
    private func settle(_ pile: Pile, dt: Float, melt: Float) {
        let count = pile.count
        guard count > 1 else { return }
        let maxStep = pile.maxStep
        let meltStep = melt * dt
        // A little diffusion rounds off peaks left by big deposits, without flattening the pile.
        let smoothing = min(0.2, 2.4 * dt)
        let visible = pile.visible
        let caps = pile.caps

        pile.heights.withUnsafeMutableBufferPointer { h in
            for c in 0..<(count - 1) where visible[c] && visible[c + 1] {
                let difference = h[c] - h[c + 1]
                var moved = difference * smoothing
                if difference > maxStep {
                    moved += (difference - maxStep) * 0.25
                } else if difference < -maxStep {
                    moved += (difference + maxStep) * 0.25
                }
                if moved > 0 {
                    moved = min(moved, max(0, caps[c + 1] - h[c + 1]))
                } else {
                    moved = max(moved, -max(0, caps[c] - h[c]))
                }
                h[c] -= moved
                h[c + 1] += moved
            }
            for c in 0..<count {
                var value = h[c] - meltStep
                if visible[c], value > caps[c] { value = caps[c] }
                h[c] = max(0, value)
            }
        }
        for c in 0..<count where pile.established[c] && pile.heights[c] < 0.3 { pile.established[c] = false }
        if pile.owner != nil { maybeSlide(pile, dt: dt) }
    }

    /// Now and then, part of a full corner slides off and falls.
    private func maybeSlide(_ pile: Pile, dt: Float) {
        let span = min(pile.count, Int(Pile.cornerRadius / Pile.columnWidth) + 3)
        for left in [true, false] {
            guard left ? pile.leftIsEnd : pile.rightIsEnd, Float.random(in: 0..<1) < dt * 0.004 else { continue }
            let range = left ? 0..<span : (pile.count - span)..<pile.count
            var area: Float = 0
            var full = true
            for c in range where pile.visible[c] {
                if pile.heights[c] < pile.caps[c] * 0.85 - 0.2 { full = false }
            }
            guard full else { continue }
            for c in range where pile.visible[c] {
                let taken = pile.heights[c] * 0.6
                pile.heights[c] -= taken
                area += taken * Pile.columnWidth
            }
            let x = left ? pile.x0 + 1 : pile.x0 + pile.width - 1
            let outward: Float = left ? -1 : 1
            slideCount += 1
            spawnClump(x: x, y: pile.edgeY + Pile.cornerRadius * 0.45, vx: outward * .random(in: 10...24),
                       vy: .random(in: 0...20), area: area, source: pile.owner)
        }
    }

    private func meltOnly(_ pile: Pile, amount: Float) {
        pile.heights.withUnsafeMutableBufferPointer { h in
            for c in 0..<h.count { h[c] = max(0, h[c] - amount) }
        }
    }

    private func spawnClump(x: Float, y: Float, vx: Float, vy: Float, area: Float, source: CGWindowID?) {
        guard clumps.count < SnowScene.maxClumps, area > 0.5 else { return }
        clumps.append(Clump(x: x, y: y, vx: vx, vy: vy, area: area, source: source))
    }

    /// Turns the snow in a range of columns into falling clumps and empties those columns.
    private func shakeOff(_ pile: Pile, columns range: Range<Int>, vx: Float) {
        let range = range.clamped(to: 0..<pile.count)
        guard !range.isEmpty else { return }
        let room = SnowScene.maxClumps - clumps.count
        if room > 0 {
            let chunk = max(3, Int((Float(range.count) / Float(room)).rounded(.up)))
            var start = range.lowerBound
            while start < range.upperBound {
                let end = min(range.upperBound, start + chunk)
                var area: Float = 0
                var peak: Float = 0
                for c in start..<end where pile.visible[c] {
                    area += pile.heights[c] * Pile.columnWidth
                    peak = max(peak, pile.heights[c])
                }
                if area > 1.5 {
                    let x = pile.x0 + Float(start + end) * 0.5 * Pile.columnWidth + .random(in: -1...1)
                    spawnClump(x: x, y: pile.edgeY - peak * 0.5, vx: vx * 0.35 + .random(in: -18...18),
                               vy: .random(in: -30...20), area: area, source: pile.owner)
                }
                start = end
            }
        }
        for c in range { pile.heights[c] = 0 }
    }

    func shakeOffAll() {
        for pile in piles.values { shakeOff(pile, columns: 0..<pile.count, vx: 0) }
        for c in 0..<ground.count { ground.heights[c] = 0 }
        dormant.removeAll()
    }

    // MARK: - Windows

    /// Updates the piles from the current window list.
    /// - Parameters:
    ///   - windows: Front to back, in global top-left coordinates.
    ///   - screenRect: This scene's screen, in the same coordinates.
    ///   - quiet: Windows that disappear go dormant instead of dropping their snow (Space switches).
    func updateWindows(_ windows: [TrackedWindow], screenRect: CGRect, quiet: Bool) {
        windowFrames = windows.map { ($0.id, $0.frame.offsetBy(dx: -screenRect.minX, dy: -screenRect.minY)) }
        windowsVersion &+= 1
        let elapsed = Float(max(time - lastWindowUpdate, 1.0 / 60))
        lastWindowUpdate = time
        let screenX = Float(screenRect.minX)
        let screenY = Float(screenRect.minY)
        var seen = Set<CGWindowID>()

        for (index, window) in windows.enumerated() {
            let frame = window.frame
            let top = Float(frame.minY) - screenY
            guard top >= 0, top < height - 4 else { continue }
            let fullLeft = Float(frame.minX) - screenX
            let fullRight = Float(frame.maxX) - screenX
            let left = max(fullLeft, 0)
            let right = min(fullRight, width)
            guard right - left >= 40 else { continue }
            seen.insert(window.id)

            let pile: Pile
            if let existing = piles[window.id] {
                if abs(existing.edgeY - top) > 0.5 || abs(existing.x0 - left) > 0.5 {
                    let dx = ((left - existing.x0) + (right - existing.x0 - existing.width)) * 0.5
                    let velocity = max(-600, min(600, dx / elapsed))
                    shakeOff(existing, columns: 0..<existing.count, vx: velocity)
                    existing.reshape(edgeY: top, x0: left, width: right - left)
                } else if abs(existing.width - (right - left)) > 0.5 {
                    let newCount = Pile.columnCount(for: right - left)
                    if newCount < existing.count {
                        shakeOff(existing, columns: newCount..<existing.count, vx: 0)
                    }
                    existing.resize(width: right - left)
                }
                pile = existing
            } else if let entry = dormant.removeValue(forKey: window.id),
                      abs(entry.pile.edgeY - top) <= 0.5, abs(entry.pile.x0 - left) <= 0.5,
                      abs(entry.pile.width - (right - left)) <= 0.5 {
                pile = entry.pile
                piles[window.id] = pile
            } else {
                pile = Pile(edgeY: top, x0: left, width: right - left, owner: window.id)
                piles[window.id] = pile
            }
            pile.leftIsEnd = fullLeft >= 0
            pile.rightIsEnd = fullRight <= width
            updateVisibility(pile, windowIndex: index, windows: windows, screenRect: screenRect)
        }

        let gone = piles.keys.filter { !seen.contains($0) }
        // Several windows vanishing at once is a Space switch or a hidden app, not a closed window.
        let keepForLater = quiet || gone.count >= 2
        for id in gone {
            guard let pile = piles.removeValue(forKey: id) else { continue }
            if keepForLater {
                if !pile.isEmpty { dormant[id] = (pile, time) }
            } else {
                shakeOff(pile, columns: 0..<pile.count, vx: 0)
            }
        }
    }

    private func updateVisibility(_ pile: Pile, windowIndex: Int, windows: [TrackedWindow], screenRect: CGRect) {
        let globalTop = pile.edgeY + Float(screenRect.minY)
        let screenX = Float(screenRect.minX)
        pile.updateDrops()
        let belowMenuBar = max(0, pile.edgeY - menuBarHeight)

        // Only windows in front of this one matter: those covering the snow's base (the top edge, or the
        // corner curve below it), and those hanging just above, which leave less room.
        var hiders: [CGRect] = []
        var ceilings: [(minX: Float, maxX: Float, room: Float)] = []
        for front in windows[..<windowIndex] {
            let f = front.frame
            let minY = Float(f.minY)
            let maxY = Float(f.maxY)
            if minY <= globalTop + Pile.cornerRadius + 0.5 && maxY >= globalTop - 0.5 {
                hiders.append(f)
            } else if maxY < globalTop && maxY > globalTop - SnowScene.maxPileHeight {
                ceilings.append((Float(f.minX), Float(f.maxX), globalTop - maxY))
            }
        }

        for c in 0..<pile.count {
            let x = screenX + pile.x0 + (Float(c) + 0.5) * Pile.columnWidth
            let baseY = globalTop + pile.drops[c]
            var shown = true
            for hider in hiders where x >= Float(hider.minX) && x <= Float(hider.maxX)
                && baseY >= Float(hider.minY) - 0.5 && baseY <= Float(hider.maxY) + 0.5 {
                shown = false
                break
            }
            var cap = min(SnowScene.maxPileHeight * pile.profile(column: c), belowMenuBar)
            if shown {
                for ceiling in ceilings where x >= ceiling.minX && x <= ceiling.maxX {
                    cap = min(cap, ceiling.room)
                }
            }
            pile.visible[c] = shown
            pile.caps[c] = shown ? cap : 0
        }
    }

    // MARK: - Debug

    struct Stats {
        var piles = 0
        var visibleColumns = 0
        var flakes = 0
        var clumps = 0
        var dormant = 0
        var windowSnow: Float = 0
        var groundSnow: Float = 0
        var pileLines: [String] = []
    }

    /// Counts and geometry only, for --debug.
    func stats() -> Stats {
        var stats = Stats()
        stats.piles = piles.count
        stats.flakes = flakes.count
        stats.clumps = clumps.count
        stats.dormant = dormant.count
        stats.groundSnow = ground.area
        for pile in piles.values.sorted(by: { $0.edgeY < $1.edgeY }) {
            let shown = pile.visible.filter { $0 }.count
            stats.visibleColumns += shown
            stats.windowSnow += pile.area
            let peak = pile.heights.max() ?? 0
            let room = pile.caps.max() ?? 0
            stats.pileLines.append(String(format: "x=%.0f y=%.0f w=%.0f visible=%d/%d peak=%.1f room=%.1f",
                                          pile.x0, pile.edgeY, pile.width, shown, pile.count, peak, room))
        }
        return stats
    }
}

// MARK: - For Bobert

enum SpanEnd { case corner, covered, screenEdge }

/// A stretch of edge Bobert can stand on: visible, clear of the rounded corners, with room above for him.
struct Span {
    let pile: Pile
    let minX: Float
    let maxX: Float
    let leftEnd: SpanEnd
    let rightEnd: SpanEnd

    var isGround: Bool { pile.owner == nil }
}

extension SnowScene {
    func pile(owner: CGWindowID?) -> Pile? {
        guard let owner else { return ground }
        return piles[owner]
    }

    func frame(of id: CGWindowID) -> CGRect? {
        windowFrames.first { $0.id == id }?.frame
    }

    /// Every place Bobert could stand, given his height. The ground is always one span.
    func standingSpans(clearance: Float) -> [Span] {
        var result = [Span(pile: ground, minX: 10, maxX: width - 10, leftEnd: .screenEdge, rightEnd: .screenEdge)]
        let inset = Pile.cornerRadius * 0.8
        for (index, window) in windowFrames.enumerated() {
            guard let pile = piles[window.id], pile.edgeY - clearance > menuBarHeight else { continue }
            // Windows in front whose bottom edge hangs in the space above this edge leave no room for him.
            var ceilings: [(Float, Float)] = []
            for front in windowFrames[..<index] {
                let f = front.frame
                if Float(f.maxY) > pile.edgeY - clearance, Float(f.maxY) < pile.edgeY - 0.5 {
                    ceilings.append((Float(f.minX), Float(f.maxX)))
                }
            }
            let n = pile.count
            func clear(_ c: Int) -> Bool {
                guard pile.visible[c] else { return false }
                let x = pile.x0 + (Float(c) + 0.5) * Pile.columnWidth
                return !ceilings.contains { x >= $0.0 && x <= $0.1 }
            }
            var c = 0
            while c < n {
                guard clear(c) else { c += 1; continue }
                var e = c
                while e + 1 < n, clear(e + 1) { e += 1 }
                let leftEnd: SpanEnd = c > 0 ? .covered : (pile.leftIsEnd ? .corner : .screenEdge)
                let rightEnd: SpanEnd = e < n - 1 ? .covered : (pile.rightIsEnd ? .corner : .screenEdge)
                let lo = max(pile.x0 + Float(c) * Pile.columnWidth + (leftEnd == .corner ? inset : 5), 10)
                let hi = min(pile.x0 + Float(e + 1) * Pile.columnWidth - (rightEnd == .corner ? inset : 5), width - 10)
                if hi - lo >= 12 {
                    result.append(Span(pile: pile, minX: lo, maxX: hi, leftEnd: leftEnd, rightEnd: rightEnd))
                }
                c = e + 1
            }
        }
        return result
    }

    private func columnRange(_ pile: Pile, _ x1: Float, _ x2: Float) -> ClosedRange<Int>? {
        let lo = max(0, Int(((min(x1, x2) - pile.x0) / Pile.columnWidth).rounded(.down)))
        let hi = min(pile.count - 1, Int(((max(x1, x2) - pile.x0) / Pile.columnWidth).rounded(.down)))
        return lo <= hi ? lo...hi : nil
    }

    /// Where feet rest on a pile at x: the snow surface, following the corner curve, lightly averaged.
    func standY(on pile: Pile, at x: Float) -> Float {
        let c = min(max(Int((x - pile.x0) / Pile.columnWidth), 0), pile.count - 1)
        let a = max(c - 1, 0), b = min(c + 1, pile.count - 1)
        return (pile.surface(column: a) + 2 * pile.surface(column: c) + pile.surface(column: b)) / 4
    }

    func isVisible(_ pile: Pile, at x: Float) -> Bool {
        guard let c = pile.column(at: x) else { return false }
        return pile.visible[c]
    }

    /// Snow worth shoveling between two positions: what lies above `base` in columns deeper than `start`.
    func work(on pile: Pile, from x1: Float, to x2: Float, start: Float, base: Float) -> Float {
        guard let range = columnRange(pile, x1, x2) else { return 0 }
        var total: Float = 0
        for c in range where pile.visible[c] && pile.heights[c] > start { total += pile.heights[c] - base }
        return total * Pile.columnWidth
    }

    func deepest(on pile: Pile, from x1: Float, to x2: Float) -> Float {
        guard let range = columnRange(pile, x1, x2) else { return 0 }
        var deepest: Float = 0
        for c in range where pile.visible[c] { deepest = max(deepest, pile.heights[c]) }
        return deepest
    }

    /// Takes snow off a stretch, nearest columns first, never below `base`, up to a limit. Returns the area.
    func scoop(_ pile: Pile, from near: Float, to far: Float, limit: Float, leaving base: Float) -> Float {
        guard columnRange(pile, near, far) != nil else { return 0 }
        let count = pile.count
        let start = min(max(Int(((near - pile.x0) / Pile.columnWidth).rounded(.down)), 0), count - 1)
        let end = min(max(Int(((far - pile.x0) / Pile.columnWidth).rounded(.down)), 0), count - 1)
        let step = end >= start ? 1 : -1
        var taken: Float = 0
        var c = start
        while true {
            if pile.visible[c], pile.heights[c] > base {
                let take = min(pile.heights[c] - base, (limit - taken) / Pile.columnWidth)
                pile.heights[c] -= take
                taken += take * Pile.columnWidth
            }
            if c == end || taken >= limit - 0.01 { break }
            c += step
        }
        return taken
    }

    /// Throws snow as a few clumps. It never lands back on the pile it came from.
    func fling(_ area: Float, x: Float, y: Float, vx: Float, vy: Float, from pile: Pile) {
        guard area > 0.5 else { return }
        let pieces = area > 30 ? 3 : (area > 10 ? 2 : 1)
        for _ in 0..<pieces {
            spawnClump(x: x + .random(in: -2...2), y: y + .random(in: -2...2), vx: vx * .random(in: 0.8...1.2),
                       vy: vy * .random(in: 0.85...1.15), area: area / Float(pieces), source: pile.owner)
        }
    }

    /// The highest visible surface crossed while moving down from y0 to y1 at x.
    func landing(forCharacterAt x: Float, from y0: Float, to y1: Float) -> Pile? {
        guard x.isFinite, y1 >= y0 else { return nil }
        var best: Pile?
        var bestY = Float.infinity
        func test(_ pile: Pile) {
            guard let c = pile.column(at: x), pile.visible[c] else { return }
            let surface = pile.surface(column: c)
            if y0 <= surface, y1 >= surface, surface < bestY {
                best = pile
                bestY = surface
            }
        }
        for pile in piles.values { test(pile) }
        test(ground)
        return best
    }
}
