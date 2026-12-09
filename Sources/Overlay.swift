import AppKit
import MetalKit

/// A borderless, transparent, click-through window that never takes focus.
final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// A small window that sits exactly over Bobert so he can be picked up. It never takes focus and never
/// activates Snowdrift, so the app being used stays in front. It draws only a faint copy of his shape,
/// so clicks next to him fall through to whatever is underneath.
final class GrabPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class GrabView: NSView {
    var onDown: ((NSPoint) -> Void)?
    var onDrag: ((NSPoint) -> Void)?
    var onUp: ((NSPoint) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onDown?(NSEvent.mouseLocation) }
    override func mouseDragged(with event: NSEvent) { onDrag?(NSEvent.mouseLocation) }
    override func mouseUp(with event: NSEvent) { onUp?(NSEvent.mouseLocation) }
}

/// The snow for one screen: its overlay window, Metal view, and simulation.
final class Overlay: NSObject, MTKViewDelegate {
    #if DEVTOOLS
    /// Set by --debug: log mouse presses on Bobert (positions only).
    static var debugLog = false
    #endif
    let window: OverlayWindow
    let view: MTKView
    let scene: SnowScene
    /// This screen in global top-left coordinates, the same space as the window list.
    let screenRect: CGRect
    var config = SnowConfig()

    private let renderer: SnowRenderer
    private let scale: Float
    private let screenFrame: CGRect
    private(set) var bobert: Bobert?
    private var grabPanel: GrabPanel?
    private var grabView: GrabView?
    private var maskKey: [UInt8] = []
    private var buttonUpSince: CFTimeInterval?
    private var hiddenFromCapture = false
    private var showsOverFullScreen = true
    private var lastFrameTime: CFTimeInterval = 0
    private var frameCount = 0
    private(set) var isIdle = false
    private(set) var isSuspended = false
    private(set) var isOccluded = false

    var isActive: Bool { !isIdle && !isSuspended && !isOccluded }
    /// Bobert can be disturbed by windows moving even while nothing is being drawn.
    var watchesWindows: Bool { bobert != nil && !isSuspended && !isOccluded }

