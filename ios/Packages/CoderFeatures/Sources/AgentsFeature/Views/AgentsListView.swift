import CoderAPI
import CoderModels
import DesignKit
import QueryCache
import SwiftUI
import UsageKit

/// Screen 07, the Agents tab root (docs/10, docs/06 sections 2 and 3).
public struct AgentsListView: View {
    @Bindable var model: AgentsListModel
    let actions: ChatActionsModel
    let onNewChat: () -> Void
    let onOpenChat: (Chat) -> Void
    let onOpenProject: (ChatProject) -> Void
    let onNewProject: () -> Void
    let onManageProjects: () -> Void
    let usage: UsageIndicatorModel?
    let username: String

    @State private var search: ChatSearchModel
    @State private var cursor: String?
    @State private var dragListID = UUID()
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool
    @Environment(\.findInSidebar) private var findInSidebar
    @Environment(\.sidebarFocused) private var sidebarFocused
    @Environment(\.cycleChat) private var cycleChat
    @Environment(\.selectedChatID) private var selectedChatID
    @Environment(\.openChatWindow) private var openChatWindow
    @Environment(\.showsDeploymentLinks) private var showsDeploymentLinks
    @State private var isTitleCollapsed = false
    /// "Change order" is on: the pinned rows show drag handles and nothing
    /// else in the list responds.
    @State private var isReordering = false
    @AccessibilityFocusState private var isTitleFocused: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.shellLayout) private var layout
    @Environment(\.isShortCompact) private var isShortCompact
    @Environment(\.sharesBarRowWithStatusBar) private var sharesBarRowWithStatusBar
    @Environment(\.windowHeight) private var windowHeight
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.remoteIcons) private var icons

    public init(
        model: AgentsListModel,
        actions: ChatActionsModel,
        onNewChat: @escaping () -> Void,
        onOpenChat: @escaping (Chat) -> Void,
        onOpenProject: @escaping (ChatProject) -> Void,
        onNewProject: @escaping () -> Void = {},
        onManageProjects: @escaping () -> Void = {},
        usage: UsageIndicatorModel? = nil,
        username: String = ""
    ) {
        self.model = model
        _search = State(initialValue: ChatSearchModel(list: model))
        self.actions = actions
        self.onNewChat = onNewChat
        self.onOpenChat = onOpenChat
        self.onOpenProject = onOpenProject
        self.onNewProject = onNewProject
        self.onManageProjects = onManageProjects
        self.usage = usage
        self.username = username
    }

    public var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.AgentsList")
