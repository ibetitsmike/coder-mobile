import CoderAuth
import CoderNotifications
import CoderVoice
import DesignKit
import PortsFeature
import SwiftUI
import UsageKit

/// Screen 17 Settings (docs/10): the Account group, the "Agents · synced
/// with your deployment" group and the device group.
public struct SettingsView: View {
    public enum Route: Hashable {
        case deployments
        case usage
        case agents(AgentSettingsSection)
        case voice
        case notifications
        case workspaceProxy
        case workspaceSchedule
        case automations
        case inbox
    }

    let account: SavedAccount
    let accounts: [SavedAccount]
    /// Nil until the signed-in session exists.
    let agents: AgentSettingsModel?
    let notifications: NotificationSettingsModel?
    /// Nil hides the Usage row, as does a deployment with nothing to show.
    let usage: UsageIndicatorModel?
    /// The row shows on a deployment with workspace proxies.
    let proxies: WorkspaceProxyModel?
    /// Nil hides the Inbox row.
    let inbox: InboxModel?
    /// The page of the account's default workspace schedule, which WorkspacesFeature owns.
    /// Nil hides the row.
    let workspaceSchedule: (() -> AnyView)?
    /// The page of the account's automations, which AutomationsFeature owns.
    /// Nil hides the row.
    let automations: (() -> AnyView)?
    /// Where the automations have a tab, their row leads there.
    let onOpenAutomations: (() -> Void)?
    let onOpenInboxLink: (InboxLink) -> Void
    /// The inbox's settings button; nil hides it.
    let onOpenNotificationSettings: (() -> Void)?
    /// Nil hides the badge until the watch stream reports a state (docs/05).
    let isConnected: Bool?
    /// Nil hides the app lock's toggle.
    let unlockMethod: UnlockMethod?
    @Binding var requireBiometry: Bool
    /// Nil hides the row: the demo saves nothing.
    let keepsChats: Binding<Bool>?
    let cannotSaveChats: Bool
    let onSelectAccount: (SavedAccount) -> Void
    let onAddDeployment: () -> Void
    let onRemoveAccount: (SavedAccount) -> Void
    let onSignOut: () async -> Void
    /// Set for the built-in demo: "Exit Demo" stands where "Sign Out" is.
    let onExitDemo: (() -> Void)?
    /// Set where Settings lies over the tabs: the root has a back button and the account button moves to the trailing side.
    let onClose: (() -> Void)?
    /// Set on the regular layout, where a row selects the detail pane's
    /// section instead of pushing it.
    private let selection: Binding<Route?>?

    @State private var confirmingSignOut = false
    @State private var signingOut = false
    @State private var voice = VoiceSettingsModel()
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @AppStorage("voice.sendAfterPause") private var sendAfterPause = VoiceSettings.SendAfterPause.oneAndAHalfSeconds.rawValue
    @Environment(\.openURL) private var openURL
    @Environment(\.isShortCompact) private var isShortCompact
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(
        account: SavedAccount,
        accounts: [SavedAccount],
        agents: AgentSettingsModel? = nil,
        notifications: NotificationSettingsModel? = nil,
        usage: UsageIndicatorModel? = nil,
        proxies: WorkspaceProxyModel? = nil,
        inbox: InboxModel? = nil,
        workspaceSchedule: (() -> AnyView)? = nil,
        automations: (() -> AnyView)? = nil,
        onOpenAutomations: (() -> Void)? = nil,
        onOpenInboxLink: @escaping (InboxLink) -> Void = { _ in },
        onOpenNotificationSettings: (() -> Void)? = nil,
        isConnected: Bool?,
        unlockMethod: UnlockMethod?,
        requireBiometry: Binding<Bool>,
        keepsChats: Binding<Bool>? = nil,
        cannotSaveChats: Bool = false,
        onSelectAccount: @escaping (SavedAccount) -> Void,
        onAddDeployment: @escaping () -> Void,
        onRemoveAccount: @escaping (SavedAccount) -> Void,
        onSignOut: @escaping () async -> Void,
        onExitDemo: (() -> Void)? = nil,
        onClose: (() -> Void)? = nil,
        selection: Binding<Route?>? = nil
    ) {
        self.account = account
        self.accounts = accounts
        self.agents = agents
        self.notifications = notifications
        self.usage = usage
        self.proxies = proxies
        self.inbox = inbox
        self.workspaceSchedule = workspaceSchedule
        self.automations = automations
        self.onOpenAutomations = onOpenAutomations
        self.onOpenInboxLink = onOpenInboxLink
        self.onOpenNotificationSettings = onOpenNotificationSettings
        self.isConnected = isConnected
        self.unlockMethod = unlockMethod
        _requireBiometry = requireBiometry
        self.keepsChats = keepsChats
        self.cannotSaveChats = cannotSaveChats
        self.onSelectAccount = onSelectAccount
        self.onAddDeployment = onAddDeployment
        self.onRemoveAccount = onRemoveAccount
        self.onSignOut = onSignOut
        self.onExitDemo = onExitDemo
        self.onClose = onClose
        self.selection = selection
    }