    init(screen: NSScreen, context: MetalContext) {
        let frame = screen.frame
        screenRect = Overlay.globalRect(for: screen)
        screenFrame = frame
        scale = Float(screen.backingScaleFactor)

        window = OverlayWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.setFrame(frame, display: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .statusBar
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.isExcludedFromWindowsMenu = true

        view = MTKView(frame: NSRect(origin: .zero, size: frame.size), device: context.device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.framebufferOnly = true
        view.autoresizingMask = [.width, .height]
        view.preferredFramesPerSecond = 60
        view.layer?.isOpaque = false

        let menuBarHeight = Float(max(0, frame.maxY - screen.visibleFrame.maxY))
        scene = SnowScene(width: Float(frame.width), height: Float(frame.height), menuBarHeight: menuBarHeight)
        renderer = SnowRenderer(context: context)
        super.init()

        view.delegate = self
        window.contentView = view
        view.layer?.isOpaque = false
        NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged),
                                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
    }

    static func globalRect(for screen: NSScreen) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let frame = screen.frame
        return CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    func show() {
        window.orderFrontRegardless()
    }

    func close() {
        setBobertShown(false)
        NotificationCenter.default.removeObserver(self)
        view.isPaused = true
        view.delegate = nil
        window.orderOut(nil)
        window.close()
    }

    func setHiddenFromCapture(_ hidden: Bool) {
        hiddenFromCapture = hidden
        window.sharingType = hidden ? .none : .readOnly
        grabPanel?.sharingType = window.sharingType
    }

    func setShowsOverFullScreen(_ shows: Bool) {
        showsOverFullScreen = shows
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if shows { behavior.insert(.fullScreenAuxiliary) }
        window.collectionBehavior = behavior
        grabPanel?.collectionBehavior = behavior
    }

    // MARK: - Bobert

    func setBobertShown(_ shown: Bool) {
        if shown, bobert == nil {
            bobert = Bobert(scale: scale)
            makeGrabPanel()
            wake()
        } else if !shown, bobert != nil {
            bobert = nil
            grabPanel?.orderOut(nil)
            grabPanel?.close()
            grabPanel = nil
            grabView = nil
            maskKey = []
        }
    }

    private func makeGrabPanel() {
        let panel = GrabPanel(contentRect: NSRect(x: screenFrame.midX, y: screenFrame.midY, width: 1, height: 1),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        let view = GrabView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        view.wantsLayer = true
        view.layer?.contentsGravity = .resize
        view.layer?.magnificationFilter = .nearest
        view.onDown = { [weak self] point in self?.mouseDown(at: point) }
        view.onDrag = { [weak self] point in self?.mouseDragged(to: point) }
        view.onUp = { [weak self] point in self?.mouseUp(at: point) }
        panel.contentView = view
        grabPanel = panel
        grabView = view
        setHiddenFromCapture(hiddenFromCapture)
        setShowsOverFullScreen(showsOverFullScreen)
        panel.orderFrontRegardless()
    }

    /// Converts a global Cocoa point (bottom-left origin) to this scene's coordinates.
    private func scenePoint(_ point: NSPoint) -> (x: Float, y: Float) {
        (Float(point.x - screenFrame.minX), Float(screenFrame.maxY - point.y))
    }

    private func mouseDown(at point: NSPoint) {
        guard let bobert else { return }
        let p = scenePoint(point)
        guard bobert.contains(x: p.x, y: p.y) else {
            #if DEVTOOLS
            if Overlay.debugLog { print(String(format: "[snowdrift] press at %.0f,%.0f missed Bobert", p.x, p.y)) }
            #endif
            return
        }
        wake()
        bobert.grab(x: p.x, y: p.y, time: CACurrentMediaTime())
        #if DEVTOOLS
        if Overlay.debugLog {
            print(String(format: "[snowdrift] picked up Bobert at %.0f,%.0f; Snowdrift active=%@",
                         p.x, p.y, NSApp.isActive ? "yes" : "no"))
        }
        #endif
    }

    private func mouseDragged(to point: NSPoint) {
        let p = scenePoint(point)
        bobert?.drag(x: p.x, y: p.y, time: CACurrentMediaTime(), scene: scene)
    }

    private func mouseUp(at point: NSPoint) {
        guard let bobert, bobert.isCarried else { return }
        let p = scenePoint(point)
        bobert.drag(x: p.x, y: p.y, time: CACurrentMediaTime(), scene: scene)
        bobert.release(time: CACurrentMediaTime(), scene: scene)
        wake()
        #if DEVTOOLS
        if Overlay.debugLog {
            print(String(format: "[snowdrift] let go of Bobert at %.0f,%.0f; now %@; Snowdrift active=%@",
                         p.x, p.y, bobert.activity, NSApp.isActive ? "yes" : "no"))
        }
        #endif
    }

    /// Moves the grab panel over Bobert and gives it his current shape.
    private func placeGrabPanel(_ drawing: SpriteDrawing) {
        guard let panel = grabPanel, let view = grabView, let bounds = drawing.bounds else { return }
        let frame = NSRect(x: screenFrame.minX + bounds.minX, y: screenFrame.maxY - bounds.maxY,
                           width: bounds.width, height: bounds.height)
        if !NSEqualRects(panel.frame, frame) { panel.setFrame(frame, display: false) }
        if !panel.isVisible { panel.orderFrontRegardless() }

        var key = drawing.canvas.pixels.map { $0.rawValue }
        key.append(drawing.facing > 0 ? 1 : 0)
        guard key != maskKey else { return }
        maskKey = key
        view.layer?.contents = Overlay.mask(for: drawing, bounds: bounds, scale: CGFloat(scale))
    }

    /// His silhouette at an alpha too low to see, but enough for clicks to land on it.
    private static func mask(for drawing: SpriteDrawing, bounds: CGRect, scale: CGFloat) -> CGImage? {
        let width = max(1, Int((bounds.width * scale).rounded()))
        let height = max(1, Int((bounds.height * scale).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 2.0 / 255))
        let canvas = drawing.canvas
        let (minX, minY, maxX, maxY) = canvas.filled
        for row in minY...maxY {
            for col in minX...maxX where canvas.pixels[row * SpriteCanvas.width + col] != .none {
                let r = drawing.rect(row: row, from: col, to: col)
                // Scene y grows down; the bitmap's y grows up.
                let x0 = (CGFloat(r.x0) - bounds.minX) * scale
                let y0 = (bounds.maxY - CGFloat(r.y1)) * scale
                context.fill(CGRect(x: x0, y: y0, width: CGFloat(r.x1 - r.x0) * scale,
                                    height: CGFloat(r.y1 - r.y0) * scale))
            }
        }
        return context.makeImage()
    }

    /// Restarts drawing after the scene went idle.
    func wake() {
        guard isIdle else { return }
        isIdle = false
        updatePaused()
    }

    func setSuspended(_ suspended: Bool) {
        isSuspended = suspended
        updatePaused()
    }

    func takeFrameCount() -> Int {
        defer { frameCount = 0 }
        return frameCount
    }

    @objc private func occlusionChanged(_ note: Notification) {
        isOccluded = !window.occlusionState.contains(.visible)
        updatePaused()
    }

    private func updatePaused() {
        let paused = isIdle || isSuspended || isOccluded
        if view.isPaused != paused {
            lastFrameTime = 0
            view.isPaused = paused
        }
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = lastFrameTime > 0 ? now - lastFrameTime : 1.0 / 60
        lastFrameTime = now
        frameCount += 1
        scene.step(dt: dt, config: config)
        var sprites: [SpriteDrawing] = []
        if let bobert {
            // A missed mouse-up must not leave him stuck to the cursor. The real one normally arrives
            // within a frame or two, so wait a little before letting go on our own.
            if bobert.isCarried, NSEvent.pressedMouseButtons & 1 == 0 {
                let since = buttonUpSince ?? now
                buttonUpSince = since
                if now - since > 0.2 { bobert.release(time: now, scene: scene) }
            } else {
                buttonUpSince = nil
            }
            bobert.step(dt: dt, scene: scene, snowing: config.snowing)
            if let drawing = bobert.drawing() {
                sprites.append(drawing)
                placeGrabPanel(drawing)
            } else if grabPanel?.isVisible == true {
                grabPanel?.orderOut(nil)
            }
        }
        renderer.draw(scene, sprites: sprites, in: view)
        // Nothing left to animate: stop drawing until snow is turned back on, a window moves, or Bobert
        // is picked up.
        if !config.snowing && scene.isEmpty && (bobert?.isAsleep ?? true) {
            isIdle = true
            updatePaused()
        }
    }
}
