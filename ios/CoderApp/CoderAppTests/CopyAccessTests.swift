import CoderAPI
import CoderAuth
import CoderModels
import Foundation
import OnboardingFeature
import Synchronization
import Testing
@testable import CoderApp

@MainActor
private final class CopyFixture {
    let root: URL
    let items = KeychainCopyKeyItems(service: "com.coder.ios.copies.tests")
    let library: SavedCopiesLibrary

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("copy-access-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        library = SavedCopiesLibrary(root: root, keyStore: EnclaveCopyKeyStore(items: items),
            build: "1", isLocked: { false })
    }

    func cleanUp() {
        for folder in (try? items.folders()) ?? [] { try? items.delete(folder) }
        try? FileManager.default.removeItem(at: root)
    }
}

private actor CopyTestTransport: HTTPTransport {
    private let server: RefreshServer
    private var requests: [URLRequest] = []
    private var active = 0
    private var idle: [CheckedContinuation<Void, Never>] = []
    private var watchedRoot: URL?
    private var watchedFolder: String?
    private(set) var folderExistence: [Bool] = []

    init(server: RefreshServer) { self.server = server }

    var paths: [String] { requests.compactMap { $0.url?.path() } }

    func watch(root: URL, folder: String) {
        watchedRoot = root
        watchedFolder = folder
    }

    func reset() { folderExistence.removeAll() }

    func settle() async {
        while active > 0 {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                idle.append(continuation)
            }
        }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        active += 1
        defer {
            active -= 1
            if active == 0 {
                for continuation in idle { continuation.resume() }
                idle.removeAll()
            }
        }
        requests.append(request)
        if let watchedRoot, let watchedFolder {
            let path = watchedRoot.appendingPathComponent(watchedFolder).path
            folderExistence.append(FileManager.default.fileExists(atPath: path))
        }
        return try await server.send(request)
    }
}

@MainActor
private final class CopyAppHarness {
    let fixture: CopyFixture
    let transport: CopyTestTransport
    let auth: AuthService
    let account: SavedAccount
    let folder: String
    let access: CopyAccess
    let app: AppModel
    let defaults = UserDefaults(suiteName: UUID().uuidString)!

    init() async throws {
        fixture = try CopyFixture()
        let server = try await RefreshServer()
        transport = CopyTestTransport(server: server)
        let deployment = DeploymentID(baseURL: URL(string: "https://one.test")!)!
        let user = server.user
        let account = SavedAccount(deployment: deployment, userID: user.id, username: "a", name: "A",
            avatarURL: nil, lastUsedAt: .now, signedOut: false)
        let auth = AuthService(store: MemoryStore(), accounts: AccountDirectory(defaults: defaults), transport: transport)
        let endpoint = deployment.baseURL.appending(path: "oauth2")
        try auth.vault.setRegistration(ClientRegistration(
            clientID: "client", registrationAccessToken: "registration", registrationClientURI: endpoint,
            redirectURI: "coder-ios://oauth",
            endpoints: OAuth2Endpoints(issuer: deployment.baseURL, authorization: endpoint, token: endpoint,
                revocation: endpoint.appending(path: "revoke"), registration: nil)
        ), for: deployment)
        try auth.vault.setTokens(TokenSet(accessToken: "token", refreshToken: nil, expiresAt: nil, scope: nil),
            for: deployment)
        auth.accounts.upsert(account)
        auth.accounts.setCurrent(deployment)
        let folder = SavedCopiesLibrary.folder(deployment: deployment.rawValue, userID: account.userID)
        let access = CopyAccess(library: fixture.library, isDataAvailable: { true }, isInFront: true,
            keeping: { [folder] })
        self.auth = auth
        self.account = account
        self.folder = folder
        self.access = access
        await transport.watch(root: fixture.root, folder: folder)
        app = AppModel(auth: auth, defaults: defaults, copies: { _ in access })
    }

    func settleBootstrap() async {
        app.bootstrapIfNeeded()
        let expected: Set<String> = ["/api/v2/users/me", "/api/v2/experiments", "/api/v2/authcheck"]
        for _ in 0..<1000 {
            let paths = await transport.paths
            if expected.isSubset(of: Set(paths)) {
                await transport.settle()
                return
            }
            await Task.yield()
        }
        let paths = await transport.paths
        #expect(expected.isSubset(of: Set(paths)))
    }
}

