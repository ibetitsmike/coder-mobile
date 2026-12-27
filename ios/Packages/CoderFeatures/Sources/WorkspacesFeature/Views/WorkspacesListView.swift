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
    @Environment(\.accountBadge) private var accountBadge
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.findInSidebar) private var findInSidebar
    @Environment(\.sidebarFocused) private var sidebarFocused
    @Environment(\.openWorkspaceWindow) private var openWorkspaceWindow
    @Environment(\.selectedWorkspaceID) private var selectedWorkspaceID
    @State private var focusedID: String?
    @FocusState private var listFocused: Bool
    @State private var searchText = ""
    @State private var width: CGFloat = 0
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

    /// Select's place in the compact bar: not where the status bar shares
    /// the row (Duo closed), which has room for Search and Filter only.
    private var barHasSelect: Bool {
        batch != nil && !model.isOffline && !(isShortCompact && sharesBarRowWithStatusBar)
    }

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
                WorkspaceSidebarHeader(
                    model: model, batch: batch, onCreate: canCreate ? { isCreating = true } : nil, searchText: $searchText,
                    searchFocus: $searchFocused, focusList: focusList
                )
            }
        }
        .onChange(of: findInSidebar) { searchFocused = true }
        .onChange(of: sidebarFocused) { _, focused in
            if focused { focusList() } else { listFocused = false; searchFocused = false }
        }
        .listStyle(.insetGrouped)
        .paneListMargins()
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .navigationTitle(isSelecting ? batch?.title ?? "" : L10n.string("list.title"))
        // docs/11: short screens start collapsed to save height, except
        // where the bar row has no room for the title (Duo closed).
        .navigationBarTitleDisplayMode(isSelecting || (isShortCompact && !sharesBarRowWithStatusBar) ? .inline : .large)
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

    private func focusList() {
        guard layout == .regular, !isSelecting else { return }
        listFocused = true
        let rows = model.workspaces ?? []
        focusedID = rows.first { $0.id == selectedWorkspaceID }?.id ?? rows.first?.id
    }

    private func navigate(_ press: KeyPress) -> KeyPress.Result {
        guard listFocused, !isSelecting, press.modifiers.isDisjoint(with: [.command, .control, .option, .shift]),
              let rows = model.workspaces, let index = rows.firstIndex(where: { $0.id == focusedID }) else { return .ignored }
        if press.key == .return {
            onOpenWorkspace(rows[index])
        } else {
            let next = index + (press.key == .downArrow ? 1 : -1)
            if rows.indices.contains(next) { focusedID = rows[next].id }
        }
        return .handled
    }

    /// The query label's width, or nil to leave it out. It truncates before
    /// the bar runs out of room, since the bar would otherwise fold its
    /// buttons into an overflow menu: they need about 200 pt beside the
    /// label, and the account button its avatar and badge. Where even a
    /// short query would not fit, or at accessibility sizes where it would
    /// show only its first letters, the label goes; Filter carries the query.
    static func queryLabelWidth(barWidth: CGFloat, hasBadge: Bool, hasSelect: Bool, isAccessibilitySize: Bool = false) -> CGFloat? {
        guard !isAccessibilitySize else { return nil }
        let account: CGFloat = hasBadge ? 124 : 60
        let select: CGFloat = hasSelect ? 56 : 0
        let room = barWidth - 200 - account - select
        return room >= 64 ? min(220, room) : nil
    }

    private var queryLabelWidth: CGFloat? {
        Self.queryLabelWidth(
            barWidth: width, hasBadge: accountBadge != nil, hasSelect: barHasSelect, isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
        )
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
        if isShortCompact {
            // The title moves to the leading edge beside the query (screen 27).
            ToolbarItem(placement: .principal) {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            }
        }
        ToolbarItem(placement: .topBarLeading) {
            AccountButton(detail: isShortCompact ? .avatar : .badge)
        }
        .sharedBackgroundVisibility(.visible)
        // Where the status bar shares the bar row (Duo closed), the row has
        // room for the avatar, Search and Filter only. Beside the title they
        // fall into the system overflow button, whose menu opens empty, so
        // the large title names the page there instead.
        if !(isShortCompact && sharesBarRowWithStatusBar) && (isShortCompact || queryLabelWidth != nil) {
            ToolbarItem(placement: .topBarLeading) {
                if isShortCompact {
                    // The short bar has room for the title but not the query;
                    // Filter shows it.
                    Text(L10n.string("list.title"))
                        .coderTextStyle(.rowTitle, size: 24)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .lineLimit(1)
                        .fixedSize()
                } else {
                    // The active query in the web's syntax; it opens the filter.
                    Button { model.isFilterPresented = true } label: {
                        Text(verbatim: model.query.isEmpty ? L10n.string("list.query.empty") : model.query)
                            .coderTextStyle(.code, size: 14)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .lineLimit(1)
                            .frame(maxWidth: queryLabelWidth ?? 0, alignment: .leading)
                    }
                    .accessibilityLabel(L10n.format("list.query.accessibility", model.query))
                }
            }
            .sharedBackgroundVisibility(.hidden)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                withAnimation { model.isSearchVisible.toggle() }
            } label: {
                Label(L10n.string("list.search"), systemImage: "magnifyingglass")
                    .foregroundStyle(CoderColor.contentPrimary)
            }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            Button { model.isFilterPresented = true } label: {
                Label(L10n.string("list.filter"), systemImage: "line.3.horizontal.decrease")
                    .foregroundStyle(CoderColor.contentPrimary)
            }
            .accessibilityValue(Text(verbatim: model.query))
        }
        if barHasSelect, let batch {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Button { batch.begin() } label: {
                    Label(L10n.string("batch.select"), systemImage: "checklist")
                        .foregroundStyle(CoderColor.contentPrimary)
                }
                .accessibilityLabel(Text(L10n.string("batch.select.accessibility")))
            }
        }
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
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                    .listRowBackground(Color.clear)
                    .selectionDisabled()
                }
            }
            if let batch, isSelecting, let summary = batch.summary {
                Section {
                    WorkspaceBatchSummaryBanner(batch: batch, summary: summary)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .selectionDisabled()
                }
            }
            if layout == .compact {
                Section {
                    if model.isSearchVisible || !model.filter.freeText.isEmpty {
                        searchField
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .selectionDisabled()
                    }
                    WorkspaceSegmentBar(model: model)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .selectionDisabled()
                    if let message = model.queryValidationMessage {
                        Text(verbatim: message)
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.destructive)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .selectionDisabled()
                    }
                }
                .listSectionSpacing(CoderMetrics.space8)
            }

            let state = model.listState
            if let workspaces = model.workspaces {
                if workspaces.isEmpty {
                    Section { emptyView.listRowBackground(Color.clear).selectionDisabled() }
                } else {
                    Section {
                        ForEach(workspaces) { workspace in
                            if let batch, isSelecting {
                                selectableRow(workspace, batch: batch, now: now)
                            } else {
                                row(workspace, now: now)
                            }
                        }
                    }
                }
                if !model.isOffline, state.hasNextPage || state.fetchStatus == .fetchingNextPage {
                    Section {
                        LoadMoreSentinel(
                            hasNextPage: state.hasNextPage,
                            isFetchingNextPage: state.fetchStatus == .fetchingNextPage,
                            lastFetchFailed: state.status == .error,
                            onLoadMore: model.loadMore
                        )
                        .listRowBackground(Color.clear)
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
                            .listRowBackground(Color.clear)
                            .selectionDisabled()
                    }
                }
            } else if model.isOffline {
                Section {
                    WorkspacesNeedConnectionView(onRetry: model.retry)
                        .listRowBackground(Color.clear)
                        .selectionDisabled()
                }
            } else if state.status == .error, model.queryValidationMessage == nil {
                Section {
                    WorkspaceLoadErrorView(error: state.error, onRetry: model.retry)
                        .listRowBackground(Color.clear)
                        .selectionDisabled()
                }
            } else if state.status != .error {
                Section {
                    ForEach(0..<6, id: \.self) { _ in
                        WorkspaceRowPlaceholder().surfaceListRow().selectionDisabled()
                    }
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: CoderMetrics.space8) {
            Image(systemName: "magnifyingglass").foregroundStyle(CoderColor.contentSecondary)
            TextField(L10n.string("list.search.placeholder"), text: $searchText)
                .coderTextStyle(.body)
                .foregroundStyle(CoderColor.contentPrimary)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { model.setSearchText(searchText) }
                .onChange(of: searchText) { _, text in model.typeSearchText(text) }
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    model.setSearchText("")
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(CoderColor.contentSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.string("list.search.clear"))
            }
        }
        .padding(.horizontal, CoderMetrics.space12)
        .frame(minHeight: CoderMetrics.touchTarget)
        .background(Capsule().fill(CoderColor.surfaceTertiary))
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
        return HStack(spacing: CoderMetrics.space12) {
            Button {
                if layout == .regular {
                    listFocused = true
                    focusedID = workspace.id
                }
                onOpenWorkspace(workspace)
            } label: {
                WorkspaceRowView(
                    workspace: workspace,
                    hasChat: chatID != nil,
                    isBusy: !model.isOffline && (actions.sequences[workspace.id] != nil || actions.inFlight[workspace.id] != nil),
                    now: now,
                    onOpenChat: openChat
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityActions {
                if let openChat {
                    Button(L10n.format("row.viewAgentChat", workspace.name), action: openChat)
                }
            }
            // docs/11: the Duo closed row has room for the primary action.
            if isShortCompact, workspace.isTemplateAvailable, let item = actions.inlineAction(for: workspace), let command = item.command {
                Button { actions.perform(command, on: workspace, surface: .list) } label: {
                    Image(systemName: command == .cancel ? "xmark" : command.systemImage)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(CoderColor.contentPrimary)
                        .frame(width: 36, height: 36)
                        .overlay(Circle().strokeBorder(CoderColor.border))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: item.label))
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
        .surfaceListRow(background: selected ? CoderColor.surfaceQuaternary : CoderColor.surfaceSecondary)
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
                WorkspaceRowView(workspace: workspace, hasChat: model.chatsByWorkspace[workspace.id] != nil, isBusy: false, now: now)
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
                hasChat: model.chatsByWorkspace[workspace.id] != nil,
                isBusy: actions.sequences[workspace.id] != nil || actions.inFlight[workspace.id] != nil,
                now: now
            )
            if let outcome = batch.outcomes[workspace.id] {
                WorkspaceBatchOutcomeLine(outcome: outcome)
            }
        }
        .hoverEffect(.highlight)
        .surfaceListRow()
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

/// One workspace row (docs/10 screen 19 row anatomy).
struct WorkspaceRowView: View {
    let workspace: Workspace
    let hasChat: Bool
    let isBusy: Bool
    let now: Date
    /// Set when the agent chat line opens the chat.
    var onOpenChat: (() -> Void)? = nil
    @Environment(\.shellLayout) private var layout
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let status = WorkspaceStatusDisplay(workspace)
        if dynamicTypeSize.isAccessibilitySize {
            stacked(status)
        } else {
            columns(status)
        }
    }

    /// At accessibility sizes the pill took the row and the name shrank to
    /// one letter: the name wraps on its own line, the status under it.
    private func stacked(_ status: WorkspaceStatusDisplay) -> some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            HStack(alignment: .top, spacing: CoderMetrics.space12) {
                LetterTile(templateDisplayName(workspace))
                Text(verbatim: workspace.name)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                templateWarning
            }
            SeparatedText(subtitle)
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
                .fixedSize(horizontal: false, vertical: true)
            statusLine(status)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, CoderMetrics.space4)
        .accessibilityElement(children: .combine)
    }

    private func columns(_ status: WorkspaceStatusDisplay) -> some View {
        HStack(alignment: layout == .regular ? .top : .center, spacing: CoderMetrics.space12) {
            LetterTile(templateDisplayName(workspace))
            if layout == .regular {
                lines(status)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    name
                    subtitleText
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: CoderMetrics.space4) {
                    badge(status)
                    secondaryText
                }
            }
        }
        .padding(.vertical, CoderMetrics.space4)
        .accessibilityElement(children: .combine)
    }

    private func lines(_ status: WorkspaceStatusDisplay) -> some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space4) {
            name.fixedSize(horizontal: false, vertical: true)
            subtitleText.fixedSize(horizontal: false, vertical: true)
            statusLine(status)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statusLine(_ status: WorkspaceStatusDisplay) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: CoderMetrics.space8) {
                badge(status)
                secondaryText.fixedSize()
            }
            VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                badge(status)
                secondaryText
            }
        }
    }

    private var name: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: workspace.name)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(layout == .regular ? nil : 1)
            templateWarning
        }
    }

    @ViewBuilder
    private var templateWarning: some View {
        if !workspace.isTemplateAvailable {
            Image(systemName: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(CoderColor.warning)
                .accessibilityLabel(L10n.string("templateUnavailable.title"))
        }
    }

    private var subtitleText: some View {
        Text(verbatim: subtitle)
            .coderTextStyle(.caption)
            .foregroundStyle(CoderColor.contentSecondary)
            .lineLimit(layout == .regular ? nil : 1)
    }

    private func badge(_ status: WorkspaceStatusDisplay) -> some View {
        HStack(spacing: 6) {
            if isBusy { ProgressView().controlSize(.mini) }
            WorkspaceStatusBadge(label: status.label, variant: status.variant, mark: status.mark)
        }
        .fixedSize()
    }

    @ViewBuilder private var secondaryText: some View {
        if let secondary {
            if secondary.isAgentChat, let onOpenChat {
                Button(action: onOpenChat) {
                    Text(verbatim: secondary.text)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentLink)
                        .lineLimit(layout == .regular ? nil : 1)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
            } else {
                Text(verbatim: secondary.text)
                    .coderTextStyle(.caption)
                    .foregroundStyle(secondary.color)
                    .lineLimit(layout == .regular ? nil : 1)
            }
        }
    }

    private var subtitle: String {
        let template = templateDisplayName(workspace)
        let used = lastUsedText(workspace.lastUsedAt.date, now: now)
        if used == L10n.string("lastUsed.never") { return L10n.format("row.subtitle.never", template) }
        return L10n.format("row.subtitle", template, used.lowercased(with: .current))
    }

    /// "Outdated", the dormancy badge or the agent chat line.
    private var secondary: (text: String, color: Color, isAgentChat: Bool)? {
        if let dormancy = DormancyBadge(workspace) { return (dormancy.label, CoderColor.warning, false) }
        if workspace.outdated { return (L10n.string("row.outdated"), CoderColor.contentLink, false) }
        if hasChat { return (L10n.string("row.agentChat"), CoderColor.contentSecondary, true) }
        return nil
    }
}

