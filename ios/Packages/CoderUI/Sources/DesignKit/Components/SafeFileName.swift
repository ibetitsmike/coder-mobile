import Foundation

/// `name` as a single path component: a name from a server cannot lead out of its folder.
public func safeFileName(_ name: String) -> String {
    var safe = ""
    for character in name {
        // By scalar: a "/" with a combining mark is another Character, but still ends a path component.
        if character.unicodeScalars.contains(where: { $0 == "/" || CharacterSet.controlCharacters.contains($0) }) {
            safe.append("_")
        } else {
            safe.append(character)
        }
    }
    if safe.isEmpty || safe == "." || safe == ".." { safe = "file" }

    if let dot = safe.lastIndex(of: "."), dot > safe.startIndex {
        let ending = String(safe[dot...])
        if ending.utf8.count <= 200 {
            let base = String(safe[..<dot])
            let result = truncateUTF8(base, to: 200 - ending.utf8.count) + ending
            if !result.isEmpty { return result }
        }
    }
    let result = truncateUTF8(safe, to: 200)
    return result.isEmpty || result == "." || result == ".." ? "file" : result
}

private func truncateUTF8(_ text: String, to limit: Int) -> String {
    var result = ""
    var count = 0
    for character in text {
        let size = character.utf8.count
        if count + size > limit { break }
        result.append(character)
        count += size
    }
    return result
}
