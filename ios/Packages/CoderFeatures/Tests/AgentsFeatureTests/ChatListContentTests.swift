@testable import AgentsFeature
import CoderModels
import Foundation
import Testing

@Suite("Chat list sections (docs/06 sections 2.4 to 2.6)")
struct ChatListContentTests {
    /// Noon UTC on 2026-06-15, so the date buckets have unambiguous boundaries.
    let now = parseStamp("2026-06-15T12:00:00Z")

    private func ago(_ seconds: TimeInterval) -> String {
        stamp(now.addingTimeInterval(-seconds))
    }

    private func content(
        _ chats: [Chat],
        projects: [ChatProject]? = [],
        groupBy: ChatListGroupBy = .date
    ) -> ChatListContent {
        ChatListContent(
            chats: chats,
            currentUserID: "me",
            projects: projects,
            groupBy: groupBy,
            now: now,
            calendar: testCalendar
        )
    }

    @Test("Keyboard navigation follows visible rows, wrapping only when cycling chats")
    func keyboardNavigation() {
        let result = content([
            makeChat(id: "end", updatedAt: ago(10)),
            makeChat(id: "hidden", ownerID: "other", updatedAt: ago(10)),
            makeChat(id: "first", updatedAt: ago(30), extra: ["pin_order": 1]),
            makeChat(id: "child", updatedAt: ago(20), extra: ["parent_chat_id": "first"]),
        ])
        let rows = result.visibleRows(collapsed: [.sharedWithYou], expanded: ["first"])
        #expect(rows.map(\.id) == ["first", "child", "end"])
        #expect(AgentsListView.adjacentChat(in: rows, from: "first", forward: true, wrap: false)?.id == "child")
        #expect(AgentsListView.adjacentChat(in: rows, from: "first", forward: false, wrap: false)?.id == "first")
        #expect(AgentsListView.adjacentChat(in: rows, from: "first", forward: false, wrap: true)?.id == "end")
        #expect(AgentsListView.adjacentChat(in: rows, from: "end", forward: true, wrap: true)?.id == "first")
    }

    @Test("Pinned holds owned roots with pin_order above zero, sorted ascending")
    func pinnedSortedAscending() {
        let chats = [
            makeChat(id: "c3", updatedAt: ago(100), extra: ["pin_order": 3]),
            makeChat(id: "c1", updatedAt: ago(200), extra: ["pin_order": 1]),
            makeChat(id: "c4", updatedAt: ago(300)),
            makeChat(id: "c2", updatedAt: ago(400), extra: ["pin_order": 2]),
        ]
        let result = content(chats)
        #expect(result.pinned.map(\.id) == ["c1", "c2", "c3"])
    }

    @Test("Another user's pinned chat lands in Shared with you, not Pinned")
    func foreignPinnedChatIsShared() {
        let chats = [
            makeChat(id: "mine", updatedAt: ago(100), extra: ["pin_order": 1]),
            makeChat(id: "theirs", ownerID: "someone-else", updatedAt: ago(50), extra: ["pin_order": 5]),
        ]
        let result = content(chats)
        #expect(result.pinned.map(\.id) == ["mine"])
        #expect(result.sharedWithYou.map(\.id) == ["theirs"])
    }

    /// Project chats stay inline and carry their project (DECISIONS.md O7).
    @Test("Project chats are listed in their date section and tagged with a loaded project")
    func projectChatsInlineAndTagged() {
        let project = makeProject(id: "p1", name: "Platform")
        let chats = [
            makeChat(id: "c1", updatedAt: ago(100), extra: ["project_id": "p1"]),
            makeChat(id: "plain", updatedAt: ago(200)),
            makeChat(id: "unknown", updatedAt: ago(300), extra: ["project_id": "missing"]),
        ]
        let result = content(chats, projects: [project])
        #expect(result.sections.map(\.kind) == [.time(.today)])
        #expect(result.sections[0].chats.map(\.id) == ["c1", "plain", "unknown"])
        #expect(result.project(of: chats[0])?.name == "Platform")
        #expect(result.project(of: chats[1]) == nil)
        #expect(result.project(of: chats[2]) == nil)
    }

