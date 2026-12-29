import Foundation

enum FileEnd: String, Sendable {
    case ok, gone, denied, failed, exists, link, name, moved, home, mount

    init(_ word: String) {
        self = FileEnd(rawValue: word) ?? .failed
    }
}

enum FileKind: Sendable {
    case folder, file, other
}

struct FileEntry: Hashable, Sendable {
    let name: Data
    let kind: FileKind
    let isLink: Bool
    let size: Int64
    let modified: Date

    var text: String {
        String(decoding: name, as: UTF8.self)
    }
}

struct FileStat: Equatable, Sendable {
    let size: Int64
    let modified: Date
}

struct FileFailure: Error, Equatable, Sendable {
    let end: FileEnd
    let detail: String
}

struct FileAnswer: Sendable {
    let end: FileEnd
    let detail: String
    let values: [String: String]

    var path: Data? {
        values["pwd"].flatMap { Data(base64Encoded: $0) }
    }

    var data: Data? {
        values["data"].flatMap { Data(base64Encoded: $0) }
    }

    var count: Int? {
        Int(values["count"] ?? "")
    }

    var sum: String? {
        values["sum"]
    }

    var target: FileStat? {
        guard let encoded = values["target"].flatMap({ Data(base64Encoded: $0) }),
              let stats = parseStats(encoded), stats.count == 1 else { return nil }
        return stats[0]
    }

    var entries: [FileEntry]? {
        guard let encodedNames = values["names"].flatMap({ Data(base64Encoded: $0) }),
              let kinds = values["kinds"],
              let encodedStats = values["stats"].flatMap({ Data(base64Encoded: $0) }),
              let names = splitNames(encodedNames),
              let stats = parseStats(encodedStats),
              names.count == kinds.count, names.count == stats.count else { return nil }

        let kindCharacters = Array(kinds)
        var result: [FileEntry] = []
        result.reserveCapacity(names.count)
        for (index, name) in names.enumerated() {
            let kind: FileKind
            let isLink: Bool
            switch kindCharacters[index] {
            case "d": kind = .folder; isLink = false
            case "f": kind = .file; isLink = false
            case "o": kind = .other; isLink = false
            case "D": kind = .folder; isLink = true
            case "F": kind = .file; isLink = true
            case "O": kind = .other; isLink = true
            default: return nil
            }
            result.append(FileEntry(
                name: stripRelativePrefix(name), kind: kind, isLink: isLink,
                size: stats[index].size, modified: stats[index].modified
            ))
        }
        return result
    }
}

private func splitNames(_ value: Data) -> [Data]? {
    if value.isEmpty { return [] }
    let bytes = [UInt8](value)
    var names: [Data] = []
    var start = 0
    for (index, byte) in bytes.enumerated() where byte == 0 {
        names.append(Data(bytes[start..<index]))
        start = index + 1
    }
    return start == bytes.count ? names : nil
}

private func stripRelativePrefix(_ name: Data) -> Data {
    guard name.prefix(2).elementsEqual([46, 47]) else { return name }
    return Data(name.dropFirst(2))
}

private func parseStats(_ value: Data) -> [FileStat]? {
    if value.isEmpty { return [] }
    let text = String(decoding: value, as: UTF8.self)
    var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if lines.last?.isEmpty == true { lines.removeLast() }

    var result: [FileStat] = []
    result.reserveCapacity(lines.count)
    for line in lines {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let fields = trimmed.split(whereSeparator: { $0.isWhitespace })
        guard fields.count == 3,
              Int64(String(fields[0]), radix: 16) != nil,
              let size = Int64(String(fields[1])),
              let modified = Int64(String(fields[2])) else { return nil }
        result.append(FileStat(size: size, modified: Date(timeIntervalSince1970: TimeInterval(modified))))
    }
    return result
}
