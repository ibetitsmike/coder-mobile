import SwiftUI

/// The header of the four pages on phones (DECISIONS O19): the title, then
/// search and filter where the page has them, and the profile picture.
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
    @Environment(\.sharesBarRowWithStatusBar) private var sharesBarRowWithStatusBar
    @Environment(\.exitDemo) private var exitDemo
    @Environment(\.windowWidth) private var windowWidth
    @Environment(\.dynamicTypeSize) private var textSize

    /// The title is the system's large one below the bar: where the status
    /// bar shares the row (Duo closed), and on narrow phones in the
    /// demo, whose badge takes the title's room. Without room the system
    /// moves the buttons into a menu.
    static func titleIsBelow(sharesRow: Bool, isDemo: Bool, windowWidth: CGFloat, textSize: DynamicTypeSize) -> Bool {
        sharesRow || (isDemo && windowWidth < (textSize > .large ? 430 : 390))
    }

    private var titleIsBelow: Bool {
        Self.titleIsBelow(sharesRow: sharesBarRowWithStatusBar, isDemo: exitDemo != nil, windowWidth: windowWidth, textSize: textSize)
    }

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
        if !titleIsBelow {
            ToolbarItem(placement: .topBarLeading) {
                HStack(spacing: 6) {
                    ExitDemoBadge()
                    Text(verbatim: title)
                        .coderTextStyle(.rowTitle, size: exitDemo == nil || windowWidth >= 420 ? 24 : 18)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityAddTraits(.isHeader)
                }
                .padding(.leading, exitDemo == nil ? CoderMetrics.space4 : 0)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        if titleIsBelow, exitDemo != nil {
            ToolbarItem(placement: .topBarLeading) { ExitDemoBadge(showsIcon: !sharesBarRowWithStatusBar) }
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
        ToolbarItem(placement: .topBarTrailing) { AccountButton(detail: .picture) }
            .sharedBackgroundVisibility(.hidden)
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
    @Environment(\.sharesBarRowWithStatusBar) private var sharesBarRowWithStatusBar
    @Environment(\.exitDemo) private var exitDemo
    @Environment(\.windowWidth) private var windowWidth
    @Environment(\.dynamicTypeSize) private var textSize

    func body(content: Content) -> some View {
        let isBelow = PageHeader.titleIsBelow(sharesRow: sharesBarRowWithStatusBar, isDemo: exitDemo != nil, windowWidth: windowWidth, textSize: textSize)
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(isBelow && !isInline ? .large : .inline)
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