    @Test("Project chats show untagged while projects are still loading")
    func projectChatsShowWhileProjectsLoad() {
        let chats = [makeChat(id: "c1", updatedAt: ago(100), extra: ["project_id": "p1"])]
        let loading = content(chats, projects: nil)
        #expect(loading.sections.flatMap(\.chats).map(\.id) == ["c1"])
        #expect(loading.project(of: chats[0]) == nil)
        #expect(!loading.isEmpty)
    }

    /// The reported bug: the Unread segment showed its dot over an empty list
    /// because unread chats were filed in a project folder.
    @Test("Every unread project chat is a visible row, so the Unread dot matches the list")
    func unreadProjectChatsAreRows() {
        let project = makeProject(id: "p1", name: "Platform")
        let chats = [
            makeChat(id: "c1", updatedAt: ago(100), extra: ["project_id": "p1", "has_unread": true]),
            makeChat(id: "c2", updatedAt: ago(200), extra: ["project_id": "p1", "has_unread": true, "pin_order": 1]),
        ]
        let result = content(chats, projects: [project])
        #expect(!result.isEmpty)
        let rows = Set(result.allSections.flatMap(\.chats).map(\.id))
        #expect(rows == Set(chats.filter(\.hasUnread).map(\.id)))
    }

    @Test("Grouping by status takes in project chats")
    func statusGroupingIncludesProjectChats() {
        let project = makeProject(id: "p1", name: "Platform")
        let chats = [
            makeChat(id: "e", status: "error", updatedAt: ago(100), extra: ["project_id": "p1"]),
            makeChat(id: "w", status: "waiting", updatedAt: ago(100)),
        ]
        let result = content(chats, projects: [project], groupBy: .chatStatus)
        #expect(result.sections.map(\.kind) == [.status(.error), .status(.waiting)])
        #expect(result.sections[0].chats.map(\.id) == ["e"])
    }

    @Test("Date buckets split at local midnights, with a rolling seven day window")
    func dateBuckets() {
        // Local midnight today, so exactly at the Today boundary.
        let atMidnightToday = makeChat(id: "midnight", updatedAt: ago(12 * 3_600))
        let today = makeChat(id: "today", updatedAt: ago(3 * 3_600))
        let yesterday = makeChat(id: "yesterday", updatedAt: ago(27 * 3_600))
        // Local midnight yesterday, exactly at the Yesterday boundary.
        let atMidnightYesterday = makeChat(id: "midnight-yesterday", updatedAt: ago(36 * 3_600))
        // Local midnight seven days ago, exactly at the Past 7 days boundary.
        let atWeekBoundary = makeChat(id: "week-boundary", updatedAt: ago(7 * 86_400 + 12 * 3_600))
        let older = makeChat(id: "older", updatedAt: ago(7 * 86_400 + 12 * 3_600 + 1))

        let result = content([older, atWeekBoundary, atMidnightYesterday, yesterday, atMidnightToday, today])
        #expect(result.sections.map(\.kind) == [.time(.today), .time(.yesterday), .time(.past7Days), .time(.older)])
        #expect(result.sections[0].chats.map(\.id) == ["midnight", "today"])
        #expect(result.sections[1].chats.map(\.id) == ["midnight-yesterday", "yesterday"])
        #expect(result.sections[2].chats.map(\.id) == ["week-boundary"])
        #expect(result.sections[3].chats.map(\.id) == ["older"])
    }

    /// A local wall-clock "now" in a time zone.
    struct LocalNow: Sendable, CustomTestStringConvertible {
        let zone: String
        let year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int
        var testDescription: String { "\(zone) \(year)-\(month)-\(day) \(hour):\(minute):\(second)" }
    }

