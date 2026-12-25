import CoderAPI
import CoderAuth
import CoderModels
import CoderNotifications
import Foundation
import Testing
@testable import CoderApp

@MainActor
private final class FakeActivities {
    typealias Item = AgentActivities.System.Item
    var items: [Item] = []
    /// Every state shown, in order.
    var phases: [AgentActivityAttributes.Phase] = []
    var removal: Date?
    var background = false
    var locked = false

    var system: AgentActivities.System {
        .init(
            isEnabled: { true },
            items: { self.items },
            start: { attributes, state, _ in
                self.phases.append(state.phase)
                self.items.append(Item(id: attributes.chatID, attributes: attributes, state: state, isActive: true))
                return attributes.chatID
            },
            update: { id, state, _ in
                self.phases.append(state.phase)
                if let index = self.items.firstIndex(where: { $0.id == id }) { self.items[index].state = state }
            },
            end: { id, state, date in
                self.phases.append(state.phase)
                self.removal = date
                guard let index = self.items.firstIndex(where: { $0.id == id }) else { return }
                if date == nil { self.items.remove(at: index) } else {
                    self.items[index].state = state
                    self.items[index].isActive = false
                }
            }
        )
    }

    func make() -> AgentActivities {
        AgentActivities(system: system, isInBackground: { self.background }, isLocked: { self.locked }, stopPoll: .milliseconds(1))
    }
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct AgentActivitiesTests {
    private let fake = FakeActivities()

    private func setUp() async throws -> (RefreshHarness, AgentActivities, AgentActivities.Account, Chat) {
        let h = try await RefreshHarness()
        let saved = try h.add("one.test", .init())
        let id = NotificationSchedule(scope: saved.notificationScope, defaults: h.defaults).deliveryID()
        return (h, fake.make(), .init(saved, id: id), await h.server.chat)
    }

    @Test func aTurnHasOneActivityUntilItEnds() async throws {
        let (_, activities, account, row) = try await setUp()
        var chat = row
        activities.follow(chat, for: account, isOn: true)
        activities.follow(chat, for: account, isOn: true)
        #expect(fake.items.count == 1)
        #expect(fake.items.first?.state.title == chat.title)
        chat.status = .waiting
        activities.follow(chat, for: account, isOn: true)
        await activities.settle()
        #expect(fake.items.isEmpty)
        #expect(activities.isEmpty)
    }

    @Test func aTurnThatEndsInTheBackgroundLeavesItsResult() async throws {
        let (_, activities, account, row) = try await setUp()
        var chat = row
        activities.follow(chat, for: account, isOn: true)
        fake.background = true
        chat.status = .error
        activities.follow(chat, for: account, isOn: true)
        await activities.settle()
        #expect(fake.items.first?.state.phase == .failed)
        #expect(fake.removal != nil)
        activities.clearEnded()
        await activities.settle()
        #expect(fake.items.isEmpty)
    }

    @Test(arguments: ["off", "background", "child", "other", "finished"])
    func nothingStarts(reason: String) async throws {
        let (_, activities, account, row) = try await setUp()
        var chat = row
        switch reason {
        case "background": fake.background = true
        case "child": chat.parentChatID = "parent"
        case "other": chat.ownerID = "someone"
        case "finished": chat.status = .waiting
        default: break
        }
        activities.follow(chat, for: account, isOn: reason != "off")
        #expect(fake.items.isEmpty)
    }

    @Test func anOlderReadChangesNothing() async throws {
        let (_, activities, account, row) = try await setUp()
        var chat = row
        activities.follow(chat, for: account, isOn: true)
        chat.status = .waiting
        chat.updatedAt = Timestamp(date: chat.updatedAt.date.addingTimeInterval(-10))
        activities.follow(chat, for: account, isOn: true)
        await activities.settle()
        #expect(fake.phases == [.working])
    }

    @Test func onlyAFewShowAtOnce() async throws {
        let (_, activities, account, row) = try await setUp()
        for id in ["a", "b", "c", "d"] {
            var chat = row
            chat.id = id
            activities.follow(chat, for: account, isOn: true)
        }
        #expect(fake.items.map(\.id) == ["a", "b", "c"])
    }

    @Test func theAppLockHidesTheTitleAndStop() async throws {
        let (h, activities, account, chat) = try await setUp()
        activities.follow(chat, for: account, isOn: true)
        fake.locked = true
        activities.lockChanged()
        await activities.settle()
        #expect(fake.items.first?.state.title == nil)
        await activities.stop(chatID: "same", accountID: account.id, in: h.app)
        #expect(await h.server.bodies.isEmpty)
        fake.locked = false
        activities.lockChanged()
        await activities.settle()
        #expect(fake.items.first?.state.title == chat.title)
    }

    @Test func stopInterruptsAndWaitsForTheEnd() async throws {
        let (h, activities, account, chat) = try await setUp()
        activities.follow(chat, for: account, isOn: true)
        fake.background = true
        await activities.stop(chatID: "same", accountID: account.id, in: h.app)
        #expect(await h.server.bodies.map { $0.split(separator: " ")[0] } == ["/api/v2/chats/same/interrupt"])
        #expect(fake.phases.first == .working)
        #expect(!fake.phases.dropFirst().contains(.working))
        #expect(fake.items.first?.state.phase == .finished)
    }

    @Test func stopLeavesAFinishedTurnAlone() async throws {
        let (h, activities, account, chat) = try await setUp()
        activities.follow(chat, for: account, isOn: true)
        await h.server.set(.waiting)
        await activities.stop(chatID: "same", accountID: account.id, in: h.app)
        #expect(await h.server.bodies.isEmpty)
        #expect(fake.items.isEmpty)
    }

    @Test func aStopThatCannotGoOutSaysSo() async throws {
        let (h, activities, account, chat) = try await setUp()
        activities.follow(chat, for: account, isOn: true)
        await h.server.disconnect("one.test")
        await activities.stop(chatID: "same", accountID: account.id, in: h.app)
        #expect(fake.items.first?.state.stopFailed == true)
        #expect(fake.items.first?.state.phase == .working)
    }

    @Test func aStopNobodyConfirmsSaysSo() async throws {
        let (h, activities, account, chat) = try await setUp()
        activities.follow(chat, for: account, isOn: true)
        await h.server.loseAfterInterrupt()
        await activities.stop(chatID: "same", accountID: account.id, in: h.app)
        #expect(await h.server.bodies.count == 1)
        #expect(fake.phases.contains(.stopping))
        #expect(fake.items.first?.state.phase == .working)
        #expect(fake.items.first?.state.stopFailed == true)
    }

    @Test func anOlderTitleDoesNotComeBack() async throws {
        let (_, activities, account, row) = try await setUp()
        activities.follow(row, for: account, isOn: true)
        for (title, offset) in [("New", 10.0), ("Old", 5)] {
            var chat = row
            chat.title = title
            chat.titleUpdatedAt = Timestamp(date: row.titleUpdatedAt.date.addingTimeInterval(offset))
            let json = #"{"kind":"title_change","chat":\#(String(decoding: try WireJSON.encoder.encode(chat), as: UTF8.self))}"#
            activities.receive(try WireJSON.decoder.decode(ChatWatchEvent.self, from: Data(json.utf8)), for: account, isOn: true)
        }
        await activities.settle()
        #expect(fake.items.first?.state.title == "New")
    }

    @Test func aRelaunchTakesOverAndASignOutEndsIt() async throws {
        let (h, first, account, chat) = try await setUp()
        first.follow(chat, for: account, isOn: true)
        let activities = fake.make()
        #expect(!activities.isEmpty)
        await activities.refresh(in: h.app)
        #expect(fake.items.first?.state.phase == .working)
        h.app.auth.accounts.markSignedOut(h.app.auth.accounts.accounts[0].deployment)
        await activities.refresh(in: h.app)
        #expect(fake.items.isEmpty)
    }
}
