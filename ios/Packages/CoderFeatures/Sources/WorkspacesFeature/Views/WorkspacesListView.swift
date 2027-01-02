import CoderAPI
import CoderModels
import DesignKit
import QueryCache
import SwiftUI

/// Screen 19, the Workspaces tab root (docs/10, docs/08 section 1).
public struct WorkspacesListView: View {
    @Bindable var model: WorkspacesListModel
    let actions: WorkspaceActionsModel
    let onOpenWorkspace: (Workspace) -> Void
    /// Nil when the user may not use Agents.
    let onAttachToChat: ((Workspace) -> Void)?
    /// Opens a workspace's agent chat by its ID.
    let onOpenChat: ((String) -> Void)?
    /// Select mode; nil leaves it out.
    let batch: WorkspaceBatchModel?
    /// Creating a workspace; nil leaves it out.
    let templates: WorkspaceTemplatesModel?

    @State private var isCreating = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.shellLayout) private var layout
    @Environment(\.isShortCompact) private var isShortCompact
    @Environment(\.sharesBarRowWithStatusBar) private var sharesBarRowWithStatusBar
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.findInSidebar) private var findInSidebar
    @Environment(\.sidebarFocused) private var sidebarFocused
    @Environment(\.openWorkspaceWindow) private var openWorkspaceWindow
    @Environment(\.selectedWorkspaceID) private var selectedWorkspaceID
    @State private var focusedID: String?
    @FocusState private var listFocused: Bool
    @State private var searchText = ""
    @FocusState private var searchFocused: Bool

    public init(
        model: WorkspacesListModel,
        actions: WorkspaceActionsModel,
        onOpenWorkspace: @escaping (Workspace) -> Void,
        onAttachToChat: ((Workspace) -> Void)?,
        onOpenChat: ((String) -> Void)? = nil,
        batch: WorkspaceBatchModel? = nil,
        templates: WorkspaceTemplatesModel? = nil
    ) {
        self.templates = templates
        self.model = model
        self.actions = actions
        self.onOpenWorkspace = onOpenWorkspace
        self.onAttachToChat = onAttachToChat
        self.onOpenChat = onOpenChat
        self.batch = batch
    }

    /// The rows that keep their check. One that loses its template drops it.
    private var batchIDs: [String]? { model.workspaces?.filter(\.isTemplateAvailable).map(\.id) }

    private var isSelecting: Bool { batch?.isSelecting == true }

    private var canCreate: Bool { templates?.canCreate == true && !isSelecting }

    public var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.WorkspacesList")
