import ConversationFeature
import DesignKit
import SwiftUI
import UIKit

extension View {
    /// O5: the status bar of the Duo stays horizontal, except in the
    /// regular shell, which has a column for it. The system reads only the
    /// outermost choice of a window.
    func duoStatusBar() -> some View {
        modifier(DuoStatusBar())
    }
}

private struct HasStatusColumn: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct DuoStatusBar: ViewModifier {
    @State private var isVertical = false

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content
                .onPreferenceChange(HasStatusColumn.self) { isVertical = $0 }
                .toolbarVerticalBehavior(isVertical ? .automatic : .disabled)
        } else {
            content
        }
    }
}

/// Widths of the regular layout's rail and column. Small windows leave them less.
enum SideColumns {
    static func rail(in window: CGFloat) -> CGFloat { window < 900 ? 72 : 88 }

    static func column(in window: CGFloat) -> CGFloat { window < 900 ? 64 : 72 }
}

/// The regular layout's frame: the rail with the places, the panes, and the
/// column with the account. The opened Duo has its status bar at the top of the column (O5).
struct RegularShellFrame<Column: View, Content: View>: View {
    let tabs: [BottomBarTab]
    /// Nil in Settings, which has no tab.
    let selection: BottomBarTab?
    var needsYou = 0
    var showsFigure = true
    @Binding var isRailOpen: Bool
    /// Set while the list is hidden. The rail then shows in any case and has the way back.
    var showList: (() -> Void)?
    var listBadge: String?
    var create: ShellCreate?
    let onSelect: (BottomBarTab) -> Void
    /// Between the picture and the button that creates.
    @ViewBuilder var column: Column
    @ViewBuilder var content: Content
    @State private var motion = CoderFigureMotion()
    @State private var statusColumn = StatusColumn()
    @State private var composerHandlesBar = false
    @Environment(\.windowWidth) private var width

    private var showsRail: Bool { isRailOpen || showList != nil }
    private var railWidth: CGFloat { showsRail ? max(SideColumns.rail(in: width), statusColumn.leading) : 0 }
    private var columnWidth: CGFloat { max(SideColumns.column(in: width), statusColumn.trailing) }

    var body: some View {
        ZStack {
            StatusColumnReader(column: $statusColumn)
            shell
        }
        // SwiftUI can retain the software keyboard's inset after iPadOS
        // switches to the language bar. The chat handles its overlap instead.
        .ignoresSafeArea(.keyboard, edges: composerHandlesBar ? .bottom : [])
        .onPreferenceChange(ComposerBarInset.self) { composerHandlesBar = $0 != nil }
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .preference(key: HasStatusColumn.self, value: true)
    }

    private var shell: some View {
        HStack(spacing: 0) {
            if showsRail {
                PlaceRail(
                    tabs: tabs, selection: selection, needsYou: needsYou, listBadge: listBadge,
                    motion: showsFigure ? motion : nil, showList: showList, onClose: { withAnimation { isRailOpen = false } },
                    onSelect: onSelect
                )
                .padding(.top, statusColumn.leading > 0 ? statusColumn.height : 0)
                .background(CoderColor.surfaceSecondary.ignoresSafeArea())
                .frame(width: railWidth)
                .transition(.move(edge: .leading))
            }
            content
                .environment(\.sideColumnsWidth, railWidth + columnWidth)
                .environment(\.isRailOpen, showsRail)
                .environment(\.openRail, showsRail ? nil : OpenRail(label: String(localized: "Open menu")) {
                    withAnimation { isRailOpen = true }
                })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            sideColumn
                .frame(width: columnWidth)
        }
        .modifier(FigureLife(motion: motion, needsYou: needsYou > 0))
        // The rail and the column lie in the safe area of a vertical status bar.
        .ignoresSafeArea(.container, edges: statusColumn.edges(isRailOpen: showsRail))
    }

