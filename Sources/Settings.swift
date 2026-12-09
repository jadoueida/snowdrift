import Foundation

enum Intensity: Int, CaseIterable {
    case light = 0, medium = 1, heavy = 2

    var title: String {
        switch self {
        case .light: return "Light"
        case .medium: return "Medium"
        case .heavy: return "Heavy"
        }
    }

    /// Falling flakes per square point of screen.
    var density: Float {
        switch self {
        case .light: return 1.0 / 9000
        case .medium: return 1.0 / 4500
        case .heavy: return 1.0 / 2000
        }
    }
}

/// The settings the simulation needs every frame, copied out of UserDefaults when they change.
struct SnowConfig: Equatable {
    var snowing = true
    var intensity: Intensity = .medium
    var groundSnow = true
    #if DEVTOOLS
    var depositBoost: Float = 1
    #endif

    /// How much faster snow builds up than normal: always 1, except in development test runs.
    var buildUp: Float {
        #if DEVTOOLS
        return depositBoost
        #else
        return 1
        #endif
    }
}

/// Preferences, stored in the app's sandbox container through UserDefaults.
final class Settings {
    static let shared = Settings()

    private enum Key {
        static let snowing = "snowing"
        static let intensity = "intensity"
        static let groundSnow = "groundSnow"
        static let hideFromCapture = "hideFromCapture"
        static let showOnFullScreen = "showOnFullScreen"
        static let showBobert = "showBobert"
        #if DEVTOOLS
        static let depositBoost = "depositBoost"
        #endif
    }

    private let defaults = UserDefaults.standard

    private init() {
        defaults.register(defaults: [
            Key.snowing: true,
            Key.intensity: Intensity.medium.rawValue,
            Key.groundSnow: true,
            Key.hideFromCapture: false,
            Key.showOnFullScreen: true,
            Key.showBobert: true,
        ])
    }

    var snowing: Bool {
        get { defaults.bool(forKey: Key.snowing) }
        set { defaults.set(newValue, forKey: Key.snowing) }
    }

    var intensity: Intensity {
        get { Intensity(rawValue: defaults.integer(forKey: Key.intensity)) ?? .medium }
        set { defaults.set(newValue.rawValue, forKey: Key.intensity) }
    }

    var groundSnow: Bool {
        get { defaults.bool(forKey: Key.groundSnow) }
        set { defaults.set(newValue, forKey: Key.groundSnow) }
    }

    var hideFromCapture: Bool {
        get { defaults.bool(forKey: Key.hideFromCapture) }
        set { defaults.set(newValue, forKey: Key.hideFromCapture) }
    }

    var showOnFullScreen: Bool {
        get { defaults.bool(forKey: Key.showOnFullScreen) }
        set { defaults.set(newValue, forKey: Key.showOnFullScreen) }
    }

    var showBobert: Bool {
        get { defaults.bool(forKey: Key.showBobert) }
        set { defaults.set(newValue, forKey: Key.showBobert) }
    }

    #if DEVTOOLS
    /// Development build only: makes snow build up faster for tests. Clamped to 1...50.
    var depositBoost: Float {
        let value = defaults.float(forKey: Key.depositBoost)
        return value.isFinite && value >= 1 ? min(value, 50) : 1
    }
    #endif

    var snowConfig: SnowConfig {
        #if DEVTOOLS
        return SnowConfig(snowing: snowing, intensity: intensity, groundSnow: groundSnow, depositBoost: depositBoost)
        #else
        return SnowConfig(snowing: snowing, intensity: intensity, groundSnow: groundSnow)
        #endif
    }
}

/// Command line flags for testing. Only the development build (build.sh --dev) reads them; the app
/// itself always uses the defaults.
struct LaunchOptions {
    /// Print simulation numbers (counts and pile geometry only) once a second.
    var debug = false
    /// Quit automatically after this many seconds.
    var quitAfter: TimeInterval?

    init() {}

    #if DEVTOOLS
    init(arguments: [String]) {
        var index = 1
        while index < arguments.count {
            switch arguments[index] {
            case "--debug":
                debug = true
            case "--seconds":
                if index + 1 < arguments.count, let value = Double(arguments[index + 1]), value.isFinite {
                    quitAfter = min(max(value, 1), 3600)
                    index += 1
                }
            default:
                break
            }
            index += 1
        }
    }
    #endif
}
