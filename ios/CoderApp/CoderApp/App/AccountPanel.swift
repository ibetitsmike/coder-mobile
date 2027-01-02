import CoderModels
import CoderNotifications
import DesignKit
import SettingsFeature
import SwiftUI
import UsageKit

/// The account picture opens this panel from the right (DECISIONS O19).
struct AccountPanel: View {
    struct Actions {
        let close: () -> Void
        let switchDeployment: () -> Void
        let openInbox: () -> Void
        let openSettings: () -> Void
        let signOut: () async -> Void
        let exitDemo: (() -> Void)?
    }

    let isShown: Bool
    let name: String
    let username: String
    let host: String
    let picture: String?
    let usage: UsageIndicatorModel
    let unreadCount: Int
    let supportLinks: [LinkConfig]
    let loadSupportLinks: () async -> Void
    let actions: Actions

    @State private var size = CGSize.zero
    @State private var confirmingSignOut = false
    @State private var signingOut = false
    @State private var offersFeedback = false
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDemo: Bool { actions.exitDemo != nil }

    var body: some View {
        ZStack(alignment: .trailing) {
            if isShown {
                Color.black.opacity(0.5)
                    .ignoresSafeArea()
                    .onTapGesture(perform: actions.close)
                    .accessibilityElement()
                    .accessibilityLabel("Close")
                    .accessibilityAddTraits(.isButton)
                    .accessibilitySortPriority(-1)
                    .transition(reduceMotion ? .identity : .opacity)
                panel
                    .transition(reduceMotion ? .identity : .move(edge: .trailing))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: isShown)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isShown ? .isModal : [])
        .accessibilityAction(.escape, actions.close)
    }

    private var panel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                card
                inboxRow
                row("Settings", systemImage: "slider.horizontal.3", action: actions.openSettings) { EmptyView() }
                help
                if offersFeedback, !isDemo {
                    row("Send feedback", systemImage: "exclamationmark.bubble") {
                        Task { await TestFlightFeedback.open() }
                    } trailing: { EmptyView() }
                    .accessibilityHint("Opens TestFlight")
                }
                Spacer(minLength: CoderMetrics.space16)
                Rectangle().fill(CoderColor.border).frame(height: 1)
                Button { confirmingSignOut = true } label: {
                    HStack(spacing: CoderMetrics.space8) {
                        Text(verbatim: SettingsView.signOutTitle(isDemo: isDemo))
                            .coderTextStyle(.rowTitle, size: 15)
                            .foregroundStyle(CoderColor.destructive)
                        if signingOut { ProgressView() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(signingOut)
                .signOutConfirmation(
                    isPresented: $confirmingSignOut,
                    host: host,
                    onSignOut: {
                        signingOut = true
                        await actions.signOut()
                        signingOut = false
                    },
                    onExitDemo: actions.exitDemo
                )
            }
            // Sign out stands at the bottom until large text needs the room.
            .frame(minHeight: size.height, alignment: .top)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: dynamicTypeSize.isAccessibilitySize ? max(0, size.width - 48) : min(size.width * 0.85, 320))
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 16, style: .continuous)
                .fill(CoderColor.surfaceSecondary)
                .ignoresSafeArea(edges: [.bottom, .trailing])
        }
        .background { escapeKey }
        .simultaneousGesture(
            DragGesture(minimumDistance: 10).onChanged { value in
                if value.translation.width >= 48, value.translation.width > abs(value.translation.height) { actions.close() }
            }
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Account")
        .task { await loadSupportLinks() }
        .task { offersFeedback = await TestFlightFeedback.isOffered() }
        .task(id: username) { await usage.observe(username: username) }
    }

    private var escapeKey: some View {
        Button("Close", action: actions.close)
            .keyboardShortcut(.cancelAction)
            .opacity(0)
            .accessibilityHidden(true)
    }

    private var header: some View {
        HStack(spacing: CoderMetrics.space12) {
            AvatarView(name: name, picture: picture, size: 48)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                (isDemo ? Text("Demo user") : Text(verbatim: name))
                    .coderTextStyle(.rowTitle, size: 17)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(2)
                if isDemo {
                    Text("Signed into Coder demo")
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, CoderMetrics.space16)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var card: some View {
        VStack(spacing: 0) {
            if isDemo {
                deployment
            } else {
                Button(action: actions.switchDeployment) { deployment.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Switch account")
            }
            UsagePanelRows(model: usage)
        }
        .cardChrome(border: CoderColor.border)
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.bottom, CoderMetrics.space8)
    }

    private var deployment: some View {
        HStack(spacing: CoderMetrics.space8) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Deployment")
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                Text(verbatim: host)
                    .coderTextStyle(.code, size: 14)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if !isDemo {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .padding(CoderMetrics.space16)
        .accessibilityElement(children: .combine)
    }

    /// `InboxButton.tsx:19-23`.
    static func inboxLabel(_ count: Int) -> LocalizedStringKey {
        count > 0 ? "Notifications, \(count) unread" : "Notifications"
    }

    private var inboxRow: some View {
        row("Notifications", systemImage: "bell", action: actions.openInbox) {
            if let unread = InboxModel.badgeLabel(unreadCount) {
                Text(verbatim: unread)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentPrimary)
                Circle().fill(CoderColor.contentLink).frame(width: 8, height: 8)
            }
        }
        .accessibilityLabel(Self.inboxLabel(unreadCount))
    }

    private static let docs = LinkConfig(name: String(localized: "Documentation"), target: "https://coder.com/docs")

    /// One link opens at once, more open a menu.
    @ViewBuilder
    private var help: some View {
        let links = supportLinks.isEmpty ? [Self.docs] : supportLinks
        let label = rowLabel("Help & support", systemImage: "questionmark.circle") {
            Image(systemName: links.count == 1 ? "arrow.up.forward" : "chevron.up.chevron.down")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
        }
        Group {
            if links.count == 1, let url = links[0].url {
                Button { openURL(url) } label: { label }.accessibilityHint("Opens in the browser")
            } else {
                Menu {
                    ForEach(links, id: \.self) { link in
                        if let url = link.url { Button(link.name) { openURL(url) } }
                    }
                } label: { label }
            }
        }
        .buttonStyle(.plain)
    }

    private func row(
        _ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void,
        @ViewBuilder trailing: () -> some View
    ) -> some View {
        Button(action: action) { rowLabel(title, systemImage: systemImage, trailing: trailing) }
            .buttonStyle(.plain)
    }

    private func rowLabel(
        _ title: LocalizedStringKey, systemImage: String, @ViewBuilder trailing: () -> some View
    ) -> some View {
        HStack(spacing: CoderMetrics.space12) {
            Image(systemName: systemImage)
                .frame(minWidth: 20)
                .foregroundStyle(CoderColor.contentSecondary)
            let text = Text(title)
                .coderTextStyle(.rowTitle, size: 15)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(1)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: CoderMetrics.space12) {
                    text
                    Spacer(minLength: 0)
                    trailing()
                }
                VStack(alignment: .leading, spacing: 4) {
                    // One word: it shrinks rather than breaks at the largest size.
                    text.minimumScaleFactor(0.5)
                    HStack(spacing: CoderMetrics.space12) { trailing() }
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}
