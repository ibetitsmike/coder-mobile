import CoderAuth
import Foundation
import Testing
@testable import CoderApp

@Suite struct AutomationDraftStoreTests {
    private func account(userID: String = "user", deployment: String = "https://one.example.test") -> SavedAccount {
        SavedAccount(
            deployment: DeploymentID(baseURL: URL(string: deployment)!)!,
            userID: userID, username: "name", name: "Name", avatarURL: nil, lastUsedAt: .now, signedOut: false
        )
    }

    private func mark(in stored: String) -> String {
        String(stored.prefix(while: { $0 != "\n" }))
    }

    @Test func sealAndOpenReturnTextIncludingLineBreaks() throws {
        let suite = "automation-draft-store-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = self.account()
        for text in ["Create an automation", "first line\nsecond line\nthird line"] {
            let stored = AutomationDraftStore.seal(text, for: account, defaults: defaults)
            #expect(AutomationDraftStore.open(stored, for: account, defaults: defaults) == text)
        }
    }

    @Test func repeatedSealsUseTheSameMark() throws {
        let suite = "automation-draft-store-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = self.account()
        let first = AutomationDraftStore.seal("first", for: account, defaults: defaults)
        let second = AutomationDraftStore.seal("second", for: account, defaults: defaults)
        #expect(mark(in: first) == mark(in: second))
        #expect(AutomationDraftStore.open(first, for: account, defaults: defaults) == "first")
        #expect(AutomationDraftStore.open(second, for: account, defaults: defaults) == "second")
    }

    @MainActor @Test func theCleanupClosesTheOldDraftAndTheNextSealGetsAnotherMark() throws {
        let suite = "automation-draft-store-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = self.account()
        let old = AutomationDraftStore.seal("old", for: account, defaults: defaults)
        AccountData.removeSession(account, defaults: defaults)
        #expect(AutomationDraftStore.open(old, for: account, defaults: defaults) == nil)
        let new = AutomationDraftStore.seal("new", for: account, defaults: defaults)
        #expect(mark(in: new) != mark(in: old))
        #expect(AutomationDraftStore.open(old, for: account, defaults: defaults) == nil)
        #expect(AutomationDraftStore.open(new, for: account, defaults: defaults) == "new")
    }

    @Test func anotherUserOrDeploymentCannotOpenTheDraft() throws {
        let suite = "automation-draft-store-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = self.account()
        let stored = AutomationDraftStore.seal("private", for: account, defaults: defaults)
        #expect(AutomationDraftStore.open(stored, for: self.account(userID: "other"), defaults: defaults) == nil)
        #expect(AutomationDraftStore.open(
            stored, for: self.account(deployment: "https://two.example.test"), defaults: defaults
        ) == nil)
    }

    @Test func rubbishWithoutALineBreakIsRejected() throws {
        let suite = "automation-draft-store-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = self.account()
        _ = AutomationDraftStore.seal("saved", for: account, defaults: defaults)
        #expect(AutomationDraftStore.open("rubbish", for: account, defaults: defaults) == nil)
    }
}
