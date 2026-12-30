import Foundation

// GFM autolink literals (D54): bare `http(s)://` URLs, `www.` hosts and email
// addresses in text become links. The web renders messages with Streamdown,
// whose default remark-gfm 4.0.1 finds them in two passes; swift-markdown
// attaches no autolink extension. Both passes are ported:
// 1. the micromark tokenizer, micromark-extension-gfm-autolink-literal 2.1.0
//    `lib/syntax.js` (cited as `syntax.js:<line>`), then
// 2. the transform that links what the tokenizer missed in the remaining
//    text, mdast-util-gfm-autolink-literal 2.0.1 `lib/index.js`
//    (`index.js:<line>`), with mdast-util-find-and-replace 3.0.2 semantics.
// Both scan UTF-16 code units, as JavaScript does. Not ported: the start and
// end of a text node count as the start and end of the text, the scan sees
// cmark's decoded text rather than the source (so `&amp;` reads as `&`), and
// `previousUnbalanced` (syntax.js:831) needs parser events we do not have.

/// Splits plain text into text and autolink literal links. The destination
/// of a `www.` link gets `http://` and an email gets `mailto:`
/// (`exitLiteralAutolinkWww`, index.js:106, and `autolinkEmail`).
func autolinkLiterals(_ text: String) -> [MarkdownInline] {
    // Every literal needs a `:` (protocol), `.` (www) or `@` (email).
    guard text.utf16.contains(where: { $0 == 0x2E || $0 == 0x3A || $0 == 0x40 }) else { return [.text(text)] }
    var scanner = AutolinkScanner(Array(text.utf16))
    return scanner.inlines()
}

private struct AutolinkScanner {
    private enum Piece {
        case text(Range<Int>)
        /// The destination is `prefix` followed by the link text.
        case link(Range<Int>, prefix: String)

        var range: Range<Int> {
            switch self {
            case .text(let range), .link(let range, _): range
            }
        }
    }

    private struct Match {
        var start: Int
        var end: Int
        /// nil when the replace function returned `false`.
        var replacement: [Piece]?
    }

    private enum Pattern { case url, email }

    private let u: [UInt16]
    private var n: Int { u.count }
    /// `tokenizeTrail` results by start index: 0 unknown, 1 ok, 2 nok.
    private var trailMemo: [UInt8]
    private var domainTail: DomainTail?
    private var rejectedDomain: (start: Int, end: Int, lastSegments: Int)?
    private var wordRun = 0..<0
    private var pathRun = 0..<0
    private var localRun = 0..<0
    private var label: (at: Int, end: Int?)?

    init(_ u: [UInt16]) {
        self.u = u
        trailMemo = [UInt8](repeating: 0, count: u.count)
    }

    mutating func inlines() -> [MarkdownInline] {
        var pieces = tokenizerPass()
        for pattern in [Pattern.url, .email] {
            pieces = replace(pieces, pattern)
        }
        return pieces.map { piece in
            switch piece {
            case .text(let range):
                return .text(string(range))
            case .link(let range, let prefix):
                let text = string(range)
                return .link(destination: prefix + text, children: [.text(text)])
            }
        }
    }

    private func string(_ range: Range<Int>) -> String {
        String(decoding: u[range], as: UTF16.self)
    }

    // MARK: Pass 1: the micromark tokenizer

    /// The text tokenizer tries the constructs at every code whose
    /// `previous` check passes; email comes first (syntax.js:63-75).
    private mutating func tokenizerPass() -> [Piece] {
        var pieces: [Piece] = []
        var textStart = 0
        var index = 0
        while index < n {
            guard let link = literal(at: index) else {
                index += 1
                continue
            }
            if textStart < index { pieces.append(.text(textStart..<index)) }
            pieces.append(link)
            index = link.range.upperBound
            textStart = index
        }
        if textStart < n { pieces.append(.text(textStart..<n)) }
        return pieces
    }

    private mutating func literal(at start: Int) -> Piece? {
        let previous = start > 0 ? u[start - 1] : nil
        if let end = email(at: start, previous: previous) {
            return .link(start..<end, prefix: "mailto:")
        }
        switch u[start] {
        case ascii("h"), ascii("H"):
            return httpLink(at: start, previous: previous).map { .link(start..<$0, prefix: "") }
        case ascii("w"), ascii("W"):
            return wwwLink(at: start, previous: previous).map { .link(start..<$0, prefix: "http://") }
        default:
            return nil
        }
    }

