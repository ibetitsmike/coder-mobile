import CoderAuth
import Foundation
import Synchronization
import UIKit

final class ProtectedData: Sendable {
    static let shared = ProtectedData()
    private let available = Mutex(false)
    private let read: @MainActor @Sendable () -> Bool

    init(read: @escaping @MainActor @Sendable () -> Bool = { UIApplication.shared.isProtectedDataAvailable }) {
        self.read = read
    }

    var isAvailable: Bool { available.withLock { $0 } }

    @MainActor func refresh() -> Bool {
        // A suspended app can miss the notification, and then there would be no copies until its next start.
        let value = read()
        available.withLock { $0 = value }
        return value
    }

    @MainActor func start() {
        _ = refresh()
        let center = NotificationCenter.default
        _ = center.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification,
            object: nil, queue: nil) { [self] _ in
            self.available.withLock { $0 = false }
        }
        _ = center.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification,
            object: nil, queue: nil) { [self] _ in
            self.available.withLock { $0 = true }
        }
    }
}

/// Opens the current account's saved copies while the app is in front, unlocked
/// and the phone's data is readable, and closes them otherwise.
@MainActor
final class CopyAccess {
    private let library: SavedCopiesLibrary
    private let isDataAvailable: @MainActor () -> Bool
    private let keeping: @MainActor () -> Set<String>?
    private var accountFolder: String?
    private var saveChats: @MainActor () -> [Task<Void, Never>] = { [] }
    private var openStore: SavedCopies?
    // How often each store was opened or began to close. Only the last one counts.
    private var turns: [ObjectIdentifier: Int] = [:]
    private var cleanupTask: Task<Void, Never>?
    private var cleanedUp = false
    private var triedCleanup = false
    private var observers: [NSObjectProtocol] = []
    var isInFront: Bool {
        didSet {
            if !oldValue && isInFront { triedCleanup = false }
            update()
        }
    }
    var isAppLocked = true { didSet { update() } }
    private(set) var openFolder: String?

    init(library: SavedCopiesLibrary, isDataAvailable: @escaping @MainActor () -> Bool,
        isInFront: Bool, keeping: @escaping @MainActor () -> Set<String>?) {
        self.library = library
        self.isDataAvailable = isDataAvailable
        self.keeping = keeping
        self.isInFront = isInFront
        update()
    }

    static func live(keeping: @escaping @MainActor () -> Set<String>?) -> CopyAccess {
        ProtectedData.shared.start()
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("copies")
        let library = SavedCopiesLibrary(root: root, keyStore: EnclaveCopyKeyStore(),
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as! String,
            isLocked: { !ProtectedData.shared.isAvailable })
        let access = CopyAccess(library: library, isDataAvailable: { ProtectedData.shared.refresh() },
            isInFront: UIApplication.shared.applicationState != .background, keeping: keeping)
        let center = NotificationCenter.default
        access.observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak access] _ in
                MainActor.assumeIsolated {
                    access?.isInFront = false
                }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak access] _ in
                MainActor.assumeIsolated {
                    access?.isInFront = true
                }
            },
            center.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak access] _ in
                MainActor.assumeIsolated { access?.update() }
            },
        ]
        return access
    }

    func setAccount(_ folder: String?, saveChats: @escaping @MainActor () -> [Task<Void, Never>] = { [] }) {
        let oldSaveChats = self.saveChats
        self.saveChats = saveChats
        if folder != accountFolder {
            if let openStore { close(openStore, saving: oldSaveChats) }
            accountFolder = folder
        }
        update()
    }

    func store(_ folder: String) -> SavedCopies { library.store(folder) }

    @discardableResult
    func clear(_ folder: String) -> Task<Void, Never> {
        if accountFolder == folder {
            accountFolder = nil
            openStore = nil
            openFolder = nil
        }
        return library.store(folder).deleteAll(isFinal: false)
    }

    @discardableResult
    func end(_ folder: String) -> Task<Void, Never> {
        if accountFolder == folder {
            accountFolder = nil
            openStore = nil
            openFolder = nil
        }
        return library.end(folder)
    }

    /// Writes the open chats first. The key leaves memory after that, or when the background time ends.
    private func close(_ store: SavedCopies, saving saveChats: () -> [Task<Void, Never>]) {
        openStore = nil
        openFolder = nil
        turns[ObjectIdentifier(store), default: 0] += 1
        let turn = turns[ObjectIdentifier(store)]!
        guard isDataAvailable() else {
            store.close()
            return
        }
        let writes = saveChats()
        guard !writes.isEmpty else {
            store.close()
            return
        }
        let end = SignedInSession.beginBackgroundTask("Saved chats") { store.close() }
        Task {
            for write in writes { await write.value }
            if turns[ObjectIdentifier(store)] == turn { await store.close().value }
            end()
        }
    }

    private func update() {
        let dataAvailable = isDataAvailable()
        let shouldOpen = accountFolder != nil && isInFront && !isAppLocked && dataAvailable
        if !shouldOpen, let openStore {
            close(openStore, saving: saveChats)
        }
        guard isInFront && dataAvailable else { return }
        if cleanupTask != nil { return }
        guard cleanedUp || triedCleanup else {
            // Never from a background start, where the phone can be locked, and before any store opens.
            // After a reinstall nobody is signed in, and that is when old keys are left.
            cleanupTask = Task {
                guard let folders = keeping() else {
                    cleanupTask = nil
                    return
                }
                cleanedUp = await library.cleanUp(keeping: folders)
                triedCleanup = true
                cleanupTask = nil
                update()
            }
            return
        }
        guard let folder = accountFolder, !isAppLocked, openFolder != folder else { return }
        let store = library.store(folder)
        turns[ObjectIdentifier(store), default: 0] += 1
        store.open()
        openStore = store
        openFolder = folder
    }
}
