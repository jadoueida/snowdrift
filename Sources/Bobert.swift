import CoreGraphics
import Foundation

/// Bobert: a small fellow in a green knit hat who walks along the tops of windows and shovels the deep
/// snow off them. He jumps between windows, climbs up the sides of taller ones, rides along when a
/// window is dragged, and can be picked up and thrown with the mouse. Scene coordinates: y grows down,
/// and (x, y) is where his feet are.
final class Bobert {
    // MARK: Tuning

    private static let gravity: Float = 900
    private static let walkSpeed: Float = 24
    private static let climbSpeed: Float = 28
    private static let springSpeed: Float = 150
    /// He starts on snow deeper than this...
    static let digStart: Float = 4
    /// ...and leaves this much behind, so the tops of windows stay white.
    static let digBase: Float = 2
    /// On the ground he plows only the deeper drifts along the bottom of the screen.
    private static let groundDigStart: Float = 5
    private static let shovelful: Float = 16
    private static let maxJumpUp: Float = 70
    private static let maxJumpAcross: Float = 128
    private static let hopSpeed: SIMD2<Float> = [55, -150]
    /// Longer climbs take too long to watch; he walks off the screen and drops back in instead.
    private static let maxClimb: Float = 520
    /// A span is worth travelling to when it holds at least this much snow to shovel.
    private static let worthTravelling: Float = 24

    // MARK: State

    let pixel: Float
    let scale: Float
    /// How tall he is, standing, in points.
    let height: Float

    private(set) var x: Float = 0
    private(set) var y: Float = 0
    private var vx: Float = 0
    private var vy: Float = 0
    private(set) var facing: Float = 1
    private var footing: Pile?
    /// Position along the footing pile, so he rides along when its window moves.
    private var offset: Float = 0
    /// Where the footing pile started last frame, to carry walk targets along when its window moves.
    private var footingX0: Float = 0
    private var departure: (pile: Pile, minX: Float, maxX: Float)?

    private var mode: Mode = .air
    private var modeTime: Float = 0
    private var clock: Float = 0
    private var airTime: Float = 0
    private var loaded: Float = 0
    private var tosses = 0
    private var restAfter = 10
    /// Shovelfuls taken without moving. Snow slumps into the hole he digs, so he keeps moving forward.
    private var scoopsHere = 0
    private var idleTime: Float = 0
    private var entered = false
    private var walkFrom: Float = 0

    private var spans: [Span] = []
    private var spansVersion = -1
    private var moves: [[Move]] = []
    private var movesVersion = -1

    private var carryOffset = SIMD2<Float>(0, 0)
    private var dragSamples: [(t: Double, x: Float, y: Float)] = []
    private var canvas = SpriteCanvas()
    private(set) var lastDrawing: SpriteDrawing?

    /// Counts for --debug and the preview tool.
    private(set) var tossCount = 0
    private(set) var jumpCount = 0
    private(set) var climbCount = 0
    /// Times the watchdog had to unstick him. Should stay at zero.
    private(set) var watchdogTrips = 0
    #if DEVTOOLS
    private(set) var lastWatchdog = ""
    #endif

    private enum Mode {
        case air
        case land(Float)
        case stand(Float)
        case walk(Float, Next)
        case dig(DigPhase)
        case rest(Float)
        case sit(Float, sleepy: Bool)
        case sleep
        case windUp(Move)
        case climb(Climb)
        case carried
        /// Walking off the side of the screen, to come back from the top somewhere with snow.
        case leave
        case away(Float)
    }

    private enum Next {
        case think
        case dig(Float)
        case move(Move)
    }

    private enum DigPhase { case scoop, lift, toss, recover }

    private struct Move {
        enum Kind { case jump, hop, climb }
        let kind: Kind
        let fromX: Float
        let facing: Float
        let target: Int
        let landX: Float
        let wall: Wall?
        let version: Int
    }

    private struct Wall {
        let id: CGWindowID
        let frame: CGRect
        /// Where his feet are while he climbs.
        let x: Float
        let face: Float
        /// The top of the straight side, where the rounded corner starts.
        let topY: Float
        /// The bottom of the side.
        let footY: Float
    }

    private struct Climb {
        let wall: Wall
        let landX: Float
    }

    init(scale: Float) {
        self.scale = max(scale, 1)
        pixel = SpriteDrawing.pixelSize(scale: scale)
        height = 27 * pixel
    }

