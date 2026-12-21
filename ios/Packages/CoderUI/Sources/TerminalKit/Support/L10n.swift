import Foundation

/// Strings for the terminal and its alerts (docs/08 section 6, docs/10 screen 14).
enum L10n {
    static func string(_ key: String) -> String {
        Bundle.module.localizedString(forKey: key, value: nil, table: nil)
    }

    static func format(_ key: String, _ arguments: any CVarArg...) -> String {
        String(format: string(key), locale: .current, arguments: arguments)
    }
}
