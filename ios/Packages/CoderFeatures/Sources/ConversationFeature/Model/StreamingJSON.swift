import CoderModels
import Foundation
import Synchronization

/// Incremental JSON parser for streaming tool call arguments.
///
/// Faithful port of the web client's
/// `site/src/pages/AgentsPage/components/ChatConversation/streamingJson.ts`
/// at coder/coder commit 5f61a045ab. LLM tool calls arrive as partial JSON
/// fragments via server-sent events; these helpers extract usable data from
/// incomplete JSON strings without waiting for the full payload.
///
/// Guarantees carried over from the web source:
/// - Partial object recovery (returns fields parsed so far).
/// - Graceful handling of truncated strings, numbers, and booleans.
///
/// Known limitations carried over from the web source:
/// - Does not handle partial arrays.
/// - Does not decode partial `\uXXXX` escapes in truncated strings; the web
///   parser keeps them literal (complete strings still decode via JSON).

/// Outcome of a partial parse: a value that ends just before `nextIndex`,
/// input that is still incomplete, or input that is not valid JSON. Mirrors
/// the TS discriminated unions at streamingJson.ts lines 33-36, 77 and
/// 133-136, where `null` means invalid.
private enum Partial<Value> {
    case ok(Value, nextIndex: Int)
    case incomplete
    case invalid
}

/// TS line 220. Characters scanned while a number token streams in.
private let numberScanCharacters: Set<Character> = [
    "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "e", "E", "+", "-", ".",
]

/// TS lines 218-240. Validates a scanned number token against the TS
/// regexes `^-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?)?$` while the number is
/// still streaming and `^-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?$` once
/// a boundary follows. Written by hand because regex literals are not
/// concurrency-safe as global lets under Swift 6 strict mode.
private func matchesNumberGrammar(_ token: String, truncated: Bool) -> Bool {
    var rest = Array(token)[...]
    if rest.first == "-" { rest = rest.dropFirst() }
    guard let first = rest.first else { return false }
    if first == "0" {
        rest = rest.dropFirst()
    } else if first >= "1" && first <= "9" {
        rest = rest.dropFirst()
        while let digit = rest.first, digit >= "0" && digit <= "9" { rest = rest.dropFirst() }
    } else {
        return false
    }
    if rest.first == "." {
        rest = rest.dropFirst()
        guard let digit = rest.first, digit >= "0" && digit <= "9" else { return false }
        while let digit = rest.first, digit >= "0" && digit <= "9" { rest = rest.dropFirst() }
    }
    if rest.first == "e" || rest.first == "E" {
        rest = rest.dropFirst()
        if rest.first == "+" || rest.first == "-" { rest = rest.dropFirst() }
        if truncated { return rest.isEmpty }
        guard let digit = rest.first, digit >= "0" && digit <= "9" else { return false }
        while let digit = rest.first, digit >= "0" && digit <= "9" { rest = rest.dropFirst() }
    }
    return rest.isEmpty
}

/// TS lines 17-31. Parses a complete JSON object or array, or nil.
private func tryParseJSONObject(_ value: String) -> JSONValue? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = trimmed.first, first == "{" || first == "[" else { return nil }
    // A complete object or array ends with its closing bracket, so a
    // streaming one skips the decode.
    guard let last = trimmed.last, last == "}" || last == "]" else { return nil }
    guard let data = trimmed.data(using: .utf8),
          let parsed = try? WireJSON.decoder.decode(JSONValue.self, from: data) else { return nil }
    return parsed
}

/// TS lines 33-65. Parses a complete JSON string token starting at
/// `startIndex`; incomplete means no closing quote has arrived yet.
private func parsePartialJSONString(_ input: [Character], _ startIndex: Int) -> Partial<String> {
    guard startIndex < input.count, input[startIndex] == "\"" else { return .invalid }
    var escaped = false
    var index = startIndex + 1
    while index < input.count {
        let char = input[index]
        if escaped {
            escaped = false
        } else if char == "\\" {
            escaped = true
        } else if char == "\"" {
            let token = String(input[startIndex...index])
            guard let data = token.data(using: .utf8),
                  let value = try? WireJSON.decoder.decode(String.self, from: data) else {
                return .invalid
            }
            return .ok(value, nextIndex: index + 1)
        }
        index += 1
    }
    return .incomplete
}

/// TS lines 67-72. End of input counts as a boundary (TS: char === undefined).
private func isJSONValueBoundary(_ input: [Character], _ index: Int) -> Bool {
    guard index < input.count else { return true }
    let char = input[index]
    return char == "," || char == "}" || char == "]" || char.isWhitespace
}