    var isAsleep: Bool {
        if case .sleep = mode { return true }
        return false
    }

    var isCarried: Bool {
        if case .carried = mode { return true }
        return false
    }

    /// A short label for --debug.
    var activity: String {
        switch mode {
        case .air: return "air"
        case .land: return "landing"
        case .stand: return "standing"
        case .walk: return "walking"
        case .dig: return "shoveling"
        case .rest: return "resting"
        case .sit: return "sitting"
        case .sleep: return "asleep"
        case .windUp: return "about to jump"
        case .climb: return "climbing"
        case .carried: return "carried"
        case .leave: return "leaving"
        case .away: return "away"
        }
    }

    var standingOnWindow: CGWindowID? { footing?.owner }

    #if DEVTOOLS
    /// Ways out of the span he is on, for the preview tool.
    func debugMoves(_ scene: SnowScene) -> String {
        refreshSpans(scene)
        refreshMoves(scene)
        guard let pile = footing, let here = spanIndex(for: pile, at: x, slack: 11) else { return "not on a span" }
        return moves[here].map { String(format: "%@ from %.0f to span %d", String(describing: $0.kind), $0.fromX, $0.target) }
            .joined(separator: "; ")
    }

    /// Internal state, for the preview tool when something looks stuck.
    var debugState: String {
        var text = String(format: "%@ for %.1f s at x=%.2f y=%.1f offset=%.2f facing=%.0f footing=%@", activity,
                          modeTime, x, y, offset, facing, footing.map { $0.owner == nil ? "ground" : "window" } ?? "none")
        if case .walk(let target, let next) = mode {
            text += String(format: " target=%.2f next=%@", target, String(describing: next))
        }
        return text
    }
    #endif

    // MARK: - Step

    func step(dt rawDt: Double, scene: SnowScene, snowing: Bool) {
        let dt = Float(min(max(rawDt, 0), 1.0 / 20))
        clock += dt
        modeTime += dt
        if !entered {
            entered = true
            enter(scene)
        }
        refreshSpans(scene)

        switch mode {
        case .carried:
            break
        case .air:
            updateAir(dt, scene)
        case .climb(let climb):
            updateClimb(climb, dt, scene)
        case .leave:
            x += facing * Bobert.walkSpeed * 2 * dt
            y = scene.standY(on: scene.ground, at: min(max(x, 0), scene.width))
            if x < -16 || x > scene.width + 16 { set(.away(Float.random(in: 2...5))) }
        case .away(let duration):
            if modeTime >= duration { enter(scene) }
        default:
            if keepFooting(dt, scene) {
                updateOnFoot(dt, scene, snowing: snowing)
            } else {
                fall()
            }
        }
        watchdog(scene)
    }

    private func set(_ newMode: Mode) {
        mode = newMode
        modeTime = 0
        if case .walk = newMode { walkFrom = x }
    }

    /// Drops in from the top of the screen above the snowiest window, or onto the ground if there are none.
    private func enter(_ scene: SnowScene) {
        refreshSpans(scene)
        let windowSpans = spans.filter { !$0.isGround }
        let snowiest = windowSpans.max { work(in: $0, scene) < work(in: $1, scene) }
        let chosen = snowiest.flatMap { work(in: $0, scene) >= Bobert.worthTravelling ? $0 : nil }
        if let span = chosen ?? windowSpans.randomElement() {
            x = Float.random(in: span.minX...span.maxX)
        } else {
            x = scene.width * Float.random(in: 0.3...0.7)
        }
        // From the top edge of the screen, head first out of view.
        y = height * 0.6
        footing = nil
        vx = 0
        vy = 0
        airTime = 0
        departure = nil
        set(.air)
    }

    private func fall() {
        footing = nil
        departure = nil
        vx = 0
        vy = 0
        airTime = 0
        set(.air)
    }

    private func watchdog(_ scene: SnowScene) {
        #if DEVTOOLS
        let trips = watchdogTrips
        let before = String(format: "%@ for %.1f s at %.0f,%.0f", activity, modeTime, x, y)
        defer { if watchdogTrips != trips { lastWatchdog = before } }
        #endif
        guard x.isFinite, y.isFinite, vx.isFinite, vy.isFinite else {
            footing = nil
            entered = false
            return
        }
        switch mode {
        case .air where modeTime > 6:
            watchdogTrips += 1
            land(on: scene.ground, scene: scene, impact: 0)
        case .climb(let climb):
            let longest = (climb.wall.footY + 80 - climb.wall.topY) / Bobert.climbSpeed + 8
            if modeTime > longest {
                watchdogTrips += 1
                fall()
            }
        case .walk(let target, _):
            if modeTime > abs(target - walkFrom) / Bobert.walkSpeed + 5 {
                watchdogTrips += 1
                footing == nil ? fall() : set(.stand(0.5))
            }
        case .windUp, .dig:
            if modeTime > 25 {
                watchdogTrips += 1
                footing == nil ? fall() : set(.stand(0.5))
            }
        default:
            break
        }
    }

