import CoderModels
import SwiftUI
import UIKit

/// What the model picker lists for a query,
/// pure so the rules are tested without a view.
public struct ModelPickerContent: Equatable, Sendable {
    public struct Row: Equatable, Identifiable, Sendable {
        /// A model can appear in Favorites, Recent and its provider.
        public var id: String
        public var optionID: String
        public var title: String
        public var detail: String?
        /// Nil for fixed options or when the server has not supplied favorites.
        public var isFavorite: Bool?
    }

    public struct Section: Equatable, Identifiable, Sendable {
        public var id: String
        public var title: String?
        /// "3", or "1 of 3" while searching.
        public var count: String?
        public var rows: [Row]
    }

    public var sections: [Section]
    /// "4 of 13 models" while searching.
    public var matchSummary: String?
    /// "Search 13 models".
    public var searchPrompt: String

    public var isEmpty: Bool { sections.allSatisfy(\.rows.isEmpty) }

    static let recentLimit = 3
    static let favoritesSectionID = "favorites"
    static let recentSectionID = "recent"
    static let fixedSectionID = "fixed"

    /// Only provider rows contribute to counts. Favorites follow option order
    /// and the same search as their providers (`ModelSelector.tsx:112-137`).
    public static func make(
        options: [ModelSelectorOption],
        fixed: [ModelSelectorOption] = [],
        recentIDs: [String] = [],
        favoriteIDs: [String]? = nil,
        query: String
    ) -> ModelPickerContent {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isSearching = !query.isEmpty
        func matches(_ option: ModelSelectorOption) -> Bool {
            !isSearching || searchText(option).contains(query)
        }
        let favorites = favoriteIDs.map { Set($0) }
        func row(_ option: ModelSelectorOption, section: String, detail: String? = nil) -> Row {
            Row(
                id: "\(section)/\(option.id)", optionID: option.id, title: option.displayName, detail: detail,
                isFavorite: section == fixedSectionID ? nil : favorites?.contains(option.id)
            )
        }
        var sections: [Section] = []
        let fixedRows = fixed.filter(matches).map { row($0, section: fixedSectionID) }
        if !fixedRows.isEmpty {
            sections.append(Section(id: fixedSectionID, rows: fixedRows))
        }
        var order: [String] = []
        var totals: [String: Int] = [:]
        var rows: [String: [Row]] = [:]
        var labels: [String: String] = [:]
        var starred: [Row] = []
        for option in options {
            let key = option.providerID
            if totals[key] == nil {
                order.append(key)
                labels[key] = providerLabel(option)
            }
            totals[key, default: 0] += 1
            guard matches(option) else { continue }
            rows[key, default: []].append(row(option, section: key))
            if favorites?.contains(option.id) == true {
                starred.append(row(option, section: favoritesSectionID, detail: providerLabel(option)))
            }
        }
        if !starred.isEmpty {
            sections.append(Section(id: favoritesSectionID, title: DK.string("model.picker.favorites"), rows: starred))
        }
        if !isSearching {
            var seen = Set<String>()
            let recents = recentIDs
                .compactMap { id in options.first { $0.id == id } }
                .filter { seen.insert($0.id).inserted }
                .prefix(recentLimit)
            if !recents.isEmpty {
                sections.append(Section(
                    id: recentSectionID,
                    title: DK.string("model.picker.recent"),
                    rows: recents.map { row($0, section: recentSectionID, detail: providerLabel($0)) }
                ))
            }
        }
        var shown = 0
        for key in order {
            guard let matched = rows[key], let total = totals[key] else { continue }
            shown += matched.count
            let count = isSearching ? DK.format("model.picker.sectionMatches", matched.count, total) : "\(total)"
            sections.append(Section(id: key, title: labels[key], count: count, rows: matched))
        }
        return ModelPickerContent(
            sections: sections,
            matchSummary: isSearching ? DK.format("model.picker.matches", shown, options.count) : nil,
            searchPrompt: DK.format("model.picker.search", options.count)
        )
    }

