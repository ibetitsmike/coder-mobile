import CoderModels
import DemoAssets
import Foundation

enum DemoFixtureError: Error {
    case missing(String)
}

/// The bundled fixtures. Their timestamps are written against `anchor` and
/// move with the clock, so "6 minutes ago" stays true whenever the demo
/// opens.
enum DemoFixtures {
    /// 2026-01-01T12:00:00Z.
    static let anchor = Date(timeIntervalSince1970: 1_767_268_800)

    static func value(_ name: String, now: Date) throws -> JSONValue {
        guard let url = DemoAssets.bundle.url(forResource: name, withExtension: "json") else {
            throw DemoFixtureError.missing(name)
        }
        let value = try WireJSON.decoder.decode(JSONValue.self, from: Data(contentsOf: url))
        return shifted(value, by: now.timeIntervalSince(anchor))
    }

    static func decode<T: Decodable>(_ type: T.Type, _ name: String, now: Date) throws -> T {
        try WireJSON.decoder.decode(type, from: WireJSON.encoder.encode(value(name, now: now)))
    }

    /// A bundled PNG, nil when there is none of that name.
    static func image(_ name: String) -> Data? {
        DemoAssets.bundle.url(forResource: name, withExtension: "png").flatMap { try? Data(contentsOf: $0) }
    }

    /// Coder's built-in icons by file name (`BuiltinIcons/icon`).
    static let builtinIcons: Set<String> = {
        guard let directory = Bundle.module.url(forResource: "icon", withExtension: nil),
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
        else { return [] }
        return Set(names)
    }()

    /// A built-in icon's bytes, nil for a name that is not one.
    static func builtinIcon(_ file: String) -> Data? {
        guard builtinIcons.contains(file), let directory = Bundle.module.url(forResource: "icon", withExtension: nil) else { return nil }
        return try? Data(contentsOf: directory.appending(path: file))
    }

    private static func shifted(_ value: JSONValue, by offset: TimeInterval) -> JSONValue {
        switch value {
        case .string(let string):
            guard let timestamp = Timestamp(rfc3339: string) else { return value }
            return .string(Timestamp(date: timestamp.date.addingTimeInterval(offset)).rawValue)
        case .array(let items):
            return .array(items.map { shifted($0, by: offset) })
        case .object(let object):
            return .object(object.mapValues { shifted($0, by: offset) })
        case .null, .bool, .number:
            return value
        }
    }
}