    // MARK: - Spans and footing

    private func refreshSpans(_ scene: SnowScene) {
        guard spansVersion != scene.windowsVersion else { return }
        spansVersion = scene.windowsVersion
        spans = scene.standingSpans(clearance: height + 12)
    }

    private func spanIndex(for pile: Pile, at x: Float, slack: Float) -> Int? {
        var best: Int?
        var bestDistance = Float.infinity
        for (index, span) in spans.enumerated() where span.pile === pile {
            let distance = x < span.minX ? span.minX - x : (x > span.maxX ? x - span.maxX : 0)
            if distance <= slack, distance < bestDistance {
                best = index
                bestDistance = distance
            }
        }
        return best
    }

    /// Keeps his feet on the snow and follows the pile when its window moves. False if he lost his footing.
    private func keepFooting(_ dt: Float, _ scene: SnowScene) -> Bool {
        guard let pile = footing, scene.pile(owner: pile.owner) === pile else { return false }
        x = pile.x0 + offset
        let shift = pile.x0 - footingX0
        footingX0 = pile.x0
        if shift != 0, case .walk(let target, let next) = mode {
            mode = .walk(target + shift, next)
            walkFrom += shift
        }
        guard x >= pile.x0 + 1, x <= pile.x0 + pile.width - 1, scene.isVisible(pile, at: x),
              spanIndex(for: pile, at: x, slack: 11) != nil else { return false }
        let target = scene.standY(on: pile, at: x)
        if abs(target - y) > 6 {
            y = target
        } else {
            y += (target - y) * min(1, dt * 18)
        }
        return true
    }

    private func land(on pile: Pile, scene: SnowScene, impact: Float) {
        footing = pile
        departure = nil
        offset = x - pile.x0
        footingX0 = pile.x0
        y = scene.standY(on: pile, at: x)
        vx = 0
        vy = 0
        airTime = 0
        set(.land(impact > 650 ? 0.5 : 0.18))
    }

    // MARK: - Air and climbing

    private func updateAir(_ dt: Float, _ scene: SnowScene) {
        airTime += dt
        vy = min(vy + Bobert.gravity * dt, 1100)
        let previousY = y
        x += vx * dt
        y += vy * dt
        if x < 6 {
            x = 6
            vx = abs(vx) * 0.35
        } else if x > scene.width - 6 {
            x = scene.width - 6
            vx = -abs(vx) * 0.35
        }
        if y < height * 0.6 {
            y = height * 0.6
            vy = max(vy, 0)
        }
        guard vy > 0 else { return }

        if let pile = scene.landing(forCharacterAt: x, from: previousY, to: y),
           !isDeparture(pile), pile.owner == nil || spanIndex(for: pile, at: x, slack: 8) != nil {
            land(on: pile, scene: scene, impact: vy)
        } else if y >= scene.standY(on: scene.ground, at: x) {
            land(on: scene.ground, scene: scene, impact: vy)
        }
    }

    /// Right after a jump he must not land back where he took off, such as the rounded corner he left.
    private func isDeparture(_ pile: Pile) -> Bool {
        guard let departure, departure.pile === pile, airTime < 0.8 else { return false }
        return x >= departure.minX - 15 && x <= departure.maxX + 15
    }

    private func updateClimb(_ climb: Climb, _ dt: Float, _ scene: SnowScene) {
        let wall = climb.wall
        guard let frame = scene.frame(of: wall.id), abs(frame.minX - wall.frame.minX) < 1,
              abs(frame.minY - wall.frame.minY) < 1, abs(frame.width - wall.frame.width) < 1,
              abs(frame.height - wall.frame.height) < 1 else {
            fall()
            return
        }
        x = wall.x
        facing = wall.face
        y -= (y > wall.footY - 6 ? Bobert.springSpeed : Bobert.climbSpeed) * dt
        if y <= wall.topY {
            y = wall.topY
            guard let pile = scene.piles[wall.id] else {
                fall()
                return
            }
            departure = nil
            launch(toX: climb.landX, y: scene.standY(on: pile, at: climb.landX))
        }
    }