#endif
        let menu = model.scopeMenu(capacity: ProjectScopeRules.menuCapacity(
            windowHeight: windowHeight,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
            showsProjectSettings: (usesInlineTitle || layout == .regular) && model.projectID != nil
        ))
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            list(now: model.clock(), menu: menu)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top > CoderMetrics.touchTarget
                } action: { _, collapsed in
                    isTitleCollapsed = collapsed
                }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        // The title starts where the large title did, not a grouped list's
        // first section gap below the bar.
        .contentMargins(.top, 0, for: .scrollContent)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(menu.title)
        // The title is the list's first row, which the system large title
        // cannot hold: it carries the project menu (DECISIONS.md O8).
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar(menu) }
        .popover(
            isPresented: $model.isAllProjectsPresented,
            attachmentAnchor: .rect(.rect(CGRect(x: 0, y: 0, width: 280, height: 56))),
            arrowEdge: .top
        ) {
            AllProjectsSheet(model: model, onSelect: { projectID in
                model.isAllProjectsPresented = false
                select(projectID)
            }, onNewProject: {
                model.isAllProjectsPresented = false
                onNewProject()
            })
        }
        .toolbar(layout == .regular ? .hidden : .automatic, for: .navigationBar)
        .refreshable { await model.refresh() }
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.isOffline {
                OfflineLine(savedAt: model.chats == nil ? nil : model.shownConfirmedAt)
                    .offlineBannerLayout()
            } else if model.isWatchConnected == false {
                OfflineBanner()
            }
        }
        .onAppear {
            model.start()
            checkShareAuthorization()
        }
        .task(id: layout) {
            if layout == .compact, let usage {
                await usage.observe(username: username)
            }
        }
        .onChange(of: model.projects?.map(\.id), initial: true) {
            if let lost = model.reconcileScope() {
                actions.toast = CoderToast(style: .info, text: L10n.format("scope.lost", lost))
            }
        }
        // The title menu's rows are images drawn when it opens, so its
        // icons load before then.
        .onChange(of: model.projects?.map(\.icon), initial: true) { _, projectIcons in
            for icon in projectIcons ?? [] { icons?.load(icon) }
        }
        .onChange(of: model.organizations?.map(\.id)) {
            model.syncOrganizationQueries()
            checkShareAuthorization()
        }
        .onChange(of: scenePhase) { old, new in
            if old == .background, new != .background { model.enterForeground() }
        }
        .onChange(of: model.listKey) { isReordering = false }
        .onDisappear { isReordering = false }
    }

    /// docs/11: short screens start with the inline title to save height,
    /// except where the bar row has no room for it (Duo closed portrait).
    private var usesInlineTitle: Bool {
        layout == .compact && isShortCompact && !sharesBarRowWithStatusBar
    }

    /// The title menu sits in the bar on inline screens and once the list
    /// has scrolled its title row away.
    private var showsInlineTitle: Bool {
        layout == .compact && !sharesBarRowWithStatusBar && (usesInlineTitle || isTitleCollapsed)
    }

    // Old numbers would look current, and the title takes the place of the rings.
    static func ringLimit(showsTitle: Bool, isConnected: Bool, sharesBarRow: Bool) -> Int {
        if showsTitle || !isConnected { return 0 }
        return sharesBarRow ? 1 : 2
    }

    private var menuActions: ScopeMenuActions {
        ScopeMenuActions(
            select: select,
            showAllProjects: { model.isAllProjectsPresented = true },
            newProject: onNewProject,
            manageProjects: onManageProjects,
            projectSettings: { if let project = model.scopedProject { onOpenProject(project) } },
            retry: model.retryProjects,
            opened: model.refreshProjectsIfStale
        )
    }

    private func select(_ projectID: String?) {
        model.selectScope(projectID)
        let announcement = projectID == nil
            ? L10n.string("scope.showing_all")
            : L10n.format("scope.showing", model.scopeLabel ?? "")
        AccessibilityNotification.Announcement(announcement).post()
        // The rows under the title are replaced; keep VoiceOver on the title.
        isTitleFocused = true
    }

    @ToolbarContentBuilder
    private func toolbar(_ menu: ScopeMenu) -> some ToolbarContent {
        // The account and action buttons leave the bar little room, so the
        // title sits there only where the list's title row is not shown.
        ToolbarItem(placement: .principal) {
            if isReordering {
                Text(L10n.string("actions.changeOrder"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .accessibilityAddTraits(.isHeader)
            } else if showsInlineTitle {
                ScopeTitleButton(menu: menu, style: .inline, showsProjectSettingsInMenu: usesInlineTitle, actions: menuActions)
                    .accessibilityFocused($isTitleFocused)
            } else {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            }
        }
        if isReordering {
            ToolbarItem(placement: .confirmationAction) { doneReordering }
        } else {
            listToolbar
        }
    }

    private var doneReordering: some View {
        Button(role: .confirm) { withAnimation { isReordering = false } }
    }

    @ToolbarContentBuilder
    private var listToolbar: some ToolbarContent {
        let ringLimit = Self.ringLimit(
            showsTitle: showsInlineTitle,
            isConnected: !model.isOffline && model.isWatchConnected != false,
            sharesBarRow: sharesBarRowWithStatusBar
        )
        ToolbarItem(placement: .topBarLeading) {
            // Where the status bar shares this row (Duo closed), search and
            // filter fit only beside the avatar; beside more they fall into
            // the system overflow button, whose menu opens empty.
            AccountButton(detail: isShortCompact ? .avatar : .badge)
        }
        .sharedBackgroundVisibility(.visible)
        if ringLimit > 0, let usage, !usage.sections.isEmpty {
            ToolbarItem(placement: .topBarLeading) {
                UsageIndicatorButton(model: usage, limit: ringLimit)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        // Titled, so an overflow menu would list them.
        ToolbarItem(placement: .topBarTrailing) {
            Button(L10n.string("agents.search"), systemImage: "magnifyingglass") { model.isSearchPresented = true }
                .foregroundStyle(CoderColor.contentPrimary)
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            // The bar's badge grows with Dynamic Type and its button does
            // not: at accessibility sizes the count covered the button and
            // the status bar, so a filled glyph marks the filters there.
            let marksFilters = dynamicTypeSize.isAccessibilitySize && model.filterCount > 0
            Button(
                L10n.string("agents.filter"),
                systemImage: marksFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease"
            ) { model.isFilterPresented = true }
                .foregroundStyle(CoderColor.contentPrimary)
                .badge(dynamicTypeSize.isAccessibilitySize ? 0 : model.filterCount)
                .accessibilityValue(marksFilters ? Text(verbatim: "\(model.filterCount)") : Text(verbatim: ""))
        }
    }

    @ViewBuilder
    private func list(now: Date, menu: ScopeMenu) -> some View {
        ScrollViewReader { proxy in
            let content = displayedContent(now: now)
            if layout == .regular {
                sidebar(menu: menu, now: now, content: content, proxy: proxy)
            } else {
                chatList(now: now, menu: menu, content: content)
                    .onChange(of: model.projectID) { proxy.scrollTo(Self.topID, anchor: .top) }
            }
        }
    }

    private var activeChatID: String? { layout == .regular ? selectedChatID : model.activeChatID }
    private var searching: Bool { layout == .regular && search.hasActiveSearch }

    private func displayedContent(now: Date) -> ChatListContent? {
        guard searching else { return model.content(now: now) }
        guard let results = search.results, !search.isLoading else { return nil }
        return ChatListContent(chats: results, currentUserID: model.currentUserID,
                               projects: model.projectID == nil ? model.projects : [], groupBy: model.groupBy, now: now)
    }

    private func sidebar(menu: ScopeMenu, now: Date, content: ChatListContent?, proxy: ScrollViewProxy) -> some View {
        let rows = content?.visibleRows(collapsed: model.collapsedSections, expanded: model.expandedChatIDs) ?? []
        return VStack(spacing: 0) {
            ChatSidebarHeader(model: model, menu: menu, actions: menuActions, onNewChat: onNewChat, search: search,
                              searchFocus: $searchFocused, titleFocus: $isTitleFocused,
                              onDoneReordering: isReordering ? { withAnimation { isReordering = false } } : nil) {
                cursor = rows.first?.id
                listFocused = true
            }
            .modifier(ChatPinDrop(list: dragListID, showsHint: true) { id in
                if let content { pin(id, in: content) }
            })
            chatList(now: now, menu: menu, content: content)
                .listStyle(.plain)
                .contentMargins(.horizontal, CoderMetrics.space12, for: .scrollContent)
                .listSectionSpacing(0)
                .listSectionMargins(.vertical, 0)
                .environment(\.defaultMinListHeaderHeight, 0)
                .focusable()
                .focused($listFocused)
                .focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                    guard key.modifiers.isEmpty else { return .ignored }
                    cursor = Self.adjacentChat(in: rows, from: cursor, forward: key.key == .downArrow, wrap: false)?.id
                    return .handled
                }
                .onKeyPress(.return) {
                    guard !isReordering, let chat = rows.first(where: { $0.id == cursor }) else { return .ignored }
                    onOpenChat(chat)
                    return .handled
                }
        }
        .onAppear { search.setSidebarText(search.freeText) }
        .onDisappear { search.stop() }
        .onChange(of: model.listKey) {
            search.setSidebarText(search.freeText)
            proxy.scrollTo(Self.topID, anchor: .top)
        }
        .onChange(of: search.freeText) { proxy.scrollTo(Self.topID, anchor: .top) }
        .onChange(of: findInSidebar) { searchFocused = true }
        .onChange(of: sidebarFocused, initial: true) {
            listFocused = sidebarFocused
            if !sidebarFocused { searchFocused = false }
        }
        .onChange(of: listFocused) {
            if listFocused {
                if cursor == nil {
                    cursor = rows.first(where: { $0.id == activeChatID })?.id ?? rows.first?.id
                }
            } else {
                cursor = nil
            }
        }
        .onChange(of: rows.map(\.id)) {
            if listFocused, !rows.contains(where: { $0.id == cursor }) { cursor = rows.first?.id }
        }
        .onChange(of: cursor) { if let cursor { proxy.scrollTo(cursor) } }
        .onChange(of: cycleChat) { old, new in
            if let chat = Self.adjacentChat(in: rows, from: activeChatID, forward: new > old, wrap: true) {
                if listFocused { cursor = chat.id }
                proxy.scrollTo(chat.id)
                onOpenChat(chat)
            }
        }
    }

    nonisolated static func adjacentChat(in rows: [Chat], from id: String?, forward: Bool, wrap: Bool) -> Chat? {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return forward ? rows.first : rows.last }
        let next = index + (forward ? 1 : -1)
        if rows.indices.contains(next) { return rows[next] }
        if !wrap { return rows[index] }
        return forward ? rows.first : rows.last
    }

    private func chatList(now: Date, menu: ScopeMenu, content: ChatListContent?) -> some View {
        List {
            // The scroll target for a scope change, as List scrolls only to
            // rows. It holds the top margin so the scroll lands at the top.
            Color.clear
                .frame(height: layout == .regular ? 1 : CoderMetrics.space8)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .accessibilityHidden(true)
                .id(Self.topID)
            if layout == .compact { compactHeader(menu) }
            if let content {
                loaded(content, now: now)
            } else if model.isOffline {
                Section {
                    NeedsConnectionView(onRetry: searching ? search.retry : model.retry)
                        .listRowBackground(Color.clear)
                }
            } else if searching ? search.error != nil : model.listState.status == .error {
                Section {
                    LoadErrorView(error: searching ? search.error : model.listState.error, onRetry: searching ? search.retry : model.retry)
                        .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(0..<6, id: \.self) { index in
                        ChatRowPlaceholder(index: index).surfaceListRow()
                    }
                } header: {
                    SectionLabelPlaceholder()
                }
            }
        }
        .environment(\.editMode, .constant(isReordering ? .active : .inactive))
        .scrollTopFade()
    }

    private func compactHeader(_ menu: ScopeMenu) -> some View {
        // A header, not a row: a grouped list clips its first row to the
        // section's rounded corner, which cut the title's first glyph.
        Section {} header: {
            VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                if !usesInlineTitle {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: CoderMetrics.space4) {
                            ScopeTitleButton(menu: menu, style: .large, showsProjectSettingsInMenu: false, actions: menuActions)
                                .accessibilityFocused($isTitleFocused)
                            Spacer(minLength: 0)
                            if let project = model.scopedProject {
                                ProjectSettingsButton { onOpenProject(project) }
                            }
                        }
                        if let project = model.scopedProject, !project.description.isEmpty {
                            Text(verbatim: project.description)
                                .coderTextStyle(.caption)
                                .foregroundStyle(CoderColor.contentSecondary)
                                .lineLimit(1, atAccessibilitySizes: 3)
                                // Matches the slack the 44 pt title row leaves under a
                                // bare title; at accessibility sizes it has none.
                                .padding(.bottom, dynamicTypeSize.isAccessibilitySize ? 0 : 6)
                        }
                    }
                }
                QuickFilterBar(
                    selection: model.quickFilter,
                    hasUnread: (model.chats ?? []).contains(where: \.hasUnread),
                    onSelect: model.selectQuickFilter
                )
            }
            .textCase(nil)
            .modifier(ReorderDimmed(isOn: isReordering))
            .listRowInsets(EdgeInsets())
        }
        .listSectionSpacing(0)
    }

    private static let topID = "list-top"

    @ViewBuilder
    private func loaded(_ content: ChatListContent, now: Date) -> some View {
        let names = model.modelNames
        if searching, let count = search.resultCountText {
            Text(count).coderTextStyle(.caption).foregroundStyle(CoderColor.contentSecondary).listRowBackground(Color.clear)
        }
        ForEach(content.allSections) { section in
            chatSection(section, content: content, names: names, now: now)
        }
        if content.isEmpty, searching {
            Section {
                EmptyListView(message: L10n.string("search.noResults"), detail: search.hasSearchText ? L10n.string("search.indexingNote") : nil,
                              showsClearFilters: false, showsNewChat: false, onClearFilters: {}, onNewChat: onNewChat)
                    .listRowBackground(Color.clear)
            }
        } else if content.isEmpty {
            Section {
                EmptyListView(
                    message: emptyMessage,
                    detail: model.projectID != nil && !model.hasResultFilters && !model.params.archived
                        ? L10n.string("scope.empty.detail") : nil,
                    showsClearFilters: model.hasResultFilters,
                    showsNewChat: !model.hasResultFilters && !model.params.archived,
                    onClearFilters: model.clearResultFilters,
                    onNewChat: onNewChat
                )
                .listRowBackground(Color.clear)
            }
        }
        if !model.isOffline, !searching, model.listState.hasNextPage || model.listState.fetchStatus == .fetchingNextPage {
            Section {
                LoadMoreSentinel(
                    hasNextPage: model.listState.hasNextPage,
                    isFetchingNextPage: model.listState.fetchStatus == .fetchingNextPage,
                    lastFetchFailed: model.listState.status == .error,
                    onLoadMore: model.loadMore
                )
                .listRowBackground(Color.clear)
            }
        }
        if model.isOffline, !searching, model.listState.hasNextPage {
            Section {
                Text(L10n.string("offline.more"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
    }

    /// `ChatsPanel.tsx:434-447`.
    private var emptyMessage: String {
        if model.hasResultFilters { return L10n.string("empty.filtered") }
        if model.params.archived { return L10n.string("empty.no_archived") }
        return L10n.string("empty.no_chats")
    }

    private func checkShareAuthorization() {
        actions.checkShareAuthorization(organizationIDs: model.organizations?.map(\.id) ?? [])
    }

    private func chatSection(_ section: ChatListSection, content: ChatListContent, names: ChatModelNames, now: Date) -> some View {
        let isCollapsed = model.collapsedSections.contains(section.kind)
        // Pinned chats reorder by drag (`ChatsPanel.tsx:244-308`).
        let reorderable = isReordering && section.kind == .pinned
        let separated = rowIDsWithSeparator(section.chats, content: content)
        return Section {
            if !isCollapsed {
                ForEach(section.chats) { chat in
                    chatRows(chat, content: content, names: names, now: now, separated: separated,
                             pinMoves: pinMoves(chat, in: section))
                }
                .onMove(perform: reorderable ? { source, destination in
                    movePinned(section.chats, from: source, to: destination)
                } : nil)
            }
        } header: {
            let header = SectionHeaderButton(label: section.label, isCollapsed: isCollapsed) {
                withAnimation { model.toggleSection(section.kind) }
            }
            if isReordering {
                header.disabled(true)
            } else if layout == .regular, section.kind == .pinned {
                header.modifier(ChatPinDrop(list: dragListID) { pin($0, in: content) })
            } else {
                header
            }
        }
        .listSectionSeparator(layout == .regular ? .hidden : .automatic)
    }

    private func pin(_ id: String, in content: ChatListContent) {
        guard let chat = content.tree.chatByID[id], actions.menu(for: chat, surface: .topBar).pinToggle == .pin else { return }
        actions.setPinned(chat, true)
    }

    private func pinMoves(_ chat: Chat, in section: ChatListSection) -> PinMoves {
        guard section.kind == .pinned else { return .none }
        return .pinned(chat.id, in: section.chats.map(\.id), hasResultFilters: model.hasResultFilters || searching)
    }

    private func movePinned(_ chats: [Chat], from source: IndexSet, to destination: Int) {
        guard let from = source.first, source.count == 1 else { return }
        let newIndex = destination > from ? destination - 1 : destination
        guard newIndex != from else { return }
        actions.movePinned(chats[from], to: chats[newIndex].id)
    }

    private func rowIDsWithSeparator(_ chats: [Chat], content: ChatListContent) -> Set<String> {
        let ids = chats.flatMap { chat in
            [chat.id] + (!isReordering && model.expandedChatIDs.contains(chat.id) ? content.tree.children(of: chat.id).map(\.id) : [])
        }
        return Self.separatedRowIDs(ids, active: activeChatID)
    }

    /// Of a section's rows in display order, the ones that draw a separator
    /// under themselves: not the last row, and none that touches the open
    /// chat, whose fill covers both edges as a system list selection does.
    nonisolated static func separatedRowIDs(_ ids: [String], active: String?) -> Set<String> {
        Set(zip(ids, ids.dropFirst()).filter { $0 != active && $1 != active }.map(\.0))
    }

    @ViewBuilder
    private func chatRows(
        _ chat: Chat, content: ChatListContent, names: ChatModelNames, now: Date, separated: Set<String>, pinMoves: PinMoves
    ) -> some View {
        let children = content.tree.children(of: chat.id)
        // While reordering, every row of Pinned is one pinned chat.
        let isExpanded = !isReordering && model.expandedChatIDs.contains(chat.id)
        let root = row(chat, project: content.project(of: chat), names: names, now: now,
            isExpanded: children.isEmpty ? nil : isExpanded, childCount: children.count,
            showsSeparator: separated.contains(chat.id), pinMoves: pinMoves)
        if layout == .regular, chat.pinOrder > 0, chat.ownerID == model.currentUserID {
            root.modifier(ChatPinDrop(list: dragListID) { pin($0, in: content) })
        } else {
            root
        }
        if isExpanded {
            ForEach(children) { child in
                // Sub-agents sit under their tagged parent.
                row(child, project: nil, names: names, now: now, isExpanded: nil, childCount: 0,
                    showsSeparator: separated.contains(child.id))
                    // Children indent one level (`ChatTreeNode.tsx:53`).
                    .padding(.leading, 26)
            }
        }
    }

    @ViewBuilder
    private func row(
        _ chat: Chat, project: ChatProject?, names: ChatModelNames, now: Date, isExpanded: Bool?, childCount: Int,
        showsSeparator: Bool, pinMoves: PinMoves = .none
    ) -> some View {
        let surface = ChatMenuSurface.list(
            isActive: chat.id == activeChatID, subagentCount: childCount, isExpanded: isExpanded == true, pinMoves: pinMoves
        )
        let menu = actions.menu(for: chat, surface: surface)
        let verticalInset: CGFloat = layout == .regular ? 4 : 10
        let horizontalInset: CGFloat = layout == .regular ? 8 : 16
        let background = layout == .regular ? Color.clear : CoderColor.surfaceSecondary
        let button = Button {
            if listFocused { cursor = chat.id }
            onOpenChat(chat)
        } label: {
            ChatRowView(
                chat: chat,
                isActive: chat.id == activeChatID,
                modelName: names.name(for: chat.lastModelConfigID),
                now: now,
                isExpanded: isExpanded,
                onToggleExpanded: { withAnimation { model.toggleExpanded(chat.id) } },
                projectName: project?.name,
                isStale: model.isStale,
                isMissing: model.isMissing(chat)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .allowsHitTesting(!isReordering)
        .opacity(isReordering && pinMoves == .none ? ReorderDimmed.opacity : 1)
        .frame(minHeight: layout == .regular ? CoderMetrics.touchTarget : CoderMetrics.rowMinHeight - 2 * verticalInset)
        .listRowInsets(EdgeInsets(top: verticalInset, leading: horizontalInset, bottom: verticalInset, trailing: horizontalInset))
        .listRowBackground(
            RoundedRectangle(cornerRadius: layout == .regular ? CoderMetrics.tileRadius : 0)
                .fill(chat.id == activeChatID ? CoderColor.surfaceQuaternary.opacity(0.5) : background)
        )
        .overlay {
            if listFocused, cursor == chat.id {
                RoundedRectangle(cornerRadius: CoderMetrics.tileRadius)
                    .strokeBorder(CoderColor.contentLink, lineWidth: 2)
                    .padding(layout == .regular ? -3 : -6)
                    .allowsHitTesting(false)
            }
        }
        .id(chat.id)
        // Custom separators let selection changes update visibility without
        // relying on List to reconfigure the cell.
        .listRowSeparator(.hidden)
        .overlay(alignment: .bottom) {
            if showsSeparator {
                Rectangle()
                    .fill(CoderColor.border)
                    .frame(height: 1)
                    .padding(.leading, ChatRowView.titleLeading(for: layout))
                    .padding(.trailing, 4)
                    .offset(y: verticalInset)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .contextMenu {
            // An empty menu does not open.
            if !isReordering {
                if layout == .regular {
                    if let openChatWindow {
                        Button(L10n.string("actions.openWindow"), systemImage: "macwindow.badge.plus") { openChatWindow(chat.id) }
                    }
                    if showsDeploymentLinks {
                        Button(L10n.string("share.copyLink"), systemImage: "link") { actions.copyLink(chat) }
                    }
                }
                ChatActionsMenuContent(
                    chat: chat,
                    surface: surface,
                    actions: actions,
                    onToggleSubagents: { withAnimation { model.toggleExpanded(chat.id) } },
                    onChangeOrder: { withAnimation { isReordering = true } }
                )
            }
        }
        .modifier(ChatSwipeActions(chat: chat, menu: menu, actions: actions))
        // Moves a row without the drag, also outside "Change order".
        .accessibilityActions {
            if let target = menu.pinMoves.up {
                Button(L10n.string("actions.moveUp")) { actions.movePinned(chat, to: target) }
            }
            if let target = menu.pinMoves.down {
                Button(L10n.string("actions.moveDown")) { actions.movePinned(chat, to: target) }
            }
        }
        if layout == .regular, menu.pinToggle == .pin, !menu.isOffline, !isReordering {
            button.draggable(ChatPinDrag(id: chat.id, list: dragListID))
        } else {
            button
        }
    }
}

/// What "Change order" turns off around the pinned rows.
struct ReorderDimmed: ViewModifier {
    static let opacity = 0.4
    let isOn: Bool

    func body(content: Content) -> some View {
        content.disabled(isOn).opacity(isOn ? Self.opacity : 1)
    }
}

extension ChatListSection {
    var label: String {
        switch kind {
        case .pinned: L10n.string("section.pinned")
        case .sharedWithYou: L10n.string("section.shared")
        case .time(.today): L10n.string("section.today")
        case .time(.yesterday): L10n.string("section.yesterday")
        case .time(.past7Days): L10n.string("section.past_7_days")
        case .time(.older): L10n.string("section.older")
        case .status(let status): ChatStatusAppearance(status).label
        }
    }
}

/// A section label that collapses its section (`ChatSectionHeader.tsx`).
struct SectionHeaderButton: View {
    @Environment(\.shellLayout) private var layout
    let label: String
    let isCollapsed: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                SectionLabel(label)
                Spacer(minLength: 0)
            }
            .frame(minHeight: layout == .regular ? CoderMetrics.touchTarget : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .padding(.horizontal, layout == .regular ? CoderMetrics.space12 : -16)
        .listRowInsets(layout == .regular ? EdgeInsets() : nil)
        .accessibilityLabel(L10n.format(isCollapsed ? "section.expand" : "section.collapse", label))
    }
}

struct LoadErrorView: View {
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

struct NeedsConnectionView: View {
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

struct EmptyListView: View {
    let message: String
    var detail: String?
    let showsClearFilters: Bool
    let showsNewChat: Bool
    let onClearFilters: () -> Void
    let onNewChat: () -> Void

    var body: some View {
        VStack(spacing: CoderMetrics.space12) {
            Text(message)
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
                .multilineTextAlignment(.center)
            if let detail {
                Text(detail)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .multilineTextAlignment(.center)
            }
            if showsClearFilters {
                Button(L10n.string("empty.clear_filters"), action: onClearFilters)
                    .coderTextStyle(.rowTitle, size: 14)
                    .foregroundStyle(CoderColor.contentLink)
            } else if showsNewChat {
                Button(action: onNewChat) {
                    Label(L10n.string("empty.new_chat"), systemImage: "square.and.pencil")
                }
                .secondaryActionStyle()
                .controlSize(.regular)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, CoderMetrics.space24)
    }
}

/// Shown while the watch stream is disconnected (docs/10 screen 07 states).
struct OfflineBanner: View {
    var body: some View {
        Label(L10n.string("offline.banner"), systemImage: "wifi.slash")
            .coderTextStyle(.caption)
            .foregroundStyle(CoderColor.contentSecondary)
            .offlineBannerLayout()
    }
}

extension View {
    /// The chat list's search and filter sheets (docs/10 screen 07), attached
    /// once above both layouts.
    public func agentsListPresentations(
        _ model: AgentsListModel,
        onOpenChat: @escaping (Chat) -> Void
    ) -> some View {
        @Bindable var model = model
        return sheet(isPresented: $model.isFilterPresented) {
            ChatFilterSheet(model: model)
        }
        .sheet(isPresented: $model.isSearchPresented) {
            ChatSearchView(model: ChatSearchModel(list: model), onOpenChat: { chat in
                model.isSearchPresented = false
                onOpenChat(chat)
            })
        }
    }
}
