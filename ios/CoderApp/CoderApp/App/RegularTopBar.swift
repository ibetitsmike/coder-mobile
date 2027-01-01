import CoderNotifications
import ConversationFeature
import DesignKit
import SwiftUI
import UIKit
import UsageKit

private struct RegularTopBar<Leading: View, Trailing: View>: View {
    let tabs: [BottomBarTab]
    let selection: BottomBarTab?
    let needsYou: Int
    let onSelect: (BottomBarTab) -> Void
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
            RegularTabs(tabs: tabs, selection: selection, needsYou: needsYou, onSelect: onSelect)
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
    let tabs: [BottomBarTab]
    /// Nil in Settings, which has no tab.
    let selection: BottomBarTab?
    var needsYou = 0
    var showsFigure = true
    let onSelect: (BottomBarTab) -> Void
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content
    @State private var motion = CoderFigureMotion()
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

    private func select(_ tab: BottomBarTab) {
        // The tabs are above the figure, to its right.
        motion.look(1)
        onSelect(tab)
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
            RegularTopBar(tabs: tabs, selection: selection, needsYou: needsYou, onSelect: select, inlineStatusBar: statusBar) {
                leading
            } trailing: {
                trailing
            }
            // The panes' backgrounds reach up through the top safe area, so
            // the bar draws above them when it fills that area.
            .zIndex(1)
            content
                .environment(\.sidebarFigure, showsFigure ? motion : nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .modifier(FigureLife(motion: motion, needsYou: needsYou > 0))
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
    let tabs: [BottomBarTab]
    let selection: BottomBarTab?
    let needsYou: Int
    let onSelect: (BottomBarTab) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            RegularTabCapsule(tabs: tabs, selection: selection, needsYou: needsYou, onSelect: onSelect, showsTitles: true)
                .fixedSize()
            RegularTabCapsule(tabs: tabs, selection: selection, needsYou: needsYou, onSelect: onSelect, showsTitles: false)
                .fixedSize()
            RegularTabMenu(tabs: tabs, selection: selection, needsYou: needsYou, onSelect: onSelect)
                .fixedSize()
        }
    }
}

/// The places of the phone's bar, with the selected tab in an inner pill.
private struct RegularTabCapsule: View {
    let tabs: [BottomBarTab]
    let selection: BottomBarTab?
    let needsYou: Int
    let onSelect: (BottomBarTab) -> Void
    let showsTitles: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.self, content: tab)
        }
        .padding(CoderMetrics.topBarInset)
        .glassEffect(.regular, in: Capsule())
    }

    private func tab(_ value: BottomBarTab) -> some View {
        let isSelected = selection == value
        return Button {
            onSelect(value)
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
        .accessibilityLabel(Text(verbatim: value.label(needsYou: needsYou)))
        .accessibilityShowsLargeContentViewer { Label(value.title, systemImage: value.systemImage) }
        .contentShape(.hoverEffect, Capsule())
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func label(_ value: BottomBarTab) -> some View {
        let label = Label(value.title, systemImage: value.systemImage)
        if showsTitles { label } else { label.labelStyle(.iconOnly) }
    }
}

/// The last resort when even the icons do not fit: the selected tab's icon
/// opens a menu of the tabs.
private struct RegularTabMenu: View {
    let tabs: [BottomBarTab]
    let selection: BottomBarTab?
    let needsYou: Int
    let onSelect: (BottomBarTab) -> Void

    var body: some View {
        Menu {
            ForEach(tabs, id: \.self) { value in
                Toggle(isOn: Binding(
                    get: { selection == value },
                    set: { _ in onSelect(value) }
                )) {
                    Label(value.label(needsYou: needsYou), systemImage: value.systemImage)
                }
            }
        } label: {
            Image(systemName: selection?.systemImage ?? "square.grid.2x2")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(CoderColor.contentPrimary)
                .topBarGlass(in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Tabs"))
        .accessibilityValue(Text(verbatim: selection?.title ?? ""))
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
    @Environment(\.sidebarFigure) private var figure

    private var sidebarWidth: CGFloat {
        RegularSidebar.width(storedWidth, in: width, inspector: inspector)
    }
    @State private var detailOffset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            leading
                .modifier(SidebarFigure(motion: figure))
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

extension EnvironmentValues {
    /// The figure in front of the list of the regular layout.
    @Entry var sidebarFigure: CoderFigureMotion?
}

/// The figure looks over the lower edge of the window in front of the list, as it does on the
/// closed Duo when the bar steps aside. The list ends with room for it.
private struct SidebarFigure: ViewModifier {
    let motion: CoderFigureMotion?
    /// Of the window, which the room is added to.
    @State private var safeAreaBottom: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear
                    .frame(height: motion == nil ? 0 : max(0, TuckingFigure.tuckedHeight + 16 - safeAreaBottom))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { safeAreaBottom = $0 }
            .overlay(alignment: .bottomLeading) {
                if let motion {
                    ZStack(alignment: .bottomLeading) {
                        LinearGradient(
                            colors: [CoderColor.surfacePrimary.opacity(0), CoderColor.surfacePrimary],
                            startPoint: .top, endPoint: .bottom
                        )
                        .frame(height: 40)
                        .allowsHitTesting(false)
                        TuckingFigure(motion: motion)
                            .overlay(alignment: .bottomLeading) { target(motion) }
                            .padding(.leading, TuckingFigure.leading)
                            .padding(.bottom, TuckingFigure.bottom)
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .ignoresSafeArea(.container, edges: .bottom)
                    .accessibilityHidden(true)
                }
            }
    }

    /// The body alone, so the rows beside it keep their taps.
    private func target(_ motion: CoderFigureMotion) -> some View {
        Color.clear
            .frame(width: 96, height: 72)
            .contentShape(CoderFigureBody())
            .onTapGesture { motion.tap() }
            .scaleEffect(TuckingFigure.scale, anchor: .bottomLeading)
            .offset(TuckingFigure.tuckedOffset)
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