struct WorkspaceRowPlaceholder: View {
    var body: some View {
        HStack(spacing: CoderMetrics.space12) {
            RoundedRectangle(cornerRadius: CoderMetrics.tileRadius).fill(CoderColor.surfaceTertiary)
                .frame(width: CoderMetrics.tileSize, height: CoderMetrics.tileSize)
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(CoderColor.surfaceTertiary).frame(width: 140, height: 12)
                Capsule().fill(CoderColor.surfaceTertiary).frame(width: 200, height: 10)
            }
            Spacer()
        }
        .redacted(reason: .placeholder)
        .accessibilityHidden(true)
    }
}

struct WorkspaceLoadErrorView: View {
    let error: (any Error)?
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space12) {
            let apiError = error as? APIError
            Text(apiError?.message ?? L10n.string("error.fallback"))
                .coderTextStyle(.rowTitle, size: 15)
                .foregroundStyle(CoderColor.contentPrimary)
            if let detail = apiError?.detail {
                Text(verbatim: detail)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            Button(L10n.string("error.retry"), action: onRetry)
                .secondaryActionStyle()
                .controlSize(.regular)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WorkspacesNeedConnectionView: View {
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space12) {
            Text(L10n.string("offline.list"))
                .coderTextStyle(.rowTitle, size: 15)
                .foregroundStyle(CoderColor.contentPrimary)
            Button(L10n.string("error.retry"), action: onRetry)
                .secondaryActionStyle()
                .controlSize(.regular)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