    /// Jumps in an arc to a point.
    private func launch(toX tx: Float, y ty: Float) {
        let g = Bobert.gravity
        let dx = tx - x
        let dy = ty - y
        let apex = max(0, -dy) + 14 + min(abs(dx) * 0.1, 20)
        vy = -(2 * g * apex).squareRoot()
        let t = (-vy + max(0, vy * vy + 2 * g * dy).squareRoot()) / g
        vx = dx / max(t, 0.1)
        if abs(dx) > 1 { facing = dx > 0 ? 1 : -1 }
        footing = nil
        airTime = 0
        jumpCount += 1
        set(.air)
    }

    // MARK: - On foot

    private func updateOnFoot(_ dt: Float, _ scene: SnowScene, snowing: Bool) {
        switch mode {
        case .land(let duration), .stand(let duration), .rest(let duration):
            if modeTime >= duration { think(scene, snowing: snowing) }
        case .walk(let target, let next):
            walk(toward: target, next: next, dt: dt, scene: scene, snowing: snowing)
        case .dig(let phase):
            dig(phase, scene, snowing: snowing)
        case .sit(let duration, let sleepy):
            if modeTime >= duration { sleepy ? set(.sleep) : think(scene, snowing: snowing) }
        case .sleep:
            if snowing { set(.stand(0.8)) }
        case .windUp(let move):
            if modeTime >= 0.16 { perform(move, scene, snowing: snowing) }
        default:
            break
        }
    }

    private func walk(toward target: Float, next: Next, dt: Float, scene: SnowScene, snowing: Bool) {
        let distance = target - x
        let stride = Bobert.walkSpeed * dt
        if abs(distance) > 0.01 { facing = distance > 0 ? 1 : -1 }
        guard abs(distance) <= stride else {
            offset += facing * stride
            x += facing * stride
            return
        }
        offset += distance
        x = target
        switch next {
        case .think:
            set(.stand(Float.random(in: 0.3...1.2)))
        case .dig(let direction):
            facing = direction
            set(.dig(.scoop))
        case .move(let move):
            guard move.version == movesVersion, movesVersion == spansVersion else {
                think(scene, snowing: snowing)
                return
            }
            facing = move.facing
            set(.windUp(move))
        }
    }

    private func perform(_ move: Move, _ scene: SnowScene, snowing: Bool) {
        guard move.version == spansVersion, move.target < spans.count, let pile = footing,
              let here = spanIndex(for: pile, at: x, slack: 11) else {
            think(scene, snowing: snowing)
            return
        }
        departure = (pile, spans[here].minX, spans[here].maxX)
        facing = move.facing
        switch move.kind {
        case .jump:
            let target = spans[move.target]
            launch(toX: move.landX, y: scene.standY(on: target.pile, at: move.landX))
        case .hop:
            vx = move.facing * Bobert.hopSpeed.x
            vy = Bobert.hopSpeed.y
            footing = nil
            airTime = 0
            jumpCount += 1
            set(.air)
        case .climb:
            guard let wall = move.wall else {
                think(scene, snowing: snowing)
                return
            }
            footing = nil
            climbCount += 1
            set(.climb(Climb(wall: wall, landX: move.landX)))
        }
    }

    // MARK: - Shoveling

    private func dig(_ phase: DigPhase, _ scene: SnowScene, snowing: Bool) {
        guard let pile = footing else { return }
        switch phase {
        case .scoop:
            guard modeTime >= 0.28 else { return }
            loaded = scene.scoop(pile, from: x + facing * 4, to: x + facing * 18, limit: Bobert.shovelful,
                                 leaving: Bobert.digBase)
            if loaded > 0.5 { set(.dig(.lift)) } else { afterToss(scene, snowing: snowing) }
        case .lift:
            guard modeTime >= 0.22 else { return }
            // Up and forward off the shovel; it falls past the front of the window, never back onto it.
            // On the ground it lands further along, so he plows the snow ahead of him.
            let ground = pile.owner == nil
            scene.fling(loaded, x: x + facing * 9 * pixel, y: y - 21 * pixel,
                        vx: facing * (ground ? .random(in: 70...110) : .random(in: 25...60)),
                        vy: -.random(in: 110...160), from: pile)
            loaded = 0
            tossCount += 1
            set(.dig(.toss))
        case .toss:
            if modeTime >= 0.22 { set(.dig(.recover)) }
        case .recover:
            if modeTime >= 0.16 { afterToss(scene, snowing: snowing) }
        }
    }

