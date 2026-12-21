import CoderModels
import Foundation

// The stored draft's format. The web keeps the editor's serialized state so
// that file-reference and skill chips survive navigation, and reads a plain
// string as a legacy text draft (`draftStorage.ts`). The app's editor keeps
// its chips beside the text, so it stores them as a list: a draft with chips
// is JSON, and a draft without chips stays plain text, which every app
// version reads.

extension EditorContent {
    /// The content of a stored draft. Anything that is not a draft of this
    /// format is a text draft; a chip this version cannot read is dropped.
    init(storedDraft raw: String?) {
        guard let raw else {
            self.init(text: "", chips: [])
            return
        }
        guard raw.hasPrefix("{"), let draft = try? JSONDecoder().decode(StoredDraft.self, from: Data(raw.utf8)) else {
            self.init(text: raw, chips: [])
            return
        }
        self.init(text: draft.text, chips: draft.chips.compactMap(\.chip))
    }

    /// What to store, or nil to remove the draft: the web keeps a draft that
    /// has text or a chip (`useConversationEditingState.ts:265-271`,
    /// `AgentCreateForm.tsx:159`).
    var storedDraft: String? {
        if chips.isEmpty {
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        }
        let draft = StoredDraft(version: StoredDraft.currentVersion, text: text, chips: chips.map(StoredChip.init))
        let encoder = JSONEncoder()
        // The same draft always reads back as the same string.
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(draft) else { return text }
        return String(decoding: data, as: UTF8.self)
    }
}

private struct StoredDraft: Codable {
    static let currentVersion = 1
    var version: Int
    var text: String
    var chips: [StoredChip]
}

private struct StoredChip: Codable {
    var type: String
    var source: String?
    var name: String?
    var fileName: String?
    var startLine: Int?
    var endLine: Int?
    var content: String?
    var text: String?

    enum CodingKeys: String, CodingKey {
        case type, source, name, content, text
        case fileName = "file_name"
        case startLine = "start_line"
        case endLine = "end_line"
    }

    /// Never fails, so one unreadable chip leaves the others: a chip of a
    /// kind or shape this version does not know reads as an unknown type.
    init(from decoder: any Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        type = (try? container?.decode(String.self, forKey: .type)) ?? ""
        source = try? container?.decode(String.self, forKey: .source)
        name = try? container?.decode(String.self, forKey: .name)
        fileName = try? container?.decode(String.self, forKey: .fileName)
        startLine = try? container?.decode(Int.self, forKey: .startLine)
        endLine = try? container?.decode(Int.self, forKey: .endLine)
        content = try? container?.decode(String.self, forKey: .content)
        text = try? container?.decode(String.self, forKey: .text)
    }

    init(_ chip: ComposerChip) {
        switch chip {
        case .skill(let source, let name):
            type = "skill"
            self.source = source.rawValue
            self.name = name
        case .fileReference(let fileName, let startLine, let endLine, let content):
            type = "file-reference"
            self.fileName = fileName
            self.startLine = startLine
            self.endLine = endLine
            self.content = content
        case .lineComment(let comment):
            type = "line-comment"
            fileName = comment.fileName
            startLine = comment.startLine
            endLine = comment.endLine
            content = comment.content
            text = comment.text
        }
    }

    var chip: ComposerChip? {
        switch type {
        case "skill":
            guard let source, let name else { return nil }
            return .skill(source: ChatSkillSource(rawValue: source), name: name)
        case "file-reference":
            guard let fileName, let startLine, let endLine, let content else { return nil }
            return .fileReference(fileName: fileName, startLine: startLine, endLine: endLine, content: content)
        case "line-comment":
            guard let fileName, let startLine, let endLine, let content, let text else { return nil }
            return .lineComment(ComposerLineComment(fileName: fileName, startLine: startLine, endLine: endLine, content: content, text: text))
        default:
            return nil
        }
    }
}

/// `SavedQueuedEdit` (`useConversationEditingState.ts:48-65`): text typed in
/// a queued edit, as a stored draft, and the row content it was typed
/// against.
struct SavedQueuedEdit: Codable, Equatable {
    var base: String
    var state: String

    init(base: String, state: String) {
        self.base = base
        self.state = state
    }

    /// Nil for anything that is not a saved edit.
    init?(stored raw: String?) {
        guard let raw, let saved = try? JSONDecoder().decode(Self.self, from: Data(raw.utf8)) else { return nil }
        self = saved
    }

    var stored: String? { Self.sortedJSON(self) }

    /// A row's content as `base` holds it. Sorted keys encode an unchanged
    /// row the same way on every load.
    static func base(_ content: [ChatMessagePart]?) -> String? { sortedJSON(content ?? []) }

    private static func sortedJSON(_ value: some Encodable) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) }
    }
}
