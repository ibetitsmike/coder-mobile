import CoderModels
import Foundation

/// The model a spawn row names (`spawnModelDisplay.ts`).
public struct SpawnModelDisplay: Hashable, Sendable {
    public var modelLabel: String?
    public var effortLabel: String?

    public init(modelLabel: String? = nil, effortLabel: String? = nil) {
        self.modelLabel = modelLabel
        self.effortLabel = effortLabel
    }
}

/// Nil `models` means the lookup is still loading or failed.
func resolveSpawnModelDisplay(models: [ChatModel]?, modelID: String?, reasoningEffort: String?) -> SpawnModelDisplay {
    guard let modelID, !modelID.isEmpty, let model = models?.first(where: { $0.id == modelID }) else {
        return SpawnModelDisplay()
    }
    let displayName = model.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    let modelLabel = displayName.isEmpty ? model.model.trimmingCharacters(in: .whitespacesAndNewlines) : displayName
    let effort = model.resolvedSpawnEffort(reasoningEffort)
    return SpawnModelDisplay(modelLabel: modelLabel, effortLabel: effort == "none" ? nil : effort)
}

/// The spawn model IDs a transcript's rows may name. Only a full UUID is
/// looked up: the server's route takes nothing else, and a streaming
/// argument can hold part of one.
func spawnModelIDs(messages: [ChatMessage], streamToolCalls: [StreamToolCall]) -> Set<String> {
    var ids = Set<String>()
    func add(name: String?, args: JSONValue?) {
        guard let name, let descriptor = subagentDescriptor(name: name, args: args, result: nil),
              descriptor.action == .spawn, let id = descriptor.modelID, UUID(uuidString: id) != nil
        else { return }
        ids.insert(id)
    }
    for message in messages {
        for part in message.content ?? [] {
            if case .toolCall(let call) = part { add(name: call.toolName, args: call.args) }
        }
    }
    for call in streamToolCalls { add(name: call.name, args: call.args) }
    return ids
}
