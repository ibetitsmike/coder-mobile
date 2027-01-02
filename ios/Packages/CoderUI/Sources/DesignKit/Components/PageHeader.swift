import SwiftUI

/// The header of the four pages on phones (DECISIONS O19): the short logo and
/// the title, then search and filter where the page has them, and the profile picture.
/// `pageHeaderTitle` goes with it.
public struct PageHeader: ToolbarContent {
    public struct Filter {
        let label: String
        let isActive: Bool
        let value: String
        let open: () -> Void

        /// `value` tells screen readers what is filtered.
        public init(label: String, isActive: Bool, value: String = "", open: @escaping () -> Void) {
            self.label = label
            self.isActive = isActive
            self.value = value
            self.open = open
        }

        /// A toolbar button with a system image drops its accessibility value.
        var spokenLabel: String { isActive && !value.isEmpty ? "\(label), \(value)" : label }
    }

    public struct Search {
        let label: String
        let open: () -> Void

        public init(label: String, open: @escaping () -> Void) {
            self.label = label
            self.open = open
        }
    }

    let title: String
    let search: Search?
    let filter: Filter?
    private let row = HeaderRow()

    public init(title: String, search: Search? = nil, filter: Filter? = nil) {
        self.title = title
        self.search = search
        self.filter = filter
    }