@MainActor
private func waitFor(_ condition: @escaping @MainActor () -> Bool) async {
    for _ in 0..<500 {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(condition())
}

@MainActor
private func waitForClosedWrite(_ store: SavedCopies) async -> Bool {
    for _ in 0..<500 {
        if await store.write("probe", Data("probe".utf8)) == false { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}

@MainActor
@Suite(.serialized)
struct CopyAccessTests {
    @Test func theRealKeychainRoundTrip() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let folder = "account"
        let store = fixture.library.store(folder)
        store.open()
        #expect(await store.write("chat", Data("payload".utf8)))
        await store.close().value

        let second = SavedCopiesLibrary(root: fixture.root, keyStore: EnclaveCopyKeyStore(items: fixture.items),
            build: "1", isLocked: { false })
        let reopened = second.store(folder)
        reopened.open()
        #expect((await reopened.read("chat"))?.data == Data("payload".utf8))
        await second.end(folder).value
        #expect(!FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent(folder).path))
        #expect(try fixture.items.folders().isEmpty)
    }

    @Test func opensOnlyInFrontUnlockedAndReadable() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let folder = "account"
        let readable = Mutex(false)
        let access = CopyAccess(library: fixture.library, isDataAvailable: { readable.withLock { $0 } }, isInFront: false,
            keeping: { [folder] })
        access.isAppLocked = true
        access.setAccount(folder)

        for front in [false, true] {
            for locked in [false, true] {
                for readableValue in [false, true] {
                    readable.withLock { $0 = readableValue }
                    access.isInFront = front
                    access.isAppLocked = locked
                    access.setAccount(folder)
                    let expected = front && !locked && readableValue ? folder : nil
                    await waitFor { access.openFolder == expected }
                }
            }
        }
    }

    @Test func cleansUpOnceBeforeTheFirstOpen() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let leftover = "leftover"
        let kept = "kept"
        for folder in [leftover, kept] {
            let store = fixture.library.store(folder)
            store.open()
            #expect(await store.write("chat", Data(folder.utf8)))
            await store.close().value
        }
        let access = CopyAccess(library: fixture.library, isDataAvailable: { true }, isInFront: false,
            keeping: { [kept] })
        access.isAppLocked = false
        access.setAccount(kept)
        await Task.yield()
        #expect(access.openFolder == nil)
        #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent(leftover).path))
        #expect(try fixture.items.folders().contains(leftover))

        access.isInFront = true
        await waitFor { access.openFolder == kept }
        #expect(!FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent(leftover).path))
        #expect(try !fixture.items.folders().contains(leftover))
        let reader = SavedCopiesLibrary(root: fixture.root, keyStore: EnclaveCopyKeyStore(items: fixture.items),
            build: "1", isLocked: { false })
        let keptStore = reader.store(kept)
        keptStore.open()
        #expect((await keptStore.read("chat"))?.data == Data(kept.utf8))
    }

    @Test func cleansUpWithoutAnAccount() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let leftover = "leftover"
        let store = fixture.library.store(leftover)
        store.open()
        #expect(await store.write("chat", Data("payload".utf8)))
        await store.close().value
        let orphan = "orphan"
        try fixture.items.write(Data("key".utf8), folder: orphan)

        let access = CopyAccess(library: fixture.library, isDataAvailable: { true }, isInFront: true,
            keeping: { [] })
        access.isAppLocked = true
        access.setAccount(nil)
        await waitFor {
            let folders = (try? fixture.items.folders()) ?? []
            return !FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent(leftover).path)
                && folders.isEmpty
        }
        #expect(access.openFolder == nil)
        #expect(!FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent(leftover).path))
        #expect(try fixture.items.folders().isEmpty)
    }

    @Test func nothingIsCleanedUpWhenTheAccountsAreUnknown() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let folder = "account"
        let store = fixture.library.store(folder)
        store.open()
        #expect(await store.write("chat", Data("payload".utf8)))
        await store.close().value

        let access = CopyAccess(library: fixture.library, isDataAvailable: { true }, isInFront: true,
            keeping: { nil })
        access.isAppLocked = false
        access.setAccount(folder)
        await Task.yield()
        #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent(folder).path))
        #expect(access.openFolder == nil)
        store.open()
        #expect((await store.read("chat"))?.data == Data("payload".utf8))
        await store.close().value
    }

    @Test func changingTheAccountClosesTheOldStore() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let access = CopyAccess(library: fixture.library, isDataAvailable: { true }, isInFront: true,
            keeping: { ["old", "new"] })
        access.isAppLocked = false
        access.setAccount("old")
        await waitFor { access.openFolder == "old" }
        let oldStore = fixture.library.store("old")
        access.setAccount("new")
        await waitFor { access.openFolder == "new" }
        #expect(!(await oldStore.write("chat", Data("payload".utf8))))
    }

    @Test func anEndedAccountNeverOpensAgain() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let folder = "account"
        let access = CopyAccess(library: fixture.library, isDataAvailable: { true }, isInFront: true,
            keeping: { [folder] })
        access.isAppLocked = false
        access.setAccount(folder)
        await waitFor { access.openFolder == folder }
        let oldStore = fixture.library.store(folder)
        await access.end(folder).value
        access.isInFront = false
        access.isInFront = true
        access.isAppLocked = true
        access.isAppLocked = false
        #expect(access.openFolder == nil)
        #expect(!(await oldStore.write("chat", Data("payload".utf8))))
        #expect(!FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent(folder).path))

        access.setAccount(folder)
        await waitFor { access.openFolder == folder }
        let reopened = fixture.library.store(folder)
        #expect(await reopened.write("chat", Data("new".utf8)))
        #expect((await reopened.read("chat"))?.data == Data("new".utf8))
    }

    @Test func signOutDeletesTheCopiesBeforeTheFirstRequest() async throws {
        let h = try await CopyAppHarness()
        defer { h.fixture.cleanUp() }
        await h.settleBootstrap()
        await waitFor { h.access.openFolder == h.folder }
        let store = h.fixture.library.store(h.folder)
        #expect(await store.write("chat", Data("payload".utf8)))
        await h.transport.reset()
        await h.app.signOut()
        let existence = await h.transport.folderExistence
        #expect(!existence.isEmpty)
        #expect(existence.first == false)
        #expect(h.access.openFolder == nil)
    }

    @Test func signOutForgetsWhatTheDeploymentOffered() async throws {
        let h = try await CopyAppHarness()
        defer { h.fixture.cleanUp() }
        await h.settleBootstrap()
        let keys = [SignedInSession.createsWorkspacesKey(h.account), SignedInSession.offersAutomationsKey(h.account)]
        for key in keys { h.defaults.set(true, forKey: key) }
        await h.app.signOut()
        for key in keys { #expect(h.defaults.object(forKey: key) == nil) }
    }

    @Test func aLateAnswerAfterTheSignOutIsNotRemembered() async throws {
        let h = try await CopyAppHarness()
        defer { h.fixture.cleanUp() }
        await h.settleBootstrap()
        let key = SignedInSession.createsWorkspacesKey(h.account)
        SignedInSession.remember(true, forKey: key, account: h.account, accounts: h.auth.accounts, defaults: h.defaults)
        #expect(h.defaults.object(forKey: key) != nil)
        await h.app.signOut()
        SignedInSession.remember(true, forKey: key, account: h.account, accounts: h.auth.accounts, defaults: h.defaults)
        #expect(h.defaults.object(forKey: key) == nil)
        h.auth.accounts.remove(h.account.deployment)
        SignedInSession.remember(true, forKey: key, account: h.account, accounts: h.auth.accounts, defaults: h.defaults)
        #expect(h.defaults.object(forKey: key) == nil)
    }

    @Test func forgettingASavedDeploymentDeletesItsCopies() async throws {
        let h = try await CopyAppHarness()
        defer { h.fixture.cleanUp() }
        await h.settleBootstrap()
        await waitFor { h.access.openFolder == h.folder }
        let store = h.fixture.library.store(h.folder)
        #expect(await store.write("chat", Data("payload".utf8)))
        h.app.switchDeployment()
        let onboardingModel: OnboardingFlowModel? = if case .onboarding(let model) = h.app.phase { model } else { nil }
        let onboarding = try #require(onboardingModel)
        onboarding.urlModel.remove(try #require(onboarding.urlModel.recents.first))
        await waitFor {
            !FileManager.default.fileExists(atPath: h.fixture.root.appendingPathComponent(h.folder).path)
        }
        #expect(!(await store.write("chat", Data("again".utf8))))
    }

    @Test func forgettingASavedDeploymentForgetsTheSetting() async throws {
        let h = try await CopyAppHarness()
        defer { h.fixture.cleanUp() }
        await h.settleBootstrap()
        await waitFor { h.access.openFolder == h.folder }
        let store = h.fixture.library.store(h.folder)
        #expect(await store.write("chat", Data("payload".utf8)))
        h.app.setKeepsChats(false)
        let key = "copies.off.\(h.folder)"
        #expect(h.defaults.bool(forKey: key))
        h.app.switchDeployment()
        let onboardingModel: OnboardingFlowModel? = if case .onboarding(let model) = h.app.phase { model } else { nil }
        let onboarding = try #require(onboardingModel)
        onboarding.urlModel.remove(try #require(onboarding.urlModel.recents.first))
        await waitFor {
            !FileManager.default.fileExists(atPath: h.fixture.root.appendingPathComponent(h.folder).path)
        }
        #expect(!(await store.write("chat", Data("again".utf8))))
        await waitFor { h.defaults.object(forKey: key) == nil }
        #expect(h.defaults.object(forKey: key) == nil)
    }

    @Test func forgettingASavedDeploymentForgetsThatItCreatesWorkspaces() async throws {
        let h = try await CopyAppHarness()
        defer { h.fixture.cleanUp() }
        await h.settleBootstrap()
        h.app.switchDeployment()
        let key = SignedInSession.createsWorkspacesKey(h.account)
        h.defaults.set(true, forKey: key)
        let onboardingModel: OnboardingFlowModel? = if case .onboarding(let model) = h.app.phase { model } else { nil }
        let onboarding = try #require(onboardingModel)
        onboarding.urlModel.remove(try #require(onboarding.urlModel.recents.first))
        await waitFor { h.defaults.object(forKey: key) == nil }
        #expect(h.defaults.object(forKey: key) == nil)
    }

    @Test func forgettingASavedDeploymentClosesItsAutomationDraft() async throws {
        let h = try await CopyAppHarness()
        defer { h.fixture.cleanUp() }
        await h.settleBootstrap()
        let draft = AutomationDraftStore.seal("draft", for: h.account, defaults: h.defaults)
        h.app.switchDeployment()
        #expect(AutomationDraftStore.open(draft, for: h.account, defaults: h.defaults) == "draft")
        let onboardingModel: OnboardingFlowModel? = if case .onboarding(let model) = h.app.phase { model } else { nil }
        let onboarding = try #require(onboardingModel)
        onboarding.urlModel.remove(try #require(onboarding.urlModel.recents.first))
        await waitFor { AutomationDraftStore.open(draft, for: h.account, defaults: h.defaults) == nil }
        #expect(AutomationDraftStore.open(draft, for: h.account, defaults: h.defaults) == nil)
    }

    @Test func anExpiredSessionDeletesTheCopies() async throws {
        let h = try await CopyAppHarness()
        defer { h.fixture.cleanUp() }
        await h.settleBootstrap()
        await waitFor { h.access.openFolder == h.folder }
        let store = h.fixture.library.store(h.folder)
        #expect(await store.write("chat", Data("payload".utf8)))
        let credentials = try #require(h.auth.restore(h.account.deployment))
        _ = try? await credentials.refresh()
        await waitFor {
            h.access.openFolder == nil && !FileManager.default.fileExists(
                atPath: h.fixture.root.appendingPathComponent(h.folder).path)
        }
        #expect(h.access.openFolder == nil)
        #expect(!(await store.write("chat", Data("again".utf8))))
    }

    @Test func aMissedNotificationIsMadeUpForInFront() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let readable = Mutex(false)
        let data = ProtectedData(read: { readable.withLock { $0 } })
        #expect(data.refresh() == false)
        #expect(data.isAvailable == false)
        let folder = "account"
        let access = CopyAccess(library: fixture.library, isDataAvailable: { data.refresh() }, isInFront: true,
            keeping: { [folder] })
        access.isAppLocked = false
        access.setAccount(folder)
        await Task.yield()
        #expect(access.openFolder == nil)

        access.isInFront = false
        readable.withLock { $0 = true }
        access.isInFront = true
        await waitFor { access.openFolder == folder }
        #expect(data.isAvailable == true)
    }

    @Test func aCleanupThatCouldNotRunIsTriedAgain() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let locked = Mutex(true)
        let library = SavedCopiesLibrary(root: fixture.root, keyStore: EnclaveCopyKeyStore(items: fixture.items),
            build: "1", isLocked: { locked.withLock { $0 } })
        let leftover = "leftover"
        let account = "account"
        let store = fixture.library.store(leftover)
        store.open()
        #expect(await store.write("chat", Data(leftover.utf8)))
        await store.close().value

        let access = CopyAccess(library: library, isDataAvailable: { true }, isInFront: true,
            keeping: { [account] })
        access.isAppLocked = false
        access.setAccount(account)
        await waitFor { access.openFolder == account }
        #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent(leftover).path))

        access.isInFront = false
        locked.withLock { $0 = false }
        access.isInFront = true
        await waitFor {
            !FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent(leftover).path)
                && access.openFolder == account
        }
    }

    @Test func aGivenUpNewSignInDeletesTheCopies() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let folder = "account"
        let access = CopyAccess(library: fixture.library, isDataAvailable: { true }, isInFront: false,
            keeping: { [folder] })
        access.isAppLocked = false
        let store = fixture.library.store(folder)
        store.open()
        #expect(await store.write("chat", Data("old".utf8)))

        access.end(folder)
        await waitFor {
            !FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent(folder).path)
        }
        access.isInFront = false
        access.isInFront = true
        #expect(access.openFolder == nil)
    }

    @Test func aNewSignInOfTheSameUserGetsAnEmptyStore() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let folder = "account"
        let access = CopyAccess(library: fixture.library, isDataAvailable: { true }, isInFront: true,
            keeping: { [folder] })
        access.isAppLocked = false
        let oldStore = fixture.library.store(folder)
        oldStore.open()
        #expect(await oldStore.write("chat", Data("old".utf8)))

        access.end(folder)
        access.setAccount(folder)
        await waitFor { access.openFolder == folder }
        let newStore = fixture.library.store(folder)
        #expect(await newStore.read("chat") == nil)
        #expect(await newStore.write("chat", Data("new".utf8)))
        #expect((await newStore.read("chat"))?.data == Data("new".utf8))
        #expect(!(await oldStore.write("chat", Data("again".utf8))))
    }

    @Test func leavingTheFrontWritesTheOpenChatsFirst() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let folder = "account"
        let access = CopyAccess(library: fixture.library, isDataAvailable: { true }, isInFront: true,
            keeping: { [folder] })
        access.isAppLocked = false
        let store = fixture.library.store(folder)
        let result = Mutex(false)
        access.setAccount(folder, saveChats: {
            [Task {
                try? await Task.sleep(for: .milliseconds(50))
                let written = await store.write("chat", Data("chat".utf8))
                result.withLock { $0 = written }
            }]
        })
        await waitFor { access.openFolder == folder }
        access.isInFront = false
        #expect(access.openFolder == nil)
        await waitFor { result.withLock { $0 } }
        #expect(await waitForClosedWrite(store))
        access.isInFront = true
        await waitFor { access.openFolder == folder }
        #expect((await store.read("chat"))?.data == Data("chat".utf8))
    }

    @Test func returningAtOnceKeepsTheStoreOpen() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let folder = "account"
        let access = CopyAccess(library: fixture.library, isDataAvailable: { true }, isInFront: true,
            keeping: { [folder] })
        access.isAppLocked = false
        let store = fixture.library.store(folder)
        access.setAccount(folder, saveChats: {
            [Task {
                try? await Task.sleep(for: .milliseconds(50))
                _ = await store.write("chat", Data("chat".utf8))
            }]
        })
        await waitFor { access.openFolder == folder }
        access.isInFront = false
        access.isInFront = true
        try await Task.sleep(for: .milliseconds(200))
        #expect(await store.write("probe", Data("probe".utf8)))
        #expect(access.openFolder == folder)
    }

    @Test func leavingTwiceClosesTheStore() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let folder = "account"
        let access = CopyAccess(library: fixture.library, isDataAvailable: { true }, isInFront: true,
            keeping: { [folder] })
        access.isAppLocked = false
        let store = fixture.library.store(folder)
        access.setAccount(folder, saveChats: {
            [Task {
                try? await Task.sleep(for: .milliseconds(50))
                _ = await store.write("chat", Data("chat".utf8))
            }]
        })
        await waitFor { access.openFolder == folder }
        access.isInFront = false
        access.isInFront = true
        access.isInFront = false
        #expect(await waitForClosedWrite(store))
        #expect(access.openFolder == nil)
    }

    @Test func changingTheAccountWritesAndClosesTheOldStore() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let access = CopyAccess(library: fixture.library, isDataAvailable: { true }, isInFront: true,
            keeping: { ["old", "new"] })
        access.isAppLocked = false
        let oldStore = fixture.library.store("old")
        let result = Mutex(false)
        access.setAccount("old", saveChats: {
            [Task {
                try? await Task.sleep(for: .milliseconds(50))
                let written = await oldStore.write("chat", Data("chat".utf8))
                result.withLock { $0 = written }
            }]
        })
        await waitFor { access.openFolder == "old" }
        access.setAccount("new")
        await waitFor { access.openFolder == "new" }
        await waitFor { result.withLock { $0 } }
        #expect(await waitForClosedWrite(oldStore))
        let newStore = fixture.library.store("new")
        #expect(await newStore.write("chat", Data("new".utf8)))
    }

    @Test func lockedDataClosesAtOnce() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let folder = "account"
        let readable = Mutex(true)
        let access = CopyAccess(library: fixture.library,
            isDataAvailable: { readable.withLock { $0 } }, isInFront: true, keeping: { [folder] })
        access.isAppLocked = false
        let store = fixture.library.store(folder)
        let called = Mutex(false)
        access.setAccount(folder, saveChats: {
            called.withLock { $0 = true }
            return []
        })
        await waitFor { access.openFolder == folder }
        readable.withLock { $0 = false }
        access.isInFront = false
        #expect(!called.withLock { $0 })
        #expect(!(await store.write("probe", Data("probe".utf8))))
    }

    @Test func anEndedSessionWritesNothing() async throws {
        let fixture = try CopyFixture()
        defer { fixture.cleanUp() }
        let folder = "account"
        let access = CopyAccess(library: fixture.library, isDataAvailable: { true }, isInFront: true,
            keeping: { [folder] })
        access.isAppLocked = false
        let called = Mutex(false)
        access.setAccount(folder, saveChats: {
            called.withLock { $0 = true }
            return []
        })
        await waitFor { access.openFolder == folder }
        await access.end(folder).value
        #expect(!called.withLock { $0 })
        #expect(access.openFolder == nil)
    }

    @Test func theSavedListFollowsTheSetting() async throws {
        let h = try await CopyAppHarness()
        defer { h.fixture.cleanUp() }
        await h.settleBootstrap()
        let session = try #require(h.app.accountSession)
        #expect(session.agentsList.savedList() != nil)
        h.app.setKeepsChats(false)
        #expect(session.agentsList.savedList() == nil)
        h.app.setKeepsChats(true)
        #expect(session.agentsList.savedList() != nil)
    }

    @Test func turningTheSettingOffDeletesTheCopies() async throws {
        let h = try await CopyAppHarness()
        defer { h.fixture.cleanUp() }
        await h.settleBootstrap()
        await waitFor { h.access.openFolder == h.folder }
        let session = try #require(h.app.accountSession)
        let store = h.fixture.library.store(h.folder)
        #expect(await store.write("chat", Data("payload".utf8)))
        h.app.setKeepsChats(false)
        await waitFor { !FileManager.default.fileExists(atPath: h.fixture.root.appendingPathComponent(h.folder).path) }
        #expect(session.chatCopies == nil)
        #expect(h.app.foldersToKeep.isEmpty)
        h.access.isInFront = false
        h.access.isInFront = true
        try await Task.sleep(for: .milliseconds(100))
        #expect(h.access.openFolder == nil)
        h.app.setKeepsChats(true)
        await waitFor { h.access.openFolder == h.folder }
        #expect(await store.write("chat", Data("new".utf8)))
    }

    @Test func theSettingIsKeptForTheAccount() async throws {
        let h = try await CopyAppHarness()
        defer { h.fixture.cleanUp() }
        await h.settleBootstrap()
        await waitFor { h.access.openFolder == h.folder }
        h.app.setKeepsChats(false)
        let secondAccess = CopyAccess(library: h.fixture.library, isDataAvailable: { true }, isInFront: true,
            keeping: { [] })
        let second = AppModel(auth: h.auth, defaults: h.defaults, copies: { _ in secondAccess })
        let session = try #require(second.accountSession)
        #expect(!session.keepsChats)
        #expect(session.chatCopies == nil)
        #expect(second.foldersToKeep.isEmpty)
        secondAccess.isInFront = false
        secondAccess.isInFront = true
        try await Task.sleep(for: .milliseconds(100))
        #expect(secondAccess.openFolder == nil)
    }

}
