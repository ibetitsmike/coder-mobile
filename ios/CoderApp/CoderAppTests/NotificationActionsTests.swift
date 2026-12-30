import CoderAPI
import CoderModels
import CoderNotifications
import ConversationFeature
import Foundation
import Testing
import UserNotifications
@testable import CoderApp

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct NotificationActionsTests {
    private let question = AlertAction.answer(chatID: "same", toolID: "q", choices: ["Postgres"])

    private func content(_ action: AlertAction?, _ h: RefreshHarness) throws -> UNMutableNotificationContent {
        let account = try h.add("one.test", .init(questions: true, buildFailures: true))
        let content = UNMutableNotificationContent()
        content.userInfo[LocalNotifications.accountKey] = NotificationSchedule(scope: account.notificationScope, defaults: h.defaults).deliveryID()
        NotificationActions.set(action, on: content)
        return content
    }

    private func body(_ h: RefreshHarness) async throws -> [String: Any] {
        let sent = await h.server.bodies
        try #require(sent.count == 1)
        let json = try #require(sent[0].split(separator: " ", maxSplits: 1).last)
        return try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    @Test func aQuestionOffersItsChoicesAndAReply() throws {
        let content = UNMutableNotificationContent()
        NotificationActions.set(.answer(chatID: "c", toolID: "q", choices: ["Postgres", "SQLite"]), on: content)
        let category = try #require(NotificationActions.category(for: content))
        #expect(category.identifier == content.categoryIdentifier)
        #expect(category.actions.map(\.title) == ["Postgres", "SQLite", "Reply"])
        #expect(category.actions.last is UNTextInputNotificationAction)
        #expect(category.actions.allSatisfy { $0.options == .authenticationRequired })
        NotificationActions.set(nil, on: content)
        #expect(NotificationActions.category(for: content) == nil)
        #expect(content.categoryIdentifier.isEmpty)
    }

    @Test(arguments: [(9, true), (10, false)])
    func aQuestionWithMoreChoicesThanFitOpensTheChat(count: Int, hasAction: Bool) throws {
        let args = JSONValue.object(["questions": .array([.object([
            "question": .string("Which?"), "options": .array((0..<count).map { .object(["label": .string("\($0)")]) }),
        ])])])
        let call = try JSONSerialization.jsonObject(with: JSONEncoder().encode(args))
        let row: [String: Any] = [
            "id": 1, "chat_id": "same", "created_at": "2026-11-20T10:00:00Z", "role": "assistant",
            "content": [["type": "tool-call", "tool_call_id": "q", "tool_name": "ask_user_question", "args": call]],
        ]
        let message = try WireJSON.decoder.decode(ChatMessage.self, from: JSONSerialization.data(withJSONObject: row))
        let alert = try #require(PendingAlert(pendingInput([message]), chatID: "same"))
        #expect(alert.body == "Which?")
        #expect((alert.action != nil) == hasAction)
    }

    @Test func anOlderAsyncQuestionMakesAnAlert() throws {
        let args = JSONValue.object([
            "questions": .array([.object([
                "question": .string("Which?"), "options": .array([.object(["label": .string("Postgres")])]),
            ])]),
            "async": .bool(true),
        ])
        let call = try JSONSerialization.jsonObject(with: JSONEncoder().encode(args))
        let rows: [[String: Any]] = [
            ["id": 1, "chat_id": "same", "created_at": "2026-11-20T10:00:01Z", "role": "user", "content": [["type": "text", "text": "Ask"]]],
            ["id": 2, "chat_id": "same", "created_at": "2026-11-20T10:00:02Z", "role": "assistant", "content": [["type": "tool-call", "tool_call_id": "q", "tool_name": "ask_user_question", "args": call]]],
            ["id": 3, "chat_id": "same", "created_at": "2026-11-20T10:00:03Z", "role": "tool", "content": [["type": "tool-result", "tool_call_id": "q", "tool_name": "ask_user_question", "result": call, "is_error": false]]],
            ["id": 4, "chat_id": "same", "created_at": "2026-11-20T10:00:04Z", "role": "user", "content": [["type": "text", "text": "Continue"]]],
            ["id": 5, "chat_id": "same", "created_at": "2026-11-20T10:00:05Z", "role": "assistant", "content": [["type": "text", "text": "Done."]]],
        ]
        let messages = try WireJSON.decoder.decode([ChatMessage].self, from: JSONSerialization.data(withJSONObject: rows))
        let alert = try #require(PendingAlert(pendingInput(messages), chatID: "same"))
        #expect(alert.questionID == "q")
    }

    @Test(arguments: [(NotificationActions.Choice.option(0), "Postgres"), (.reply(" MySQL "), "Other: MySQL")])
    func anAnswerContinuesTheChatWithItsSettings(choice: NotificationActions.Choice, text: String) async throws {
        let h = try await RefreshHarness()
        #expect(await NotificationActions.perform(choice, content: try content(question, h), in: h.app) == nil)
        let body = try await body(h)
        #expect((body["content"] as? [[String: Any]])?.first?["text"] as? String == text)
        #expect(body["model_config_id"] as? String == (await h.server.chat).lastModelConfigID)
    }

    @Test func anAnsweredQuestionTakesNoSecondAnswer() async throws {
        let h = try await RefreshHarness()
        await h.server.answer()
        let failure = await NotificationActions.perform(.option(0), content: try content(question, h), in: h.app)
        #expect(failure == .init(message: "This question is no longer open", canRepeat: false))
        #expect(await h.server.bodies.isEmpty)
    }

    @Test(arguments: ["offline", "locked", "empty"])
    func anAnswerThatCannotGoOutSaysSo(reason: String) async throws {
        let h = try await RefreshHarness()
        let content = try content(question, h)
        switch reason {
        case "offline": await h.server.disconnect("one.test")
        case "locked": h.app.requireBiometry = true
        default: break
        }
        let failure = await NotificationActions.perform(reason == "empty" ? .reply(" ") : .option(0), content: content, in: h.app)
        #expect(failure == .init(message: "Your answer was not sent", canRepeat: true))
        #expect(await h.server.bodies.isEmpty)
    }

    @Test func aSignOutWhileAnAnswerGoesOutLeavesNoNote() async throws {
        let h = try await RefreshHarness()
        let content = try content(question, h)
        await h.server.hold()
        let work = Task { await NotificationActions.perform(.option(0), content: content, in: h.app) }
        while await !h.server.waiting { try Task.checkCancellation(); await Task.yield() }
        await h.server.disconnect("one.test")
        h.app.auth.accounts.markSignedOut(h.app.auth.accounts.accounts[0].deployment)
        await h.server.resume()
        #expect(await work.value == nil)
        #expect(await h.server.bodies.isEmpty)
    }

    @Test(arguments: [WorkspaceTransition.start, .stop])
    func retryRepeatsTheFailedBuild(transition: WorkspaceTransition) async throws {
        let h = try await RefreshHarness()
        await h.server.build(transition, at: h.start)
        let action = AlertAction.retryBuild(workspaceID: "workspace", failedAt: h.start.addingTimeInterval(5))
        #expect(await NotificationActions.perform(.retry, content: try content(action, h), in: h.app) == nil)
        #expect(try await body(h)["transition"] as? String == transition.rawValue)
    }

    @Test(arguments: [(WorkspaceTransition.start, 10.0), (.delete, 0)])
    func retryLeavesANewerBuildAndADeleteAlone(transition: WorkspaceTransition, offset: Double) async throws {
        let h = try await RefreshHarness()
        await h.server.build(transition, at: h.start.addingTimeInterval(offset))
        let action = AlertAction.retryBuild(workspaceID: "workspace", failedAt: h.start.addingTimeInterval(5))
        let failure = await NotificationActions.perform(.retry, content: try content(action, h), in: h.app)
        #expect(failure == .init(message: "This build can no longer be retried", canRepeat: false))
        #expect(await h.server.bodies.isEmpty)
    }
}