    public var body: some ToolbarContent {
        // Takes the place of the system's centered title.
        ToolbarItem(placement: .principal) {
            Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
        }
        if row.titleIsBelow(title) {
            if row.isDemo {
                ToolbarItem(placement: .topBarLeading) { ExitDemoBadge(showsIcon: false) }
                    .sharedBackgroundVisibility(.hidden)
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                let isDemo = row.isDemo
                let room = row.room(buttons: (search == nil ? 0 : 1) + (filter == nil ? 0 : 1))
                let titleWidth = row.width(of: title)
                let showsLogo = HeaderRow.showsLogo(titleWidth: titleWidth, room: room, isDemo: isDemo)
                HStack(spacing: isDemo ? CoderMetrics.space8 : HeaderRow.logoGap) {
                    if showsLogo { CoderLogoMark() }
                    ExitDemoBadge()
                    Text(verbatim: title)
                        .font(.custom(CoderFonts.Face.uiSemibold.name, size: HeaderRow.titleSize, relativeTo: .body))
                        .foregroundStyle(CoderColor.contentPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        // The bar keeps its height.
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityAddTraits(.isHeader)
                }
                // The bar gives a flexible title no width, and moves its
                // buttons into a menu for one that is too wide.
                .frame(width: min(room, titleWidth + (isDemo ? row.badgeWidth : showsLogo ? HeaderRow.logoWidth : 0)), alignment: .leading)
                .padding(.leading, isDemo ? 0 : row.leadingPadding)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        if let search {
            ToolbarItem(placement: .topBarTrailing) {
                Button(search.label, systemImage: "magnifyingglass", action: search.open)
                    .foregroundStyle(CoderColor.contentPrimary)
            }
        }
        if let filter {
            ToolbarItem(placement: .topBarTrailing) {
                Button(
                    filter.spokenLabel,
                    systemImage: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease",
                    action: filter.open
                )
                .foregroundStyle(CoderColor.contentPrimary)
            }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            // The glass adds its own space around the picture.
            AccountButton(detail: .picture).padding(.horizontal, -CoderMetrics.topBarInset)
        }
    }
}

extension EnvironmentValues {
    /// The titles of the places of the bar. Their headers decide together where the title stands, so it
    /// does not jump from one place to the next.
    @Entry public var placeTitles: [String] = []
}

/// What fits beside the buttons of a `PageHeader`.
@MainActor
struct HeaderRow: DynamicProperty {
    @Environment(\.sharesBarRowWithStatusBar) private var sharesBarRowWithStatusBar
    @Environment(\.statusBarRowEnd) private var statusBarRowEnd
    @Environment(\.placeTitles) private var placeTitles
    @Environment(\.exitDemo) private var exitDemo
    @Environment(\.accountBadge) private var badge
    @Environment(\.windowWidth) private var windowWidth
    @Environment(\.dynamicTypeSize) private var textSize

    static let titleSize: CGFloat = 20
    static let logoGap: CGFloat = 14
    static let logoWidth = CoderLogoMark.size.width + logoGap

    var isDemo: Bool { exitDemo != nil }

    /// What the buttons leave for the logo and the title. The system's glass
    /// is 52 wide for each button of the pill, 12 from the picture's.
    static func leadingRoom(windowWidth: CGFloat, buttons: Int, windowControls: CGFloat = 0) -> CGFloat {
        let pill = buttons == 0 ? 0 : CGFloat(buttons) * 52 + CoderMetrics.space12
        return max(60, windowWidth - windowControls - 24 - CoderMetrics.space12 - pill - CoderMetrics.topBarControl - CoderMetrics.space16)
    }

    /// The same where the status bar starts at `end`. The buttons end there without a margin.
    static func leadingRoom(statusBarRowEnd end: CGFloat, buttons: Int) -> CGFloat {
        leadingRoom(windowWidth: end + CoderMetrics.space12, buttons: buttons)
    }

    /// The logo goes before the title gets smaller (DECISIONS O19).
    static func showsLogo(titleWidth: CGFloat, room: CGFloat, isDemo: Bool) -> Bool {
        !isDemo && logoWidth + titleWidth <= room
    }

    /// Beside the status bar the title stands in the row only where the longest one fits whole.
    static func titleIsBelow(longestTitle: CGFloat, badge: CGFloat, statusBarRowEnd: CGFloat?) -> Bool {
        guard let statusBarRowEnd else { return true }
        return badge + longestTitle > leadingRoom(statusBarRowEnd: statusBarRowEnd, buttons: 2)
    }

    /// The title is the system's large one below the bar.
    func titleIsBelow(_ title: String) -> Bool {
        sharesBarRowWithStatusBar && Self.titleIsBelow(
            longestTitle: (placeTitles + [title]).map(width(of:)).max() ?? 0, badge: isDemo ? badgeWidth : 0,
            statusBarRowEnd: statusBarRowEnd
        )
    }

    func room(buttons: Int) -> CGFloat {
        if sharesBarRowWithStatusBar, let statusBarRowEnd {
            return Self.leadingRoom(statusBarRowEnd: statusBarRowEnd, buttons: buttons)
        }
        return Self.leadingRoom(
            windowWidth: windowWidth, buttons: buttons, windowControls: UIDevice.current.userInterfaceIdiom == .pad ? 56 : 0
        )
    }

    /// Brings the title in line with the rows. A bar that shares its row has a margin of 20, others 16.
    var leadingPadding: CGFloat { sharesBarRowWithStatusBar ? CoderMetrics.space4 : CoderMetrics.space8 }

    /// The badge with its icon and the gap after it.
    var badgeWidth: CGFloat {
        guard let badge, let font = CoderTextStyle.meta.uiFont(min(textSize, .xxxLarge)) else { return 0 }
        return (badge as NSString).size(withAttributes: [.font: font]).width * 13 / CoderTextStyle.meta.spec.size + 34 + CoderMetrics.space8
    }

    func width(of title: String) -> CGFloat { Self.width(of: title, textSize: textSize) }

    static func width(of title: String, textSize: DynamicTypeSize) -> CGFloat {
        guard let font = CoderTextStyle.rowTitle.uiFont(min(textSize, .xxxLarge)) else { return 0 }
        // The header's weight is a little wider.
        return (title as NSString).size(withAttributes: [.font: font]).width * 1.03 * titleSize / CoderTextStyle.rowTitle.spec.size
    }
}

extension View {
    /// The title of a page with `PageHeader`, the system's large title where
    /// the bar has no room for it.
    public func pageHeaderTitle(_ title: String, isInline: Bool = false) -> some View {
        modifier(PageHeaderTitle(title: title, isInline: isInline))
    }
}

private struct PageHeaderTitle: ViewModifier {
    let title: String
    let isInline: Bool
    private let row = HeaderRow()
    @Environment(\.windowWidth) private var windowWidth

    init(title: String, isInline: Bool) {
        self.title = title
        self.isInline = isInline
    }

    func body(content: Content) -> some View {
        let isLarge = row.titleIsBelow(title) && !isInline
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(isLarge ? .large : .inline)
            .background { LargeTitleOpener(width: isLarge ? windowWidth : 0).accessibilityHidden(true) }
    }
}

/// Opens the large title again after a Duo was folded or turned. The system leaves it closed over a list
/// that stands at its top, so the page had no title until the user pulled the list down.
private struct LargeTitleOpener: UIViewControllerRepresentable {
    /// The window's width, 0 without a large title.
    let width: CGFloat

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) { controller.width = width }

    final class Controller: UIViewController {
        var width: CGFloat = 0 {
            didSet {
                guard width != oldValue, width > 0, oldValue > 0 || hasAppeared else { return }
                // The bar gets its new height in one of the next frames, and while the Duo moves later.
                Task { [weak self] in
                    for delay in [0, 30, 70, 200, 300] {
                        try? await Task.sleep(for: .milliseconds(delay))
                        self?.open()
                    }
                }
            }
        }
        private var hasAppeared = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            hasAppeared = true
        }

        private func open() {
            guard width > 0, viewIfLoaded?.window != nil, let navigation = navigationController,
                  let page = navigation.topViewController?.viewIfLoaded, let list = Self.list(in: page),
                  list.contentOffset.y <= -list.adjustedContentInset.top + 1 else { return }
            navigation.navigationBar.sizeToFit()
        }

        private static func list(in view: UIView) -> UIScrollView? {
            view as? UICollectionView ?? view.subviews.lazy.compactMap(list(in:)).first
        }
    }
}

/// The search over everything, which the regular layout offers in a list's open search field.
public struct JumpSearch {
    let label: String
    let action: @MainActor () -> Void