/// TS lines 74-131. Finds the end of the object or array that is a field's
/// value. It compares bytes, as the web compares code units, and goes on
/// where it stopped once more text arrives.
struct ContainerScan: Sendable {
    enum State { case open, closed, invalid }

    var key: String
    /// UTF-8 offset of the opening bracket.
    let start: Int
    /// UTF-8 offset of the next byte, just past the closing bracket once closed.
    private(set) var offset: Int
    private(set) var state = State.open
    private var stack: [UInt8] = []
    private var inString = false
    private var escaped = false

    init(key: String, start: Int) {
        self.key = key
        self.start = start
        offset = start
    }

    mutating func advance(in text: String) {
        guard state == .open else { return }
        var text = text
        text.withUTF8 { bytes in
            while state == .open, offset < bytes.count {
                scan(bytes[offset])
                offset += 1
            }
        }
    }

    private mutating func scan(_ byte: UInt8) {
        if inString {
            if escaped {
                escaped = false
            } else if byte == UInt8(ascii: "\\") {
                escaped = true
            } else if byte == UInt8(ascii: "\"") {
                inString = false
            }
            return
        }
        switch byte {
        case UInt8(ascii: "\""): inString = true
        case UInt8(ascii: "{"), UInt8(ascii: "["): stack.append(byte)
        case UInt8(ascii: "}"): close(UInt8(ascii: "{"))
        case UInt8(ascii: "]"): close(UInt8(ascii: "["))
        default: break
        }
    }

    private mutating func close(_ opening: UInt8) {
        if stack.popLast() != opening {
            state = .invalid
        } else if stack.isEmpty {
            state = .closed
        }
    }
}

/// TS lines 138-243. Parses one JSON value starting at `startIndex` after
/// leading whitespace. `ContainerScan` handles objects and arrays.
private func parsePartialJSONValue(_ input: [Character], _ startIndex: Int) -> Partial<JSONValue> {
    var index = startIndex
    while index < input.count, input[index].isWhitespace {
        index += 1
    }
    if index >= input.count {
        return .incomplete
    }

    let char = input[index]
    if char == "\"" {
        switch parsePartialJSONString(input, index) {
        case .incomplete:
            return .incomplete
        case .invalid:
            return .invalid
        case .ok(let value, let nextIndex):
            return .ok(.string(value), nextIndex: nextIndex)
        }
    }

    // TS lines 185-216. `rest` being a prefix of the keyword means the
    // keyword itself is still streaming in.
    let rest = String(input[index...])
    if rest.hasPrefix("true") {
        let next = index + 4
        if !isJSONValueBoundary(input, next) { return .invalid }
        return .ok(.bool(true), nextIndex: next)
    }
    if "true".hasPrefix(rest) { return .incomplete }

    if rest.hasPrefix("false") {
        let next = index + 5
        if !isJSONValueBoundary(input, next) { return .invalid }
        return .ok(.bool(false), nextIndex: next)
    }
    if "false".hasPrefix(rest) { return .incomplete }

    if rest.hasPrefix("null") {
        let next = index + 4
        if !isJSONValueBoundary(input, next) { return .invalid }
        return .ok(.null, nextIndex: next)
    }
    if "null".hasPrefix(rest) { return .incomplete }

    if char == "-" || (char >= "0" && char <= "9") {
        var end = index
        while end < input.count, numberScanCharacters.contains(input[end]) {
            end += 1
        }
        let token = String(input[index..<end])
        if token.isEmpty {
            return .invalid
        }
        // TS lines 227-232: a number reaching end of input may still be
        // waiting for exponent digits, so treat matching shapes as
        // incomplete even though the text so far looks finished.
        if end == input.count, matchesNumberGrammar(token, truncated: true) {
            return .incomplete
        }
        if !matchesNumberGrammar(token, truncated: false) {
            return .invalid
        }
        if !isJSONValueBoundary(input, end) {
            return .invalid
        }
        guard let value = Double(token) else { return .invalid }
        return .ok(.number(value), nextIndex: end)
    }

    return .invalid
}

