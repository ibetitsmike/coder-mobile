import AgentsFeature
import AVFoundation
import BackgroundTasks
import CoderAPI
import CoderAuth
import CoderModels
import CoderNotifications
import CoderRealtime
import ConversationFeature
import os
import SettingsFeature
import UIKit
import UserNotifications

/// Local notifications: posts the
/// notifier's alerts, opens a tapped one, and runs the background refresh.
@MainActor
final class LocalNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = LocalNotifications()
    static let refreshTaskID = "com.coder.ios.refresh"
    nonisolated static let accountKey = "localAccount"
    private var scheduling: Task<Void, Never>?
    private lazy var refresh = NotificationRefresh(
        authorized: { [center] in
            switch await center.notificationSettings().authorizationStatus {
            case .authorized, .provisional, .ephemeral: true
            default: false
            }
        },
        post: { [weak self] in self?.post($0, accountID: $1) },
        isShown: { [weak self] identifier, accountID in await self?.isShown(identifier, accountID: accountID) ?? false },
        withdraw: { [weak self] identifier, accountID in self?.withdraw(identifier, accountID: accountID) }
    )
    nonisolated static let linkKey = "link"
    nonisolated private static let log = Logger(subsystem: "com.coder.ios", category: "Notifications")

    /// What a notification's presentation and tap read and drive. The
    /// screen harness swaps in a stand-in, as it has no signed-in session.
    struct Routing {
        var activeChatID: @MainActor () -> String?
        var perform: @MainActor (NotificationActions.Choice, UNNotificationContent) async -> NotificationActions.FailureNote? = {
            await NotificationActions.perform($0, content: $1, in: .shared)
        }

        static let session = Routing(
            activeChatID: { AppModel.shared.accountSession?.agentsList.activeChatID }
        )
    }

    var routing = Routing.session

    private let center = UNUserNotificationCenter.current()
    private var chimePlayer: AVAudioPlayer?
    /// The newest post, which waits for the ones before it.
    private var posting: Task<Void, Never>?

    /// Call before launch finishes, so a tap that launched the app arrives
    /// and the refresh task is registered in time.
    func activate() {
        center.delegate = self
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTaskID, using: .main) { task in
            guard let task = task as? BGAppRefreshTask else { return }
            MainActor.assumeIsolated { LocalNotifications.shared.runRefresh(task) }
        }
        // An earlier version showed the text with the lock on, too.
        if AppModel.shared.requireBiometry { removeReadable() }
    }

    /// Screen 06's Continue and the settings toggles ask once; later calls
    /// return the answer the user gave.
    func requestAuthorization() async -> Bool {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            scheduleRefresh()
            return granted
        } catch {
            Self.log.error("Notification permission failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    func post(_ alert: LocalAlert, accountID: String) {
        add(AlertContent.make(alert, accountID: accountID, locked: AppModel.shared.requireBiometry), identifier: accountID + "." + alert.identifier)
    }

    func isShown(_ identifier: String, accountID: String) async -> Bool {
        await finishPosting()
        let delivered = await center.deliveredNotifications()
        return delivered.contains { $0.request.identifier == accountID + "." + identifier }
    }

    func withdraw(_ identifier: String, accountID: String) {
        let identifier = accountID + "." + identifier
        posting = Task { [posting] in
            await posting?.value
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            center.removeDeliveredNotifications(withIdentifiers: [identifier])
        }
    }

    /// One at a time: registering a category replaces the whole set.
    private func add(_ content: UNNotificationContent, identifier: String) {
        posting = Task { [posting] in
            await posting?.value
            if let category = NotificationActions.category(for: content) {
                let delivered = await Set(center.deliveredNotifications().map(\.request.content.categoryIdentifier))
                let kept = await center.notificationCategories().filter {
                    $0.identifier != category.identifier && delivered.contains($0.identifier)
                }
                center.setNotificationCategories(kept.union([category]))
                // Reading them back waits until the new set applies.
                _ = await center.notificationCategories()
            }
            do {
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
            } catch {
                Self.log.error("Posting a notification failed")
            }
        }
    }

    private func finishPosting() async {
        await posting?.value
    }

    /// Runs a notification's button. The system has already removed the
    /// notification, so one that did not work comes back and says so.
    private func perform(_ choice: NotificationActions.Choice, on request: UNNotificationRequest) async {
        let end = SignedInSession.beginBackgroundTask("Notification action")
        defer { end() }
        guard let failure = await routing.perform(choice, request.content),
              let content = AlertContent.afterFailure(request.content, failure, locked: AppModel.shared.requireBiometry) else { return }
        add(content, identifier: request.identifier)
        await finishPosting()
    }

    /// The lock was turned on: alerts with text go, for every account. Posts that were asked for before are waited for.
    func removeReadable() {
        posting = Task { [posting] in
            await posting?.value
            let pending = await center.pendingNotificationRequests()
            let delivered = await center.deliveredNotifications()
            let readable = pending.filter { !AlertContent.isHidden($0.content) }.map(\.identifier)
                + delivered.filter { !AlertContent.isHidden($0.request.content) }.map(\.request.identifier)
            center.removePendingNotificationRequests(withIdentifiers: readable)
            center.removeDeliveredNotifications(withIdentifiers: readable)
            center.setNotificationCategories([])
        }
    }

    /// The web's chime: `/chime.mp3` at volume 0.5 (docs/07 section 9.1).
    func chime() {
        if chimePlayer == nil, let url = Bundle.main.url(forResource: "chime", withExtension: "caf") {
            chimePlayer = try? AVAudioPlayer(contentsOf: url)
            chimePlayer?.volume = 0.5
        }
        chimePlayer?.currentTime = 0
        chimePlayer?.play()
    }

    func remove(_ account: SavedAccount, defaults: UserDefaults) {
        refresh.cancel(account)
        let schedule = NotificationSchedule(scope: account.notificationScope, defaults: defaults)
        let id = schedule.identifier
        schedule.remove()
        scheduleRefresh()
        // An account whose session expired has no identifier any more.
        guard let id else {
            ShareSuggestions.recentChats?.clear()
            return
        }
        ShareSuggestions.forget(accountID: id)
        Task {
            await finishPosting()
            let pending = await center.pendingNotificationRequests().map(\.identifier)
            let delivered = await center.deliveredNotifications().map(\.request.identifier)
            center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.hasPrefix(id + ".") })
            center.removeDeliveredNotifications(withIdentifiers: delivered.filter { $0.hasPrefix(id + ".") })
        }
    }

    func scheduleRefresh() {
        scheduling?.cancel()
        scheduling = Task {
            var date = await refresh.next(in: .shared)
            // The working chats' activities need a check without notifications too.
            if !AgentActivities.shared.isEmpty { date = min(date ?? .distantFuture, .now.addingTimeInterval(15 * 60)) }
            guard !Task.isCancelled else { return }
            guard let date else {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskID)
                return
            }
            // Submitting the same identifier replaces the one pending request.
            let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskID)
            request.earliestBeginDate = date
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                Self.log.error("Scheduling the refresh failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private func runRefresh(_ task: BGAppRefreshTask) {
        let completion = RefreshCompletion(task)
        let work = Task {
            let success = await refresh.run(in: .shared) { self.scheduleRefresh() }
            await AgentActivities.shared.refresh(in: .shared)
            await QuickActions.shared.refreshInBackground(.shared)
            scheduleRefresh()
            await scheduling?.value
            await finishPosting()
            completion.finish(success && !Task.isCancelled)
        }
        let expire: @Sendable () -> Void = {
            work.cancel()
            Task { @MainActor in completion.finish(false) }
        }
        task.expirationHandler = expire
        completion.timeout = Task {
            try? await Task.sleep(for: .seconds(22))
            if !Task.isCancelled { expire() }
        }
    }

    /// Nothing for the chat on screen while the app is active, as the web's
    /// service worker skips a focused window's chat (`serviceWorker.ts:44-51`).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let accountID = notification.request.content.userInfo[Self.accountKey] as? String
        let link = (notification.request.content.userInfo[Self.linkKey] as? String).flatMap(URL.init(string:))
        let isOnScreen = await MainActor.run {
            if let accountID, AppModel.shared.accountSession?.notificationID != accountID { return false }
            guard case .chat(let id, _)? = link.flatMap(ExternalRoute.init(url:)) else { return false }
            return UIApplication.shared.applicationState == .active && LocalNotifications.shared.routing.activeChatID() == id
        }
        return isOnScreen ? [] : [.banner, .list, .sound]
    }

    /// The completion handler form: UIKit asserts unless the handler runs
    /// on the main thread, which the async form's thunk does not ensure.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let accountID = userInfo[Self.accountKey] as? String
        let choice = NotificationActions.Choice(response)
        // Immutable, and only read on the main actor from here on.
        nonisolated(unsafe) let request = response.notification.request
        let route = (userInfo[Self.linkKey] as? String).flatMap(URL.init(string:)).flatMap(ExternalRoute.init(url:))
        // Called once, on the main actor.
        nonisolated(unsafe) let completionHandler = completionHandler
        Task { @MainActor in
            defer { completionHandler() }
            if let choice {
                await LocalNotifications.shared.perform(choice, on: request)
                return
            }
            if let accountID { AppModel.shared.openNotification(route ?? .agents, accountID: accountID) }
        }
    }
}