    public init(label: String, action: @escaping @MainActor () -> Void) {
        self.label = label
        self.action = action
    }
}

extension EnvironmentValues {
    @Entry public var jumpSearch: JumpSearch?
}

/// The search field a page shows under its header.
public struct PageSearchField: View {
    let placeholder: String
    let clearLabel: String
    @Binding var text: String
    let isFocused: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    let onClear: () -> Void
    @Environment(\.jumpSearch) private var jumpSearch

    public init(
        _ placeholder: String, clearLabel: String, text: Binding<String>, isFocused: FocusState<Bool>.Binding,
        onSubmit: @escaping () -> Void, onClear: @escaping () -> Void
    ) {
        self.placeholder = placeholder
        self.clearLabel = clearLabel
        _text = text
        self.isFocused = isFocused
        self.onSubmit = onSubmit
        self.onClear = onClear
    }

    public var body: some View {
        HStack(spacing: CoderMetrics.space8) {
            Image(systemName: "magnifyingglass").foregroundStyle(CoderColor.contentSecondary)
            TextField(placeholder, text: $text)
                .coderTextStyle(.body)
                .foregroundStyle(CoderColor.contentPrimary)
                .focused(isFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button(action: onClear) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(CoderColor.contentSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(clearLabel)
            }
            if let jumpSearch {
                Button(action: jumpSearch.action) {
                    Image(systemName: "text.magnifyingglass")
                        .foregroundStyle(CoderColor.contentPrimary)
                        .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .help(jumpSearch.label)
                .accessibilityLabel(jumpSearch.label)
                .padding(.trailing, -CoderMetrics.space8)
            }
        }
        .padding(.horizontal, CoderMetrics.space12)
        .frame(minHeight: CoderMetrics.touchTarget)
        .background(Capsule().fill(CoderColor.surfaceTertiary))
    }
}
