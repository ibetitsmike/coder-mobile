import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import AutomationsFeature

private let actionTextUserID = "0b000000-0000-4000-8000-000000000001"
private let actionTextOtherOwnerID = "0b000000-0000-4000-8000-000000000002"
private let actionTextChatID = "0c000000-0000-4000-8000-000000000001"

private func actionTextDecode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
    try WireJSON.decoder.decode(type, from: JSONSerialization.data(withJSONObject: object))
}

private func actionTextAutomation(
    name: String = "Automation",
    ownerID: String = actionTextUserID,
    ownerName: String? = nil,
    kind: String = "schedule",
    isEnabled: Bool = true,
    targetMode: String = "new_chat",
    targetChat: [String: Any]? = nil
) throws -> Automation {
    var value: [String: Any] = [
        "id": "0f000000-0000-4000-8000-000000000001",
        "organization_id": "0a000000-0000-4000-8000-000000000001",
        "owner_id": ownerID, "name": name, "kind": kind, "enabled": isEnabled,
        "target_mode": targetMode, "target_chat_id": actionTextChatID,
    ]
    if let ownerName { value["owner"] = ["name": ownerName] }
    if let targetChat { value["target_chat"] = targetChat }
    return try actionTextDecode(Automation.self, value)
}

private func actionTextRun(
    outcome: String = "accepted", reason: String? = nil, at: String? = "2026-01-02T00:00:00Z"
) throws -> AutomationRun {
    var value: [String: Any] = ["outcome": outcome]
    if let reason { value["reason"] = reason }
    if let at { value["at"] = at }
    return try actionTextDecode(AutomationRun.self, value)
}

@MainActor
@Suite("Automation action texts")
struct AutomationActionTextsTests {
    private let texts = AutomationTexts(
        locale: Locale(identifier: "en_US"), deviceTimeZone: TimeZone(identifier: "UTC")!
    )

    @Test("Rows use the first applicable reason") func rowReasons() throws {
        let enabled = try actionTextAutomation()
        let paused = try actionTextAutomation(isEnabled: false)
        let event = try actionTextAutomation(kind: "mcp_event")
        let unknownPaused = try actionTextAutomation(kind: "webhook", isEnabled: false)
        let other = try actionTextAutomation(ownerID: actionTextOtherOwnerID)
        let all = AutomationAccess(run: true, update: true, delete: true)
        let none = AutomationAccess(run: false, update: false, delete: false)
        let noDelete = AutomationAccess(run: true, update: true, delete: false)
        let cases: [(
            String, Automation, AutomationAccess?, Bool, Bool, AutomationAct?, [String?]
        )] = [
            ("offline", enabled, nil, true, true, .run, ["You are offline", "You are offline", "You are offline"]),
            ("running", enabled, nil, true, false, .pause, ["Another action is running", "Another action is running", "Another action is running"]),
            ("checking", enabled, nil, false, false, nil, ["Checking your permissions", "Checking your permissions", "Checking your permissions"]),
            ("failed", enabled, nil, true, false, nil, ["Could not check your permissions", "Could not check your permissions", "Could not check your permissions"]),
            ("paused", paused, all, false, false, nil, ["Resume it first", nil, nil]),
            ("other owner", other, all, false, false, nil, ["Only the owner can run it", nil, nil]),
            ("no permissions", enabled, none, false, false, nil, ["You do not have permission", "You do not have permission", "You do not have permission"]),
            ("event", event, all, false, false, nil, ["Runs when its event arrives", nil, nil]),
            ("unknown paused", unknownPaused, all, false, false, nil, ["Runs when its event arrives", "This version of the app does not know this kind of automation.", nil]),
            ("no delete", enabled, noDelete, false, false, nil, [nil, nil, "You do not have permission"]),
        ]
        for (name, automation, access, failed, offline, running, expected) in cases {
            let rows = AutomationActionRow.rows(
                for: automation, access: access, accessFailed: failed, userID: actionTextUserID,
                isOffline: offline, isBusy: running != nil
            )
            #expect(rows.map(\.reason) == expected, Comment(rawValue: name))
        }
        let enabledRows = AutomationActionRow.rows(
            for: enabled, access: all, accessFailed: false, userID: actionTextUserID,
            isOffline: false, isBusy: false
        )
        let pausedRows = AutomationActionRow.rows(
            for: paused, access: all, accessFailed: false, userID: actionTextUserID,
            isOffline: false, isBusy: false
        )
        #expect(enabledRows.map(\.act) == [.run, .pause, .delete])
        #expect(pausedRows.map(\.act) == [.run, .resume, .delete])
        #expect(enabledRows.map(\.isEnabled) == [true, true, true])
        #expect(texts.label(.run) == "Run now" && texts.label(.delete) == "Delete")
        #expect(texts.progress(.pause) == "Pausing" && texts.progress(.resume) == "Resuming")
    }

