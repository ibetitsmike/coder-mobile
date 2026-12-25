import SwiftUI

/// The theme picked in Settings, for every account on this device.
public enum Appearance: String, CaseIterable, Sendable {
    case system, light, dark

    public static let key = "coder.device.appearance"

    /// Nil follows the device.
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var title: String {
        switch self {
        case .system: L10n.string("settings.appearance.system")
        case .light: L10n.string("settings.appearance.light")
        case .dark: L10n.string("settings.appearance.dark")
        }
    }
}
