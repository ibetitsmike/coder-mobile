import SwiftUI

/// A list with its title shows, and with it the place of the button that opens the rail.
public struct HasSidebarTitle: PreferenceKey {
    public static let defaultValue = false
    public static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension EnvironmentValues {
    /// The shell draws the button that opens the rail at the start of the list's title.
    @Entry public var hasMenuButton = false
    /// The column of the regular layout has the way back, so the page does not show its own.
    @Entry public var hasBackInColumn = false
}

/// The title over a list of the regular layout, with the page's search and filter.
public struct SidebarTitleRow: View {
    let title: String
    let search: PageHeader.Search?
    let filter: PageHeader.Filter?
    @Environment(\.hasMenuButton) private var hasMenuButton
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ title: String, search: PageHeader.Search? = nil, filter: PageHeader.Filter? = nil) {
        self.title = title
        self.search = search
        self.filter = filter
    }

    public var body: some View {
        // Largest text has no room for both in one row.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space4))
            : AnyLayout(HStackLayout(spacing: CoderMetrics.space12))
        layout {
            leading
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            pill
        }
        .frame(maxWidth: .infinity, minHeight: CoderMetrics.touchTarget, alignment: .leading)
        // In line with the rows below.
        .padding(.leading, hasMenuButton ? CoderMetrics.space16 : FlatRow.margin(.regular))
        .padding(.trailing, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space8)
        // Beside the controls of an iPad window.
        .containerCornerOffset(.leading, sizeToFit: true)
        .background(CoderColor.surfacePrimary)
        .preference(key: HasSidebarTitle.self, value: true)
    }

    private var leading: some View {
        HStack(spacing: CoderMetrics.space12) {
            if hasMenuButton {
                Color.clear.frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
            }
            Text(verbatim: title)
                .coderTextStyle(.rowTitle, size: 26)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityAddTraits(.isHeader)
        }
        .animation(reduceMotion ? nil : SideColumns.animation, value: hasMenuButton)
    }

    @ViewBuilder
    private var pill: some View {
        if search != nil || filter != nil {
            HStack(spacing: 0) {
                if let search {
                    button(search.label, systemImage: "magnifyingglass", action: search.open)
                }
                if let filter {
                    button(
                        filter.spokenLabel,
                        systemImage: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease",
                        action: filter.open
                    )
                }
            }
            .buttonGlass(in: Capsule())
        }
    }

    private func button(_ label: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(CoderColor.contentPrimary)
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

private struct PageBackButton: ViewModifier {
    @Environment(\.shellLayout) private var layout
    @Environment(\.isPresented) private var isPresented
    @Environment(\.dismiss) private var dismiss
    @Environment(\.hasBackInColumn) private var hasBackInColumn

    func body(content: Content) -> some View {
        // Without a branch on the layout, which would reset the page when its window changes size.
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                // The first page of the right side has nothing to go back to.
                if layout == .regular, isPresented, !hasBackInColumn {
                    RoundIconButton(DK.string("page.back"), systemImage: "chevron.backward") { dismiss() }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, CoderMetrics.space16)
                        .padding(.vertical, CoderMetrics.space8)
                        .background(CoderColor.surfacePrimary)
                }
            }
            // The hidden navigation bar leaves VoiceOver's scrub without a way back.
            .accessibilityElement(children: .contain)
            .accessibilityAction(.escape) { if isPresented { dismiss() } }
    }
}

extension View {
    /// The way back of a page over a chat in the regular layout, where the page hides the navigation bar.
    public func pageBackButton() -> some View {
        modifier(PageBackButton())
    }

    /// The way back of a page that keeps its navigation bar. The regular layout draws it itself, see
    /// `staysInHorizontalBar`. With an action the page draws it in every layout.
    public func barBackButton(isHidden: Bool = false, action: (() -> Void)? = nil) -> some View {
        modifier(BarBackButton(isHidden: isHidden, action: action))
    }
}

private struct BarBackButton: ViewModifier {
    let isHidden: Bool
    let action: (() -> Void)?
    @Environment(\.shellLayout) private var layout
    @Environment(\.isPresented) private var isPresented
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        let isOwn = action != nil || layout == .regular && isPresented
        content
            .navigationBarBackButtonHidden(isHidden || isOwn)
            .toolbar {
                if isOwn, !isHidden {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { if let action { action() } else { dismiss() } } label: {
                            Label(DK.string("page.back"), systemImage: "chevron.backward")
                        }
                    }
                    .staysInHorizontalBar(layout == .regular)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityAction(.escape) {
                guard !isHidden else { return }
                if let action { action() } else if isPresented { dismiss() }
            }
    }
}

extension ToolbarContent {
    /// The open Duo moves buttons with a symbol into a vertical bar at the window's edge, where the
    /// regular layout's column would cover them.
    ///
    /// Not a `@ToolbarContentBuilder`: its branch for `#available` does not link in a release build for
    /// devices.
    public func staysInHorizontalBar(_ stays: Bool) -> some ToolbarContent {
        if #available(iOS 27.1, *) {
            return axisBehavior(stays ? .horizontalOnly : .automatic)
        } else {
            return self
        }
    }
}

/// A round glass button of the regular layout's rail, lists and column.
public struct RoundIconButton: View {
    let label: String
    let systemImage: String
    let badge: String?
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ label: String, systemImage: String, badge: String? = nil, action: @escaping () -> Void) {
        self.label = label
        self.systemImage = systemImage
        self.badge = badge
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(CoderColor.contentPrimary)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                .contentShape([.interaction, .hoverEffect], Circle())
                // Under the glass modifier, as a container draws its glass over what lies around the button.
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        UnreadBadge(label: badge).dynamicTypeSize(.large).offset(x: 4, y: -4).accessibilityHidden(true)
                    }
                }
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .buttonGlass()
        .help(label)
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer { Label(label, systemImage: systemImage) }
    }
}
