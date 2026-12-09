// Development tool: shows three plain windows for a live test (one with a toolbar, which macOS draws
// with rounder corners), moves one after 10 seconds, closes another after 16, and quits after 22.
// Build and run with Tools/livetest.sh.
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.regular)

func makeWindow(_ title: String, _ rect: NSRect, toolbar: Bool = false) -> NSWindow {
    let window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
    window.title = title
    window.isReleasedWhenClosed = false
    if toolbar {
        window.toolbar = NSToolbar(identifier: "test")
        window.toolbarStyle = .unified
    }
    window.makeKeyAndOrderFront(nil)
    return window
}

// Cocoa coordinates: origin at the bottom-left of the main display.
let first = makeWindow("Snowdrift test A", NSRect(x: 200, y: 360, width: 520, height: 300))
let second = makeWindow("Snowdrift test B", NSRect(x: 820, y: 300, width: 480, height: 260))
let third = makeWindow("Snowdrift test C", NSRect(x: 520, y: 80, width: 560, height: 180), toolbar: true)
app.activate(ignoringOtherApps: true)

DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
    print("moving test A")
    first.setFrameOrigin(NSPoint(x: 260, y: 300))
}
DispatchQueue.main.asyncAfter(deadline: .now() + 16) {
    print("closing test B")
    second.close()
}
DispatchQueue.main.asyncAfter(deadline: .now() + 22) {
    app.terminate(nil)
}
_ = third
app.run()
