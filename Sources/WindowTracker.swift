import AppKit
import IOKit.ps

/// A normal app window on the current Space.
struct TrackedWindow: Equatable {
    let id: CGWindowID
    /// Global coordinates with the origin at the top-left of the main display, y growing downward.
    let frame: CGRect
}

enum WindowTracker {
    /// Visible normal windows, front to back.
    ///
    /// Reads only each window's number, layer, owning process id, opacity and bounds. Window titles
    /// and contents are never read, and the sandbox would not hand them over anyway.
    static func visibleWindows(excluding ownPID: pid_t) -> [TrackedWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var windows: [TrackedWindow] = []
        windows.reserveCapacity(list.count)
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let owner = info[kCGWindowOwnerPID as String] as? Int32, owner != ownPID,
                  let number = info[kCGWindowNumber as String] as? UInt32,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { continue }
            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1
            // Skip invisible helper windows and slivers; they would hide real window edges.
            guard alpha > 0.05, frame.width >= 60, frame.height >= 40 else { continue }
            windows.append(TrackedWindow(id: number, frame: frame))
        }
        return windows
    }
}

enum Power {
    static var onBattery: Bool {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(blob)?.takeUnretainedValue()
        else { return false }
        return (source as String) == kIOPSBatteryPowerValue
    }
}