    private func afterToss(_ scene: SnowScene, snowing: Bool) {
        guard let pile = footing else { return }
        tosses += 1
        scoopsHere += 1
        if tosses >= restAfter {
            tosses = 0
            restAfter = Int.random(in: 8...14)
            set(.rest(Float.random(in: 1.2...2.5)))
            return
        }
        let clearAbove = Bobert.digBase + 0.6
        let near = scene.deepest(on: pile, from: x + facing * 4, to: x + facing * 18)
        if near > clearAbove && scoopsHere < 3 {
            set(.dig(.scoop))
            return
        }
        let stepTo = x + facing * 7
        if near > clearAbove || scene.deepest(on: pile, from: x + facing * 18, to: x + facing * 34) > clearAbove,
           let here = spanIndex(for: pile, at: x, slack: 11),
           stepTo >= spans[here].minX - 8, stepTo <= spans[here].maxX + 8 {
            scoopsHere = 0
            set(.walk(stepTo, .dig(facing)))
            return
        }
        scoopsHere = 0
        think(scene, snowing: snowing)
    }

    /// The nearest drift on a span: where to stand and which way to face.
    private func nearestDrift(in span: Span, _ scene: SnowScene) -> (x: Float, facing: Float)? {
        let pile = span.pile
        let start = span.isGround ? Bobert.groundDigStart : Bobert.digStart
        let lo = max(0, Int((span.minX - 8 - pile.x0) / Pile.columnWidth))
        let hi = min(pile.count - 1, Int((span.maxX + 8 - pile.x0) / Pile.columnWidth))
        guard lo <= hi else { return nil }
        var bestX: Float?
        for c in lo...hi where pile.visible[c] && pile.heights[c] > start {
            let cx = pile.x0 + (Float(c) + 0.5) * Pile.columnWidth
            if bestX == nil || abs(cx - x) < abs(bestX! - x) { bestX = cx }
        }
        guard let drift = bestX else { return nil }
        let direction: Float = abs(drift - x) < 1 ? facing : (drift > x ? 1 : -1)
        let stand = min(max(drift - direction * 9, span.minX), span.maxX)
        return (stand, direction)
    }

    private func work(in span: Span, _ scene: SnowScene) -> Float {
        guard !span.isGround else { return 0 }
        return scene.work(on: span.pile, from: span.minX - 8, to: span.maxX + 8, start: Bobert.digStart,
                          base: Bobert.digBase)
    }

    // MARK: - Deciding what to do

    private func think(_ scene: SnowScene, snowing: Bool) {
        guard let pile = footing, let here = spanIndex(for: pile, at: x, slack: 11) else {
            set(.stand(0.5))
            return
        }
        let onGround = spans[here].isGround
        // On a window, shovel here first. On the ground, getting back up to snowy windows comes first.
        if !onGround, startDigging(in: spans[here], scene) { return }
        refreshMoves(scene)
        if let move = route(from: here, scene) {
            idleTime = 0
            set(.walk(move.fromX, .move(move)))
            return
        }
        if onGround, snowing, !spans.contains(where: { !$0.isGround && work(in: $0, scene) >= Bobert.worthTravelling }),
           startDigging(in: spans[here], scene) {
            return
        }
        wander(here, scene, snowing: snowing)
    }

    private func startDigging(in span: Span, _ scene: SnowScene) -> Bool {
        guard let drift = nearestDrift(in: span, scene) else { return false }
        idleTime = 0
        if abs(drift.x - x) < 0.5 {
            facing = drift.facing
            set(.dig(.scoop))
        } else {
            set(.walk(drift.x, .dig(drift.facing)))
        }
        return true
    }