    /// `tokenizeEmailAutolink` (syntax.js:94), `previousEmail`
    /// (syntax.js:811) and `tokenizeEmailDomainDotTrail` (syntax.js:752).
    private func email(at start: Int, previous: UInt16?) -> Int? {
        guard has(u[start], .atext), previous != ascii("/"), !has(previous, .atext) else { return nil }
        var index = start
        while index < n, has(u[index], .atext) { index += 1 }
        guard index < n, u[index] == ascii("@") else { return nil }
        index += 1
        var data = false
        var dot = false
        while index < n {
            let code = u[index]
            if code == ascii(".") {
                // A dot not followed by an alphanumeric ends the domain.
                guard index + 1 < n, has(u[index + 1], .alphanumeric) else { break }
                dot = true
            } else if code == ascii("-") || code == ascii("_") || has(code, .alphanumeric) {
                data = true
            } else {
                break
            }
            index += 1
        }
        guard data, dot, has(u[index - 1], .alpha) else { return nil }
        return index
    }

    /// `tokenizeWwwAutolink` (syntax.js:228), `tokenizeWwwPrefix`
    /// (syntax.js:402) and `previousWww` (syntax.js:793).
    private mutating func wwwLink(at start: Int, previous: UInt16?) -> Int? {
        if let previous, !isLineEndingOrSpace(previous) {
            switch previous {
            case ascii("("), ascii("*"), ascii("_"), ascii("["), ascii("]"), ascii("~"): break
            default: return nil
            }
        }
        guard start + 4 < n, (0...2).allSatisfy({ lower(u[start + $0]) == ascii("w") }), u[start + 3] == ascii(".")
        else { return nil }
        guard let end = domain(at: start) else { return nil }
        return path(at: end)
    }

    /// `tokenizeProtocolAutolink` (syntax.js:281) and `previousProtocol`
    /// (syntax.js:803).
    private mutating func httpLink(at start: Int, previous: UInt16?) -> Int? {
        guard !has(previous, .alpha) else { return nil }
        var index = start + 1
        while index < n, index - start < 5, has(u[index], .alpha) { index += 1 }
        let scheme = string(start..<index).lowercased()
        guard scheme == "http" || scheme == "https", index + 2 < n,
              u[index] == ascii(":"), u[index + 1] == ascii("/"), u[index + 2] == ascii("/")
        else { return nil }
        index += 3
        guard index < n else { return nil }
        let code = u[index]
        guard !isControl(code), !isWhitespace(code), !isPunctuation(code) else { return nil }
        guard let end = domain(at: index) else { return nil }
        return path(at: end)
    }

    /// `tokenizeDomain` (syntax.js:456): no underscore in the last two
    /// segments, and no dot needed.
    private mutating func domain(at start: Int) -> Int? {
        if let rejected = rejectedDomain,
           start >= rejected.start, start < rejected.end, start <= rejected.lastSegments {
            return nil
        }
        var index = start
        var segmentStart = start
        var lastSegments = start
        var underscoreInLastSegment = false
        var underscoreInLastLastSegment = false
        var seen = false
        while index < n {
            let code = u[index]
            if code == ascii(".") || code == ascii("_") {
                if trail(at: index) { break }
                if code == ascii("_") {
                    underscoreInLastSegment = true
                } else {
                    lastSegments = segmentStart
                    segmentStart = index + 1
                    underscoreInLastLastSegment = underscoreInLastSegment
                    underscoreInLastSegment = false
                }
            } else if isWhitespace(code) || (code != ascii("-") && isPunctuation(code)) {
                break
            } else {
                seen = true
            }
            index += 1
        }
        guard seen else { return nil }
        if underscoreInLastSegment || underscoreInLastLastSegment {
            rejectedDomain = (start: start, end: index, lastSegments: lastSegments)
            return nil
        }
        return index
    }

    /// `tokenizePath` (syntax.js:552): a `)` closes an earlier `(` before it
    /// counts as trailing punctuation.
    private mutating func path(at start: Int) -> Int {
        var index = start
        var open = 0
        var close = 0
        while index < n {
            let code = u[index]
            if code == ascii("(") {
                open += 1
            } else if code == ascii(")"), close < open {
                close += 1
            } else if has(code, .pathPunctuation) {
                if trail(at: index) { break }
                if code == ascii(")") { close += 1 }
            } else if isWhitespace(code) {
                break
            }
            index += 1
        }
        return index
    }

