import Foundation

/// The model and the server read it, so it is not localized.
func asyncAnswerPrefix(_ toolID: String) -> String {
    "Answer to ask_user_question call \(toolID):\n"
}

func parseAsyncAnswer(_ text: String) -> (toolID: String, body: String)? {
    let lead = "Answer to ask_user_question call "
    guard text.hasPrefix(lead) else { return nil }
    let rest = text.dropFirst(lead.count)
    guard let lineEnd = rest.firstIndex(of: "\n") else {
        guard rest.last == ":" else { return nil }
        let id = rest.dropLast()
        return id.isEmpty ? nil : (toolID: String(id), body: "")
    }
    let line = rest[..<lineEnd]
    guard line.last == ":" else { return nil }
    let id = line.dropLast()
    guard !id.isEmpty else { return nil }
    let bodyStart = rest.index(after: lineEnd)
    return (toolID: String(id), body: String(rest[bodyStart...]))
}

public func answerMessage(_ text: String, toolID: String, isAsync: Bool) -> String {
    isAsync ? asyncAnswerPrefix(toolID) + text : text
}