    static func providerLabel(_ option: ModelSelectorOption) -> String {
        let label = option.providerLabel?.trimmingCharacters(in: .whitespaces) ?? ""
        return label.isEmpty ? option.provider : label
    }

    static func searchText(_ option: ModelSelectorOption) -> String {
        let limit = option.contextLimit.flatMap { $0 > 0 ? formatContextLimit($0) : nil } ?? ""
        return [providerLabel(option), option.provider, option.displayName, option.model, limit]
            .joined(separator: " ")
            .lowercased()
    }
}

/// Uses a sheet on compact width and a popover otherwise (SPEC 6, DECISIONS D89-6).
/// Model selection keeps the picker open so effort can be changed too.
public struct ModelPicker<Label: View>: View {
    let options: [ModelSelectorOption]
    let fixedOptions: [ModelSelectorOption]
    let recentIDs: [String]
    let selectedID: String?
    let efforts: [String]
    let reasoningEffort: String?
    let isDisabled: Bool
    let onSelect: (String) -> Void
    let onSelectEffort: ((String) -> Void)?
    let label: Label
    @State private var isPresented = false
    @State private var arrowEdge: Edge?
    @State private var probe = SelectAnchorProbe()
    @Environment(\.horizontalSizeClass) private var sizeClass

    public init(
        options: [ModelSelectorOption],
        fixedOptions: [ModelSelectorOption] = [],
        recentIDs: [String] = [],
        selectedID: String?,
        efforts: [String],
        reasoningEffort: String?,
        isDisabled: Bool = false,
        onSelect: @escaping (String) -> Void,
        onSelectEffort: ((String) -> Void)?,
        @ViewBuilder label: () -> Label
    ) {
        self.options = options
        self.fixedOptions = fixedOptions
        self.recentIDs = recentIDs
        self.selectedID = selectedID
        self.efforts = efforts
        self.reasoningEffort = reasoningEffort
        self.isDisabled = isDisabled
        self.onSelect = onSelect
        self.onSelectEffort = onSelectEffort
        self.label = label()
    }

    public var body: some View {
        Button {
            if !isPresented { arrowEdge = probe.openingEdge }
            isPresented.toggle()
        } label: {
            label.environment(\.isSelectPresented, isPresented)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .background(SelectAnchorProbeView(probe: probe))
        .popover(isPresented: $isPresented, arrowEdge: arrowEdge) {
            ModelPickerPanel(
                options: options,
                fixedOptions: fixedOptions,
                recentIDs: recentIDs,
                selectedID: selectedID,
                efforts: efforts,
                reasoningEffort: reasoningEffort,
                // The system shows the popover as a sheet exactly when the
                // presenting width is compact.
                isSheet: sizeClass == .compact,
                onSelect: onSelect,
                onSelectEffort: onSelectEffort,
                onDismiss: { isPresented = false }
            )
            .presentationCompactAdaptation(.sheet)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(CoderColor.surfaceSecondary)
        }
        #if DEBUG
        .task {
            guard ModelPickerHarness.claimOpen() else { return }
            try? await Task.sleep(for: .milliseconds(500))
            arrowEdge = probe.openingEdge
            isPresented = true
        }
        #endif
    }
}

#if DEBUG
/// Screen harness only: `-CoderOpenModelPicker open` opens the first model
/// picker once; `-CoderOpenModelPicker son` also types "son" in its search.
@MainActor enum ModelPickerHarness {
    private static var pending = UserDefaults.standard.string(forKey: "CoderOpenModelPicker")
    static let query: String = {
        let value = UserDefaults.standard.string(forKey: "CoderOpenModelPicker") ?? ""
        return value == "open" ? "" : value
    }()

