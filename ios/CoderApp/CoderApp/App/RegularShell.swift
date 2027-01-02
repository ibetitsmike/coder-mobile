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

/// The regular layout's frame: the rail with the places, the panes, and the
/// column with the account. The opened Duo has its status bar at the top of the column (O5).
struct RegularShellFrame<Column: View, Content: View>: View {
    let tabs: [BottomBarTab]
    /// Nil in Settings, which has no tab.
    let selection: BottomBarTab?
    var needsYou = 0
    var showsFigure = true
    @Binding var isRailOpen: Bool
    /// The open panel has the place of the rail and the list.
    var isReplacedByPanel = false
    /// Set while the list is hidden. The rail then shows in any case and has the way back.
    var showList: (() -> Void)?
    var listBadge: String?
    var create: ShellCreate?
    /// A preview at full size leaves only its own buttons in the column.
    var isFullPreview = false
    let onSelect: (BottomBarTab) -> Void
    /// Between the picture and the button that creates.
    @ViewBuilder var column: Column
    @ViewBuilder var content: Content
    @State private var motion = CoderFigureMotion()
    @State private var statusColumn = StatusColumn()
    @State private var composerHandlesBar = false
    @State private var hasListTitle = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.windowWidth) private var width

    private var showsRail: Bool { isRailOpen || showList != nil }
    private var isRailVisible: Bool { showsRail && !isReplacedByPanel }
    private var railWidth: CGFloat { showsRail ? max(SideColumns.rail(in: width), statusColumn.leading) : 0 }
    private var columnWidth: CGFloat { max(SideColumns.column(in: width), statusColumn.trailing) }
    /// How far the rail moves the panes. It fills the space of a status bar on its side.
    private var railTravel: CGFloat { max(SideColumns.rail(in: width), statusColumn.leading) - statusColumn.leading }

    var body: some View {
        ZStack {
            StatusColumnReader(column: $statusColumn)
            shell
        }
        // SwiftUI can retain the software keyboard's inset after iPadOS
        // switches to the language bar. The chat handles its overlap instead.
        .ignoresSafeArea(.keyboard, edges: composerHandlesBar ? .bottom : [])
        .onPreferenceChange(ComposerBarInset.self) { composerHandlesBar = $0 != nil }
        .onPreferenceChange(HasSidebarTitle.self) { hasListTitle = $0 }
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .preference(key: HasStatusColumn.self, value: true)
    }

    private var shell: some View {
        HStack(spacing: 0) {
            if showsRail || hasListTitle { menuButton }
            if isRailVisible {
                PlaceRail(
                    tabs: tabs, selection: selection, needsYou: needsYou,
                    motion: showsFigure ? motion : nil, onSelect: onSelect
                )
                .padding(.top, statusColumn.leading > 0 ? statusColumn.height : 0)
                .background(CoderColor.surfaceSecondary.ignoresSafeArea())
                .frame(width: railWidth)
                .transition(.move(edge: .leading))
            }
            content
                .environment(\.railWidth, railWidth)
                .environment(\.columnWidth, columnWidth)
                .environment(\.railTravel, railTravel)
                .environment(\.hasMenuButton, !showsRail)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            sideColumn
                .frame(width: columnWidth)
        }
        .animation(reduceMotion ? nil : .default, value: isReplacedByPanel)
        // By value: an animation around a write to `@AppStorage` does not reach the views.
        .animation(reduceMotion ? nil : .default, value: showList != nil)
        .animation(reduceMotion ? nil : SideColumns.animation, value: isRailOpen)
        .modifier(FigureLife(motion: motion, needsYou: needsYou > 0))
        // The rail and the column lie in the safe area of a vertical status bar.
        .ignoresSafeArea(.container, edges: statusColumn.edges(isRailOpen: isRailVisible))
    }

    /// One button for the rail and the list's title, so that it stays while the rail slides under it.
    private var menuButton: some View {
        let (label, systemImage) = showList != nil ? (String(localized: "Show list"), "sidebar.left")
            : isRailOpen ? (String(localized: "Close menu"), "xmark") : (String(localized: "Open menu"), "line.3.horizontal")
        return RoundIconButton(label, systemImage: systemImage, badge: showList == nil ? nil : listBadge) {
            if let showList { return showList() }
            let opens = !isRailOpen
            isRailOpen = opens
            if opens { motion.standUp(after: .seconds(0.25)) } else { motion.lieDown() }
        }
        .padding(.top, CoderMetrics.space8 + (showsRail && statusColumn.leading > 0 ? statusColumn.height : 0))
        .padding(.leading, showsRail ? (railWidth - CoderMetrics.touchTarget) / 2 : CoderMetrics.space16)
        // Below or beside the controls of an iPad window.
        .containerCornerOffset(showsRail ? .top : .leading, sizeToFit: true)
        .frame(maxHeight: .infinity, alignment: .top)
        .frame(width: 0, alignment: .leading)
        // With the rail or the list, when the panel takes their place.
        .offset(x: isReplacedByPanel ? -(showsRail ? railWidth : RegularSidebar.defaultWidth) : 0)
        .accessibilityHidden(isReplacedByPanel)
        .ignoresSafeArea(.keyboard)
        .zIndex(1)
    }

    private var sideColumn: some View {
        VStack(spacing: CoderMetrics.space12) {
            if !isFullPreview {
                VStack(spacing: 0) {
                    AccountButton(detail: .picture)
                    // Without its symbol it fits the column, which does not grow with the text.
                    ExitDemoBadge(showsIcon: false)
                }
                .dynamicTypeSize(...DynamicTypeSize.large)
            }
            column
            Spacer(minLength: 0)
            if let create, !isFullPreview {
                Button(action: create.action) {
                    Image(systemName: create.systemImage)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(CoderColor.contentInvert)
                        .frame(width: 48, height: 48)
                        .contentShape([.interaction, .hoverEffect], Circle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .buttonGlass(isProminent: true)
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
    /// Nil hides the figure.
    let motion: CoderFigureMotion?
    let onSelect: (BottomBarTab) -> Void
    @State private var height: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            // The button lies over it.
            Color.clear.frame(height: CoderMetrics.touchTarget).padding(.top, CoderMetrics.space8)
            ScrollView {
                VStack(spacing: 9) {
                    ForEach(tabs, id: \.self, content: place)
                }
                .padding(.top, gap)
                .padding(.bottom, RailFigure.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isTabBar)
        }
        // Below the controls of an iPad window.
        .containerCornerOffset(.top, sizeToFit: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .background(CoderColor.surfaceSecondary.ignoresSafeArea())
        .overlay(alignment: .bottomLeading) {
            if let motion { RailFigure(motion: motion) }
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

    /// Under the X, in the middle of the room that a low window leaves.
    private var gap: CGFloat { min(48, max(CoderMetrics.space8, height - 52 - CGFloat(tabs.count) * 69 - RailFigure.height)) }
}

/// The figure at the foot of the rail, larger than over the bar of the phone.
private struct RailFigure: View {
    /// What shows above the edge of the screen.
    static let height: CGFloat = 76
    private static let size = CGSize(width: 96, height: 72)
    private static let scale: CGFloat = 1.41
    private static let offset = CGSize(width: -4, height: 6)
    private static let lyingInset: CGFloat = 46

    let motion: CoderFigureMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        let glow: Color = isDark ? .white : .black
        CoderFigure(pose: motion.pose, hasGlow: false)
            .frame(width: Self.size.width, height: Self.size.height)
            .scaleEffect(Self.scale, anchor: .bottomLeading)
            .shadow(color: glow.opacity(isDark ? 0.25 : 0.1), radius: 7, x: -3)
            .shadow(color: glow.opacity(isDark ? 0.3 : 0.12), radius: 34, x: -14, y: -14)
            .overlay(alignment: .bottomLeading) {
                // The body alone takes taps.
                Color.clear
                    .frame(width: Self.size.width, height: Self.size.height)
                    .contentShape(CoderFigureBody())
                    .onTapGesture { motion.tap() }
                    .scaleEffect(Self.scale, anchor: .bottomLeading)
            }
            // The outline lies further right, where the list would cut it.
            .offset(x: Self.offset.width - Self.lyingInset * (1 - motion.standing), y: Self.offset.height)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .ignoresSafeArea(.container, edges: .bottom)
            .accessibilityHidden(true)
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
                    Button(action: share) {
                        ShareGlyph()
                            .foregroundStyle(CoderColor.contentSecondary)
                            .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                            .contentShape([.interaction, .hoverEffect], Circle())
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .help("Share chat")
                    .accessibilityLabel("Share chat")
                    .accessibilityShowsLargeContentViewer { Label("Share chat", systemImage: "square.and.arrow.up") }
                }
            }
            .buttonGlass(in: Capsule())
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

/// The web's share icon (lucide `share-2`), which SF Symbols lacks.
private struct ShareGlyph: View {
    private static let box: CGFloat = 24
    private static let points = [CGPoint(x: 6, y: 12), CGPoint(x: 18, y: 5), CGPoint(x: 18, y: 19)]

    var body: some View {
        Path { path in
            for point in Self.points {
                path.addEllipse(in: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6))
            }
            path.move(to: CGPoint(x: 8.59, y: 10.49))
            path.addLine(to: CGPoint(x: 15.42, y: 6.51))
            path.move(to: CGPoint(x: 8.59, y: 13.51))
            path.addLine(to: CGPoint(x: 15.41, y: 17.49))
        }
        .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
        .frame(width: Self.box, height: Self.box)
        .scaleEffect(0.8)
        .flipsForRightToLeftLayoutDirection(true)
    }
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

extension EnvironmentValues {
    @Entry fileprivate var railTravel: CGFloat = 0
    /// For the chat beside an open panel, which itself stays where it is.
    @Entry var chatShift = PaneShift()
}

/// How the rail and the list move the pane beside them.
struct PaneShift {
    var isRailOpen = false
    var isListOpen = false
    var railTravel: CGFloat = 0
    var listTravel: CGFloat = 0

    /// For what takes its new place at once.
    var still: PaneShift { PaneShift(isRailOpen: isRailOpen, isListOpen: isListOpen) }
}

extension View {
    /// The pane takes its new width in one layout pass and slides from where
    /// it was by an offset, which moves pixels without laying anything out. An
    /// animated width would lay a long transcript out on every frame.
    func shifts(_ shift: PaneShift) -> some View { modifier(PaneShifting(shift: shift)) }
}

private struct PaneShifting: ViewModifier {
    let shift: PaneShift
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .transaction(value: shift.isRailOpen) { $0.animation = nil }
            .transaction(value: shift.isListOpen) { $0.animation = nil }
            .modifier(PaneOffset(shift: shift, rail: shift.isRailOpen ? 1 : 0, list: shift.isListOpen ? 1 : 0))
            .animation(reduceMotion ? nil : .default, value: shift.isListOpen)
            .animation(reduceMotion ? nil : SideColumns.animation, value: shift.isRailOpen)
    }
}

private struct PaneOffset: ViewModifier, Animatable {
    let shift: PaneShift
    /// 1 while it is open, and between 0 and 1 while it moves.
    var rail: CGFloat
    var list: CGFloat

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(rail, list) }
        set { (rail, list) = (newValue.first, newValue.second) }
    }

    func body(content: Content) -> some View {
        content.offset(
            x: (rail - (shift.isRailOpen ? 1 : 0)) * shift.railTravel + (list - (shift.isListOpen ? 1 : 0)) * shift.listTravel
        )
    }
}

/// The regular layout's panes: an optional leading list, sized from the
/// window width (`RegularSidebar`), beside the detail.
struct TwoPane<Leading: View, Detail: View>: View {
    var inspector = false
    /// The open panel has the place of the list, which stays as it is for its return.
    var isReplacedByPanel = false
    /// The unread count while the list is hidden.
    var badge: String?
    @SceneStorage("shell.sidebarWidth") private var storedWidth = Double(RegularSidebar.defaultWidth)
    var showsLeading = true
    /// Dragging the divider to the window's edge hides the list.
    var hideLeading: (() -> Void)?
    @ViewBuilder var leading: Leading
    @ViewBuilder var detail: Detail
    @Environment(\.windowWidth) private var width
    @Environment(\.railWidth) private var railWidth
    @Environment(\.columnWidth) private var columnWidth
    /// How far the divider was dragged past the narrowest list.
    @State private var pull: CGFloat = 0

    private var sidebarWidth: CGFloat {
        fitted(storedWidth)
    }

    private func fitted(_ wanted: CGFloat) -> CGFloat {
        RegularSidebar.width(wanted, in: width, besides: railWidth + columnWidth, inspector: inspector)
    }

    private var isListVisible: Bool { showsLeading && !isReplacedByPanel }

    private var replacement: PanelReplacement? {
        guard PaneMetrics.panelReplacesList(in: width) else { return nil }
        return PanelReplacement(
            leadingWidth: railWidth + (showsLeading ? sidebarWidth : 0), hostWidth: width - columnWidth, badge: badge
        )
    }

    /// The chat moves without the panel that stands beside it.
    private var movesInside: Bool { inspector && !PaneMetrics.panelReplacesList(in: width) }

    private var shift: PaneShift {
        func edge(rail: CGFloat, hasList: Bool) -> CGFloat {
            let list = RegularSidebar.width(storedWidth, in: width, besides: rail + columnWidth, inspector: inspector)
            return RegularSidebar.detailEdge(
                rail + (hasList ? list : 0), in: width, trailing: columnWidth + (movesInside ? PaneMetrics.minimumPane : 0)
            )
        }
        return PaneShift(
            isRailOpen: railWidth > 0, isListOpen: showsLeading,
            railTravel: edge(rail: railTravel, hasList: showsLeading) - edge(rail: 0, hasList: showsLeading),
            listTravel: edge(rail: railWidth, hasList: true) - edge(rail: railWidth, hasList: false)
        )
    }

    @Environment(\.railTravel) private var railTravel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            leading
                .environment(\.scrollTopFadeInset, CoderMetrics.space16)
                .frame(width: sidebarWidth)
                .frame(width: isListVisible ? sidebarWidth : 0, alignment: .trailing)
                // The list scrolls on under the home indicator.
                .mask {
                    UnevenRoundedRectangle(
                        topLeadingRadius: railWidth > 0 ? 24 : 0, bottomLeadingRadius: railWidth > 0 ? 24 : 0, style: .continuous
                    )
                    .ignoresSafeArea(edges: .vertical)
                }
                .background { (railWidth > 0 ? CoderColor.surfaceSecondary : .clear).ignoresSafeArea() }
                .allowsHitTesting(isListVisible)
                .accessibilityHidden(!isListVisible)
                .overlay(alignment: .trailing) {
                    if isListVisible {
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
            // The composer's rounded edge extends into the home indicator inset.
            detail
                .environment(\.panelReplacement, replacement)
                .environment(\.chatShift, movesInside ? shift : shift.still)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .mask { Rectangle().ignoresSafeArea(.container, edges: .bottom) }
                .transaction(value: isReplacedByPanel) { $0.animation = nil }
                .shifts(movesInside ? shift.still : shift)
        }
        .animation(reduceMotion ? nil : .default, value: showsLeading)
        .animation(reduceMotion ? nil : .default, value: isReplacedByPanel)
    }
}