    /// `tokenizeTrail` (syntax.js:629): whether only trailing punctuation,
    /// `]` and character references follow `start` until a space, `<` or
    /// the end. Memoized, so a long run of punctuation stays linear: the
    /// result at every index on the way equals the result at its end.
    private mutating func trail(at start: Int) -> Bool {
        var visited: [Int] = []
        var index = start
        var result = true
        while index < n {
            if trailMemo[index] != 0 {
                result = trailMemo[index] == 1
                break
            }
            visited.append(index)
            let code = u[index]
            if has(code, .trail) {
                index += 1
            } else if code == ascii("&") {
                var end = index + 1
                while end < n, has(u[end], .alpha) { end += 1 }
                guard end > index + 1, end < n, u[end] == ascii(";") else {
                    result = false
                    break
                }
                index = end + 1
            } else if code == ascii("]") {
                guard index + 1 < n else { break }
                let next = u[index + 1]
                if next == ascii("(") || next == ascii("[") || isWhitespace(next) { break }
                index += 1
            } else {
                result = code == ascii("<") || isWhitespace(code)
                break
            }
        }
        for index in visited { trailMemo[index] = result ? 1 : 2 }
        return result
    }

    // MARK: Pass 2: the mdast transform

    /// mdast-util-find-and-replace runs each pattern over every text piece
    /// outside links; a rejected match resumes one code unit after its start.
    private mutating func replace(_ pieces: [Piece], _ pattern: Pattern) -> [Piece] {
        var result: [Piece] = []
        for piece in pieces {
            guard case .text(let text) = piece else {
                result.append(piece)
                continue
            }
            wordRun = 0..<0
            pathRun = 0..<0
            localRun = 0..<0
            label = nil
            domainTail = nil
            var start = text.lowerBound
            var from = text.lowerBound
            while from < text.upperBound, let match = self.match(pattern, in: text, from: from) {
                guard let replacement = match.replacement else {
                    from = match.start + 1
                    continue
                }
                if start < match.start { result.append(.text(start..<match.start)) }
                result += replacement
                start = match.end
                from = match.end
            }
            if start < text.upperBound { result.append(.text(start..<text.upperBound)) }
        }
        return result
    }

    private mutating func match(_ pattern: Pattern, in text: Range<Int>, from: Int) -> Match? {
        for start in from..<text.upperBound {
            let found = switch pattern {
            case .url: urlMatch(at: start, in: text)
            case .email: emailMatch(at: start, in: text)
            }
            if let found { return found }
        }
        return nil
    }

    /// index.js:134, `/(https?:\/\/|www(?=\.))([-.\w]+)([^ \t\r\n]*)/gi`,
    /// replaced by `findUrl` (index.js:151).
    private mutating func urlMatch(at start: Int, in text: Range<Int>) -> Match? {
        let end = text.upperBound
        var domainStart: Int
        let isWww: Bool
        if start + 3 < end, (0...2).allSatisfy({ lower(u[start + $0]) == ascii("w") }), u[start + 3] == ascii(".") {
            domainStart = start + 3
            isWww = true
        } else if start + 6 < end, (0...3).allSatisfy({ lower(u[start + $0]) == codes("http")[$0] }) {
            domainStart = start + 4
            if lower(u[domainStart]) == ascii("s") { domainStart += 1 }
            guard domainStart + 2 < end, u[domainStart] == ascii(":"), u[domainStart + 1] == ascii("/"),
                  u[domainStart + 2] == ascii("/")
            else { return nil }
            domainStart += 3
            isWww = false
        } else {
            return nil
        }
        let domainEnd = Self.runEnd(u, from: domainStart, in: text, run: &wordRun) { has($0, .wordHyphenOrDot) }
        guard domainEnd > domainStart else { return nil }
        let matchEnd = Self.runEnd(u, from: domainEnd, in: text, run: &pathRun) {
            $0 != ascii(" ") && $0 != ascii("\t") && $0 != ascii("\r") && $0 != ascii("\n")
        }
        var match = Match(start: start, end: matchEnd)
        // `www` belongs to the domain.
        if isWww { domainStart = start }
        guard isPrevious(start, in: text, email: false), isCorrectDomain(domainStart..<domainEnd) else { return match }
        let urlEnd = splitURL(domainStart..<matchEnd)
        guard urlEnd > domainStart else { return match }
        match.replacement = [.link(start..<urlEnd, prefix: isWww ? "http://" : "")]
        if urlEnd < matchEnd { match.replacement?.append(.text(urlEnd..<matchEnd)) }
        return match
    }

