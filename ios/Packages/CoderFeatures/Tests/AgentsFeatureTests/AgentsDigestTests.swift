import CoderAPI
import CoderModels
import Foundation
import QueryCache
import Testing
@testable import AgentsFeature

@Suite struct AgentsDigestTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func chat(_ id: String, _ status: String = "waiting", hoursAgo: Double = 1, unread: Bool = false, extra: [String: Any] = [:]) -> Chat {
        var extra = extra
        extra["has_unread"] = unread
        return makeChat(id: id, status: status, updatedAt: stamp(now.addingTimeInterval(-hoursAgo * 3600)), extra: extra)
    }

    fileprivate func service(active: [Chat] = [], waiting: [Chat] = [], requests: Requests? = nil) -> AgentsListService {
        AgentsListService(
            chats: { params, offset in
                await requests?.append(params.queryString, offset)
                if params.statuses == [.waiting] { return waiting }
                if active.count > ChatListParams.pageLimit {
                    return Array(active.dropFirst(offset).prefix(ChatListParams.pageLimit))
                }
                return offset == 0 ? active : []
            },
            projects: { [] },
            organizations: { [] },
            models: { _ in throw CancellationError() },
            watch: { AsyncStream { $0.finish() } }
        )
    }

    func digest(
        active: [Chat] = [],
        waiting: [Chat] = [],
        timeout: Duration = .seconds(5),
        asked: @escaping @Sendable (Chat) async throws -> Bool = { $0.title.hasPrefix("Ask") }
    ) async throws -> AgentsDigest {
        try await AgentsDigest.fetch(service: service(active: active, waiting: waiting), now: now, checkTimeout: timeout, isWaitingOnUser: asked)
    }

    func titled(_ prefix: String, _ count: Int, _ status: String = "waiting") -> [Chat] {
        (1...count).map { chat("\(prefix)\($0)", status, extra: ["title": "\(prefix) \($0)"]) }
    }

    @Test func saysAllQuietWhenNothingIsGoingOn() async throws {
        let digest = try await digest(active: [chat("old", "error", hoursAgo: 24 * 28)], waiting: [chat("w", hoursAgo: 48)])
        #expect(digest.text(.full) == "Coder: all quiet. No chats need you, and none finished or failed since yesterday.")
    }

    @Test func namesOneChatPerGroup() async throws {
        let digest = try await digest(
            active: [chat("r", "running"), chat("e", "error", extra: ["title": "Perf todo list"])],
            waiting: [chat("q", extra: ["title": "Ask about isolation"]), chat("f", extra: ["title": "Fork maintainer"])]
        )
        #expect(digest.text(.full) == "Coder: 1 chat needs you: Ask about isolation. 1 failed: Perf todo list. 1 finished: Fork maintainer. 1 chat still working.")
    }

    @Test func namesThreePerGroupAndCountsBesideTheSnippet() async throws {
        let digest = try await digest(
            active: titled("Broke", 4, "error") + titled("Run", 5, "running"),
            waiting: titled("Ask", 4) + titled("Done", 5)
        )
        #expect(digest.text(.full) == "Coder: 4 chats need you: Ask 1, Ask 2, Ask 3, and 1 more. 4 failed: Broke 1, Broke 2, Broke 3, and 1 more. 5 finished: Done 1, Done 2, Done 3, and 2 more. 5 chats still working.")
        // The snippet names the chats, so the line above it only counts them.
        let output = digest.output(deviceLocked: false)
        #expect(output.text == digest.text(.full))
        #expect(output.supporting == "Coder: 4 chats need you, 4 failed, 5 finished, and 5 still working.")
    }

    @Test func countsOnlyOnALockedDevice() async throws {
        let digest = try await digest(active: titled("Broke", 1, "error"), waiting: titled("Ask", 2) + titled("Done", 1))
        let locked = digest.output(deviceLocked: true)
        #expect(locked.text == "Coder: 2 chats need you. 1 failed. 1 finished. Unlock to see which.")
        // The snippet shows no names, so the counts stay on screen.
        #expect(locked.supporting == locked.text)
        #expect(!locked.showsNames)
        let unlocked = digest.output(deviceLocked: false)
        #expect(unlocked.text == "Coder: 2 chats need you: Ask 1 and Ask 2. 1 failed: Broke 1. 1 finished: Done 1.")
        #expect(unlocked.showsNames)
        #expect(unlocked.supporting == "Coder: 2 chats need you, 1 failed, and 1 finished.")
        let working = try await self.digest(active: titled("Run", 2, "running"))
        #expect(working.text(.countsOnly) == "Coder: nothing needs you. 2 chats still working.")
    }

    @Test func supportingLineWithoutChatsToNameIsTheWholeText() async throws {
        let quiet = try await digest()
        #expect(quiet.output(deviceLocked: false).supporting == quiet.output(deviceLocked: false).text)
        let working = try await digest(active: titled("Run", 1, "running"))
        #expect(working.output(deviceLocked: false).supporting == "Coder: nothing needs you. 1 chat still working.")
        let finished = try await digest(waiting: titled("Done", 1))
        #expect(finished.output(deviceLocked: false).supporting == "Coder: nothing needs you and 1 finished.")
    }

    @Test func supportingLineKeepsTheUncheckedWarning() {
        let digest = AgentsDigest(needsYou: titled("Ask", 1), working: 2, unchecked: 1)
        #expect(digest.output(deviceLocked: false).supporting
            == "Coder: 1 chat needs you and 2 still working. Couldn't check 1 chat for questions.")
    }

    @Test func recentMeansUnreadOrUpdatedInTheLastDay() async throws {
        let digest = try await digest(
            active: [chat("e1", "error", hoursAgo: 23), chat("e2", "error", hoursAgo: 25), chat("e3", "error", hoursAgo: 72, unread: true)],
            waiting: [chat("w1", hoursAgo: 2), chat("w2", hoursAgo: 30), chat("w3", hoursAgo: 60, unread: true)]
        )
        #expect(digest.failed.map(\.id) == ["e1", "e3"])
        #expect(digest.finished.map(\.id) == ["w1", "w3"])
    }

    @Test func aQuestionCountsAtAnyAge() async throws {
        let digest = try await digest(waiting: [chat("q", hoursAgo: 24 * 7, extra: ["title": "Ask me"])])
        #expect(digest.needsYou.map(\.id) == ["q"])
        #expect(digest.finished.isEmpty)
    }

    @Test func countsRootChatsOnlyAndRequiresActionAsWorking() async throws {
        let digest = try await digest(
            active: [
                chat("1", "running"), chat("2", "interrupting"), chat("3", "requires_action"),
                chat("4", "error", extra: ["parent_chat_id": "1"]), chat("5", "error", extra: ["archived": true]),
            ],
            waiting: [chat("6", extra: ["parent_chat_id": "1"])]
        )
        #expect(digest == AgentsDigest(working: 3, workingChats: digest.workingChats))
        #expect(digest.workingChats.map(\.id) == ["1", "2", "3"])
    }

    @Test func cutsLongTitles() {
        let title = String(repeating: "a", count: 38) + " bcd"
        let digest = AgentsDigest(finished: [makeChat(id: "1", updatedAt: stamp(now), extra: ["title": title])])
        #expect(digest.text(.full) == "Coder: nothing needs you. 1 finished: \(String(repeating: "a", count: 38))\u{2026}")
        let question = AgentsDigest(finished: [makeChat(id: "1", updatedAt: stamp(now), extra: ["title": "Why?"])], working: 1)
        #expect(question.text(.full) == "Coder: nothing needs you. 1 finished: Why? 1 chat still working.")
    }

    @Test func retriesAFailedCheckOnce() async throws {
        let attempts = Requests()
        let digest = try await digest(waiting: [chat("q", extra: ["title": "Ask"])]) { chat in
            await attempts.append(chat.id, 0)
            if await attempts.all.count == 1 { throw URLError(.timedOut) }
            return true
        }
        #expect(digest.needsYou.map(\.id) == ["q"])
        #expect(digest.unchecked == 0)
    }

    @Test func reportsChatsStillUncheckedAfterTheRetry() async throws {
        let digest = try await digest(
            waiting: [chat("bad", extra: ["title": "Bad"]), chat("slow", extra: ["title": "Slow"]), chat("ok", extra: ["title": "Ok"])],
            timeout: .milliseconds(50)
        ) { chat in
            if chat.id == "bad" { throw URLError(.networkConnectionLost) }
            if chat.id == "slow" { try await Task.sleep(for: .seconds(60)) }
            return false
        }
        #expect(digest.unchecked == 2)
        #expect(digest.finished.map(\.id) == ["ok"])
        #expect(digest.text(.full) == "Coder: nothing needs you. 1 finished: Ok. Couldn't check 2 chats for questions.")
    }

    @Test func checksRecentChatsFirstFourAtATime() async throws {
        let running = Concurrency()
        let waiting = (1...20).map { chat("old\($0)", hoursAgo: 48) } + (1...3).map { chat("new\($0)") }
        let requests = Requests()
        let checked = Requests()
        let digest = try await AgentsDigest.fetch(service: service(active: titled("Run", 60, "running"), waiting: waiting, requests: requests), now: now) { chat in
            await running.enter()
            await checked.append(chat.id, 0)
            try await Task.sleep(for: .milliseconds(5))
            await running.leave()
            return false
        }
        #expect(await requests.all == [
            "archived:false status:requires_action,error,running,interrupting@0",
            "archived:false status:requires_action,error,running,interrupting@50",
            "archived:false status:waiting@0",
        ])
        #expect(await checked.all.count == AgentsDigest.maxChecked)
        #expect(await Set(checked.all).isSuperset(of: ["new1@0", "new2@0", "new3@0"]))
        #expect(await (2...AgentsDigest.checkConcurrency).contains(running.peak))
        #expect(digest.working == 60)
        #expect(digest.finished.map(\.id) == ["new1", "new2", "new3"])
    }

    @Test func mapsFailuresToMessages() {
        let host = "dev.example.com"
        #expect(AgentsDigestFailure(APIError.transport(code: URLError.notConnectedToInternet.rawValue, description: ""), host: host).message
            == "Coder: couldn't check your chats because you're offline.")
        #expect(AgentsDigestFailure(APIError.transport(code: URLError.cannotConnectToHost.rawValue, description: ""), host: host).message
            == "Coder: couldn't reach dev.example.com. The server may be down.")
        #expect(AgentsDigestFailure(APIError.http(status: 503, response: nil, body: nil), host: host) == .unreachable(host: host))
        #expect(AgentsDigestFailure(APIError.http(status: 401, response: nil, body: nil), host: host).message
            == "Coder: your session on dev.example.com expired. Open Coder to sign in again.")
        #expect(AgentsDigestFailure(APIError.unauthenticated, host: host) == .expired(host: host))
        let forbidden = APIError.http(status: 403, response: APIErrorResponse(message: "Forbidden."), body: nil)
        #expect(AgentsDigestFailure(forbidden, host: host).message == "Coder: couldn't check your chats on dev.example.com. Forbidden.")
        #expect(AgentsDigestFailure.signedOut.message == "Coder: you're signed out. Open Coder and sign in to check your chats.")
        #expect(AgentsDigestFailure.demo.message == "Coder: the demo is open. Leave the demo and sign in to check your own chats.")
        #expect(AgentsDigestFailure.agentsUnavailable.message == "Coder: this account can't use Coder Agents.")
    }
}

private actor Requests {
    var all: [String] = []

    func append(_ query: String, _ offset: Int) {
        all.append("\(query)@\(offset)")
    }
}

private actor Concurrency {
    var current = 0
    var peak = 0

    func enter() {
        current += 1
        peak = max(peak, current)
    }

    func leave() {
        current -= 1
    }
}