    static func claimOpen() -> Bool {
        defer { pending = nil }
        return pending != nil
    }
}
#endif

struct ModelPickerPanel: View {
    @Environment(\.agentPreferences) private var preferences
    @Environment(\.dynamicTypeSize) private var typeSize
    let options: [ModelSelectorOption]
    let fixedOptions: [ModelSelectorOption]
    let recentIDs: [String]
    let selectedID: String?
    let efforts: [String]
    let reasoningEffort: String?
    let isSheet: Bool
    let onSelect: (String) -> Void
    let onSelectEffort: ((String) -> Void)?
    let onDismiss: () -> Void
    @State private var query = ""
    @State private var listHeight: CGFloat = 0
    @FocusState private var isSearchFocused: Bool
    @FocusState private var focusedRow: String?
    @State private var searchHighlight: String?
    @ScaledMetric(relativeTo: .body) private var popoverWidth: CGFloat = 360

    /// The popover's list scrolls past this; with the search and the
    /// Effort block the popover is about 480 pt tall.
    static let maxPopoverListHeight: CGFloat = 300

    private var selectedName: String? {
        (options + fixedOptions).first { $0.id == selectedID }?.displayName
    }

    var body: some View {
        let content = ModelPickerContent.make(
            options: options, fixed: fixedOptions, recentIDs: recentIDs,
            favoriteIDs: preferences?.favoriteModelIDs, query: query
        )
        VStack(spacing: 0) {
            if isSheet { header }
            searchField(content)
                .padding(.horizontal, CoderMetrics.space16)
                .padding(.top, isSheet ? CoderMetrics.space8 : CoderMetrics.space12)
                .padding(.bottom, CoderMetrics.space4)
            if let preferences, preferences.canRetry {
                HStack(spacing: CoderMetrics.space8) {
                    Text(DK.string("model.picker.favoritesFailed"))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                    Spacer(minLength: 0)
                    Button(DK.string("model.picker.retry")) { preferences.retry() }
                        .accessibilityLabel(DK.string("model.picker.retryFavorites"))
                        .frame(minHeight: CoderMetrics.touchTarget)
                }
                .padding(.horizontal, CoderMetrics.space16)
            }
            if content.isEmpty {
                Text(DK.string("model.empty"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, CoderMetrics.space24)
                if isSheet { Spacer(minLength: 0) }
            } else {
                list(content)
            }
            if let onSelectEffort, let reasoningEffort, !efforts.isEmpty {
                EffortBlock(
                    modelName: selectedName ?? "",
                    efforts: efforts,
                    value: reasoningEffort,
                    showsTip: !typeSize.isAccessibilitySize,
                    onChange: onSelectEffort
                )
            }
        }
        .frame(minWidth: 0, idealWidth: isSheet ? nil : popoverWidth, maxWidth: isSheet ? .infinity : popoverWidth)
        .frame(maxHeight: isSheet ? .infinity : nil, alignment: .top)
        .background(CoderColor.surfaceSecondary)
        .accessibilityAction(.escape, onDismiss)
        .onAppear { preferences?.loadIfNeeded() }
        .overlay(alignment: .top) {
            if let preferences {
                CoderToastOverlay(toast: Binding(get: { preferences.toast }, set: { preferences.toast = $0 }))
            }
        }
        #if DEBUG
        .task {
            guard !ModelPickerHarness.query.isEmpty else { return }
            query = ModelPickerHarness.query
        }
        #endif
    }

    private var header: some View {
        HStack(spacing: CoderMetrics.space8) {
            if typeSize.isAccessibilitySize {
                // Centred between Done and its hidden copy, the title had
                // room for "…" only; leading, it wraps beside Done.
                title.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // A hidden copy of Done on the leading side keeps the title
                // centred without letting large text run under the button.
                doneButton.hidden().accessibilityHidden(true)
                title
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
            }
            doneButton
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.top, 24)
    }

    private var title: some View {
        Text(DK.string("model.picker.title"))
            .coderTextStyle(.rowTitle, size: 17)
            .foregroundStyle(CoderColor.contentPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    private var doneButton: some View {
        Button(action: onDismiss) {
            Text(DK.string("model.picker.done"))
                .coderTextStyle(.rowTitle, size: 17)
                .foregroundStyle(CoderColor.contentInvert)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, CoderMetrics.space16)
                .frame(minHeight: 34)
                .background(CoderColor.contentPrimary, in: Capsule())
                .frame(minHeight: CoderMetrics.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func searchField(_ content: ModelPickerContent) -> some View {
        let prompt = content.searchPrompt
        return HStack(spacing: CoderMetrics.space8) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
            TextField(text: $query, prompt: Text(verbatim: prompt).foregroundStyle(CoderColor.contentSecondary)) {
                Text(verbatim: prompt)
            }
            .coderTextStyle(.body)
            .foregroundStyle(CoderColor.contentPrimary)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .focused($isSearchFocused)
            .onKeyPress(keys: [.upArrow, .downArrow, .return]) { press in
                guard press.modifiers.isEmpty, !content.isEmpty else { return .ignored }
                let rows = content.sections.flatMap(\.rows)
                let current = rows.firstIndex { $0.id == searchHighlight } ?? 0
                if press.key == .return {
                    onSelect(rows[current].optionID)
                } else {
                    let step = press.key == .downArrow ? 1 : -1
                    searchHighlight = rows[(current + step + rows.count) % rows.count].id
                }
                return .handled
            }
            .onChange(of: content.sections) {
                guard isSearchFocused else { return }
                if !content.sections.contains(where: { $0.rows.contains { $0.id == searchHighlight } }) {
                    searchHighlight = content.sections.first?.rows.first?.id
                }
            }
            .onChange(of: isSearchFocused) {
                searchHighlight = isSearchFocused ? content.sections.first?.rows.first?.id : nil
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: CoderMetrics.touchTarget)
        .background(CoderColor.surfaceTertiary, in: Capsule())
        .overlay {
            Capsule().strokeBorder(CoderColor.contentLink, lineWidth: 1.5).opacity(isSearchFocused ? 1 : 0)
        }
    }

    private func list(_ content: ModelPickerContent) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: CoderMetrics.space16) {
                    ForEach(content.sections) { section in
                        sectionView(section)
                    }
                    if let summary = content.matchSummary {
                        Text(verbatim: summary)
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .frame(maxWidth: .infinity)
                    }
                    // At accessibility sizes the tip would leave the list room
                    // for about one row, so it scrolls with the list instead.
                    if typeSize.isAccessibilitySize, onSelectEffort != nil, reasoningEffort != nil, !efforts.isEmpty {
                        EffortBlock.tip
                    }
                }
                .padding(.horizontal, CoderMetrics.space16)
                .padding(.vertical, CoderMetrics.space12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.immediately)
            .frame(
                minHeight: isSheet ? 0 : min(listHeight, CoderMetrics.touchTarget * 2),
                idealHeight: isSheet ? nil : min(listHeight, Self.maxPopoverListHeight),
                maxHeight: isSheet ? .infinity : min(listHeight, Self.maxPopoverListHeight)
            )
            .onChange(of: searchHighlight) {
                if let searchHighlight { proxy.scrollTo(searchHighlight) }
            }
            .onAppear {
                guard content.sections.first?.id != ModelPickerContent.favoritesSectionID,
                      let selectedID, !recentIDs.prefix(ModelPickerContent.recentLimit).contains(selectedID),
                      let row = content.sections.lazy.flatMap(\.rows).first(where: { $0.optionID == selectedID })
                else { return }
                proxy.scrollTo(row.id, anchor: .center)
            }
        }
    }

    private func sectionView(_ section: ModelPickerContent.Section) -> some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            if let title = section.title {
                Group {
                    if typeSize.isAccessibilitySize {
                        // One text at accessibility sizes, where beside the
                        // count the provider broke inside its name ("ANTHROP"
                        // over "IC"); the count never splits from it.
                        Text(verbatim: [title, section.count?.replacingOccurrences(of: " ", with: "\u{00A0}")].compactMap(\.self).joined(separator: "  "))
                    } else {
                        HStack {
                            Text(verbatim: title)
                            Spacer(minLength: CoderMetrics.space8)
                            if let count = section.count {
                                Text(verbatim: count)
                            }
                        }
                    }
                }
                .coderTextStyle(.label)
                .foregroundStyle(CoderColor.contentSecondary)
                .padding(.horizontal, CoderMetrics.space8)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                ForEach(Array(section.rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Rectangle().fill(CoderColor.surfaceQuaternary).frame(height: 1)
                    }
                    rowView(row)
                }
            }
            .background(CoderColor.surfaceTertiary, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(CoderColor.surfaceQuaternary))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    private func rowView(_ row: ModelPickerContent.Row) -> some View {
        let highlighted = isSearchFocused ? searchHighlight == row.id : focusedRow == row.id
        return HStack(spacing: 0) {
            selectionButton(row)
                .focused($focusedRow, equals: row.id)
            if let favorite = row.isFavorite, let preferences {
                let action = DK.string(favorite ? "model.picker.removeFavorite" : "model.picker.addFavorite")
                Button { preferences.toggleFavorite(row.optionID) } label: {
                    Image(systemName: favorite ? "star.fill" : "star")
                        .foregroundStyle(favorite ? CoderColor.contentPrimary : CoderColor.contentSecondary)
                        .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(highlighted ? KeyboardShortcut(.return, modifiers: .option) : nil)
                .hoverEffect(.highlight)
                .help(action)
                .accessibilityLabel(DK.format("model.picker.favoriteAction", action, row.title))
            }
        }
        .background(highlighted ? CoderColor.surfaceQuaternary : .clear)
        .id(row.id)
    }

    private func selectionButton(_ row: ModelPickerContent.Row) -> some View {
        let isSelected = row.optionID == selectedID
        let stacks = typeSize.isAccessibilitySize || (row.detail != nil && row.isFavorite != nil)
        return Button {
            onSelect(row.optionID)
        } label: {
            HStack(spacing: CoderMetrics.space12) {
                let layout = stacks
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: CoderMetrics.space12))
                layout {
                    // A long name wraps: truncated, names that share a
                    // long prefix (a provider's versioned IDs) read alike.
                    Text(verbatim: row.title)
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                    if !stacks {
                        Spacer(minLength: CoderMetrics.space8)
                    }
                    if let detail = row.detail {
                        Text(verbatim: detail)
                            .coderTextStyle(.meta, size: 13)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                            .layoutPriority(-1)
                    }
                }
                if stacks {
                    Spacer(minLength: 0)
                }
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(CoderColor.contentPrimary)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.leading, CoderMetrics.space16)
            .padding(.trailing, row.isFavorite == nil ? CoderMetrics.space16 : 0)
            .padding(.vertical, typeSize.isAccessibilitySize ? CoderMetrics.space8 : 6)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Effort, pinned under the model list (SPEC 7): a segmented control for
/// up to four values, a stepped slider beyond. The web uses a slider for
/// every count (`ModelSelector.tsx:334-393`).
public struct EffortBlock: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let modelName: String
    let efforts: [String]
    let value: String
    let showsTip: Bool
    let onChange: (String) -> Void

    public init(
        modelName: String,
        efforts: [String],
        value: String,
        showsTip: Bool = true,
        onChange: @escaping (String) -> Void
    ) {
        self.modelName = modelName
        self.efforts = efforts
        self.value = value
        self.showsTip = showsTip
        self.onChange = onChange
    }

    static var tip: some View {
        Text(DK.string("effort.tip"))
            .coderTextStyle(.caption)
            .foregroundStyle(CoderColor.contentSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    nonisolated public static func usesSlider(count: Int) -> Bool { count > 4 }

    /// The selected stop; an effort the model lacks shows the first stop,
    /// as the web does.
    nonisolated public static func index(of value: String, in efforts: [String]) -> Int {
        efforts.firstIndex(of: value) ?? 0
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: CoderMetrics.space8) {
                    effortTitle
                    Spacer(minLength: CoderMetrics.space8)
                    modelLabel.lineLimit(1)
                }
                VStack(alignment: .leading, spacing: 2) {
                    effortTitle
                    modelLabel.lineLimit(2)
                }
            }
            // Accessibility sizes cannot fit four segment labels in a row.
            if Self.usesSlider(count: efforts.count) || typeSize.isAccessibilitySize {
                slider
            } else {
                segments
            }
            if showsTip { Self.tip }
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.top, CoderMetrics.space12)
        .padding(.bottom, CoderMetrics.space16)
        .background(CoderColor.surfaceSecondary)
        .overlay(alignment: .top) { Rectangle().fill(CoderColor.surfaceQuaternary).frame(height: 1) }
        .sensoryFeedback(.selection, trigger: value)
    }

    private var effortTitle: some View {
        Text(DK.string("effort.title"))
            .coderTextStyle(.rowTitle, size: 17)
            .foregroundStyle(CoderColor.contentPrimary)
    }

    @ViewBuilder private var modelLabel: some View {
        if !modelName.isEmpty {
            Text(verbatim: DK.format("effort.forModel", modelName))
                .coderTextStyle(.label)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }

    private var segments: some View {
        HStack(spacing: 0) {
            ForEach(efforts, id: \.self) { effort in
                let isSelected = effort == value
                Button {
                    if !isSelected { onChange(effort) }
                } label: {
                    Text(verbatim: formatReasoningEffort(effort))
                        .coderTextStyle(.body)
                        .foregroundStyle(isSelected ? CoderColor.contentPrimary : CoderColor.contentSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(isSelected ? CoderColor.surfaceQuaternary : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(CoderColor.surfaceTertiary, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(DK.string("effort.slider"))
    }

    private var slider: some View {
        let index = Self.index(of: value, in: efforts)
        return HStack(spacing: 14) {
            Slider(
                value: Binding(
                    get: { Double(index) },
                    set: { newValue in
                        let next = efforts[min(max(Int(newValue.rounded()), 0), efforts.count - 1)]
                        if next != value { onChange(next) }
                    }
                ),
                in: 0...Double(max(efforts.count - 1, 1)),
                step: 1
            )
            .tint(CoderColor.contentPrimary)
            .accessibilityLabel(DK.string("effort.slider"))
            .accessibilityValue(Text(verbatim: formatReasoningEffort(efforts[index])))
            // Every label in one cell keeps the slot at the longest
            // label's width, so the slider does not resize while dragging.
            ZStack(alignment: .trailing) {
                ForEach(efforts.indices, id: \.self) { candidate in
                    Text(verbatim: formatReasoningEffort(efforts[candidate]))
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .opacity(candidate == index ? 1 : 0)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// Reads the trigger's place in its window. Left to itself the system can
/// open a tall popover on the short side of a list row and squeeze it under
/// the navigation bar, so the popover opens toward the larger side.
private final class SelectAnchorProbe: UIView {
    var openingEdge: Edge? {
        guard let window else { return nil }
        let frame = convert(bounds, to: window)
        let above = frame.minY - window.safeAreaInsets.top
        let below = window.bounds.height - window.safeAreaInsets.bottom - frame.maxY
        // The popover's edge that carries the arrow: `.top` opens below.
        return below >= above ? .top : .bottom
    }
}

private struct SelectAnchorProbeView: UIViewRepresentable {
    let probe: SelectAnchorProbe

    func makeUIView(context: Context) -> SelectAnchorProbe {
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ view: SelectAnchorProbe, context: Context) {}
}