    /// The end of the run of `member` codes from `start`, reusing the last
    /// run when `start` lies inside it: a rejected match retries one code
    /// later, which would otherwise rescan the same run.
    private static func runEnd(
        _ u: [UInt16], from start: Int, in text: Range<Int>, run: inout Range<Int>, _ member: (UInt16) -> Bool
    ) -> Int {
        if run.lowerBound <= start, start <= run.upperBound { return run.upperBound }
        var end = start
        while end < text.upperBound, member(u[end]) { end += 1 }
        run = start..<end
        return end
    }

    private struct DomainTail {
        var end: Int
        var lastDot: Int?
        var secondLastDot: Int?
        var lastSegmentOK: Bool
        var secondLastSegmentOK: Bool
    }

    /// `isCorrectDomain` (index.js:219): at least two segments, and neither
    /// of the last two has an underscore or lacks an alphanumeric. Cached
    /// by end: `www.` matches retried inside one host share the same tail.
    private mutating func isCorrectDomain(_ domain: Range<Int>) -> Bool {
        if domainTail?.end != domain.upperBound {
            var dots: [Int] = []
            var index = domain.upperBound
            while index > domain.lowerBound, dots.count < 2 {
                index -= 1
                if u[index] == ascii(".") { dots.append(index) }
            }
            let lastDot = dots.first
            let secondLastDot = dots.count > 1 ? dots[1] : nil
            domainTail = DomainTail(
                end: domain.upperBound,
                lastDot: lastDot,
                secondLastDot: secondLastDot,
                lastSegmentOK: lastDot.map { isSegmentOK($0 + 1..<domain.upperBound) } ?? false,
                secondLastSegmentOK: secondLastDot.map { isSegmentOK($0 + 1..<dots[0]) } ?? false
            )
        }
        guard let tail = domainTail, let lastDot = tail.lastDot, lastDot >= domain.lowerBound, tail.lastSegmentOK
        else { return false }
        if let secondLastDot = tail.secondLastDot, secondLastDot >= domain.lowerBound {
            return tail.secondLastSegmentOK
        }
        return isSegmentOK(domain.lowerBound..<lastDot)
    }

    private func isSegmentOK(_ segment: Range<Int>) -> Bool {
        segment.isEmpty || (!u[segment].contains(ascii("_")) && u[segment].contains { has($0, .alphanumeric) })
    }

    /// `splitUrl` (index.js:241): trailing punctuation leaves the link,
    /// except a `)` that closes a `(` inside it. Returns the link's end.
    private func splitURL(_ url: Range<Int>) -> Int {
        var end = url.upperBound
        while end > url.lowerBound, has(u[end - 1], .urlTrailing) { end -= 1 }
        guard end < url.upperBound else { return end }
        let opening = u[url.lowerBound..<end].count(where: { $0 == ascii("(") })
        var closing = u[url.lowerBound..<end].count(where: { $0 == ascii(")") })
        while opening > closing, let paren = u[end..<url.upperBound].firstIndex(of: ascii(")")) {
            end = paren + 1
            closing += 1
        }
        return end
    }

    /// index.js:135, `/(?<=^|\s|\p{P}|\p{S})([-.\w+]+)@([-\w]+(?:\.[-\w]+)+)/gu`,
    /// replaced by `findEmail` (index.js:197). `previous` implies the look
    /// behind, so it alone decides.
    private mutating func emailMatch(at start: Int, in text: Range<Int>) -> Match? {
        guard isPrevious(start, in: text, email: true) else { return nil }
        let at = Self.runEnd(u, from: start, in: text, run: &localRun) { has($0, .emailLocal) }
        guard at > start, at < text.upperBound, u[at] == ascii("@") else { return nil }
        if label?.at != at { label = (at, emailLabelEnd(after: at, in: text)) }
        guard let end = label?.end else { return nil }
        let last = u[end - 1]
        let rejected = has(last, .digit) || last == ascii("-") || last == ascii("_")
        return Match(start: start, end: end, replacement: rejected ? nil : [.link(start..<end, prefix: "mailto:")])
    }

