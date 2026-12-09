import AppKit
import ServiceManagement

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = Settings.shared
    private let options: LaunchOptions
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private var context: MetalContext?
    private var overlays: [Overlay] = []
    private var statusItem: NSStatusItem?
    private var pollTimer: Timer?
    private var statsTimer: Timer?
    private var pendingRebuild: DispatchWorkItem?

    private var lastWindows: [TrackedWindow] = []
    private var lastPoll: CFTimeInterval = 0
    private var fastPollUntil: CFTimeInterval = 0
    private var spaceChangedAt: CFTimeInterval = -100
    private var lastPowerCheck: CFTimeInterval = -100
    private var suspended = false

    init(options: LaunchOptions) {
        self.options = options
        super.init()
    }

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        if anotherInstanceIsRunning() {
            NSApp.terminate(nil)
            return
        }
        guard let context = MetalContext() else {
            NSApp.terminate(nil)
            return
        }
        self.context = context
        #if DEVTOOLS
        Overlay.debugLog = options.debug
        #endif

        setUpStatusItem()
        rebuildOverlays()
        observeSystem()

        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.poll() }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer

        #if DEVTOOLS
        if options.debug {
            let stats = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.printStats() }
            RunLoop.main.add(stats, forMode: .common)
            statsTimer = stats
        }
        if let seconds = options.quitAfter {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { NSApp.terminate(nil) }
        }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        statsTimer?.invalidate()
        overlays.forEach { $0.close() }
    }

    private func anotherInstanceIsRunning() -> Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains { $0.processIdentifier != ownPID }
    }

    // MARK: - Overlays

    private func rebuildOverlays() {
        guard let context else { return }
        overlays.forEach { $0.close() }
        overlays = NSScreen.screens.map { Overlay(screen: $0, context: context) }
        applyWindowSettings()
        applyFrameRate()
        let config = settings.snowConfig
        overlays.forEach {
            $0.config = config
            $0.setSuspended(suspended)
            $0.show()
        }
        // Bobert lives on the main screen, the one with the menu bar.
        overlays.first?.setBobertShown(settings.showBobert)
        lastWindows = []
        poll(force: true)
        #if DEVTOOLS
        if options.debug {
            for overlay in overlays {
                print("[snowdrift] overlay frame=\(overlay.screenRect) windowOpaque=\(overlay.window.isOpaque) layerOpaque=\(overlay.view.layer?.isOpaque ?? true) clickThrough=\(overlay.window.ignoresMouseEvents) hiddenFromCapture=\(overlay.window.sharingType == .none) level=\(overlay.window.level.rawValue)")
            }
        }
        #endif
    }

    private func applyWindowSettings() {
        for overlay in overlays {
            overlay.setHiddenFromCapture(settings.hideFromCapture)
            overlay.setShowsOverFullScreen(settings.showOnFullScreen)
        }
    }

    private func applyConfig() {
        let config = settings.snowConfig
        for overlay in overlays {
            overlay.config = config
            if config.snowing { overlay.wake() }
        }
        poll(force: true)
    }

    private func applyFrameRate() {
        let saving = Power.onBattery || ProcessInfo.processInfo.isLowPowerModeEnabled
        let fps = saving ? 30 : 60
        for overlay in overlays where overlay.view.preferredFramesPerSecond != fps {
            overlay.view.preferredFramesPerSecond = fps
        }
    }

    // MARK: - Window polling

    /// Reads the window list 10 times a second, or 30 while windows are moving.
    private func poll(force: Bool = false) {
        guard !suspended else { return }
        let now = CACurrentMediaTime()
        if now - lastPowerCheck > 15 {
            lastPowerCheck = now
            applyFrameRate()
        }
        let drawing = overlays.contains(where: { $0.isActive })
        guard force || drawing || overlays.contains(where: { $0.watchesWindows }) else { return }
        // While windows move, check 30 times a second. Otherwise 10, or 4 with only a sleeping Bobert to
        // look after.
        let interval = now < fastPollUntil ? 1.0 / 30 : (drawing ? 1.0 / 10 : 0.25)
        guard force || now - lastPoll >= interval - 0.004 else { return }
        lastPoll = now

        let windows = WindowTracker.visibleWindows(excluding: ownPID)
        guard force || windows != lastWindows else { return }
        lastWindows = windows
        fastPollUntil = now + 0.8
        let quiet = now - spaceChangedAt < 1.2
        for overlay in overlays {
            overlay.scene.updateWindows(windows, screenRect: overlay.screenRect, quiet: quiet)
            if overlay.bobert != nil { overlay.wake() }
        }
    }

    // MARK: - System events

    private func observeSystem() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(screensChanged),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(powerStateChanged),
                           name: .NSProcessInfoPowerStateDidChange, object: nil)

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(spaceChanged),
                              name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(suspend),
                              name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(resume),
                              name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(suspend),
                              name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(resume),
                              name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
    }

    @objc private func screensChanged(_ note: Notification) {
        pendingRebuild?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rebuildOverlays() }
        pendingRebuild = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    @objc private func powerStateChanged(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in self?.applyFrameRate() }
    }

    @objc private func spaceChanged(_ note: Notification) {
        spaceChangedAt = CACurrentMediaTime()
    }

    @objc private func suspend(_ note: Notification) {
        suspended = true
        overlays.forEach { $0.setSuspended(true) }
    }

    @objc private func resume(_ note: Notification) {
        suspended = false
        overlays.forEach { $0.setSuspended(false) }
        poll(force: true)
    }

    // MARK: - Menu

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "Snowdrift") {
            image.isTemplate = true
            item.button?.image = image
        } else {
            item.button?.title = "*"
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let about = NSMenuItem(title: "About Snowdrift", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        menu.addItem(.separator())
        menu.addItem(toggle("Let It Snow", #selector(toggleSnowing), settings.snowing))

        let amount = NSMenuItem(title: "Snowfall", action: nil, keyEquivalent: "")
        let amountMenu = NSMenu()
        for level in Intensity.allCases {
            let item = NSMenuItem(title: level.title, action: #selector(chooseIntensity(_:)), keyEquivalent: "")
            item.target = self
            item.tag = level.rawValue
            item.state = settings.intensity == level ? .on : .off
            amountMenu.addItem(item)
        }
        amount.submenu = amountMenu
        menu.addItem(amount)
        menu.addItem(toggle("Snow Along the Bottom", #selector(toggleGround), settings.groundSnow))
        menu.addItem(toggle("Bobert the Shoveler", #selector(toggleBobert), settings.showBobert))

        menu.addItem(.separator())
        menu.addItem(toggle("Hide from Screenshots", #selector(toggleHideFromCapture), settings.hideFromCapture))
        menu.addItem(toggle("Show Over Full-Screen Apps", #selector(toggleFullScreen), settings.showOnFullScreen))

        menu.addItem(.separator())
        let shake = NSMenuItem(title: "Shake Off All Snow", action: #selector(shakeOffAll), keyEquivalent: "")
        shake.target = self
        menu.addItem(shake)

        menu.addItem(.separator())
        menu.addItem(openAtLoginItem())
        let quit = NSMenuItem(title: "Quit Snowdrift", action: #selector(NSApplication.terminate(_:)),
                              keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
    }

    private func toggle(_ title: String, _ action: Selector, _ on: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = on ? .on : .off
        return item
    }

    // MARK: - About and Open at Login

    @objc private func showAbout() {
        NSApp.activate()
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        let credits = NSAttributedString(
            string: "Snow that settles on your windows, and Bobert, who shovels it.\n"
                + "No network access, no tracking, no permissions needed.",
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                         .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: centered])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    /// Login items point at the app where it is, so this only works for the copy in Applications.
    private var isInApplications: Bool {
        Bundle.main.bundleURL.resolvingSymlinksInPath().path.hasPrefix("/Applications/")
    }

    /// Shows what macOS reports right now, so the tick is never out of date.
    private func openAtLoginItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Open at Login", action: nil, keyEquivalent: "")
        guard isInApplications else {
            item.toolTip = "Available once Snowdrift is in the Applications folder."
            return item
        }
        item.action = #selector(toggleOpenAtLogin)
        item.target = self
        switch SMAppService.mainApp.status {
        case .enabled:
            item.state = .on
        case .requiresApproval:
            item.state = .mixed
            item.title = "Open at Login (Approve in System Settings)"
        default:
            item.state = .off
        }
        return item
    }

    @objc private func toggleOpenAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled, .requiresApproval:
                try service.unregister()
            default:
                try service.register()
            }
        } catch {
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = "Snowdrift could not change Open at Login."
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return
        }
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    // MARK: - Settings

    @objc private func toggleSnowing() {
        settings.snowing.toggle()
        applyConfig()
    }

    @objc private func chooseIntensity(_ sender: NSMenuItem) {
        settings.intensity = Intensity(rawValue: sender.tag) ?? .medium
        applyConfig()
    }

    @objc private func toggleGround() {
        settings.groundSnow.toggle()
        applyConfig()
    }

    @objc private func toggleBobert() {
        settings.showBobert.toggle()
        overlays.first?.setBobertShown(settings.showBobert)
    }

    @objc private func toggleHideFromCapture() {
        settings.hideFromCapture.toggle()
        applyWindowSettings()
    }

    @objc private func toggleFullScreen() {
        settings.showOnFullScreen.toggle()
        applyWindowSettings()
    }

    @objc private func shakeOffAll() {
        for overlay in overlays {
            overlay.scene.shakeOffAll()
            overlay.wake()
        }
    }

    #if DEVTOOLS
    // MARK: - Debug

    private func printStats() {
        for (index, overlay) in overlays.enumerated() {
            let s = overlay.scene.stats()
            let paused = [overlay.isIdle ? "idle" : nil, overlay.isSuspended ? "suspended" : nil,
                          overlay.isOccluded ? "occluded" : nil].compactMap { $0 }.joined(separator: "+")
            print(String(format: "[snowdrift] screen=%d windows=%d piles=%d visibleColumns=%d flakes=%d clumps=%d dormant=%d snowOnWindows=%.0f snowOnGround=%.0f fps=%d drawing=%@ battery=%@",
                         index, lastWindows.count, s.piles, s.visibleColumns, s.flakes, s.clumps, s.dormant,
                         s.windowSnow, s.groundSnow, overlay.takeFrameCount(),
                         paused.isEmpty ? "yes" : "paused(\(paused))", Power.onBattery ? "yes" : "no"))
            for line in s.pileLines.prefix(6) { print("  pile \(line)") }
            if let bobert = overlay.bobert {
                print(String(format: "  bobert %@ at x=%.0f y=%.0f on=%@ tosses=%d jumps=%d climbs=%d watchdog=%d",
                             bobert.activity, bobert.x, bobert.y,
                             bobert.standingOnWindow.map { _ in "window" } ?? (bobert.isCarried ? "cursor" : "ground/air"),
                             bobert.tossCount, bobert.jumpCount, bobert.climbCount, bobert.watchdogTrips))
            }
        }
    }
    #endif
}