@MainActor
private final class RefreshCompletion {
    private var task: BGAppRefreshTask?
    var timeout: Task<Void, Never>?

    init(_ task: BGAppRefreshTask) { self.task = task }

    func finish(_ success: Bool) {
        guard let task else { return }
        self.task = nil
        timeout?.cancel()
        task.expirationHandler = nil
        task.setTaskCompleted(success: success)
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        LocalNotifications.shared.activate()
        UploadTask.activate()
        return true
    }

    func application(
        _ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

extension ExternalRoute {
    /// `coder-ios://chat/<id>` and `coder-ios://workspace/<id>` (docs/02,
    /// Navigation), and `coder-ios://agents` with the new chat page's link
    /// parameters.
    init?(url: URL) {
        guard url.scheme == AlertLink.scheme else { return nil }
        if url.host() == "agents", url.pathComponents.count <= 1 {
            let link = NewChatLink(query: url.query(percentEncoded: true))
            self = link == NewChatLink() ? .agents : .newChatLink(link)
            return
        }
        // The Home Screen widget's button.
        if url.host() == "new-chat" {
            self = .newChat(voiceMode: false)
            return
        }
        // Any app or web page can open a link, and the ID goes into request paths.
        guard let id = url.pathComponents.dropFirst().first, UUID(uuidString: id) != nil else { return nil }
        switch url.host() {
        case "chat": self = .chat(id: id, voiceMode: false)
        case "workspace": self = .workspace(id: id)
        default: return nil
        }
    }
}

extension SignedInSession {
    static func makeNotifier(
        notificationID: String, defaults: UserDefaults,
        userID: String,
        scope: String,
        settings: NotificationSettingsModel,
        client: APIClient,
        agentsList: AgentsListModel
    ) -> Notifier {
        Notifier(userID: userID, scope: scope, dependencies: .init(
            settings: { [weak settings] in settings?.settings ?? NotificationSettings() },
            isOnScreen: { [weak agentsList] chatID in
                UIApplication.shared.applicationState == .active && agentsList?.activeChatID == chatID
            },
            pendingInput: { chat in
                let service = ConversationService.live(client: client, chatID: chat.id)
                return PendingAlert(try? await service.fetchPendingInput(), chatID: chat.id)
            },
            post: { LocalNotifications.shared.post($0, accountID: notificationID) },
            chime: { LocalNotifications.shared.chime() },
            isShown: { identifier in await LocalNotifications.shared.isShown(identifier, accountID: notificationID) },
            withdraw: { identifier in LocalNotifications.shared.withdraw(identifier, accountID: notificationID) }
        ), defaults: defaults)
    }

    /// The foreground chat watch announces changes. A concurrent watch event
    /// takes precedence over a potentially older list response.
    func refreshNotifications() async {
        guard !isDemo else { return }
        let settings = notificationSettings.settings
        let revision = notifier.revision
        if canUseAgents != false, settings.notifiesAboutChats || settings.completionSound,
           let chats = try? await client.send(NotificationRefresh.chatList), notifier.revision == revision {
            notifier.receiveSnapshot(chats, announce: false)
        }
        if settings.buildFailures || settings.questions {
            let readAt = Timestamp(date: Date())
            let templates = Notifier.inboxTemplates(for: settings)
            if let page = try? await client.send(API.getInboxNotifications(templates: templates, readStatus: "unread")),
               templates == Notifier.inboxTemplates(for: notificationSettings.settings) {
                notifier.receiveInboxPage(page.notifications, readAt: readAt)
            }
        }
        await notifier.settle()
    }

    /// Brings the Live Activities in line with the server.
    func syncActivities() async {
        guard !isDemo else { return }
        await AgentActivities.shared.refresh(in: .shared)
        guard canUseAgents != false else { return }
        // A list read across a watch event can be older than the event.
        for _ in 0..<3 where notificationSettings.settings.workingChats {
            let revision = notifier.revision
            guard let chats = try? await client.send(NotificationRefresh.chatList),
                  AppModel.shared.accountSession === self else { return }
            guard notifier.revision == revision else { continue }
            let account = AgentActivities.Account(account, id: notificationID)
            for chat in chats { AgentActivities.shared.follow(chat, for: account, isOn: notificationSettings.settings.workingChats) }
            return
        }
    }

    /// The inbox watch, which the inbox and the local alerts share. It runs
    /// while the account is signed in; the alerts follow their toggles. The
    /// demo's inbox has no live notifications to watch.
    func syncInboxWatch() {
        guard !isDemo else { return }
        guard inboxWatch == nil else { return }
        let socket = ReconnectingSocket(
            client: client,
            request: API.watchInboxNotifications(readStatus: "unread", format: "markdown")
        )
        let feed = InboxFeed(inbox: inbox, notifier: notifier) { [weak notificationSettings] in
            let settings = notificationSettings?.settings ?? NotificationSettings()
            return settings.buildFailures || settings.questions
        }
        inboxWatch = Task { await feed.run(socket.events()) }
    }

    func stopNotifications() {
        inboxWatch?.cancel()
        inboxWatch = nil
        notifier.stop()
        AgentActivities.shared.end(accountID: notificationID)
    }
}
