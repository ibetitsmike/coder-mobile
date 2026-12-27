import SwiftUI
import UIKit

/// One choice in a `SelectPopover`.
public struct SelectOption: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    /// Shown after the title in the secondary color, such as "(256K)".
    public var detail: String?
    /// Lowercased text the search matches; the title when empty.
    public var searchText: String
    /// A pull request state glyph shown before the title.
    public var pullRequest: PullRequestIndicator?

    public init(
        id: String,
        title: String,
        detail: String? = nil,
        searchText: String? = nil,
        pullRequest: PullRequestIndicator? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.searchText = (searchText ?? title).lowercased()
        self.pullRequest = pullRequest
    }
}

/// A run of options under an optional heading.
public struct SelectSection: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String?
    public var options: [SelectOption]

    public init(id: String, title: String? = nil, options: [SelectOption]) {
        self.id = id
        self.title = title
        self.options = options
    }
}

extension [SelectSection] {
    /// The sections with options matching `query`, dropping empty ones.
    public func filtered(by query: String) -> [SelectSection] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return self }
        return compactMap { section in
            let options = section.options.filter { $0.searchText.contains(query) }
            return options.isEmpty ? nil : SelectSection(id: section.id, title: section.title, options: options)
        }
    }
}

/// The search field of a `SelectPopover`.
public struct SelectSearch: Sendable {
    public var prompt: String
    public var emptyText: String

    public init(prompt: String, emptyText: String) {
        self.prompt = prompt
        self.emptyText = emptyText
    }
}

/// A select whose options open in a popover beside the trigger, which stays
/// in place with its value. iOS 26 menus morph out of their trigger and
/// cover it, and a menu of toggles opens at its top rather than at the
/// checked row. The popover follows the web's Popover-based selects
/// (`ModelSelector.tsx:156-320`): the list scrolls the selection into view
/// and marks it with a check and the `surfaceSecondary` row.
public struct SelectPopover<Label: View, Footer: View>: View {
    let sections: [SelectSection]
    let selectedIDs: Set<String>
    /// The row the list opens at: the selection of a single select.
    let scrollTarget: String?
    let search: SelectSearch?
    let isDisabled: Bool
    let keepsOpen: (String) -> Bool
    let onSelect: (String) -> Void
    let label: Label
    let footer: Footer
    @State private var isPresented = false
    @State private var arrowEdge: Edge?
    @State private var probe = SelectAnchorProbe()

    public init(
        sections: [SelectSection],
        selectedID: String?,
        search: SelectSearch? = nil,
        isDisabled: Bool = false,
        keepsOpen: @escaping (String) -> Bool = { _ in false },
        onSelect: @escaping (String) -> Void,
        @ViewBuilder label: () -> Label,
        @ViewBuilder footer: () -> Footer
    ) {
        self.sections = sections
        selectedIDs = selectedID.map { [$0] } ?? []
        scrollTarget = selectedID
        self.search = search
        self.isDisabled = isDisabled
        self.keepsOpen = keepsOpen
        self.onSelect = onSelect
        self.label = label()
        self.footer = footer()
    }

    public var body: some View {
        Button {
            if !isPresented { arrowEdge = probe.openingEdge }
            isPresented.toggle()
        } label: {
            label
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .background(SelectAnchorProbeView(probe: probe))
        .popover(isPresented: $isPresented, arrowEdge: arrowEdge) {
            SelectPopoverList(
                sections: sections,
                selectedIDs: selectedIDs,
                scrollTarget: scrollTarget,
                search: search,
                onSelect: { id in
                    onSelect(id)
                    if !keepsOpen(id) { isPresented = false }
                },
                onDismiss: { isPresented = false },
                footer: footer
            )
            // Not `presentationBackground`: iOS 27.2 then lays the popover out without end in some sheets, and the app freezes.
            .background(CoderColor.surfacePrimary)
            .presentationCompactAdaptation(.popover)
        }
        #if DEBUG
        .task {
            try? await Task.sleep(for: .milliseconds(500))
            guard probe.isOnScreen, SelectPopoverHarness.claimOpen() else { return }
            arrowEdge = probe.openingEdge
            isPresented = true
        }
        #endif
    }
}

/// Reads the trigger's place in its window. Left to itself the system can
/// open a tall popover on the short side of a list row and squeeze it under
/// the navigation bar, so the popover opens toward the larger side.
final class SelectAnchorProbe: UIView {
    var openingEdge: Edge? {
        guard let window else { return nil }
        let frame = convert(bounds, to: window)
        let above = frame.minY - window.safeAreaInsets.top
        let below = window.bounds.height - window.safeAreaInsets.bottom - frame.maxY
        // The popover's edge that carries the arrow: `.top` opens below.
        return below >= above ? .top : .bottom
    }

    #if DEBUG
    var isOnScreen: Bool {
        guard let window else { return false }
        return window.bounds.contains(convert(bounds, to: window))
    }
    #endif
}

struct SelectAnchorProbeView: UIViewRepresentable {
    let probe: SelectAnchorProbe