    /// Nothing to shovel within reach: stroll, look around, hop somewhere new, or sit. With no snow
    /// falling he sits down and falls asleep.
    private func wander(_ here: Int, _ scene: SnowScene, snowing: Bool) {
        idleTime += max(modeTime, 0.5)
        let span = spans[here]
        if !snowing && idleTime > 6 {
            set(.sit(Float.random(in: 2.5...4), sleepy: true))
            return
        }
        // Stuck on the ground with nothing he can climb: walk off the screen and come back from the top.
        if span.isGround && snowing && spans.count > 1
            && (idleTime > 25 || spans.contains { !$0.isGround && work(in: $0, scene) >= Bobert.worthTravelling }) {
            idleTime = 0
            footing = nil
            facing = x < scene.width / 2 ? -1 : 1
            set(.leave)
            return
        }
        let roll = Float.random(in: 0..<1)
        if roll < 0.45 {
            let distance = Float.random(in: 30...140) * (Bool.random() ? 1 : -1)
            let target = min(max(x + distance, span.minX), span.maxX)
            if abs(target - x) > 6 {
                set(.walk(target, .think))
                return
            }
        } else if roll < 0.62 {
            let options = moves.indices.contains(here)
                ? moves[here].filter { !spans[$0.target].isGround && abs($0.fromX - x) < 300 } : []
            if let move = options.randomElement() {
                set(.walk(move.fromX, .move(move)))
                return
            }
        } else if roll < 0.75 {
            set(.sit(Float.random(in: 3...7), sleepy: false))
            return
        }
        if Float.random(in: 0..<1) < 0.4 { facing = -facing }
        set(.stand(Float.random(in: 1.2...3.2)))
    }

    /// The first move on the quickest way to the nearest span with snow worth shoveling.
    private func route(from start: Int, _ scene: SnowScene) -> Move? {
        let n = spans.count
        guard start < n, moves.count == n else { return nil }
        var cost = [Float](repeating: .infinity, count: n)
        var arrival = [Float](repeating: 0, count: n)
        var first = [Move?](repeating: nil, count: n)
        var done = [Bool](repeating: false, count: n)
        cost[start] = 0
        arrival[start] = x
        for _ in 0..<n {
            var u = -1
            var lowest = Float.infinity
            for i in 0..<n where !done[i] && cost[i] < lowest {
                lowest = cost[i]
                u = i
            }
            guard u >= 0 else { break }
            done[u] = true
            if u != start, let move = first[u], work(in: spans[u], scene) >= Bobert.worthTravelling {
                return move
            }
            for move in moves[u] where !done[move.target] {
                let total = cost[u] + abs(arrival[u] - move.fromX) / Bobert.walkSpeed + moveCost(move)
                if total < cost[move.target] {
                    cost[move.target] = total
                    arrival[move.target] = move.landX
                    first[move.target] = u == start ? move : first[u]
                }
            }
        }
        return nil
    }

    private func moveCost(_ move: Move) -> Float {
        switch move.kind {
        case .jump, .hop: return 1.5
        case .climb:
            guard let wall = move.wall else { return 5 }
            return 2 + max(0, wall.footY - wall.topY) / Bobert.climbSpeed
        }
    }

    // MARK: - Ways between spans

    private func refreshMoves(_ scene: SnowScene) {
        guard movesVersion != spansVersion else { return }
        movesVersion = spansVersion
        moves = spans.indices.map { movesFrom($0, scene) }
    }

    private func movesFrom(_ index: Int, _ scene: SnowScene) -> [Move] {
        let span = spans[index]
        var result: [Move] = []
        let version = spansVersion

        if !span.isGround {
            for end: Float in [-1, 1] {
                let xEnd = end > 0 ? span.maxX : span.minX
                let yEnd = scene.standY(on: span.pile, at: xEnd)
                var hop: (target: Int, y: Float, landX: Float)?
                for (other, target) in spans.enumerated() where other != index {
                    // Hop off the end and fall: keep only the highest span he would come down on.
                    let drop = scene.standY(on: target.pile, at: xEnd + end * 20) - yEnd
                    if drop > 8 {
                        let speed = Bobert.hopSpeed
                        let time = (-speed.y + (speed.y * speed.y + 2 * Bobert.gravity * drop).squareRoot())
                            / Bobert.gravity
                        let landX = xEnd + end * speed.x * time
                        let landY = scene.standY(on: target.pile, at: landX)
                        if landX >= target.minX - 6, landX <= target.maxX + 6, landY > yEnd + 8,
                           hop == nil || landY < hop!.y {
                            hop = (other, landY, landX)
                        }
                    }
                    // Jump across a gap to the near end of a span beyond this one.
                    let beyond = end > 0 ? target.minX > xEnd + 4 : target.maxX < xEnd - 4
                    if beyond {
                        let landX = end > 0 ? min(target.minX + 8, target.maxX) : max(target.maxX - 8, target.minX)
                        let gap = abs(landX - xEnd)
                        let rise = yEnd - scene.standY(on: target.pile, at: landX)
                        if gap <= Bobert.maxJumpAcross, rise <= Bobert.maxJumpUp, rise >= -260, !target.isGround {
                            result.append(Move(kind: .jump, fromX: xEnd, facing: end, target: other, landX: landX,
                                               wall: nil, version: version))
                        }
                    }
                }
                if let hop {
                    result.append(Move(kind: .hop, fromX: xEnd, facing: end, target: hop.target, landX: hop.landX,
                                       wall: nil, version: version))
                }
            }
        }

        // Jump straight up onto a span just above that overlaps this one.
        for (other, target) in spans.enumerated() where other != index && !target.isGround {
            let lo = max(span.minX, target.minX) + 6
            let hi = min(span.maxX, target.maxX) - 6
            guard hi >= lo else { continue }
            let fromX = min(max(x, lo), hi)
            let rise = scene.standY(on: span.pile, at: fromX) - scene.standY(on: target.pile, at: fromX)
            guard rise >= 12, rise <= Bobert.maxJumpUp else { continue }
            let direction: Float = fromX + 10 <= hi + 6 ? 1 : -1
            result.append(Move(kind: .jump, fromX: fromX, facing: direction, target: other,
                               landX: fromX + direction * 10, wall: nil, version: version))
        }

        result += climbs(from: index, scene)
        return result
    }

