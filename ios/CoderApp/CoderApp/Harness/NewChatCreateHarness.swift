#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// `Debug-NewChatCreate`: New chat in a full-screen cover over the Agents
/// stack, as in the shell. It sends its sample prompt on its own, then the
/// create takes 0.6 s, the chat record 0.4 s and the newest page 1.0 s, so
/// a recording shows the cover closing onto the opening chat.
@MainActor
struct HarnessNewChatCreate: View {
    private let cache: QueryCache
    @State private var newChat: NewChatModel
    @State private var showsNewChat = true
    @State private var path: [HarnessOpenedChat] = []
    private let sentContent = HarnessSentContent()

    init() {
        let cache = QueryCache()
        self.cache = cache
        let sent = sentContent
        let created = Self.chat(now: Date())
        _newChat = State(initialValue: NewChatHarness.model(cache: cache) { request in
            sent.parts = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(request.content))) as? [[String: Any]] ?? []
            try await Task.sleep(for: .seconds(0.6))
            return created
        })
    }

    static func chat(now: Date) -> Chat {
        AgentsHarness.chat(20, "Fix the quota 500 for users in no groups", status: "running", ago: 0, now: now, extra: [:])
    }

    var body: some View {
        TabView(selection: .constant(0)) {
            Tab("Agents", image: "coder.agents", value: 0) {
                NavigationStack(path: $path) {
                    List(["Fix flaky provisioner test", "Upgrade the Postgres driver", "Triage the nightly failures"], id: \.self) {
                        Text(verbatim: $0)
                    }
                    .navigationTitle("Agents")
                    .navigationDestination(for: HarnessOpenedChat.self) { opened in
                        ConversationView(model: opened.conversation, composer: opened.composer, workspaceName: "coder-dev-jordan")
                    }
                }
            }
            Tab("Workspaces", systemImage: "display", value: 1) { Color.clear }
            Tab("Settings", systemImage: "slider.horizontal.3", value: 2) { Color.clear }
        }
        .fullScreenCover(isPresented: $showsNewChat) {
            NewChatView(model: newChat, onClose: {}, onCreated: open)
                .task {
                    try? await Task.sleep(for: .seconds(1.5))
                    newChat.submit(onCreated: open)
                }
        }
    }

    private func open(_ chat: Chat) {
        let now = Date()
        let parts = sentContent.parts.map { part -> [String: Any] in
            var part = part
            if part["type"] as? String == "file" { part["media_type"] = "text/plain" }
            return part
        }
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": [["id": 1, "chat_id": chat.id, "created_at": AgentsHarness.stamp(now), "role": "user", "content": parts]],
            "queued_messages": [],
            "has_more": false,
        ])
        let empty = AgentsHarness.decode(ChatMessagesResponse.self, ["messages": [], "queued_messages": [], "has_more": false])
        let service = ConversationService(
            getChat: {
                try await Task.sleep(for: .seconds(0.4))
                return chat
            },
            fetchMessages: { beforeID, _, _ in
                guard beforeID == nil else { return empty }
                try await Task.sleep(for: .seconds(1.0))
                return page
            },
            streamEvents: { _, _ in
                AsyncStream { $0.yield(.open) }
            }
        )
        let conversation = ConversationModel(chatID: chat.id, service: service, cache: cache, registry: ChatStoreRegistry())
        if let first = newChat.createdFirstMessage, first.chatID == chat.id {
            conversation.showOptimisticFirstMessage(first.content, modelConfigID: first.modelConfigID)
        }
        let opened = HarnessOpenedChat(conversation: conversation, composer: ConversationHarness.composer(for: conversation, chat: chat, cache: cache))
        showsNewChat = false
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { path = [opened] }
    }
}

/// `Debug-ChatLoading`: an open chat whose newest page never loads, so the
/// loading layout stays: the top bar, the skeleton and the composer.
@MainActor
enum ChatLoadingHarness {
    static func screen() -> AnyView {
        let chat = AgentsHarness.chat(2, "Fix flaky provisioner test", status: "running", ago: 10, now: Date(), extra: [:])
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in
                try await Task.sleep(for: .seconds(3600))
                throw CancellationError()
            },
            streamEvents: { _, _ in AsyncStream { $0.finish() } }
        )
        let model = ConversationModel(chatID: chat.id, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
        return AnyView(HarnessConversation(model: model))
    }
}

private struct HarnessOpenedChat: Hashable {
    let conversation: ConversationModel
    let composer: ComposerModel

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.conversation === rhs.conversation }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(conversation)) }
}

/// The created chat's content, which the fake server returns as its first
/// message.
private final class HarnessSentContent: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [[String: Any]] = []

    var parts: [[String: Any]] {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
#endif