    func makeUIView(context: Context) -> SelectAnchorProbe {
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ view: SelectAnchorProbe, context: Context) {}
}

#if DEBUG
/// Screen harness only: `-CoderOpenSelect open|search` opens the first
/// select on screen once, since simulator taps cannot reach every display.
@MainActor enum SelectPopoverHarness {
    static var pending = UserDefaults.standard.string(forKey: "CoderOpenSelect")
    static let focusesSearch = UserDefaults.standard.string(forKey: "CoderOpenSelect") == "search"

    static func claimOpen() -> Bool {
        defer { pending = nil }
        return pending != nil
    }
}
#endif

extension SelectPopover where Footer == EmptyView {
    /// A select of any number of options (`MultiSelectCombobox`): every
    /// chosen row has its check, and the popover stays open while the user
    /// picks. `onSelect` gets the tapped option, chosen or not.
    public init(
        sections: [SelectSection],
        selectedIDs: Set<String>,
        search: SelectSearch? = nil,
        isDisabled: Bool = false,
        onSelect: @escaping (String) -> Void,
        @ViewBuilder label: () -> Label
    ) {
        self.sections = sections
        self.selectedIDs = selectedIDs
        scrollTarget = nil
        self.search = search
        self.isDisabled = isDisabled
        keepsOpen = { _ in true }
        self.onSelect = onSelect
        self.label = label()
        footer = EmptyView()
    }

    public init(
        sections: [SelectSection],
        selectedID: String?,
        search: SelectSearch? = nil,
        isDisabled: Bool = false,
        onSelect: @escaping (String) -> Void,
        @ViewBuilder label: () -> Label
    ) {
        self.init(sections: sections, selectedID: selectedID, search: search, isDisabled: isDisabled, onSelect: onSelect, label: label) {
            EmptyView()
        }
    }
}

/// The popover's content: the search field, the list and the footer.
struct SelectPopoverList<Footer: View>: View {
    let sections: [SelectSection]
    let selectedIDs: Set<String>
    let scrollTarget: String?
    let search: SelectSearch?
    let onSelect: (String) -> Void
    let onDismiss: () -> Void
    let footer: Footer
    @State private var query = ""
    @State private var listHeight: CGFloat = 0
    @FocusState private var isSearchFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 288

    /// `max-h-80`: past this the list scrolls.
    static var maxListHeight: CGFloat { 320 }

    var body: some View {
        let shown = sections.filtered(by: query)
        VStack(spacing: 0) {
            if let search {
                TextField(search.prompt, text: $query)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($isSearchFocused)
                    .padding(.horizontal, CoderMetrics.space12)
                    .frame(minHeight: CoderMetrics.touchTarget)
                Divider().overlay(CoderColor.border)
            }
            if shown.isEmpty, let search {
                Text(search.emptyText)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, CoderMetrics.space12)
            } else {
                list(shown)
            }
            footer
        }
        // Flexible below the ideal: at the largest text sizes the scaled
        // width passes the screen, and the popover proposes what fits.
        .frame(minWidth: 0, idealWidth: width, maxWidth: width)
        .accessibilityAction(.escape, onDismiss)
        #if DEBUG
        .task {
            guard SelectPopoverHarness.focusesSearch, search != nil else { return }
            try? await Task.sleep(for: .seconds(1))
            isSearchFocused = true
        }
        #endif
    }

    private func list(_ shown: [SelectSection]) -> some View {
        let height = min(listHeight, Self.maxListHeight)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, section in
                        if index > 0 {
                            Divider().overlay(CoderColor.border).padding(.vertical, CoderMetrics.space4)
                        }
                        if let title = section.title {
                            Text(verbatim: title)
                                .coderTextStyle(.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(CoderColor.contentSecondary)
                                .padding(.horizontal, CoderMetrics.space8)
                                .padding(.vertical, CoderMetrics.space4)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(section.options) { option in
                            row(option)
                        }
                    }
                }
                .padding(CoderMetrics.space4)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            // Flexible below the ideal, so the popover can shrink above a
            // keyboard instead of running off the screen.
            .frame(minHeight: min(height, CoderMetrics.touchTarget * 2), idealHeight: height, maxHeight: height)
            // Also when a keyboard shrinks the list.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
                if query.isEmpty, let scrollTarget { proxy.scrollTo(scrollTarget, anchor: .center) }
            }
        }
    }

    private func row(_ option: SelectOption) -> some View {
        let isSelected = selectedIDs.contains(option.id)
        return Button {
            onSelect(option.id)
        } label: {
            HStack(spacing: CoderMetrics.space8) {
                if let pullRequest = option.pullRequest {
                    PullRequestGlyph(pullRequest, scale: .medium)
                }
                // At accessibility sizes the title wraps: cut off, an
                // option is hard to tell from its neighbours.
                Text(verbatim: option.title)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
                if let detail = option.detail {
                    Text(verbatim: detail)
                        .lineLimit(1)
                        .layoutPriority(-1)
                }
                Spacer(minLength: 0)
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentSecondary)
            .padding(.horizontal, CoderMetrics.space8)
            .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? CoderMetrics.space4 : 0)
            .frame(minHeight: CoderMetrics.touchTarget)
            .background(isSelected ? CoderColor.surfaceSecondary : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(option.id)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
