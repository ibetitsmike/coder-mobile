import CoderNotifications
import ConversationFeature
import DesignKit
import SwiftUI
import UIKit
import UsageKit

private struct RegularTopBar<Leading: View, Trailing: View>: View {
    @Binding var selection: SignedInShell.TabID
    let onReselect: (SignedInShell.TabID) -> Void
    var inlineStatusBar: InlineStatusBar?
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        // The tabs centre on the window, not on the room the sides leave.
        RegularBarLayout(spacing: CoderMetrics.space12) {
            // In an iPad window the controls sit in the leading corner.
            GlassEffectContainer(spacing: CoderMetrics.space12) {
                HStack(spacing: CoderMetrics.space12) { leading }
            }
            .containerCornerOffset(.leading, sizeToFit: true)
            RegularTabs(selection: $selection, onReselect: onReselect)
            GlassEffectContainer(spacing: CoderMetrics.space12) {
                HStack(spacing: CoderMetrics.space12) { trailing }
            }
            .padding(.trailing, inlineStatusBar?.trailingInset ?? 0)
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space12)
        .frame(minHeight: inlineStatusBar?.height)
        .overlay(alignment: .bottom) { Rectangle().fill(CoderColor.border).frame(height: 1) }
    }
}

extension View {
    /// O5: no vertical status bar column on the opened Duo; the status bar
    /// stays horizontal and the regular top bar makes room for it.
    @ViewBuilder
    func horizontalStatusBar() -> some View {
        if #available(iOS 27.1, *) {
            toolbarVerticalBehavior(.disabled)
        } else {
            self
        }
    }
}

/// The regular layout's frame: the top bar over the tab's panes. Where the
/// status bar sits inline (O5) the bar fills the top safe area beside it.
struct RegularShellFrame<Leading: View, Trailing: View, Content: View>: View {
    @Binding var selection: SignedInShell.TabID
    let onReselect: (SignedInShell.TabID) -> Void
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content
    @State private var inlineStatusBar: InlineStatusBar?
    @State private var composerHandlesBar = false

    var body: some View {
        ZStack {
            InlineStatusBarReader(inlineStatusBar: $inlineStatusBar)
            shell
        }
        // SwiftUI can retain the software keyboard's inset after iPadOS
        // switches to the language bar. The chat handles its overlap instead.
        .ignoresSafeArea(.keyboard, edges: composerHandlesBar ? .bottom : [])
        .onPreferenceChange(ComposerBarInset.self) { composerHandlesBar = $0 != nil }
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
    }

    private var statusBar: InlineStatusBar? {
        #if DEBUG
        // `-CoderStatusBarInset <pt>` stands in for a wider status bar, such
        // as one with a Live Activity, which the simulator cannot show.
        let inset = UserDefaults.standard.double(forKey: "CoderStatusBarInset")
        if inset > 0, var bar = inlineStatusBar {
            bar.trailingInset = inset
            return bar
        }
        #endif
        return inlineStatusBar
    }

    private var shell: some View {
        VStack(spacing: 0) {
            RegularTopBar(selection: $selection, onReselect: onReselect, inlineStatusBar: statusBar) {
                leading
            } trailing: {
                trailing
            }
            // The panes' backgrounds reach up through the top safe area, so
            // the bar draws above them when it fills that area.
            .zIndex(1)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea(.container, edges: inlineStatusBar == nil ? [] : .top)
    }
}

/// Reads the window's top safe area and status bar region for O5. It asks
/// the window, not the shell, so the result never depends on the shell's own
/// safe area choice. SwiftUI's geometry proxy only reports regions that
/// overlap the measured view, which the shell below the safe area never does.
private struct InlineStatusBarReader: UIViewRepresentable {
    @Binding var inlineStatusBar: InlineStatusBar?

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) {
        view.onChange = { value in
            if inlineStatusBar != value { inlineStatusBar = value }
        }
    }

    final class ReaderView: UIView {
        var onChange: ((InlineStatusBar?) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            if #available(iOS 27.1, *) {
                registerForTraitChanges(UITraitCollection.systemTraitsAffectingVerticalBarEdge) { (view: ReaderView, _) in
                    view.resolve()
                }
            }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            resolve()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            resolve()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            resolve()
        }

        private func resolve() {
            guard let window else { return }
            var value: InlineStatusBar?
            if #available(iOS 27.1, *) {
                let width = window.bounds.width
                let rightToLeft = window.effectiveUserInterfaceLayoutDirection == .rightToLeft
                let occlusions = window.reservedRegions(kind: .occlusion).map { region in
                    var frame = region.frame
                    if rightToLeft { frame.origin.x = width - frame.maxX }
                    return frame
                }
                value = InlineStatusBar.resolve(windowWidth: width, safeAreaTop: window.safeAreaInsets.top, occlusions: occlusions)
            }
            let onChange = onChange
            DispatchQueue.main.async { onChange?(value) }
        }
    }
}