    /// Climbing up the visible side of a taller window, then over its rounded corner onto its top.
    private func climbs(from index: Int, _ scene: SnowScene) -> [Move] {
        let span = spans[index]
        var result: [Move] = []
        for (windowIndex, window) in scene.windowFrames.enumerated() {
            guard window.id != span.pile.owner, scene.piles[window.id] != nil else { continue }
            let frame = window.frame
            for side: Float in [-1, 1] {
                let targetIndex = spans.indices.filter {
                    spans[$0].pile.owner == window.id && (side < 0 ? spans[$0].leftEnd : spans[$0].rightEnd) == .corner
                }.min { side < 0 ? spans[$0].minX < spans[$1].minX : spans[$0].maxX > spans[$1].maxX }
                guard let targetIndex else { continue }
                let target = spans[targetIndex]
                let wallX = Float(side < 0 ? frame.minX : frame.maxX)
                let face: Float = side < 0 ? 1 : -1
                let hangX = wallX - face * 6 * pixel
                guard hangX >= span.minX - 10, hangX <= span.maxX + 10, hangX > 6, hangX < scene.width - 6,
                      span.isGround || scene.isVisible(span.pile, at: hangX) else { continue }
                let startY = scene.standY(on: span.pile, at: hangX)
                let topY = Float(frame.minY) + Pile.cornerRadius
                let footY = Float(frame.maxY)
                guard footY >= startY - 80, topY <= startY - 30, startY - topY <= Bobert.maxClimb else { continue }
                // The side he climbs must not be hidden behind any window in front of this one.
                let strip = CGRect(x: CGFloat(min(wallX, hangX) - 1), y: frame.minY,
                                   width: CGFloat(abs(wallX - hangX) + 2),
                                   height: CGFloat(min(footY, startY)) - frame.minY)
                guard strip.height > 0,
                      !scene.windowFrames[..<windowIndex].contains(where: { $0.frame.intersects(strip) })
                else { continue }
                let landX = side < 0 ? target.minX + 2 : target.maxX - 2
                let wall = Wall(id: window.id, frame: frame, x: hangX, face: face, topY: topY, footY: footY)
                result.append(Move(kind: .climb, fromX: hangX, facing: face, target: targetIndex, landX: landX,
                                   wall: wall, version: spansVersion))
            }
        }
        return result
    }

    // MARK: - Mouse

    /// True if a scene point is on one of his drawn pixels, with a little tolerance.
    func contains(x px: Float, y py: Float) -> Bool {
        guard let drawing = lastDrawing else { return false }
        for dx: Float in [0, -pixel, pixel] {
            for dy: Float in [0, -pixel, pixel] where drawing.contains(x: px + dx, y: py + dy) { return true }
        }
        return false
    }

    func grab(x px: Float, y py: Float, time: Double) {
        carryOffset = [x - px, y - py]
        footing = nil
        departure = nil
        dragSamples = [(time, px, py)]
        set(.carried)
    }

