import CoderAPI
import DiffKit
import Foundation
import Observation

struct HiddenLinesDisplay: Equatable {
    let expanded: ExpandedDiff
    let loading: Int?
    let failure: HiddenLinesModel.Failure?
}

/// The unchanged lines a user opened in the Working diff (DECISIONS P71). Never saved.
@MainActor
@Observable
final class HiddenLinesModel {
    enum End { case start, end, all }
    struct Failure: Equatable { let stretch: Int; let message: String; let detail: String? }
    struct FileState {
        let patch: GitFileDiff
        var text: WorkspaceText?
        var opened: [Int: OpenedLines] = [:]
        var loading: Int?
        var failure: Failure?
    }
    private struct Key: Hashable { let root: String; let name: String }
    private var states: [Key: FileState] = [:]
    @ObservationIgnored private let read: @Sendable (_ repoRoot: String, _ path: String) async throws -> WorkspaceText

    init(read: @escaping @Sendable (_ repoRoot: String, _ path: String) async throws -> WorkspaceText) {
        self.read = read
    }

    func state(root: String, file: GitFileDiff) -> FileState {
        let key = Key(root: root, name: file.name)
        guard let stored = states[key], stored.patch == file else { return FileState(patch: file) }
        return stored
    }

    func dropChanged(files: (_ root: String) -> [GitFileDiff]) {
        let next = states.filter { key, state in files(key.root).contains(state.patch) }
        guard next.count != states.count else { return }
        states = next
    }

    func expanded(root: String, file: GitFileDiff) -> ExpandedDiff? {
        guard file.isExpandable else { return nil }
        let state = state(root: root, file: file)
        return file.expanded(with: state.text, opened: state.opened)
    }

    func open(_ hidden: HiddenLines, _ end: End, root: String, file: GitFileDiff) async {
        let key = Key(root: root, name: file.name)
        var state = state(root: root, file: file)
        if state.loading != nil { return }
        state.failure = nil
        if state.text == nil {
            state.loading = hidden.stretch
            states[key] = state
            do {
                let text = try await read(root, file.name)
                let matches = await Self.matches(file, text)
                guard states[key]?.patch == file else { return }
                state.loading = nil
                if !matches {
                    state.failure = Failure(stretch: hidden.stretch,
                        message: L10n.string("diff.hidden.changed"),
                        detail: L10n.string("diff.hidden.changed.detail"))
                } else {
                    state.text = text
                }
            } catch {
                guard states[key]?.patch == file else { return }
                state.loading = nil
                let content = ErrorAlertContent(error, fallback: L10n.string("diff.hidden.failed"))
                state.failure = Failure(stretch: hidden.stretch, message: content.message, detail: content.detail)
            }
            states[key] = state
            if state.failure != nil { return }
        }
        let before = state.opened[hidden.stretch] ?? OpenedLines()
        switch end {
        case .start:
            state.opened[hidden.stretch] = OpenedLines(fromStart: before.fromStart + HiddenLines.linesPerStep, fromEnd: before.fromEnd)
        case .end:
            state.opened[hidden.stretch] = OpenedLines(fromStart: before.fromStart, fromEnd: before.fromEnd + HiddenLines.linesPerStep)
        case .all:
            state.opened[hidden.stretch] = OpenedLines(fromStart: .max, fromEnd: .max)
        }
        states[key] = state
    }

    @concurrent
    private static func matches(_ file: GitFileDiff, _ text: WorkspaceText) async -> Bool {
        file.matches(text)
    }
}