#endif
        ScrollViewReader { proxy in
            TimelineView(.periodic(from: .now, by: 30)) { context in
                list(now: context.date)
                    .scrollTopFade()
                    .environment(\.editMode, .constant(isSelecting ? .active : .inactive))
                    // The app's white tint would hide the check in its filled circle.
                    .tint(isSelecting ? CoderColor.contentLink : nil)
            }
            .focusable(layout == .regular && !isSelecting)
            .focused($listFocused)
            .focusEffectDisabled(layout == .regular && !isSelecting)
            .onKeyPress(keys: [.upArrow, .downArrow, .return], action: navigate)
            .onChange(of: listFocused) { _, focused in
                if focused { focusList() } else { focusedID = nil }
            }
            .onChange(of: focusedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if layout == .regular {
                wideHeader
            }
        }
        .onChange(of: findInSidebar) { model.isSearchVisible = true; searchFocused = true }
        .onChange(of: sidebarFocused) { _, focused in
            if focused { focusList() } else { listFocused = false; searchFocused = false }
        }
        .placeListStyle()
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .pageHeaderTitle(isSelecting ? batch?.title ?? "" : L10n.string("list.title"), isInline: isSelecting)
        .toolbar { toolbar }
        // Select mode's actions take the tab bar's place.
        .toolbar(isSelecting && layout == .compact ? .hidden : .automatic, for: .tabBar)
        .safeAreaInset(edge: .bottom) {
            if let batch, isSelecting, !batchBarInToolbar {
                WorkspaceBatchBar(batch: batch)
                    .padding(.horizontal, CoderMetrics.space16)
                    .padding(.vertical, CoderMetrics.space8)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .padding(.horizontal, CoderMetrics.space12)
                    .padding(.bottom, CoderMetrics.space8)
            }
        }
        .workspaceBatchPresentations(batch)
        .onChange(of: model.query) { _, query in batch?.listChanged(query: query, ids: batchIDs) }
        .onChange(of: batchIDs) { _, ids in batch?.listChanged(query: model.query, ids: ids) }
        .onChange(of: model.workspaces?.map(\.id)) { _, ids in
            if listFocused, ids?.contains(where: { $0 == focusedID }) != true { focusList() }
        }
        .toolbar(layout == .regular ? .hidden : .automatic, for: .navigationBar)
        .refreshable { await model.refresh() }
        .task { await templates?.refresh() }
        .sheet(isPresented: $isCreating) {
            if let templates { CreateWorkspaceView(templates: templates, onCreated: onOpenWorkspace) }
        }
        .sheet(isPresented: $model.isFilterPresented) {
            WorkspaceFilterSheet(model: model)
        }
        .onAppear {
            model.start()
            searchText = model.filter.freeText
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.isOffline {
                OfflineLine(savedAt: model.workspaces == nil ? nil : model.shownConfirmedAt).offlineBannerLayout()
            }
        }
        .onChange(of: model.isOffline) { if !model.isOffline { model.retry() } }
        .onDisappear { model.stop() }
        .onChange(of: model.isSearchVisible) { _, visible in searchFocused = visible }
        .onChange(of: scenePhase) { old, new in
            if old == .background, new != .background { model.enterForeground() }
        }
        .environment(\.isStatusStale, model.isStale)
    }

    @ViewBuilder
    private var wideHeader: some View {
        if let batch, isSelecting {
            HStack {
                Spacer(minLength: 0)
                Button(L10n.string("batch.done"), action: batch.end)
                    .disabled(batch.isRunning)
                    .frame(minWidth: CoderMetrics.touchTarget, minHeight: CoderMetrics.touchTarget)
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
            }
            .padding(.horizontal, CoderMetrics.space16)
            .padding(.vertical, CoderMetrics.space8)
            .background(CoderColor.surfacePrimary)
        } else {
            SidebarTitleRow(
                L10n.string("list.title"),
                search: .init(label: L10n.string("list.search")) { withAnimation { model.isSearchVisible.toggle() } },
                filter: .init(label: L10n.string("list.filter"), isActive: model.hasFilter, value: model.query) {
                    model.isFilterPresented = true
                }
            )
        }
    }

    /// In the order on screen, for the arrow keys.
    private var shownWorkspaces: [Workspace] {
        WorkspacesListModel.inShownOrder(model.workspaces ?? [], isGrouped: isGrouped)
    }

    private func focusList() {
        guard layout == .regular, !isSelecting else { return }
        listFocused = true
        let rows = shownWorkspaces
        focusedID = rows.first { $0.id == selectedWorkspaceID }?.id ?? rows.first?.id
    }

    private func navigate(_ press: KeyPress) -> KeyPress.Result {
        guard listFocused, !isSelecting, press.modifiers.isDisjoint(with: [.command, .control, .option, .shift]),
              case let rows = shownWorkspaces, let index = rows.firstIndex(where: { $0.id == focusedID }) else { return .ignored }
        if press.key == .return {
            onOpenWorkspace(rows[index])
        } else {
            let next = index + (press.key == .downArrow ? 1 : -1)
            if rows.indices.contains(next) { focusedID = rows[next].id }
        }
        return .handled
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let batch, batch.isSelecting {
            // Regular puts the actions in the sidebar's glass bar.
            if layout == .compact { selectToolbar(batch) }
        } else {
            browseToolbar
        }
    }

    /// Select mode (compact): Select All, the count, Done, and the actions.
    @ToolbarContentBuilder
    private func selectToolbar(_ batch: WorkspaceBatchModel) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(L10n.string(batch.allSelected ? "batch.deselectAll" : "batch.selectAll"), action: batch.toggleSelectAll)
                .disabled(batch.isRunning || batch.checkableIDs.isEmpty)
        }
        ToolbarItem(placement: .principal) {
            Text(verbatim: batch.title)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityAddTraits(.isHeader)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button(L10n.string("batch.done"), action: batch.end)
                .disabled(batch.isRunning)
        }
        if batchBarInToolbar {
            ToolbarItem(placement: .bottomBar) {
                WorkspaceBatchBar(batch: batch)
            }
        }
    }

    /// Compact select mode puts its actions in the bottom toolbar, except at
    /// accessibility sizes: the toolbar keeps its items at the standard
    /// sizes, so the labels stayed tiny and cut off and the progress text
    /// ran three tiny lines. There they float in the glass bar the regular
    /// sidebar uses, at the reader's size.
    private var batchBarInToolbar: Bool {
        layout == .compact && !dynamicTypeSize.isAccessibilitySize
    }

    @ToolbarContentBuilder
    private var browseToolbar: some ToolbarContent {
        PageHeader(
            title: L10n.string("list.title"),
            search: .init(label: L10n.string("list.search")) { withAnimation { model.isSearchVisible.toggle() } },
            filter: .init(label: L10n.string("list.filter"), isActive: model.hasFilter, value: model.query) {
                model.isFilterPresented = true
            }
        )
    }

    @ViewBuilder
    private func list(now: Date) -> some View {
        List(selection: selectionBinding) {
            if let batch, isSelecting, layout == .regular {
                Section {
                    StackingRow(fills: true, spacerMinLength: CoderMetrics.space8, stackedSpacing: CoderMetrics.space4) {
                        Text(verbatim: batch.title)
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                            .accessibilityAddTraits(.isHeader)
                    } trailing: {
                        Button(L10n.string(batch.allSelected ? "batch.deselectAll" : "batch.selectAll"), action: batch.toggleSelectAll)
                            .buttonStyle(.plain)
                            .coderTextStyle(.callout)
                            .foregroundStyle(CoderColor.contentLink)
                            .disabled(batch.isRunning || batch.checkableIDs.isEmpty)
                    }
                    .flatListItem()
                    .selectionDisabled()
                }
            }
            if let batch, isSelecting, let summary = batch.summary {
                Section {
                    WorkspaceBatchSummaryBanner(batch: batch, summary: summary)
                        .flatListItem()
                        .selectionDisabled()
                }
            }
            if layout == .compact || showsSearch || !isGrouped {
                Section {
                    if showsSearch {
                        searchField
                            .flatListItem()
                            .selectionDisabled()
                    }
                    if !isGrouped {
                        WorkspaceSegmentBar(model: model)
                            .flatListItem()
                            .selectionDisabled()
                    }
                    if let message = model.queryValidationMessage {
                        Text(verbatim: message)
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.destructive)
                            .flatListItem()
                            .selectionDisabled()
                    }
                }
            }

            let state = model.listState
            if let workspaces = model.workspaces {
                if workspaces.isEmpty {
                    Section { emptyView.flatListItem().selectionDisabled() }
                } else if isGrouped {
                    ForEach(WorkspacesListModel.groups(workspaces), id: \.segment) { group in
                        Section {
                            rows(group.workspaces, now: now)
                        } header: {
                            ListHeading(WorkspaceSegmentBar.label(group.segment))
                        }
                    }
                } else {
                    Section { rows(workspaces, now: now) }
                }
                if !model.isOffline, state.hasNextPage || state.fetchStatus == .fetchingNextPage {
                    Section {
                        LoadMoreSentinel(
                            hasNextPage: state.hasNextPage,
                            isFetchingNextPage: state.fetchStatus == .fetchingNextPage,
                            lastFetchFailed: state.status == .error,
                            onLoadMore: model.loadMore
                        )
                        .flatListItem()
                        .selectionDisabled()
                    }
                }
                if model.isOffline, state.hasNextPage {
                    Section {
                        Text(L10n.string("offline.more"))
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .flatListItem()
                            .selectionDisabled()
                    }
                }
            } else if model.isOffline {
                Section {
                    WorkspacesNeedConnectionView(onRetry: model.retry)
                        .flatListItem()
                        .selectionDisabled()
                }
            } else if state.status == .error, model.queryValidationMessage == nil {
                Section {
                    WorkspaceLoadErrorView(error: state.error, onRetry: model.retry)
                        .flatListItem()
                        .selectionDisabled()
                }
            } else if state.status != .error {
                Section {
                    ForEach(0..<6, id: \.self) { _ in
                        FlatRowPlaceholder(markSize: RowTile.size).selectionDisabled()
                    }
                }
            }
        }
    }

    /// The groups by state. A status from the filter sheet and Select mode
    /// bring the chips back (DECISIONS O19).
    private var isGrouped: Bool { !isSelecting && model.filter.status == nil }

    private var showsSearch: Bool { model.isSearchVisible || !model.filter.freeText.isEmpty }

    private func rows(_ workspaces: [Workspace], now: Date) -> some View {
        ForEach(workspaces) { workspace in
            if let batch, isSelecting {
                selectableRow(workspace, batch: batch, now: now)
            } else {
                row(workspace, now: now)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: CoderMetrics.space4) {
            PageSearchField(
                L10n.string("list.search.placeholder"), clearLabel: L10n.string("list.search.clear"), text: $searchText,
                isFocused: $searchFocused, onSubmit: { model.setSearchText(searchText) },
                onClear: { searchText = ""; model.setSearchText("") }
            )
            .onChange(of: searchText) { _, text in model.typeSearchText(text) }
            if let batch, !isSelecting, !model.isOffline {
                Button {
                    searchFocused = false
                    batch.begin()
                } label: {
                    Image(systemName: "checklist")
                        .foregroundStyle(CoderColor.contentPrimary)
                        .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.string("batch.select.accessibility"))
            }
        }
        .padding(.top, CoderMetrics.space8)
    }

    @ViewBuilder
    private var emptyView: some View {
        if model.query != WorkspaceFilterQuery.fallback {
            // `WorkspacesEmpty.tsx:31-40`.
            VStack(spacing: CoderMetrics.space12) {
                Text(L10n.string("empty.filtered"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .multilineTextAlignment(.center)
                Button(L10n.string("empty.reset")) {
                    searchText = ""
                    model.resetFilter()
                }
                .secondaryActionStyle()
                .controlSize(.regular)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, CoderMetrics.space24)
        } else {
            // `WorkspacesEmpty.tsx:44-90`.
            VStack(spacing: CoderMetrics.space12) {
                Text(L10n.string(templates?.isDenied == true ? "empty.denied.title" : "empty.title"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                Text(L10n.string(emptyMessage))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .multilineTextAlignment(.center)
                if canCreate {
                    Button { isCreating = true } label: {
                        Label(L10n.string("create.title"), systemImage: "plus")
                    }
                    .secondaryActionStyle()
                    .controlSize(.regular)
                } else if templates?.isDenied != true {
                    Button {
                        openURL(actions.deploymentURL.appending(path: "templates"))
                    } label: {
                        Label(L10n.string("empty.openDashboard"), systemImage: "arrow.up.right.square")
                    }
                    .secondaryActionStyle()
                    .controlSize(.regular)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, CoderMetrics.space24)
        }
    }

    private var emptyMessage: String {
        if templates?.isDenied == true { return "empty.denied.message" }
        return templates?.templates?.isEmpty == true ? "empty.noTemplates" : "empty.message"
    }

    @ViewBuilder
    private func row(_ workspace: Workspace, now: Date) -> some View {
        if workspace.isTemplateAvailable {
            rowWithActions(workspace, now: now)
        } else {
            plainRow(workspace, now: now)
        }
    }

    private func plainRow(_ workspace: Workspace, now: Date) -> some View {
        let chatID = model.chatsByWorkspace[workspace.id]
        // The web's "Agent" badge is a link of its own to the chat
        // (`WorkspacesTable.tsx:243-254`).
        let openChat: (() -> Void)? = if let chatID, let onOpenChat { { onOpenChat(chatID) } } else { nil }
        let selected = layout == .regular && workspace.id == selectedWorkspaceID
        let inline = isShortCompact && workspace.isTemplateAvailable ? actions.inlineAction(for: workspace) : nil
        return HStack(spacing: 0) {
            Button {
                if layout == .regular {
                    listFocused = true
                    focusedID = workspace.id
                }
                onOpenWorkspace(workspace)
            } label: {
                WorkspaceRowView(
                    workspace: workspace,
                    isBusy: !model.isOffline && (actions.sequences[workspace.id] != nil || actions.inFlight[workspace.id] != nil),
                    now: now
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(FlatRowButtonStyle())
            // docs/11: the Duo closed row has room for the primary action.
            if let inline, let command = inline.command {
                rowButton(inline.label, systemImage: command == .cancel ? "xmark" : command.systemImage) {
                    actions.perform(command, on: workspace, surface: .list)
                }
            }
            if let openChat {
                rowButton(L10n.format("row.openChat", workspace.name), systemImage: "bubble.left.and.bubble.right", action: openChat)
            }
        }
        .hoverEffect(.highlight)
        .overlay {
            if listFocused && focusedID == workspace.id {
                RoundedRectangle(cornerRadius: CoderMetrics.tileRadius)
                    .strokeBorder(CoderColor.contentLink, lineWidth: 2)
                    .padding(-6)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .flatRow(isSelected: selected)
    }

    /// 36 with its border at the edge of the row, and 44 to touch.
    private func rowButton(_ label: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14))
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(width: 36, height: 36)
                .overlay(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius, style: .continuous).strokeBorder(CoderColor.border))
                .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: label))
        .padding(.vertical, -2)
        .padding(.trailing, -4)
        .padding(.leading, CoderMetrics.space8)
    }

    private func rowWithActions(_ workspace: Workspace, now: Date) -> some View {
        plainRow(workspace, now: now)
            .accessibilityActions {
                if let batch, !model.isOffline {
                    Button(L10n.string("batch.select")) { batch.begin(selecting: workspace.id) }
                }
            }
            .contextMenu {
                if let openWorkspaceWindow {
                    Button { openWorkspaceWindow(workspace.id) } label: {
                        Label(L10n.string("menu.newWindow"), systemImage: "macwindow.badge.plus")
                    }
                }
                if let batch, !model.isOffline {
                    Button { batch.begin(selecting: workspace.id) } label: {
                        Label(L10n.string("batch.select"), systemImage: "checkmark.circle")
                    }
                    Divider()
                }
                WorkspaceActionsMenuContent(
                    workspace: workspace,
                    surface: .list,
                    actions: actions,
                    onAttachToChat: onAttachToChat.map { attach in { attach(workspace) } }
                )
            } preview: {
                WorkspaceRowView(workspace: workspace, isBusy: false, now: now)
                    .padding(.horizontal, CoderMetrics.listMargin)
                    .padding(.vertical, CoderMetrics.space12)
                    .frame(width: 360)
                    .background(CoderColor.surfaceSecondary)
            }
            .modifier(WorkspaceSwipeActions(workspace: workspace, actions: actions))
    }

    /// The checks the list shows; outside Select mode none.
    private var selectionBinding: Binding<Set<String>> {
        guard let batch, batch.isSelecting else { return .constant([]) }
        return Binding { batch.selection } set: { batch.setSelection($0) }
    }

    /// A row in Select mode: a tap checks it, so it has no button, inline
    /// action, swipe or menu; the last run's result shows under it.
    private func selectableRow(_ workspace: Workspace, batch: WorkspaceBatchModel, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WorkspaceRowView(
                workspace: workspace,
                isBusy: actions.sequences[workspace.id] != nil || actions.inFlight[workspace.id] != nil,
                now: now
            )
            if let outcome = batch.outcomes[workspace.id] {
                WorkspaceBatchOutcomeLine(outcome: outcome)
            }
        }
        .hoverEffect(.highlight)
        .flatRow()
        .selectionDisabled(!WorkspaceBatchEligibility.canCheck(workspace))
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Why a workspace whose template the user cannot see does not open
    /// (`WorkspacesTable.tsx`, DECISIONS P76).
    public func workspaceTemplateUnavailableAlert(isPresented: Binding<Bool>) -> some View {
        alert(L10n.string("templateUnavailable.title"), isPresented: isPresented) {
        } message: {
            Text(L10n.string("templateUnavailable.message"))
        }
    }
}

/// The device-only status shortcut: All, Running, Stopped, Failed with
/// counts (docs/10 screen 19).
struct WorkspaceSegmentBar: View {
    let model: WorkspacesListModel
    @Environment(\.shellLayout) private var layout
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            // Four equal segments truncate every label here: the chips
            // keep their full width and scroll, the selected one in view.
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) { segments(fill: false) }
                        .padding(3)
                        .background(Capsule().fill(CoderColor.surfaceTertiary))
                }
                .onAppear { proxy.scrollTo(model.segment) }
                .onChange(of: model.segment) { _, segment in withAnimation { proxy.scrollTo(segment) } }
            }
            .padding(.top, CoderMetrics.space8)
        } else {
            HStack(spacing: 2) { segments(fill: true) }
                .padding(3)
                .background(Capsule().fill(CoderColor.surfaceTertiary))
                .padding(.top, CoderMetrics.space8)
        }
    }

    private func segments(fill: Bool) -> some View {
        ForEach(WorkspacesListModel.Segment.allCases, id: \.self) { segment in
            let isOn = segment == model.segment
            Button { model.selectSegment(segment) } label: {
                HStack(spacing: 4) {
                    Text(Self.label(segment))
                    if let count = model.count(for: segment) {
                        Text(count, format: .number)
                    }
                }
                .coderTextStyle(.rowTitle, size: 14)
                .lineLimit(1)
                .minimumScaleFactor(fill ? 0.8 : 1)
                .foregroundStyle(isOn ? CoderColor.contentInvert : CoderColor.contentSecondary)
                .padding(.horizontal, fill ? 0 : CoderMetrics.space16)
                .frame(maxWidth: fill ? .infinity : nil, minHeight: 36)
                .fixedSize(horizontal: !fill, vertical: false)
                .background(Capsule().fill(isOn ? CoderColor.surfaceInvertPrimary : Color.clear))
                .frame(minHeight: layout == .regular ? CoderMetrics.touchTarget : 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .id(segment)
        }
    }

    static func label(_ segment: WorkspacesListModel.Segment) -> String {
        switch segment {
        case .all: L10n.string("segment.all")
        case .running: L10n.string("status.running")
        case .stopped: L10n.string("status.stopped")
        case .failed: L10n.string("status.failed")
        }
    }
}

/// One workspace (DECISIONS O19): its template's tile, the name, and a line
/// with the status, the last use and what to know about it.
struct WorkspaceRowView: View {
    let workspace: Workspace
    let isBusy: Bool
    let now: Date
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isStatusStale) private var isStatusStale

    var body: some View {
        let status = WorkspaceStatusDisplay(workspace)
        let template = templateDisplayName(workspace)
        HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: CoderMetrics.space12) {
            RowTile(letters: String((template.isEmpty ? workspace.name : template).prefix(2)), icon: workspace.templateIcon)
            VStack(alignment: .leading, spacing: 2) {
                name
                line(status)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken(status)))
    }

    private var name: some View {
        HStack(alignment: .firstTextBaseline, spacing: CoderMetrics.space4) {
            Text(verbatim: workspace.name)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(1, atAccessibilitySizes: nil)
            if workspace.favorite {
                Image(systemName: "star").font(.caption).foregroundStyle(CoderColor.contentSecondary)
            }
            if !workspace.isTemplateAvailable {
                Image(systemName: "exclamationmark.triangle").font(.caption).foregroundStyle(CoderColor.warning)
            }
        }
    }

    /// Each part ends with its dot, so no line starts with one.
    private func line(_ status: WorkspaceStatusDisplay) -> some View {
        let age = workspaceRowAge(workspace, now: now)
        let note = WorkspaceRowNote(workspace)
        return RowDetails(spacing: CoderMetrics.space4) {
            HStack(spacing: 6) {
                mark(status)
                HStack(spacing: CoderMetrics.space4) {
                    Text(verbatim: status.label).fontWeight(.medium).foregroundStyle(status.variant.textColor)
                    if age != nil || note != nil { Text(verbatim: "·") }
                }
            }
            if let age { Text(verbatim: note == nil ? age : age + " ·") }
            switch note {
            case .dormancy(let badge): Text(verbatim: badge.label).rowDetailRank(.text)
            case .outdated:
                // The word leaves before it is cut, and its sign stays.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: CoderMetrics.space4) {
                        Text(verbatim: L10n.string("row.outdated"))
                        outdatedSign
                    }
                    outdatedSign
                }
                .rowDetailRank(.text)
            case nil: EmptyView()
            }
        }
    }

    private var outdatedSign: some View {
        Image(systemName: "exclamationmark.circle").imageScale(.small)
    }

    private func mark(_ status: WorkspaceStatusDisplay) -> some View {
        ZStack {
            Circle().fill(status.variant.fillColor)
            if showsSpinner {
                WorkingSpinner(color: status.variant.textColor, size: 11)
            } else {
                Circle().fill(status.variant.dotColor).frame(width: 8, height: 8)
            }
        }
        .frame(width: 16, height: 16)
    }

    /// Starting has a dot without motion.
    private var showsSpinner: Bool {
        guard !isStatusStale else { return false }
        return switch workspace.latestBuild.status {
        case .stopping, .deleting, .canceling: true
        case .starting, .pending: false
        default: isBusy
        }
    }

    /// Also what the row does not show: the template and a build's error.
    private func spoken(_ status: WorkspaceStatusDisplay) -> String {
        let template = templateDisplayName(workspace)
        let used = lastUsedText(workspace.lastUsedAt.date, now: now)
        var parts = [workspace.name]
        if workspace.favorite { parts.append(L10n.string("row.favorite")) }
        parts.append(status.label)
        if used == L10n.string("lastUsed.never") {
            parts.append(L10n.format("row.subtitle.never", template))
        } else {
            parts.append(L10n.format("row.subtitle", template, used.lowercased(with: .current)))
        }
        if workspace.latestBuild.status == .failed, let error = workspace.latestBuild.job.error, !error.isEmpty { parts.append(error) }
        switch WorkspaceRowNote(workspace) {
        case .dormancy(let badge): parts.append(badge.label)
        case .outdated: parts.append(L10n.string("row.outdated"))
        case nil: break
        }
        if !workspace.isTemplateAvailable { parts.append(L10n.string("templateUnavailable.title")) }
        return parts.joined(separator: ", ")
    }
}

struct WorkspaceLoadErrorView: View {
    let error: (any Error)?
    let onRetry: () -> Void

    var body: some View {
        let apiError = error as? APIError
        RetryNotice(title: apiError?.message ?? L10n.string("error.fallback"), detail: apiError?.detail, retryTitle: L10n.string("error.retry"), onRetry: onRetry)
    }
}

private struct WorkspacesNeedConnectionView: View {
    let onRetry: () -> Void

    var body: some View {
        RetryNotice(title: L10n.string("offline.list"), retryTitle: L10n.string("error.retry"), onRetry: onRetry)
    }
}