    private var sideColumn: some View {
        VStack(spacing: CoderMetrics.space12) {
            AccountButton(detail: .picture)
            column
            Spacer(minLength: 0)
            if let create {
                Button(action: create.action) {
                    Image(systemName: create.systemImage)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(CoderColor.contentInvert)
                        .frame(width: 48, height: 48)
                        .background(Circle().fill(CoderColor.surfaceInvertPrimary))
                        .contentShape([.interaction, .hoverEffect], Circle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .disabled(!create.isEnabled)
                .opacity(create.isEnabled ? 1 : 0.5)
                .help(Text(create.title))
                .accessibilityLabel(Text(create.title))
                .accessibilityShowsLargeContentViewer { Label(create.title, systemImage: create.systemImage) }
            }
        }
        .padding(.top, statusColumn.trailing > 0 ? statusColumn.height + CoderMetrics.space12 : CoderMetrics.space8)
        .padding(.bottom, CoderMetrics.space12)
        .frame(maxHeight: .infinity)
        .ignoresSafeArea(.keyboard)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
    }
}

/// What the button of the bar or the column creates.
struct ShellCreate {
    let title: LocalizedStringKey
    var systemImage = "plus"
    var isEnabled = true
    let action: () -> Void
}

/// The places one under the other, with the figure looking over the edge of the screen below them.
private struct PlaceRail: View {
    let tabs: [BottomBarTab]
    let selection: BottomBarTab?
    let needsYou: Int
    let listBadge: String?
    /// Nil hides the figure.
    let motion: CoderFigureMotion?
    let showList: (() -> Void)?
    let onClose: () -> Void
    let onSelect: (BottomBarTab) -> Void

    var body: some View {
        VStack(spacing: CoderMetrics.space12) {
            Group {
                if let showList {
                    RoundIconButton(String(localized: "Show list"), systemImage: "sidebar.left", badge: listBadge, action: showList)
                } else {
                    RoundIconButton(String(localized: "Close menu"), systemImage: "xmark", action: onClose)
                }
            }
            .padding(.top, CoderMetrics.space8)
            ScrollView {
                VStack(spacing: CoderMetrics.space4) {
                    ForEach(tabs, id: \.self, content: place)
                }
                .padding(.bottom, TuckingFigure.tuckedHeight)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isTabBar)
        }
        // Below the controls of an iPad window.
        .containerCornerOffset(.top, sizeToFit: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CoderColor.surfaceSecondary.ignoresSafeArea())
        .overlay(alignment: .bottomLeading) {
            if let motion { figure(motion) }
        }
        .ignoresSafeArea(.keyboard)
    }

    private func place(_ tab: BottomBarTab) -> some View {
        let isSelected = tab == selection
        return Button {
            motion?.look(1)
            onSelect(tab)
        } label: {
            VStack(spacing: CoderMetrics.space4) {
                Image(systemName: tab.systemImage).font(.system(size: 20)).frame(height: 26)
                Text(verbatim: tab.title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isSelected ? CoderColor.contentPrimary : CoderColor.contentSecondary)
            .frame(maxWidth: .infinity, minHeight: 60)
            .contentShape([.interaction, .hoverEffect], RoundedRectangle(cornerRadius: CoderMetrics.tileRadius))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        // The labels keep their size, as in the bar of the phone. Holding one shows it large.
        .dynamicTypeSize(.large)
        .accessibilityLabel(Text(verbatim: tab.label(needsYou: needsYou)))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(tab.title, systemImage: tab.systemImage) }
    }

    private func figure(_ motion: CoderFigureMotion) -> some View {
        TuckingFigure(motion: motion)
            .overlay(alignment: .bottomLeading) { target(motion) }
            .padding(.leading, TuckingFigure.leading)
            .padding(.bottom, TuckingFigure.bottom)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .ignoresSafeArea(.container, edges: .bottom)
            .accessibilityHidden(true)
    }

    /// The body alone takes taps.
    private func target(_ motion: CoderFigureMotion) -> some View {
        Color.clear
            .frame(width: 96, height: 72)
            .contentShape(CoderFigureBody())
            .onTapGesture { motion.tap() }
            .scaleEffect(TuckingFigure.scale, anchor: .bottomLeading)
            .offset(TuckingFigure.tuckedOffset)
    }
}

/// The open chat's workspace and its sharing, in the regular layout's column.
struct ChatColumnPill: View {
    struct Workspace {
        let name: String
        let systemImage: String
        let statusLabel: String
        let isRunning: Bool
        let open: () -> Void
    }

    let workspace: Workspace?
    let share: (() -> Void)?

    var body: some View {
        if workspace != nil || share != nil {
            VStack(spacing: 0) {
                if let workspace {
                    button(workspace.systemImage, color: workspace.isRunning ? CoderColor.success : CoderColor.contentSecondary,
                           label: String(localized: "Open workspace \(workspace.name)"), action: workspace.open)
                        .accessibilityValue(Text(verbatim: workspace.statusLabel))
                }
                if let share {
                    button("square.and.arrow.up", color: CoderColor.contentSecondary, label: String(localized: "Share chat"), action: share)
                }
            }
            .overlay { Capsule().strokeBorder(CoderColor.border, lineWidth: 1) }
        }
    }

    private func button(_ systemImage: String, color: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(color)
                .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                .contentShape([.interaction, .hoverEffect], Circle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer { Label(label, systemImage: systemImage) }
    }
}

extension EnvironmentValues {
    @Entry var isRailOpen = false
}

/// Reads where the window has a vertical status bar. It asks the window, as
/// SwiftUI's geometry proxy only reports regions that overlap the measured view.
private struct StatusColumnReader: UIViewRepresentable {
    @Binding var column: StatusColumn

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) {
        view.onChange = { value in
            if column != value { column = value }
        }
    }

    final class ReaderView: UIView {
        var onChange: ((StatusColumn) -> Void)?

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
            var value = StatusColumn()
            if #available(iOS 27.1, *) {
                let width = window.bounds.width
                let insets = window.safeAreaInsets
                let rightToLeft = window.effectiveUserInterfaceLayoutDirection == .rightToLeft
                let occlusions = window.reservedRegions(kind: .occlusion).map { region in
                    var frame = region.frame
                    if rightToLeft { frame.origin.x = width - frame.maxX }
                    return frame
                }
                value = StatusColumn.resolve(
                    windowWidth: width, leading: rightToLeft ? insets.right : insets.left,
                    trailing: rightToLeft ? insets.left : insets.right, occlusions: occlusions
                )
            }
            let onChange = onChange
            DispatchQueue.main.async { onChange?(value) }
        }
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
    @SceneStorage("shell.sidebarWidth") private var storedWidth = Double(RegularSidebar.defaultWidth)
    var showsLeading = true
    /// Dragging the divider to the window's edge hides the list.
    var hideLeading: (() -> Void)?
    @ViewBuilder var leading: Leading
    @ViewBuilder var detail: Detail
    @Environment(\.windowWidth) private var width
    @Environment(\.sideColumnsWidth) private var sideColumns
    @Environment(\.isRailOpen) private var isRailOpen
    /// How far the divider was dragged past the narrowest list.
    @State private var pull: CGFloat = 0

    private var sidebarWidth: CGFloat {
        fitted(storedWidth)
    }

    private func fitted(_ wanted: CGFloat) -> CGFloat {
        RegularSidebar.width(wanted, in: width, besides: sideColumns, inspector: inspector)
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
                .mask {
                    UnevenRoundedRectangle(
                        topLeadingRadius: isRailOpen ? 24 : 0, bottomLeadingRadius: isRailOpen ? 24 : 0, style: .continuous
                    )
                    .ignoresSafeArea(edges: .vertical)
                }
                .background { if isRailOpen { CoderColor.surfaceSecondary.ignoresSafeArea() } }
                .allowsHitTesting(showsLeading)
                .accessibilityHidden(!showsLeading)
                .overlay(alignment: .trailing) {
                    if showsLeading {
                        PaneDivider(reset: { storedWidth = RegularSidebar.defaultWidth }) { delta in
                            let wanted = sidebarWidth + pull + delta
                            storedWidth = fitted(wanted)
                            pull = min(0, wanted - storedWidth)
                            if pull < -100, let hideLeading {
                                pull = 0
                                hideLeading()
                            }
                        } ended: {
                            pull = 0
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
