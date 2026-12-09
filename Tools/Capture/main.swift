// Development tool: captures only the windows of the given process ids, composited in their real
// stacking order over a plain background, and writes a PNG. Nothing else on screen is captured.
// Usage: capture <output.png> <pid> [<pid> ...]
import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("usage: capture <output.png> <pid> [<pid> ...]")
    exit(1)
}
let output = URL(fileURLWithPath: arguments[1])
let pids = Set(arguments.dropFirst(2).compactMap { Int32($0) })

do {
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first
    else { throw CocoaError(.featureUnsupported) }
    let windows = content.windows.filter { pids.contains($0.owningApplication?.processID ?? -1) }
    let filter: SCContentFilter
    if ProcessInfo.processInfo.environment["CAPTURE_AS_DISPLAY"] == "1" {
        // Whole-display capture limited to these apps: the path screen sharing uses.
        let apps = content.applications.filter { pids.contains($0.processID) }
        print("capturing display, limited to \(apps.count) apps")
        filter = SCContentFilter(display: display, including: apps, exceptingWindows: [])
    } else {
        print("capturing \(windows.count) windows")
        filter = SCContentFilter(display: display, including: windows)
    }
    let config = SCStreamConfiguration()
    config.width = display.width * 2
    config.height = display.height * 2
    config.showsCursor = false
    // The configuration does not retain this color, so keep it alive until the capture finishes.
    let background = CGColor(red: 0.18, green: 0.22, blue: 0.36, alpha: 1)
    config.backgroundColor = background
    let image: CGImage = try await withCheckedThrowingContinuation { continuation in
        SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, error in
            if let image {
                continuation.resume(returning: image)
            } else {
                continuation.resume(throwing: error ?? CocoaError(.featureUnsupported))
            }
        }
    }
    withExtendedLifetime(background) {}
    guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    print("wrote \(output.path)")
} catch {
    print("capture failed: \(error)")
    exit(1)
}