/// TS lines 245-293. Decodes the content of a truncated string. Quirk kept
/// from the web source: a truncated empty string yields nil, not "", and an
/// unknown escape such as `\u0` stays literal instead of erroring.
private func extractIncompleteStringContent(_ input: [Character], _ startIndex: Int) -> String? {
    guard startIndex < input.count, input[startIndex] == "\"" else { return nil }
    var result = ""
    var escaped = false
    var index = startIndex + 1
    while index < input.count {
        let char = input[index]
        if escaped {
            switch char {
            case "\"": result += "\""
            case "\\": result += "\\"
            case "/": result += "/"
            case "n": result += "\n"
            case "r": result += "\r"
            case "t": result += "\t"
            default:
                result += "\\"
                result.append(char)
            }
            escaped = false
            index += 1
            continue
        }
        if char == "\\" {
            escaped = true
            index += 1
            continue
        }
        if char == "\"" {
            return result
        }
        result.append(char)
        index += 1
    }
    return result.isEmpty ? nil : result
}

/// Where a partial object parse resumes once more text arrives, so a
/// streaming tool call is not parsed from its first character on every
/// delta: the fields parsed so far and the next field, or the unterminated
/// string, object or array that is the last field's value. Only positions
/// short of the text's last character are kept: a character boundary there
/// cannot move when text is appended. A `ContainerScan` counts bytes, so it
/// can stop at the end.
struct PartialObjectCheckpoint: Sendable {
    struct OpenString: Sendable {
        var key: String
        /// UTF-8 offset of the opening quote.
        var quoteOffset: Int
        /// The value directly follows the colon. Otherwise the web keeps
        /// no partial content (`extractIncompleteStringContent`).
        var extracts: Bool
        var escaped: Bool
        var content: String
    }

    /// The trimmed text it was taken from. A later text resumes from it
    /// only when it starts with all of it.
    var source: String
    var fields: [String: JSONValue]
    var hasFields: Bool
    /// UTF-8 offset in `source` of the next field, or of the next
    /// character of `openString`.
    var offset: Int
    var openString: OpenString?
    /// The object or array that is the last field's value.
    var container: ContainerScan?
    /// `offset` is just past an object or array, before its comma.
    var followsContainer = false

    /// Whether `text`, which continues `source`, still ends inside the last
    /// field's value, so that it cannot be a complete document.
    func isInsideValue(_ text: String) -> Bool {
        if let container { return container.state == .open }
        return openString != nil && !text.utf8.dropFirst(offset).contains(UInt8(ascii: "\""))
    }
}

/// The checkpoints of the most recent partial objects, one per streaming
/// tool call.
final class PartialObjectCheckpoints: Sendable {
    static let shared = PartialObjectCheckpoints()
    private static let capacity = 8
    private let entries = Mutex<[PartialObjectCheckpoint]>([])

    /// Removes and returns the checkpoint `trimmed` continues.
    func take(continuing trimmed: String) -> PartialObjectCheckpoint? {
        entries.withLock { entries in
            guard let index = entries.lastIndex(where: { utf8(trimmed, startsWith: $0.source) }) else { return nil }
            return entries.remove(at: index)
        }
    }

    func store(_ checkpoint: PartialObjectCheckpoint) {
        entries.withLock { entries in
            entries.append(checkpoint)
            if entries.count > Self.capacity { entries.removeFirst() }
        }
    }
}

private func utf8(_ text: String, startsWith prefix: String) -> Bool {
    let count = prefix.utf8.count
    guard text.utf8.count >= count else { return false }
    let compared = text.utf8.withContiguousStorageIfAvailable { bytes in
        prefix.utf8.withContiguousStorageIfAvailable { prefixBytes in
            count == 0 || memcmp(bytes.baseAddress!, prefixBytes.baseAddress!, count) == 0
        }
    }
    return compared.flatMap { $0 } ?? text.utf8.prefix(count).elementsEqual(prefix.utf8)
}

