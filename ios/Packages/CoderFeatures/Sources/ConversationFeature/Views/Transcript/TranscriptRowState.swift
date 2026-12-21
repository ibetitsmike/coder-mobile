import Observation
import SwiftUI

/// View state inside transcript rows (an expanded tool card, an opened
/// thinking block, a question being answered), kept for the whole
/// conversation. Cells are reused, so state held by a cell's views would
/// reset when its row scrolls away, and the row would come back at another
/// height.
@MainActor
final class TranscriptRowStore {
    private var slots: [String: AnyObject] = [:]

    func slot<Value>(_ key: String, default makeDefault: () -> Value) -> RowStateSlot<Value> {
        if let slot = slots[key] as? RowStateSlot<Value> { return slot }
        let slot = RowStateSlot(makeDefault())
        slots[key] = slot
        return slot
    }
}

/// One value, observed on its own, so a change redraws only its readers.
@MainActor
@Observable
final class RowStateSlot<Value> {
    var value: Value

    init(_ value: Value) { self.value = value }
}

/// Where in the store a view's state lives: the row, then the block or tool
/// call inside it.
struct RowStateScope: Sendable {
    let store: TranscriptRowStore
    let path: String

    static func toolPath(_ id: String) -> String { "tool:\(id)" }

    func appending(_ component: String) -> RowStateScope {
        RowStateScope(store: store, path: "\(path)/\(component)")
    }
}

extension EnvironmentValues {
    @Entry var rowStateScope: RowStateScope?
}

extension View {
    /// Nests the state of the views inside under `component`.
    func rowStateScope(_ component: String) -> some View {
        modifier(RowStateScopeModifier(component: component, isRoot: false))
    }

    /// Keys the state of the views inside by tool call, so it survives the
    /// live row becoming a message row.
    func rowStateScope(toolCallID: String) -> some View {
        modifier(RowStateScopeModifier(component: RowStateScope.toolPath(toolCallID), isRoot: true))
    }
}

private struct RowStateScopeModifier: ViewModifier {
    let component: String
    let isRoot: Bool
    @Environment(\.rowStateScope) private var scope

    func body(content: Content) -> some View {
        content.environment(\.rowStateScope, scope.map {
            isRoot ? RowStateScope(store: $0.store, path: component) : $0.appending(component)
        })
    }
}

/// `@State` that lives in the conversation's row store when the view is in
/// a transcript, and in the view otherwise.
@MainActor
@propertyWrapper
struct RowState<Value>: DynamicProperty {
    @Environment(\.rowStateScope) private var scope
    @State private var local: Value
    private let name: String

    init(wrappedValue: Value, _ name: String) {
        _local = State(initialValue: wrappedValue)
        self.name = name
    }

    var wrappedValue: Value {
        get { slot?.value ?? local }
        nonmutating set {
            if let slot { slot.value = newValue } else { local = newValue }
        }
    }

    var projectedValue: Binding<Value> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }

    private var slot: RowStateSlot<Value>? {
        guard let scope else { return nil }
        let initial = local
        return scope.store.slot("\(scope.path)#\(name)", default: { initial })
    }
}

/// `useMessageScrollerUserLayoutIntent` (`vendor/message-scroller`): what
/// a disclosure in a transcript row calls before the reader expands or
/// collapses it, so the transcript stops following the end.
struct TranscriptLayoutIntent: Sendable {
    let action: @MainActor @Sendable (_ revealEnd: Bool) -> Void

    @MainActor
    func callAsFunction(revealEnd: Bool = false) { action(revealEnd) }
}

/// A discrete size change coming in a streaming row (the thinking
/// disclosure closing as text starts), which lands at once like a toggle.
struct TranscriptResizeIntent: Sendable {
    let action: @MainActor @Sendable () -> Void

    @MainActor
    func callAsFunction() { action() }
}

/// Scrolls the transcript to a user row (`jumpToUserMessage`,
/// `ConversationTimeline.tsx:445-447`).
struct UserMessageJump: Sendable {
    let action: @MainActor @Sendable (_ rowID: String) -> Void

    @MainActor
    func callAsFunction(_ rowID: String) { action(rowID) }
}

extension EnvironmentValues {
    @Entry var transcriptLayoutIntent: TranscriptLayoutIntent?
    @Entry var transcriptResizeIntent: TranscriptResizeIntent?
    @Entry var userMessageJump: UserMessageJump?
}