    private func dashboardURL(_ path: String) -> URL { account.deployment.baseURL.appending(path: path) }

    public static func signOutTitle(isDemo: Bool) -> String { L10n.string(isDemo ? "settings.exit_demo" : "settings.sign_out") }

    public var body: some View {
        List {
            Section {
                identityRow.surfaceListRow(minHeight: 68)
                if let inbox {
                    inboxRow(inbox)
                }
                routeLink(.deployments) {
                    LabeledContent {
                        Text(L10n.format("settings.saved_count", accounts.count))
                            .coderTextStyle(.rowTitle, size: 15)
                            .foregroundStyle(CoderColor.contentSecondary)
                    } label: {
                        Text(L10n.string("settings.switch_deployment"))
                            .coderTextStyle(.rowTitle, size: 15)
                            .foregroundStyle(CoderColor.contentPrimary)
                    }
                }
                .surfaceListRow(minHeight: 48, background: rowBackground(.deployments))
                if let proxies, proxies.offersChoice {
                    proxyRow(proxies)
                }
                if workspaceSchedule != nil {
                    routeLink(.workspaceSchedule) {
                        Text(L10n.string("settings.workspace_schedule"))
                            .coderTextStyle(.rowTitle, size: 15)
                            .foregroundStyle(CoderColor.contentPrimary)
                    }
                    .surfaceListRow(minHeight: 48, background: rowBackground(.workspaceSchedule))
                }
                if let usage, usage.hasUsage {
                    usageRow(usage)
                }
                if onExitDemo == nil {
                    DashboardLinkRow(title: L10n.string("settings.dashboard.account"), url: dashboardURL("settings/account"))
                    DashboardLinkRow(title: L10n.string("settings.dashboard.security"), url: dashboardURL("settings/security"))
                }
                Button {
                    confirmingSignOut = true
                } label: {
                    HStack {
                        Text(Self.signOutTitle(isDemo: onExitDemo != nil))
                            .coderTextStyle(.rowTitle, size: 15)
                            .foregroundStyle(CoderColor.destructive)
                        Spacer(minLength: 0)
                        if signingOut { ProgressView() }
                    }
                }
                .disabled(signingOut)
                .surfaceListRow(minHeight: 48)
            }

            if let agents {
                agentsSection(agents)
            }

            Section {
                if let notifications {
                    routeLink(.notifications) {
                        LabeledContent {
                            Text(L10n.format("settings.notifications.count", notifications.enabledCount, 3))
                                .coderTextStyle(.rowTitle, size: 15)
                                .foregroundStyle(CoderColor.contentSecondary)
                        } label: {
                            RootRowLabel {
                                Text(L10n.string("settings.notifications"))
                                    .coderTextStyle(.rowTitle)
                                    .foregroundStyle(CoderColor.contentPrimary)
                            } icon: {
                                Image(systemName: "bell")
                                    .foregroundStyle(CoderColor.contentSecondary)
                            }
                        }
                    }
                    .surfaceListRow(minHeight: 50, background: rowBackground(.notifications))
                }
                if let unlockMethod {
                    Toggle(isOn: $requireBiometry) {
                        RootRowLabel {
                            Text(L10n.format("settings.require_biometry", unlockMethod.name))
                                .coderTextStyle(.rowTitle)
                                .foregroundStyle(CoderColor.contentPrimary)
                        } icon: {
                            Image(systemName: unlockMethod.systemImage)
                                .foregroundStyle(CoderColor.contentSecondary)
                        }
                    }
                    .toggleStyle(.coderSwitch)
                    .surfaceListRow(minHeight: 50)
                }
                if let keepsChats {
                    let text = VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.device("settings.keep_chats"))
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                        Text(L10n.device(keepsChats.wrappedValue && cannotSaveChats ? "settings.keep_chats.failed" : "settings.keep_chats.detail"))
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                    let icon = Image(systemName: "arrow.down.circle")
                        .foregroundStyle(CoderColor.contentSecondary)
                    Toggle(isOn: keepsChats) {
                        if dynamicTypeSize.isAccessibilitySize {
                            // A Label here indents the first line of each text by the
                            // icon; above the text, every line starts at the same x.
                            VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                                icon
                                text
                            }
                        } else {
                            Label { text } icon: { icon }
                        }
                    }
                    .toggleStyle(.coderSwitch)
                    .surfaceListRow(minHeight: 50)
                }
                Picker(selection: $appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    RootRowLabel {
                        Text(L10n.string("settings.appearance"))
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                    } icon: {
                        Image(systemName: "circle.lefthalf.filled")
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                .pickerStyle(.menu)
                .surfaceListRow(minHeight: 50)
                routeLink(.voice) {
                    LabeledContent {
                        Text(pauseValue)
                            .coderTextStyle(.rowTitle, size: 15)
                            .foregroundStyle(CoderColor.contentSecondary)
                    } label: {
                        RootRowLabel {
                            Text(L10n.string("settings.voice"))
                                .coderTextStyle(.rowTitle)
                                .foregroundStyle(CoderColor.contentPrimary)
                        } icon: {
                            Image(systemName: "waveform")
                                .foregroundStyle(CoderColor.contentSecondary)
                        }
                    }
                }
                .surfaceListRow(minHeight: 50, background: rowBackground(.voice))
                LabeledContent {
                    Text(verbatim: AppVersion.main.label)
                        .coderTextStyle(.rowTitle, size: 15)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .textSelection(.enabled)
                } label: {
                    RootRowLabel {
                        Text(L10n.string("settings.version"))
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                    } icon: {
                        Image(systemName: "info.circle")
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .surfaceListRow(minHeight: 50)
            } header: {
                SectionLabel(L10n.device("settings.this_iphone"))
                    // `k-label` sits 20 pt from the screen edge, 16 pt left
                    // of the system header inset.
                    .padding(.horizontal, -16)
            }
        }
        .listStyle(.insetGrouped)
        .paneListMargins()
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("settings.title"))
        .navigationBarTitleDisplayMode(.large)
        .safeAreaInset(edge: .top, spacing: 0) {
            if selection != nil { SidebarTitleRow(L10n.string("settings.title")) }
        }
        .toolbar(selection != nil ? .hidden : .automatic, for: .navigationBar)
        .toolbar {
            // Every tab root has the account button (DECISIONS O9).
            if let onClose {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onClose) {
                        Image(systemName: "chevron.backward")
                    }
                    .accessibilityLabel(L10n.string("settings.back"))
                }
            }
            ToolbarItem(placement: onClose == nil ? .topBarLeading : .topBarTrailing) {
                AccountButton(detail: isShortCompact ? .avatar : .host)
            }
            .sharedBackgroundVisibility(.visible)
        }
        .navigationDestination(for: Route.self) { route in
            destination(for: route)
                .toolbarVisibility(.hidden, for: .tabBar)
        }
        .task { await proxies?.load() }
        .task(id: account.username) {
            // The row shows only once the figures load, so the list keeps
            // them observed rather than the row.
            await usage?.observe(username: account.username)
        }
        .onAppear { agents?.start() }
        .onDisappear { agents?.stop() }
        // The overrides flag is read through an organization, so it can
        // only be requested once the organizations are known.
        .onChange(of: agents?.organizations?.map(\.id)) { agents?.start() }
        .signOutConfirmation(
            isPresented: $confirmingSignOut,
            host: account.deployment.displayHost,
            onSignOut: {
                signingOut = true
                await onSignOut()
                signingOut = false
            },
            onExitDemo: onExitDemo
        )
    }

    /// The screen a row opens: pushed on compact, the detail pane on regular.
    @ViewBuilder
    public func destination(for route: Route) -> some View {
        switch route {
        case .deployments:
            AccountSwitcherView(
                current: account.deployment,
                accounts: accounts,
                onSelect: onSelectAccount,
                onAdd: onAddDeployment,
                onRemove: onRemoveAccount
            )
        case .usage:
            if let usage {
                UsageSettingsView(model: usage, username: account.username)
            }
        case .agents(let section):
            if let agents {
                AgentSettingsSectionScreen(section: section, settings: agents)
            }
        case .voice:
            VoiceSettingsView(model: voice)
        case .notifications:
            if let notifications {
                NotificationSettingsView(model: notifications, dashboardURL: dashboardURL("settings/notifications"))
            }
        case .workspaceProxy:
            if let proxies {
                WorkspaceProxyListView(model: proxies)
            }
        case .workspaceSchedule:
            if let workspaceSchedule { workspaceSchedule() }
        case .automations:
            if let automations { automations() }
        case .inbox:
            if let inbox {
                InboxView(
                    model: inbox,
                    deployment: account.deployment.baseURL,
                    onOpen: onOpenInboxLink,
                    onOpenSettings: onOpenNotificationSettings
                )
            }
        }
    }

    /// The inbox with its unread count, as the system badges a tab.
    private func inboxRow(_ inbox: InboxModel) -> some View {
        routeLink(.inbox) {
            LabeledContent {
                if let badge = inbox.badgeLabel {
                    UnreadBadge(label: badge)
                        .accessibilityLabel(L10n.format("inbox.unread_count", inbox.unreadCount))
                }
            } label: {
                Text(L10n.string("inbox.row"))
                    .coderTextStyle(.rowTitle, size: 15)
                    .foregroundStyle(CoderColor.contentPrimary)
            }
        }
        .surfaceListRow(minHeight: 48, background: rowBackground(.inbox))
    }

    private var pauseValue: String {
        switch VoiceSettings.SendAfterPause(rawValue: sendAfterPause) {
        case .oneSecond: L10n.string("voice.pause.1")
        case .oneAndAHalfSeconds: L10n.string("voice.pause.1_5")
        case .twoAndAHalfSeconds: L10n.string("voice.pause.2_5")
        case .tapToSend: L10n.string("voice.pause.tap")
        case nil: L10n.string("voice.pause.1_5")
        }
    }

    /// The trailing value is the AI amount, "Limit exceeded", or the quota
    /// (DECISIONS O4).
    private func usageRow(_ usage: UsageIndicatorModel) -> some View {
        routeLink(.usage) {
            LabeledContent {
                if let summary = usage.summary {
                    Text(verbatim: summary.text)
                        .coderTextStyle(.rowTitle, size: 15)
                        .foregroundStyle(summary.isExceeded ? CoderColor.destructive : CoderColor.contentSecondary)
                }
            } label: {
                Text(L10n.string("settings.usage"))
                    .coderTextStyle(.rowTitle, size: 15)
                    .foregroundStyle(CoderColor.contentPrimary)
            }
        }
        .surfaceListRow(minHeight: 48, background: rowBackground(.usage))
    }

    private func proxyRow(_ proxies: WorkspaceProxyModel) -> some View {
        routeLink(.workspaceProxy) {
            LabeledContent {
                Text(verbatim: proxies.settingsValue)
                    .coderTextStyle(.rowTitle, size: 15)
                    .foregroundStyle(CoderColor.contentSecondary)
            } label: {
                Text(verbatim: WorkspaceProxyListView.title)
                    .coderTextStyle(.rowTitle, size: 15)
                    .foregroundStyle(CoderColor.contentPrimary)
            }
        }
        .surfaceListRow(minHeight: 48, background: rowBackground(.workspaceProxy))
    }

    private func rowBackground(_ route: Route) -> Color {
        selection?.wrappedValue == route ? CoderColor.surfaceQuaternary.opacity(0.5) : CoderColor.surfaceSecondary
    }

    @ViewBuilder
    private func routeLink(_ route: Route, @ViewBuilder label: () -> some View) -> some View {
        let open: (() -> Void)? = if route == .automations, let onOpenAutomations {
            onOpenAutomations
        } else {
            selection.map { selection in { selection.wrappedValue = route } }
        }
        if let open {
            Button(action: open) {
                HStack {
                    label().frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selection?.wrappedValue == route ? .isSelected : [])
        } else {
            NavigationLink(value: route, label: label)
        }
    }

    private func agentsSection(_ agents: AgentSettingsModel) -> some View {
        Section {
            if automations != nil {
                routeLink(.automations) {
                    RootRowLabel {
                        Text(L10n.string("settings.automations"))
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                    } icon: {
                        Image(systemName: "clock.arrow.2.circlepath")
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                .surfaceListRow(minHeight: 50, background: rowBackground(.automations))
            }
            ForEach(agents.sections, id: \.self) { section in
                routeLink(.agents(section)) {
                    LabeledContent {
                        if let value = agents.rowValue(section) {
                            Text(verbatim: value)
                                .coderTextStyle(.rowTitle, size: 15)
                                .foregroundStyle(CoderColor.contentSecondary)
                                .lineLimit(1)
                        }
                    } label: {
                        RootRowLabel {
                            Text(section.title)
                                .coderTextStyle(.rowTitle)
                                .foregroundStyle(CoderColor.contentPrimary)
                        } icon: {
                            Image(systemName: section.systemImage)
                                .foregroundStyle(CoderColor.contentSecondary)
                        }
                    }
                }
                .surfaceListRow(minHeight: 50, background: rowBackground(.agents(section)))
            }
            if let url = agents.manageAgentsURL {
                Button {
                    openURL(url)
                } label: {
                    RootRowLabel {
                        HStack {
                            Text(L10n.string("settings.manage_agents"))
                                .coderTextStyle(.rowTitle)
                                .foregroundStyle(CoderColor.contentPrimary)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(CoderColor.contentSecondary)
                        }
                    } icon: {
                        Image(systemName: "gearshape.2")
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                .accessibilityHint(L10n.string("settings.manage_agents.hint"))
                .surfaceListRow(minHeight: 50)
            }
        } header: {
            SectionLabel(L10n.string("settings.agents_group"))
                .padding(.horizontal, -16)
        }
    }

    private var identityRow: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // Stacked, so the name wraps by words and nothing is cut.
                VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                    AvatarView(name: account.displayName, picture: account.picture, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        identityName
                        AccountBadge()
                        Text(verbatim: account.username)
                            .coderTextStyle(.meta)
                            .foregroundStyle(CoderColor.contentSecondary)
                        DotBreakingText(account.deployment.displayHost)
                            .coderTextStyle(.meta)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                    if isConnected == true {
                        ConnectedBadge()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, CoderMetrics.space8)
            } else {
                HStack(spacing: CoderMetrics.space12) {
                    AvatarView(name: account.displayName, picture: account.picture, size: 44)
                    // Beside the badges a narrow list broke the name inside its words.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: CoderMetrics.space12) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: CoderMetrics.space8) {
                                    identityName.lineLimit(1)
                                    AccountBadge()
                                }
                                identityDetail
                            }
                            if isConnected == true {
                                ConnectedBadge()
                            }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            identityName.lineLimit(2)
                            HStack(spacing: CoderMetrics.space8) {
                                AccountBadge()
                                if isConnected == true {
                                    ConnectedBadge()
                                }
                            }
                            identityDetail
                        }
                        .padding(.vertical, CoderMetrics.space8)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var identityName: some View {
        Text(verbatim: account.displayName)
            .coderTextStyle(.rowTitle)
            .foregroundStyle(CoderColor.contentPrimary)
    }

    /// Cut at the end where it does not fit, so its length does not count for the row.
    private var identityDetail: some View {
        Text(verbatim: "\(account.username) · \(account.deployment.displayHost)")
            .coderTextStyle(.meta)
            .foregroundStyle(CoderColor.contentSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
}

/// A row's label, without the decorative symbol at accessibility sizes:
/// beside it and the chevron a title broke inside its words ("Compac" over
/// "tion", "Notificat" over "ions").
private struct RootRowLabel<Title: View, Icon: View>: View {
    let title: Title
    let icon: Icon
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(@ViewBuilder title: () -> Title, @ViewBuilder icon: () -> Icon) {
        self.title = title()
        self.icon = icon()
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            title
        } else {
            Label { title } icon: { icon }
        }
    }
}

/// The green `k-badge run` capsule.
private struct ConnectedBadge: View {
    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(CoderColor.success)
                .frame(width: 6, height: 6)
            Text(L10n.string("settings.connected"))
                .coderTextStyle(.meta, size: 11)
        }
        .foregroundStyle(CoderColor.success)
        .padding(.horizontal, 8)
        .frame(minHeight: 22)
        .background(Capsule().fill(CoderColor.success.opacity(0.12)))
    }
}

extension View {
    @ViewBuilder
    public func signOutConfirmation(
        isPresented: Binding<Bool>,
        host: String,
        onSignOut: @escaping () async -> Void,
        onExitDemo: (() -> Void)?
    ) -> some View {
        if let onExitDemo {
            confirmationDialog(L10n.string("settings.exit_demo"), isPresented: isPresented) {
                Button(L10n.string("settings.exit_demo"), role: .destructive) { onExitDemo() }
            }
        } else {
            confirmationDialog(
                L10n.format("settings.sign_out.confirm.title", host),
                isPresented: isPresented,
                titleVisibility: .visible
            ) {
                Button(L10n.string("settings.sign_out.confirm.action"), role: .destructive) {
                    Task { await onSignOut() }
                }
            } message: {
                Text(L10n.device("settings.sign_out.confirm.message"))
            }
        }
    }

    /// Shown after sign out when the deployment did not confirm revocation
    /// (docs/03 section 2.8): local deletion happened anyway.
    public func revocationUnconfirmedAlert(isPresented: Binding<Bool>) -> some View {
        alert(L10n.device("settings.sign_out.unconfirmed.title"), isPresented: isPresented) {
            Button(L10n.string("settings.ok"), role: .cancel) {}
        } message: {
            Text(L10n.string("settings.sign_out.unconfirmed.message"))
        }
    }
}

extension AgentSettingsSection {
    /// The web's names (`ChatsSidebar/settings/SettingsPanel.tsx:76-131`).
    var title: String {
        switch self {
        case .general: L10n.string("section.general")
        case .agents: L10n.string("section.agents")
        case .skills: L10n.string("section.skills")
        case .mcpConnections: L10n.string("section.mcp")
        case .compaction: L10n.string("section.compaction")
        case .secrets: L10n.string("section.secrets")
        }
    }

    var systemImage: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .agents: "cpu"
        case .skills: "sparkle"
        case .mcpConnections: "point.3.connected.trianglepath.dotted"
        case .compaction: "arrow.down.right.and.arrow.up.left"
        case .secrets: "key"
        }
    }
}

extension SavedAccount {
    /// `name` may be empty; fall back to `username`.
    var displayName: String { name.isEmpty ? username : name }
}

/// Opens a page of the web dashboard in the browser.
struct DashboardLinkRow: View {
    let title: String
    let url: URL
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(url) } label: {
            HStack {
                Text(title)
                    .coderTextStyle(.rowTitle, size: 15)
                    .foregroundStyle(CoderColor.contentPrimary)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityHint(L10n.string("settings.manage_agents.hint"))
        .surfaceListRow(minHeight: 48)
    }
}