/// TS lines 295-375. Recovers the fields of a partial JSON object that are
/// already usable; nil when nothing usable has arrived. `trimmed` has no
/// surrounding whitespace.
private func parsePartialJSONObject(
    _ trimmed: String, resuming resumed: PartialObjectCheckpoint?, checkpoints: PartialObjectCheckpoints
) -> [String: JSONValue]? {
    guard trimmed.first == "{" else { return nil }
    // "{" is one byte, so the first field starts at offset 1.
    let base = resumed?.offset ?? 1
    let input = Array(trimmed[trimmed.utf8.index(trimmed.startIndex, offsetBy: base)...])

    var index = 0
    var parsed = resumed?.fields ?? [:]
    var hasFields = resumed?.hasFields ?? false
    var checkpoint: PartialObjectCheckpoint?

    var counted = (position: 0, offset: base)
    func offset(of position: Int) -> Int {
        if position < counted.position { counted = (0, base) }
        while counted.position < position {
            counted.offset += input[counted.position].utf8.count
            counted.position += 1
        }
        return counted.offset
    }
    func nextField(at position: Int) {
        guard position < input.count else { return }
        checkpoint = PartialObjectCheckpoint(
            source: trimmed, fields: parsed, hasFields: hasFields, offset: offset(of: position), openString: nil
        )
    }
    func finish() -> [String: JSONValue]? {
        if let checkpoint { checkpoints.store(checkpoint) }
        return hasFields ? parsed : nil
    }

    /// Scans a string from `position` until its closing quote. When none
    /// has arrived, records the partial value and returns nil.
    func scanString(_ open: PartialObjectCheckpoint.OpenString, from position: Int) -> Int? {
        var open = open
        var position = position
        while position < input.count {
            if position == input.count - 1 {
                checkpoint = PartialObjectCheckpoint(
                    source: trimmed, fields: parsed, hasFields: hasFields, offset: offset(of: position), openString: open
                )
            }
            let char = input[position]
            if open.escaped {
                // TS lines 245-293: an unknown escape stays literal.
                switch char {
                case "\"": open.content += "\""
                case "\\": open.content += "\\"
                case "/": open.content += "/"
                case "n": open.content += "\n"
                case "r": open.content += "\r"
                case "t": open.content += "\t"
                default:
                    open.content += "\\"
                    open.content.append(char)
                }
                open.escaped = false
            } else if char == "\\" {
                open.escaped = true
            } else if char == "\"" {
                return position
            } else {
                open.content.append(char)
            }
            position += 1
        }
        // A truncated empty string yields no value.
        if open.extracts, !open.content.isEmpty {
            parsed[open.key] = .string(open.content)
            hasFields = true
        }
        return nil
    }

    /// Decodes the complete string token from the opening quote to `close`.
    func completeString(_ open: PartialObjectCheckpoint.OpenString, close: Int) -> String? {
        let start = trimmed.utf8.index(trimmed.startIndex, offsetBy: open.quoteOffset)
        let end = trimmed.utf8.index(trimmed.startIndex, offsetBy: offset(of: close + 1))
        guard let data = String(trimmed[start..<end]).data(using: .utf8) else { return nil }
        return try? WireJSON.decoder.decode(String.self, from: data)
    }

    func keep(container: ContainerScan?, offset: Int) {
        checkpoint = PartialObjectCheckpoint(
            source: trimmed, fields: parsed, hasFields: hasFields, offset: offset, openString: nil,
            container: container, followsContainer: container == nil
        )
    }

    /// Stores the value of `scan` once it has closed. False when it is still
    /// open or not valid.
    func takeContainer(_ scan: ContainerScan) -> Bool {
        switch scan.state {
        case .open:
            keep(container: scan, offset: scan.offset)
            return false
        case .invalid:
            return false
        case .closed:
            let start = trimmed.utf8.index(trimmed.startIndex, offsetBy: scan.start)
            let end = trimmed.utf8.index(trimmed.startIndex, offsetBy: scan.offset)
            guard let value = tryParseJSONObject(String(trimmed[start..<end])) else { return false }
            parsed[scan.key] = value
            hasFields = true
            keep(container: nil, offset: scan.offset)
            return true
        }
    }

    /// The rest of a field after its value: TS lines 362-374.
    enum AfterValue { case nextField, done }
    func afterValue() -> AfterValue {
        while index < input.count, input[index].isWhitespace {
            index += 1
        }
        // hasFields is always true past a successfully parsed value: every other
        // value outcome already returned, so the TS ternaries collapse here.
        if index < input.count, input[index] == "," {
            index += 1
            nextField(at: index)
            return .nextField
        }
        return .done
    }

    if let open = resumed?.openString {
        guard let close = scanString(open, from: 0) else { return finish() }
        guard let value = completeString(open, close: close) else { return finish() }
        parsed[open.key] = .string(value)
        hasFields = true
        index = close + 1
        if afterValue() == .done { return finish() }
    } else if let scan = resumed?.container {
        guard takeContainer(scan), afterValue() == .nextField else { return finish() }
    } else if resumed?.followsContainer == true {
        keep(container: nil, offset: base)
        if afterValue() == .done { return finish() }
    }

    while index < input.count {
        while index < input.count, input[index].isWhitespace {
            index += 1
        }
        if index >= input.count {
            break
        }

        if input[index] == "}" {
            return finish()
        }
        if input[index] == "," {
            index += 1
            nextField(at: index)
            continue
        }

        let key: String
        switch parsePartialJSONString(input, index) {
        case .incomplete, .invalid:
            return finish()
        case .ok(let parsedKey, let nextIndex):
            key = parsedKey
            index = nextIndex
        }

        while index < input.count, input[index].isWhitespace {
            index += 1
        }
        if index >= input.count || input[index] != ":" {
            return finish()
        }
        index += 1

        var quote = index
        while quote < input.count, input[quote].isWhitespace {
            quote += 1
        }
        if quote < input.count, input[quote] == "\"" {
            // parsePartialJSONValue's string case, resumable.
            let open = PartialObjectCheckpoint.OpenString(
                key: key, quoteOffset: offset(of: quote), extracts: quote == index, escaped: false, content: ""
            )
            guard let close = scanString(open, from: quote + 1) else { return finish() }
            guard let value = completeString(open, close: close) else { return finish() }
            parsed[key] = .string(value)
            index = close + 1
        } else if quote < input.count, input[quote] == "{" || input[quote] == "[" {
            var scan = ContainerScan(key: key, start: offset(of: quote))
            scan.advance(in: trimmed)
            guard takeContainer(scan) else { return finish() }
            index = quote
            while index < input.count, offset(of: index) < scan.offset {
                index += 1
            }
            // A combining mark after the bracket: nothing valid follows.
            if offset(of: index) != scan.offset { return finish() }
        } else {
            switch parsePartialJSONValue(input, index) {
            case .incomplete:
                if let partialStr = extractIncompleteStringContent(input, index) {
                    parsed[key] = .string(partialStr)
                    hasFields = true
                }
                return finish()
            case .invalid:
                return finish()
            case .ok(let nextValue, let nextIndex):
                parsed[key] = nextValue
                index = nextIndex
            }
        }
        hasFields = true
        if afterValue() == .done { return finish() }
    }

    return finish()
}