    /// The end of `[-\w]+(?:\.[-\w]+)+` after the `@`, nil without a dot.
    /// Cached, since every start in the local part shares it.
    private func emailLabelEnd(after at: Int, in text: Range<Int>) -> Int? {
        let end = text.upperBound
        var index = at + 1
        while index < end, has(u[index], .wordOrHyphen) { index += 1 }
        guard index > at + 1 else { return nil }
        var segments = 0
        while index + 1 < end, u[index] == ascii("."), has(u[index + 1], .wordOrHyphen) {
            index += 1
            while index < end, has(u[index], .wordOrHyphen) { index += 1 }
            segments += 1
        }
        return segments > 0 ? index : nil
    }

    /// `previous` (index.js:270): the start, white space or punctuation
    /// comes before a match, and no slash before an email.
    private func isPrevious(_ start: Int, in text: Range<Int>, email: Bool) -> Bool {
        guard start > text.lowerBound else { return true }
        let code = u[start - 1]
        return (isWhitespace(code) || isPunctuation(code)) && !(email && code == ascii("/"))
    }
}

// MARK: Character classes

private func ascii(_ scalar: Unicode.Scalar) -> UInt16 {
    UInt16(scalar.value)
}

private func codes(_ string: String) -> [UInt16] {
    Array(string.utf16)
}

private func lower(_ code: UInt16) -> UInt16 {
    (65...90).contains(code) ? code + 32 : code
}

private struct CharacterClass: OptionSet {
    let rawValue: UInt16
    static let alpha = CharacterClass(rawValue: 1 << 0)
    static let digit = CharacterClass(rawValue: 1 << 1)
    static let alphanumeric: CharacterClass = [.alpha, .digit]
    /// `gfmAtext` (syntax.js:823).
    static let atext = CharacterClass(rawValue: 1 << 2)
    /// The codes `pathInside` checks for a trail (syntax.js:567).
    static let pathPunctuation = CharacterClass(rawValue: 1 << 3)
    /// The codes `trail` consumes (syntax.js:642).
    static let trail = CharacterClass(rawValue: 1 << 4)
    /// The codes `splitUrl` trims (index.js:242).
    static let urlTrailing = CharacterClass(rawValue: 1 << 5)
    /// `[\w-]`.
    static let wordOrHyphen = CharacterClass(rawValue: 1 << 6)
    /// `[\w\-.]`.
    static let wordHyphenOrDot = CharacterClass(rawValue: 1 << 7)
    /// `[\w+\-.]`.
    static let emailLocal = CharacterClass(rawValue: 1 << 8)
    /// ASCII codes in `\p{P}|\p{S}`.
    static let punctuation = CharacterClass(rawValue: 1 << 9)
}

private let asciiClasses: [CharacterClass] = {
    var table = [CharacterClass](repeating: [], count: 128)
    func add(_ characters: String, _ member: CharacterClass) {
        for scalar in characters.unicodeScalars { table[Int(scalar.value)].insert(member) }
    }
    let letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
    let digits = "0123456789"
    add(letters, .alpha)
    add(digits, .digit)
    add(letters + digits + "+-._", .atext)
    add("!\"&')*,.:;<?]_~", .pathPunctuation)
    add("!\"')*,.:;?_~", .trail)
    add("!\"&'),.:;<>?]}", .urlTrailing)
    add(letters + digits + "_-", .wordOrHyphen)
    add(letters + digits + "_-.", .wordHyphenOrDot)
    add(letters + digits + "_+-.", .emailLocal)
    add("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~", .punctuation)
    return table
}()

private func has(_ code: UInt16?, _ member: CharacterClass) -> Bool {
    guard let code, code < 128 else { return false }
    return !asciiClasses[Int(code)].isDisjoint(with: member)
}

/// `markdownLineEndingOrSpace`: micromark turns tabs and line endings into
/// negative codes.
private func isLineEndingOrSpace(_ code: UInt16) -> Bool {
    code == 0x09 || code == 0x0A || code == 0x0D || code == 0x20
}

/// `asciiControl`.
private func isControl(_ code: UInt16) -> Bool {
    code < 0x20 || code == 0x7F
}

/// `unicodeWhitespace`, JavaScript's `\s`.
private func isWhitespace(_ code: UInt16) -> Bool {
    switch code {
    case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
    default: false
    }
}

/// `unicodePunctuation`, `\p{P}|\p{S}` on one UTF-16 code unit.
private func isPunctuation(_ code: UInt16) -> Bool {
    if code < 128 { return has(code, .punctuation) }
    guard let scalar = Unicode.Scalar(code) else { return false }
    switch scalar.properties.generalCategory {
    case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
         .finalPunctuation, .otherPunctuation, .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
        return true
    default:
        return false
    }
}
