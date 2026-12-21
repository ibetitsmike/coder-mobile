import Foundation
import UIKit

/// Strings for the settings screens (docs/10 screen 17).
enum L10n {
    static func string(_ key: String) -> String {
        Bundle.module.localizedString(forKey: key, value: nil, table: nil)
    }

    /// The iPad wording of a string that names the device (O6), keyed with
    /// an `.ipad` suffix.
    @MainActor
    static func device(_ key: String) -> String {
        string(UIDevice.current.userInterfaceIdiom == .pad ? key + ".ipad" : key)
    }

    static func format(_ key: String, _ arguments: any CVarArg...) -> String {
        String(format: string(key), locale: .current, arguments: arguments)
    }
}