    @Test("Date buckets split at local midnights in every time zone, across DST and month ends", arguments: [
        LocalNow(zone: "UTC", year: 2026, month: 6, day: 15, hour: 0, minute: 0, second: 1),
        LocalNow(zone: "America/Los_Angeles", year: 2026, month: 6, day: 15, hour: 23, minute: 59, second: 59),
        LocalNow(zone: "Asia/Kolkata", year: 2026, month: 1, day: 1, hour: 0, minute: 30, second: 0),
        LocalNow(zone: "Pacific/Kiritimati", year: 2026, month: 3, day: 2, hour: 12, minute: 0, second: 0),
        // DST starts on 2026-03-29 in Berlin: today, then inside the seven days.
        LocalNow(zone: "Europe/Berlin", year: 2026, month: 3, day: 29, hour: 12, minute: 0, second: 0),
        LocalNow(zone: "Europe/Berlin", year: 2026, month: 4, day: 3, hour: 9, minute: 0, second: 0),
        // DST ends on 2026-11-01 in New York, so yesterday has 25 hours.
        LocalNow(zone: "America/New_York", year: 2026, month: 11, day: 2, hour: 8, minute: 0, second: 0),
    ])
    func dateBucketsAcrossZones(_ local: LocalNow) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: local.zone))
        func midnight(daysBefore: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: local.year, month: local.month, day: local.day - daysBefore)))
        }
        let now = try #require(calendar.date(from: DateComponents(
            year: local.year, month: local.month, day: local.day,
            hour: local.hour, minute: local.minute, second: local.second
        )))
        let today = try midnight(daysBefore: 0), yesterday = try midnight(daysBefore: 1), weekAgo = try midnight(daysBefore: 7)
        let dates: [(String, Date)] = [
            ("older", weekAgo.addingTimeInterval(-1)), ("now", now), ("week", weekAgo),
            ("before-today", today.addingTimeInterval(-1)), ("today", today),
            ("before-yesterday", yesterday.addingTimeInterval(-1)), ("yesterday", yesterday),
        ]

        let result = ChatListContent(
            chats: dates.map { makeChat(id: $0.0, updatedAt: stamp($0.1)) },
            currentUserID: "me", projects: [], groupBy: .date, now: now, calendar: calendar
        )
        #expect(result.sections.map(\.kind) == [.time(.today), .time(.yesterday), .time(.past7Days), .time(.older)])
        #expect(result.sections.map { $0.chats.map(\.id) } == [
            ["now", "today"], ["before-today", "yesterday"], ["week", "before-yesterday"], ["older"],
        ])
    }

    @Test("ChatTimeGroup.of buckets a date directly")
    func timeGroupOf() {
        // Local midnight seven days ago, the Past 7 days boundary.
        let weekAgo = testCalendar.date(byAdding: .day, value: -7, to: testCalendar.startOfDay(for: now))!
        #expect(ChatTimeGroup.of(now, now: now, calendar: testCalendar) == .today)
        #expect(ChatTimeGroup.of(now.addingTimeInterval(-3_600), now: now, calendar: testCalendar) == .today)
        #expect(ChatTimeGroup.of(now.addingTimeInterval(-27 * 3_600), now: now, calendar: testCalendar) == .yesterday)
        #expect(ChatTimeGroup.of(weekAgo, now: now, calendar: testCalendar) == .past7Days)
        #expect(ChatTimeGroup.of(weekAgo.addingTimeInterval(-1), now: now, calendar: testCalendar) == .older)
    }

    @Test("Status grouping follows the fixed order and drops empty sections")
    func statusGrouping() {
        let chats = [
            makeChat(id: "w", status: "waiting", updatedAt: ago(100)),
            makeChat(id: "p", status: "paused", updatedAt: ago(100)),
            makeChat(id: "e", status: "error", updatedAt: ago(100)),
            makeChat(id: "r", status: "running", updatedAt: ago(100)),
        ]
        let result = content(chats, groupBy: .chatStatus)
        #expect(result.sections.map(\.kind) == [
            .status(.error), .status(.running), .status(.waiting), .status(.paused),
        ])
        #expect(result.sections[0].chats.map(\.id) == ["e"])
    }

    @Test("Status grouping keeps interrupting as its own section")
    func statusGroupingInterrupting() {
        let chats = [
            makeChat(id: "i", status: "interrupting", updatedAt: ago(100)),
            makeChat(id: "ra", status: "requires_action", updatedAt: ago(100)),
        ]
        let result = content(chats, groupBy: .chatStatus)
        #expect(result.sections.map(\.kind) == [.status(.requiresAction), .status(.interrupting)])
    }

    @Test("Status grouping puts an idle chat waiting for an answer in Requires action")
    func statusGroupingWaitingForAnswer() {
        let chat = makeChat(id: "w", status: "waiting", updatedAt: ago(100), extra: [
            "fork_activity": ["waits_for_answer": true],
        ])
        let result = content([chat], groupBy: .chatStatus)
        #expect(result.sections.map(\.kind) == [.status(.requiresAction)])
        #expect(result.sections.flatMap(\.chats).map(\.id) == ["w"])
        #expect(!result.sections.contains { $0.kind == .status(.waiting) })
    }

    @Test("Status grouping keeps a working chat with an open question in Running")
    func statusGroupingAsksWhileWorking() {
        let chat = makeChat(id: "r", status: "running", updatedAt: ago(100), extra: [
            "fork_activity": ["waits_for_answer": true],
        ])
        let result = content([chat], groupBy: .chatStatus)
        #expect(result.sections.map(\.kind) == [.status(.running)])
        #expect(result.sections.flatMap(\.chats).map(\.id) == ["r"])
    }

    @Test("ChatTree nests embedded children and a flat chat naming its parent")
    func treeNesting() {
        let root = makeChat(id: "root", updatedAt: ago(100), extra: ["children": [
            chatObject(id: "embedded", updatedAt: ago(100)),
        ]])
        let flatChild = makeChat(id: "flat", updatedAt: ago(100), extra: ["parent_chat_id": "root"])
        let tree = ChatTree([root, flatChild])
        #expect(tree.rootIDs == ["root"])
        #expect(tree.children(of: "root").map(\.id) == ["embedded", "flat"])
        #expect(tree.parentByID["embedded"] == "root")
        #expect(tree.parentByID["flat"] == "root")
    }

    @Test("ChatTree caps depth at one and ignores unknown parents")
    func treeDepthCapAndUnknownParent() {
        let root = makeChat(id: "root", updatedAt: ago(100), extra: ["children": [
            chatObject(id: "child", updatedAt: ago(100), extra: [
                "children": [chatObject(id: "grandchild", updatedAt: ago(100))],
            ]),
        ]])
        let orphan = makeChat(id: "orphan", updatedAt: ago(100), extra: ["parent_chat_id": "missing"])
        let tree = ChatTree([root, orphan])
        #expect(tree.rootIDs == ["root", "orphan"])
        #expect(tree.children(of: "root").map(\.id) == ["child"])
        #expect(tree.children(of: "child").isEmpty)
        #expect(tree.chatByID["grandchild"] == nil)
    }

    @Test("allSections puts Pinned and Shared with you ahead of the time sections")
    func allSectionsOrder() {
        let chats = [
            makeChat(id: "pinned", updatedAt: ago(100), extra: ["pin_order": 1]),
            makeChat(id: "shared", ownerID: "someone-else", updatedAt: ago(100)),
            makeChat(id: "plain", updatedAt: ago(100)),
        ]
        let result = content(chats)
        #expect(result.allSections.map(\.kind) == [.pinned, .sharedWithYou, .time(.today)])
    }
}
