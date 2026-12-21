import Foundation

/// Strings for the Workspaces tab (docs/10 screens 19 to 23).
enum L10n {
    static func string(_ key: String) -> String {
        Bundle.module.localizedString(forKey: key, value: nil, table: nil)
    }

    static func format(_ key: String, _ arguments: any CVarArg...) -> String {
        String(format: string(key), locale: .current, arguments: arguments)
    }

    /// `key.one` or `key.other` with the count.
    static func plural(_ key: String, _ count: Int) -> String {
        format(count == 1 ? "\(key).one" : "\(key).other", count)
    }
}