    func drag(x px: Float, y py: Float, time: Double, scene: SnowScene) {
        guard isCarried else { return }
        x = min(max(px + carryOffset.x, 4), scene.width - 4)
        y = min(max(py + carryOffset.y, height * 0.6), scene.height)
        dragSamples.append((time, px, py))
        while dragSamples.count > 2, let first = dragSamples.first, time - first.t > 0.1 {
            dragSamples.removeFirst()
        }
    }

    /// Lets go: he flies off with the mouse's speed, or lands right away on an edge just above his feet.
    func release(time: Double, scene: SnowScene) {
        guard isCarried else { return }
        vx = 0
        vy = 0
        if let first = dragSamples.first, let last = dragSamples.last, last.t - first.t > 0.01,
           time - last.t < 0.06 {
            let span = Float(last.t - first.t)
            vx = (last.x - first.x) / span
            vy = (last.y - first.y) / span
            let speed = (vx * vx + vy * vy).squareRoot()
            if speed > 1300 {
                vx *= 1300 / speed
                vy *= 1300 / speed
            }
        }
        if abs(vx) > 30 { facing = vx > 0 ? 1 : -1 }
        dragSamples.removeAll()
        departure = nil
        airTime = 0
        refreshSpans(scene)
        if abs(vx) + abs(vy) < 200, let pile = scene.landing(forCharacterAt: x, from: y - 14, to: y + 1),
           pile.owner == nil || spanIndex(for: pile, at: x, slack: 8) != nil {
            land(on: pile, scene: scene, impact: 0)
        } else {
            set(.air)
        }
    }

    #if DEVTOOLS
    // MARK: - Checks

    /// For the preview tool's fuzz test: what is wrong with his position, or nil.
    func consistencyProblem(_ scene: SnowScene) -> String? {
        guard x.isFinite, y.isFinite else { return "position is not finite" }
        switch mode {
        case .leave, .away:
            return y >= 0 && y <= scene.height + 1 ? nil : "off screen at \(x), \(y)"
        default:
            break
        }
        guard x >= 0, x <= scene.width, y >= 0, y <= scene.height + 1 else { return "off screen at \(x), \(y)" }
        switch mode {
        case .leave, .away, .air, .carried, .climb:
            return nil
        default:
            guard let pile = footing else { return "on foot with nothing underneath" }
            guard scene.pile(owner: pile.owner) === pile else { return "standing on snow that is gone" }
            guard scene.isVisible(pile, at: x) else { return "standing on a hidden part of an edge" }
            let gap = y - scene.standY(on: pile, at: x)
            return abs(gap) > 7 ? "feet \(gap) points off the snow" : nil
        }
    }
    #endif

    // MARK: - Drawing

    private func pose() -> Pose {
        switch mode {
        case .air:
            return airTime > 0.35 && vy > 150 ? Poses.fall(Int(clock * 10)) : Poses.air
        case .land, .windUp:
            return Poses.crouch
        case .stand, .rest:
            return Poses.idle
        case .walk:
            return Poses.walk(Int(clock * 8))
        case .dig(let phase):
            switch phase {
            case .scoop: return Poses.dig
            case .lift: return Poses.lift(loaded: loaded > 0.5)
            case .toss: return Poses.toss
            case .recover: return Poses.walk(0)
            }
        case .sit:
            return Poses.sit(asleep: false)
        case .sleep:
            return Poses.sit(asleep: true)
        case .climb(let climb):
            return y > climb.wall.footY - 6 ? Poses.air : Poses.climb(Int(clock * 5))
        case .carried:
            return Poses.kick(Int(clock * 7))
        case .leave, .away:
            return Poses.walk(Int(clock * 14))
        }
    }

    /// What to draw this frame, or nil while he is away.
    func drawing() -> SpriteDrawing? {
        if case .away = mode {
            lastDrawing = nil
            return nil
        }
        canvas.draw(pose())
        var drawing = SpriteDrawing(canvas: canvas, feetX: x, feetY: y, facing: facing, pixel: pixel, scale: scale)
        if isAsleep {
            for k in 0..<3 {
                let phase = (clock * 0.45 + Float(k) / 3).truncatingRemainder(dividingBy: 1)
                drawing.sleepZs.append(SpriteDrawing.Z(
                    x: drawing.x + facing * (5 + phase * 6) * pixel - (facing < 0 ? 3 * pixel : 0),
                    y: drawing.y - (22 + phase * 12) * pixel, big: k == 0,
                    alpha: sin(phase * .pi)))
            }
        }
        lastDrawing = drawing
        return drawing
    }
}