    @Test("Questions describe the target and owner") func questions() throws {
        let newChat = try actionTextAutomation(name: "Nightly")
        let titled = try actionTextAutomation(
            targetMode: "existing_chat", targetChat: ["title": "Release notes", "archived": false]
        )
        let untitled = try actionTextAutomation(
            targetMode: "existing_chat", targetChat: ["title": "", "archived": false]
        )
        let unreadable = try actionTextAutomation(targetMode: "existing_chat")
        let unknown = try actionTextAutomation(targetMode: "somewhere")
        let cases = [
            (newChat, "Run Nightly now?", "The prompt is sent at once and starts a new chat."),
            (titled, "Run Automation now?", "The prompt is sent at once to the chat Release notes."),
            (untitled, "Run Automation now?", "The prompt is sent at once to the chat."),
            (unreadable, "Run Automation now?", "The prompt is sent at once to the chat."),
            (unknown, "Run Automation now?", "The prompt is sent at once."),
        ]
        for (automation, title, message) in cases {
            let question = texts.question(.run, automation, isUnsure: false, userID: actionTextUserID)
            #expect(question.title == title)
            #expect(question.message == message)
        }
        let unsure = texts.question(.run, newChat, isUnsure: true, userID: actionTextUserID)
        #expect(unsure.message == "The prompt is sent at once and starts a new chat. The last try may have started a run already.")
        let own = texts.question(.delete, newChat, isUnsure: false, userID: actionTextUserID)
        #expect(own.title == "Delete Nightly?" && own.message == "It stops for good. Its chats are kept.")
        let other = try actionTextAutomation(ownerID: actionTextOtherOwnerID, ownerName: "Lena Meyer")
        let theirs = texts.question(.delete, other, isUnsure: false, userID: actionTextUserID)
        #expect(theirs.message == "It belongs to Lena Meyer. It stops for good. Its chats are kept.")
    }

    @Test("Reports describe every result and optional name") func reports() throws {
        let automation = try actionTextAutomation()
        let now = try #require(Timestamp(rfc3339: "2026-01-03T00:00:00Z")).date
        let accepted = try actionTextRun()
        let noDate = try actionTextRun(at: nil)
        let acceptedReason = try actionTextRun(reason: "chat_busy")
        let skipped = try actionTextRun(outcome: "skipped", reason: "chat_busy")
        let refused = try actionTextRun(outcome: "refused", reason: "model_unavailable")
        let unknown = try actionTextRun(outcome: "partly_done")
        let dated = texts.date(try #require(accepted.at), of: automation, now: now)
        let cases: [(AutomationActResult, Automation?, String, Bool)] = [
            (.ran(accepted), automation, "Run accepted.", true),
            (.ran(acceptedReason), automation, "Run accepted.", true),
            (.ran(skipped), automation, "Run skipped. The chat was busy", true),
            (.ran(refused), automation, "Run failed. The model is not available", true),
            (.ran(unknown), automation, "Run partly done.", true),
            (.seenRun(accepted), automation, "The connection was lost. Last run: Accepted, \(dated).", true),
            (.seenRun(accepted), nil, "The connection was lost. Last run: Accepted.", true),
            (.seenRun(noDate), automation, "The connection was lost. Last run: Accepted.", true),
            (.mayHaveRun, automation, "The connection was lost. The run may have started. Another try could run it twice.", true),
            (.notDone(.run, message: "Message", detail: "Detail"), automation, "Message Detail", true),
            (.notDone(.pause, message: "", detail: "Detail"), automation, "Detail", true),
            (.notDone(.delete, message: "Message", detail: ""), automation, "Message", true),
            (.notDone(.resume, message: nil, detail: nil), automation, "Could not resume Automation.", false),
            (.notDone(.run, message: "", detail: ""), automation, "Could not run Automation.", false),
            (.stillAs(.pause), automation, "The connection was lost. Automation is not paused.", false),
            (.stillAs(.resume), automation, "The connection was lost. Automation is still paused.", false),
            (.stillAs(.delete), automation, "The connection was lost. Automation still exists.", false),
            (.stillAs(.run), automation, "The action could not be confirmed.", false),
            (.lost(.pause), automation, "The connection was lost. Check whether Automation was paused.", false),
            (.lost(.resume), automation, "The connection was lost. Check whether Automation was resumed.", false),
            (.lost(.delete), automation, "The connection was lost. Check whether Automation was deleted.", false),
            (.lost(.run), automation, "The action could not be confirmed.", false),
            (.did(.delete), automation, "Automation was deleted.", false),
            (.did(.pause), automation, "The action could not be confirmed.", false),
            (.did(.resume), automation, "The action could not be confirmed.", false),
            (.did(.run), automation, "The action could not be confirmed.", false),
            (.gone, automation, "Automation does not exist any more.", false),
            (.unavailable, automation, "Automations are not available on this deployment.", true),
        ]
        for (result, of, expected, named) in cases {
            let report = AutomationReport(name: "Automation", result: result)
            #expect(texts.report(report, of: of, now: now, showsName: false) == expected)
            let withName = named ? "Automation: \(expected)" : expected
            #expect(texts.report(report, of: of, now: now, showsName: true) == withName)
        }
    }

    @Test("Tones follow the result") func tones() throws {
        let accepted = try actionTextRun()
        let skipped = try actionTextRun(outcome: "skipped")
        let refused = try actionTextRun(outcome: "refused")
        let unknown = try actionTextRun(outcome: "partly_done")
        let cases: [(AutomationActResult, AutomationReportTone)] = [
            (.ran(accepted), .neutral), (.ran(skipped), .warning),
            (.ran(refused), .destructive), (.ran(unknown), .warning),
            (.seenRun(accepted), .warning), (.mayHaveRun, .warning),
            (.notDone(.run, message: nil, detail: nil), .destructive),
            (.did(.delete), .neutral), (.did(.pause), .neutral),
            (.stillAs(.pause), .warning), (.lost(.delete), .warning),
            (.gone, .warning), (.unavailable, .warning),
        ]
        for (result, tone) in cases { #expect(texts.tone(result) == tone) }
    }
}