/// The tabs in the widest form the row has room for (`RegularBarLayout`):
/// titled, icons only, or one menu.
private struct RegularTabs: View {
    @Binding var selection: SignedInShell.TabID
    let onReselect: (SignedInShell.TabID) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            RegularTabCapsule(selection: $selection, onReselect: onReselect, showsTitles: true)
                .fixedSize()
            RegularTabCapsule(selection: $selection, onReselect: onReselect, showsTitles: false)
                .fixedSize()
            RegularTabMenu(selection: $selection, onReselect: onReselect)
                .fixedSize()
        }
    }
}

private extension SignedInShell.TabID {
    static let regularTabs: [Self] = [.agents, .workspaces, .settings]

    var regularTitle: LocalizedStringKey {
        switch self {
        case .agents, .projects, .automations: "Agents"
        case .workspaces: "Workspaces"
        case .settings: "Settings"
        }
    }

    var regularLabel: Label<Text, Image> {
        switch self {
        case .agents, .projects, .automations: Label(regularTitle, image: "coder.agents")
        case .workspaces: Label(regularTitle, systemImage: "display")
        case .settings: Label(regularTitle, systemImage: "slider.horizontal.3")
        }
    }
}

/// Agents, Workspaces and Settings, with the selected tab in an inner pill.
private struct RegularTabCapsule: View {
    @Binding var selection: SignedInShell.TabID
    let onReselect: (SignedInShell.TabID) -> Void
    let showsTitles: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach(SignedInShell.TabID.regularTabs, id: \.self, content: tab)
        }
        .padding(CoderMetrics.topBarInset)
        .glassEffect(.regular, in: Capsule())
    }

    private func tab(_ value: SignedInShell.TabID) -> some View {
        let isSelected = selection == value
        return Button {
            if isSelected { onReselect(value) } else { selection = value }
        } label: {
            label(value)
                .coderTextStyle(.rowTitle, size: 15)
                .foregroundStyle(isSelected ? CoderColor.contentPrimary : CoderColor.contentSecondary)
                .padding(.horizontal, CoderMetrics.space16)
                .frame(minHeight: CoderMetrics.topBarControl - 2 * CoderMetrics.topBarInset)
                .background {
                    if isSelected { Capsule().fill(CoderColor.surfaceTertiary) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer()
        .contentShape(.hoverEffect, Capsule())
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func label(_ value: SignedInShell.TabID) -> some View {
        if showsTitles {
            value.regularLabel
        } else {
            value.regularLabel.labelStyle(.iconOnly)
        }
    }
}

/// The last resort when even the icons do not fit: the selected tab's icon
/// opens a menu of the tabs.
private struct RegularTabMenu: View {
    @Binding var selection: SignedInShell.TabID
    let onReselect: (SignedInShell.TabID) -> Void

    var body: some View {
        Menu {
            ForEach(SignedInShell.TabID.regularTabs, id: \.self) { value in
                Toggle(isOn: Binding(
                    get: { selection == value },
                    set: { _ in if selection == value { onReselect(value) } else { selection = value } }
                )) {
                    value.regularLabel
                }
            }
        } label: {
            selection.regularLabel
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(CoderColor.contentPrimary)
                .topBarGlass(in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Tabs"))
        .accessibilityValue(Text(selection.regularTitle))
    }
}

struct SidebarControls: View {
    let collapsed: Bool
    var badge: String?
    let toggle: () -> Void
    let showsNewChat: Bool
    let newChat: () -> Void

    var body: some View {
        TopBarButton(
            systemImage: "sidebar.left", label: collapsed ? "Expand sidebar" : "Collapse sidebar",
            badge: badge, action: toggle
        )
        if collapsed && showsNewChat {
            TopBarButton(systemImage: "square.and.pencil", label: "New chat", action: newChat)
                .help("New chat")
        }
    }
}

/// A circular glass toolbar button of the top bar. The glass button style
/// pads its label, which drew a 44 pt label about 51 pt across.
struct TopBarButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    /// A count over the corner. It is drawn with the icon, as the bar's
    /// glass container draws over anything outside a glass view, and
    /// leaves the control its size.
    var badge: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(CoderColor.contentPrimary)
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        UnreadBadge(label: badge)
                            // Fixed as the icon is; the label reads the count.
                            .dynamicTypeSize(.large)
                            // From the icon's corner to the circle's.
                            .offset(x: 12, y: -12)
                            .accessibilityHidden(true)
                    }
                }
                .topBarGlass(in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer {
            Label(label, systemImage: systemImage)
        }
        // A button that comes or goes with the list fades in place; the
        // container's default morph merged it into its neighbour, which
        // blurred that button's icon for the whole animation.
        .glassEffectTransition(.materialize)
        .accessibilityLabel(Text(label))
    }
}

/// The regular top bar's inbox button (`InboxButton.tsx`): a bell with the
/// unread count over its corner. The control keeps the bar's one size.
struct InboxBellButton: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        TopBarButton(systemImage: "bell", label: Self.label(count), badge: InboxModel.badgeLabel(count), action: action)
    }

    /// `InboxButton.tsx:19-23`.
    static func label(_ count: Int) -> LocalizedStringKey {
        count > 0 ? "Notifications, \(count) unread" : "Notifications"
    }
}

