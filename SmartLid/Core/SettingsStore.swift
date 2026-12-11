import Foundation

public final class UserDefaultsSettingsStore: SettingsStoring {
    public static let defaultCutoffAngle = 30
    public static let minCutoffAngle = 5
    public static let maxCutoffAngle = 90

    private enum Keys {
        static let isAutomationEnabled = "SmartLid.isAutomationEnabled"
        static let cutoffAngle = "SmartLid.cutoffAngle"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var isAutomationEnabled: Bool {
        get {
            guard defaults.object(forKey: Keys.isAutomationEnabled) != nil else {
                return false
            }
            return defaults.bool(forKey: Keys.isAutomationEnabled)
        }
        set {
            defaults.set(newValue, forKey: Keys.isAutomationEnabled)
        }
    }

    public var cutoffAngle: Int {
        get {
            guard defaults.object(forKey: Keys.cutoffAngle) != nil else {
                return Self.defaultCutoffAngle
            }
            let raw = defaults.integer(forKey: Keys.cutoffAngle)
            return Self.validatedCutoffAngle(raw)
        }
        set {
            let clamped = Self.validatedCutoffAngle(newValue)
            defaults.set(clamped, forKey: Keys.cutoffAngle)
        }
    }

    public static func validatedCutoffAngle(_ value: Int) -> Int {
        min(max(value, minCutoffAngle), maxCutoffAngle)
    }
}
