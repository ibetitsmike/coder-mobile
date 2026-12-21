import Foundation

// Matching what the user said to a question's options. The words are English, as the app's strings
// are; digits match in any language.

/// The option a spoken answer names, by label or by number ("2", "two",
/// "the second one", "option 2"). Nil when nothing, or more than one
/// option, matches.
public func matchSpokenOption(_ spoken: String, labels: [String]) -> Int? {
    let heard = canonical(spoken)
    guard !heard.isEmpty, !labels.isEmpty else { return nil }
    let options = labels.map(canonical)

    if let exact = unique(options.indices.filter { options[$0] == heard }) { return exact }
    let words = heard.split(separator: " ").map(String.init)
    if words.allSatisfy({ fillerWords.contains($0) || spokenNumber($0) != nil }),
       let index = numberedOption(words, count: labels.count) {
        return index
    }
    let padded = " \(heard) "
    let containing = options.indices.filter { !options[$0].isEmpty && padded.contains(" \(options[$0]) ") }
    if let index = unique(containing) { return index }
    if heard.count >= 3 {
        let contained = options.indices.filter { " \(options[$0]) ".contains(padded) }
        if let index = unique(contained) { return index }
    }
    return numberedOption(words, count: labels.count)
}

/// "Yes" to the option repeated back, with no "no" in it.
public func isSpokenYes(_ spoken: String) -> Bool {
    let heard = " \(canonical(spoken)) "
    return yesPhrases.contains { heard.contains(" \($0) ") } && !isSpokenNo(spoken)
}

public func isSpokenNo(_ spoken: String) -> Bool {
    let heard = " \(canonical(spoken)) "
    return noPhrases.contains { heard.contains(" \($0) ") }
}

private let yesPhrases = ["yes", "yeah", "yep", "yup", "sure", "correct", "right", "confirm", "ok", "okay", "do it", "send it", "go ahead"]
private let noPhrases = ["no", "nope", "nah", "wrong", "cancel", "not that"]
private let fillerWords: Set<String> = ["option", "number", "the", "choice", "answer", "pick", "choose", "please", "i", "want", "go", "with", "um", "uh"]

private let numberWords = ["two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10]
private let ordinalWords = ["first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10]

/// Lowercased, punctuation dropped, and number words from two up as digits,
/// so "Two workers" matches the label "2 workers". "One" stays a word, as
/// in "the second one".
private func canonical(_ text: String) -> String {
    let letters = text.lowercased().map { $0.isLetter || $0.isNumber || $0 == "'" ? $0 : " " }
    return String(letters)
        .replacingOccurrences(of: "'", with: "")
        .split(separator: " ")
        .map { numberWords[String($0)].map(String.init) ?? String($0) }
        .joined(separator: " ")
}

private enum SpokenNumber {
    case ordinal(Int)
    case cardinal(Int)
}

private func spokenNumber(_ word: String) -> SpokenNumber? {
    if let ordinal = ordinalWords[word] { return .ordinal(ordinal) }
    if word == "one" { return .cardinal(1) }
    let digits = word.replacing(/(st|nd|rd|th)$/, with: "")
    if let value = Int(digits) { return digits == word ? .cardinal(value) : .ordinal(value) }
    return nil
}

/// The one number said, an ordinal winning over the "one" of "the second
/// one".
private func numberedOption(_ words: [String], count: Int) -> Int? {
    let numbers = words.compactMap(spokenNumber)
    let ordinals = Set(numbers.compactMap { if case .ordinal(let n) = $0 { n } else { nil } })
    let cardinals = Set(numbers.compactMap { if case .cardinal(let n) = $0 { n } else { nil } })
    let chosen: Int? = if ordinals.count == 1 { ordinals.first } else if ordinals.isEmpty, cardinals.count == 1 { cardinals.first } else { nil }
    guard let chosen, (1...count).contains(chosen) else { return nil }
    return chosen - 1
}

private func unique(_ indices: [Int]) -> Int? {
    indices.count == 1 ? indices[0] : nil
}
