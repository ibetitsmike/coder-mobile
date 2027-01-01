import DesignKit
import Intents
import SettingsFeature
import SwiftUI

@main
struct CoderApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel?
    @AppStorage(Appearance.key) private var appearance = Appearance.system

    init() {
        CoderFonts.register()
        CoderFonts.styleNavigationTitles()
        #if DEBUG
        PasteboardSeed.seedIfRequested()
        #endif
    }

    var body: some Scene {
        WindowGroup(for: WindowTarget.self) { target in
            rootView
                .environment(\.windowTarget, target.wrappedValue)
                .horizontalStatusBar()
                .readsShellLayout()
                .tint(CoderColor.contentPrimary)
                .preferredColorScheme(appearance.colorScheme)
        }
        .commands { ShellShortcuts() }
    }

    @ViewBuilder
    private var rootView: some View {
        #if DEBUG
        if let screen = ScreenHarness.requestedScreen {
            ScreenHarnessView(screenID: screen)
        } else {
            appRoot
        }
        #else
        appRoot
        #endif
    }

    @ViewBuilder
    private var appRoot: some View {
        if let model {
            AppRootView(model: model)
                .onOpenURL { model.open($0) }
                // Siri suggests the same chats as the share sheet.
                .onContinueUserActivity("INSendMessageIntent") { activity in
                    guard let intent = activity.interaction?.intent as? INSendMessageIntent,
                          let chat = intent.conversationIdentifier.flatMap(ShareInbox.Target.init(conversationID:)) else { return }
                    model.openNotification(.chat(id: chat.chatID, voiceMode: false), accountID: chat.accountID)
                }
        } else {
            CoderColor.surfacePrimary.ignoresSafeArea()
                .onAppear {
                    model = .shared
                    Task { await AccountData.removeLeftPreviews(accounts: AppModel.shared.auth.accounts, defaults: AppModel.shared.defaults) }
                    if model?.accountSession == nil { LocalNotifications.shared.scheduleRefresh() }
                    #if DEBUG
                    if let route = LaunchArguments.route { AppModel.shared.open(route) }
                    #endif
                }
        }
    }
}

/// `-CoderDeploymentURL <url>` pre-fills screen 02, for driving the app
/// against a development deployment.
enum LaunchArguments {
    static var deploymentURL: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-CoderDeploymentURL"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    #if DEBUG
    /// `-CoderRoute voice` or `-CoderRoute chat:<id>[:voice]` follows a route
    /// as the intents and the control do, without Siri.
    static var route: ExternalRoute? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-CoderRoute"), index + 1 < arguments.count else { return nil }
        let parts = arguments[index + 1].split(separator: ":").map(String.init)
        switch parts.first {
        case "voice": return .newChat(voiceMode: true)
        case "new": return .newChat(voiceMode: false)
        case "chat" where parts.count > 1: return .chat(id: parts[1], voiceMode: parts.last == "voice")
        default: return nil
        }
    }
    #endif
}