/// TS lines 377-383. Parses a complete JSON document when one has arrived,
/// else recovers the usable fields of a partial object. Mirrors the TS
/// return of null for unusable input.
public func parseStreamingJSON(_ value: String) -> JSONValue? {
    parseStreamingJSON(value, checkpoints: .shared)
}

func parseStreamingJSON(_ value: String, checkpoints: PartialObjectCheckpoints) -> JSONValue? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    var resumed = checkpoints.take(continuing: trimmed)
    if var scan = resumed?.container {
        scan.advance(in: trimmed)
        resumed?.container = scan
        resumed?.offset = scan.offset
    }
    if resumed?.isInsideValue(trimmed) != true, let complete = tryParseJSONObject(trimmed) {
        return complete
    }
    if let partial = parsePartialJSONObject(trimmed, resuming: resumed, checkpoints: checkpoints) {
        return .object(partial)
    }
    return nil
}

/// TS lines 385-388. Result of merging one stream payload update. `nil`
/// fields mirror the TS omitted or undefined values.
public struct StreamPayload: Hashable, Sendable {
    public var raw: String?
    public var parsed: JSONValue?

    public init(raw: String? = nil, parsed: JSONValue? = nil) {
        self.raw = raw
        self.parsed = parsed
    }
}

/// TS lines 390-434. `existingValue`, `value` and `delta` take any JSON
/// value, with nil standing in for the TS undefined. A full `value` wins
/// and replaces the held raw text; otherwise `delta` is appended to the raw
/// text and the concatenated text is re-parsed.
public func mergeStreamPayload(
    existingValue: JSONValue?,
    existingRawText: String?,
    value: JSONValue?,
    delta: JSONValue?
) -> StreamPayload {
    var existingString: String?
    if case .string(let text)? = existingValue { existingString = text }

    if let value {
        guard case .string(let text) = value else {
            return StreamPayload(raw: nil, parsed: value)
        }
        if let parsed = parseStreamingJSON(text) {
            return StreamPayload(raw: text, parsed: parsed)
        }
        return StreamPayload(raw: text, parsed: value)
    }

    var chunk = ""
    if case .string(let text)? = delta { chunk = text }
    if chunk.isEmpty {
        return StreamPayload(raw: existingRawText, parsed: existingValue)
    }

    // A structured value with no accumulated raw text is already final.
    if let existingValue, existingString == nil, existingRawText == nil {
        return StreamPayload(raw: nil, parsed: existingValue)
    }

    let base = existingRawText ?? (existingString ?? "")
    let rawText = base + chunk
    let parsed = parseStreamingJSON(rawText)
    // Quirk kept from the web source: when the raw text parses to nothing
    // the raw text itself becomes the value.
    return StreamPayload(raw: rawText, parsed: parsed ?? .string(rawText))
}