/// The regular layout's panes: an optional leading list, sized from the
/// window width (`RegularSidebar`), beside the detail.
///
/// The detail takes its new width in one layout pass and slides from where
/// it was by an offset, which moves pixels without laying anything out. An
/// animated width would lay a long transcript out on every frame.
struct TwoPane<Leading: View, Detail: View>: View {
    var inspector = false
    @SceneStorage("shell.sidebarWidth") private var storedWidth = 320.0
    var showsLeading = true
    @ViewBuilder var leading: Leading
    @ViewBuilder var detail: Detail
    @Environment(\.windowWidth) private var width

    private var sidebarWidth: CGFloat {
        RegularSidebar.width(storedWidth, in: width, inspector: inspector)
    }
    @State private var detailOffset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            leading
                .environment(\.scrollTopFadeInset, CoderMetrics.space16)
                .frame(width: sidebarWidth)
                .frame(width: showsLeading ? sidebarWidth : 0, alignment: .trailing)
                // The list scrolls on under the home indicator.
                .mask { Rectangle().ignoresSafeArea(.container, edges: .bottom) }
                .allowsHitTesting(showsLeading)
                .accessibilityHidden(!showsLeading)
                .overlay(alignment: .trailing) {
                    if showsLeading {
                        PaneDivider(reset: { storedWidth = RegularSidebar.defaultWidth }) { delta in
                            storedWidth = RegularSidebar.width(sidebarWidth + delta, in: width, inspector: inspector)
                        }
                    }
                }
                .zIndex(1)
            // Keep the transcript under the top bar, but let the composer's
            // rounded edge extend into the home indicator inset.
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .mask { Rectangle().ignoresSafeArea(.container, edges: .bottom) }
                .transaction(value: showsLeading) { $0.animation = nil }
                .offset(x: detailOffset)
        }
        .animation(.default, value: showsLeading)
        .onChange(of: showsLeading) { _, shows in
            guard !reduceMotion else { return }
            // Half the list's width: a centred column starts where it was.
            let shift = sidebarWidth / 2
            var start = Transaction(animation: nil)
            start.disablesAnimations = true
            withTransaction(start) { detailOffset = shows ? -shift : shift }
            // The next turn, so the start offset renders before it animates.
            DispatchQueue.main.async {
                withAnimation(.default) { detailOffset = 0 }
            }
        }
    }
}

struct JumpButton: View {
    let action: () -> Void
    @Environment(\.windowWidth) private var width
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if width >= 960 && !typeSize.isAccessibilitySize {
            Button(action: action) {
                HStack(spacing: 8) {
                    Label("Search or jump to", systemImage: "magnifyingglass")
                    Spacer(minLength: 4)
                    Text("⌘K").font(.caption.monospaced())
                }
                .font(.subheadline)
                .lineLimit(1)
                .foregroundStyle(CoderColor.contentSecondary)
                .padding(.horizontal, 12)
                .frame(width: min(280, width * 0.225), height: 44)
                .background(CoderColor.surfaceSecondary, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
        } else {
            TopBarButton(systemImage: "magnifyingglass", label: "Search or jump to", action: action)
        }
    }
}

struct AccountMenu: View {
    let usage: UsageIndicatorModel?
    let showsRings: Bool
    private var opensMenu: Bool { !showsRings && usage?.sections.isEmpty == false }
    @State private var presented = false
    @Environment(\.accountButton) private var account

    var body: some View {
        if let account {
            AccountButton(drawsGlass: true)
                .environment(\.accountButton, AccountButtonContext(name: account.name, host: account.host, picture: account.picture) {
                    opensMenu ? presented = true : account.open()
                })
                .accessibilityHint(Text(opensMenu ? "Account and usage" : "Switch account"))
                .popover(isPresented: $presented) {
                    VStack(alignment: .leading, spacing: 12) {
                        Button {
                            presented = false
                            account.open()
                        } label: {
                            Label("Switch account", systemImage: "person.crop.circle")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if let usage, !usage.sections.isEmpty {
                            Divider()
                            Text("Usage").font(.headline)
                            UsageMenu(model: usage)
                        }
                    }
                    .frame(width: 248)
                    .padding()
                    .presentationCompactAdaptation(.popover)
                }
        }
    }
}
