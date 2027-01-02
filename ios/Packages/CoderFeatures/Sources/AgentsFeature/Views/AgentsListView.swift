import CoderAPI
import CoderModels
import DesignKit
import QueryCache
import SwiftUI

/// Screen 07, the Agents tab root (docs/10, docs/06 sections 2 and 3).
public struct AgentsListView: View {
    @Bindable var model: AgentsListModel
    let actions: ChatActionsModel
    let onNewChat: () -> Void
    let onOpenChat: (Chat) -> Void

    @State private var search: ChatSearchModel
    @State private var cursor: String?
    @State private var showsSearch = false
    @State private var dragListID = UUID()
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool
    @Environment(\.findInSidebar) private var findInSidebar
    @Environment(\.sidebarFocused) private var sidebarFocused
    @Environment(\.cycleChat) private var cycleChat
    @Environment(\.selectedChatID) private var selectedChatID
    @Environment(\.openChatWindow) private var openChatWindow
    @Environment(\.showsDeploymentLinks) private var showsDeploymentLinks
    /// "Change order" is on: the pinned rows show drag handles and nothing
    /// else in the list responds.
    @State private var isReordering = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.shellLayout) private var layout

    public init(
        model: AgentsListModel,
        actions: ChatActionsModel,
        onNewChat: @escaping () -> Void,
        onOpenChat: @escaping (Chat) -> Void
    ) {
        self.model = model
        _search = State(initialValue: ChatSearchModel(list: model))
        self.actions = actions
        self.onNewChat = onNewChat
        self.onOpenChat = onOpenChat
    }

    public var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.AgentsList")
#endif
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            list(now: model.clock())
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        // The title starts where the large title did, not a grouped list's
        // first section gap below the bar.
        .contentMargins(.top, 0, for: .scrollContent)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .pageHeaderTitle(L10n.string("chats.title"))
        .toolbar { toolbar }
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

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if isReordering {
            ToolbarItem(placement: .principal) {
                Text(L10n.string("actions.changeOrder"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
            ToolbarItem(placement: .confirmationAction) { doneReordering }
        } else {
            PageHeader(
                title: L10n.string("chats.title"),
                search: .init(label: L10n.string("agents.search")) { model.isSearchPresented = true },
                filter: .init(
                    label: L10n.string("agents.filter"), isActive: model.filterCount > 0,
                    value: model.filterCount > 0 ? "\(model.filterCount)" : ""
                ) { model.isFilterPresented = true }
            )
        }
    }

    private var doneReordering: some View {
        Button(role: .confirm) { withAnimation { isReordering = false } }
    }

    @ViewBuilder
    private func list(now: Date) -> some View {
        ScrollViewReader { proxy in
            let content = displayedContent(now: now)
            if layout == .regular {
                sidebar(now: now, content: content, proxy: proxy)
            } else {
                chatList(now: now, content: content)
            }
        }
    }

    private var activeChatID: String? { layout == .regular ? selectedChatID : model.activeChatID }
    private var searching: Bool { layout == .regular && search.hasActiveSearch }

    private func displayedContent(now: Date) -> ChatListContent? {
        guard searching else { return model.content(now: now) }
        guard let results = search.results, !search.isLoading else { return nil }
        return ChatListContent(chats: results, currentUserID: model.currentUserID,
                               projects: model.projects, groupBy: model.groupBy, now: now)
    }

    private func sidebar(now: Date, content: ChatListContent?, proxy: ScrollViewProxy) -> some View {
        let rows = content?.visibleRows(collapsed: model.collapsedSections, expanded: model.expandedChatIDs) ?? []
        return VStack(spacing: 0) {
            ChatSidebarHeader(model: model, search: search,
                              searchFocus: $searchFocused, showsSearch: $showsSearch,
                              onDoneReordering: isReordering ? { withAnimation { isReordering = false } } : nil) {
                cursor = rows.first?.id
                listFocused = true
            }
            .modifier(ChatPinDrop(list: dragListID, showsHint: true) { id in
                if let content { pin(id, in: content) }
            })
            chatList(now: now, content: content)
                .listStyle(.plain)
                .contentMargins(.horizontal, CoderMetrics.space16, for: .scrollContent)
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
        .onChange(of: findInSidebar) { showsSearch = true; searchFocused = true }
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

    private func chatList(now: Date, content: ChatListContent?) -> some View {
        List {
            // The scroll target for a scope change, as List scrolls only to
            // rows. It holds the top margin so the scroll lands at the top.
            Section {
                Color.clear
                    .frame(height: 1)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .accessibilityHidden(true)
                    .id(Self.topID)
            }
            .listSectionSpacing(0)
            if let content {
                loaded(content, now: now)
            } else if model.isOffline {
                Section {
                    NeedsConnectionView(onRetry: searching ? search.retry : { model.retry() })
                        .listRowBackground(Color.clear)
                }
            } else if searching ? search.error != nil : model.listState.status == .error {
                Section {
                    LoadErrorView(error: searching ? search.error : model.listState.error, onRetry: searching ? search.retry : { model.retry() })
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
                    onLoadMore: { model.loadMore() }
                )
                .listRowBackground(Color.clear)
            }
        }
        if !searching, !isReordering, !model.listState.hasNextPage {
            Section {
                Button { model.setArchived(!model.params.archived) } label: {
                    // A list gives the icon of a `Label` a column of its own.
                    HStack(spacing: CoderMetrics.space8) {
                        Image(systemName: model.params.archived ? "bubble.left.and.bubble.right" : "archivebox").accessibilityHidden(true)
                        Text(L10n.string(model.params.archived ? "archived.leave" : "archived.view"))
                    }
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(maxWidth: .infinity, minHeight: CoderMetrics.touchTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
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
        let ids = rowIDs(section.chats, content: content)
        let separated = Self.separatedRowIDs(ids, active: activeChatID)
        let cards = layout == .regular ? CardPosition.positions(of: ids) : [:]
        return Section {
            if !isCollapsed {
                ForEach(section.chats) { chat in
                    chatRows(chat, content: content, names: names, now: now, separated: separated, cards: cards,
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

    @ViewBuilder
    private func rowBackground(_ card: CardPosition, isActive: Bool) -> some View {
        if layout == .regular {
            CardRowBackground(card, isSelected: isActive)
        } else {
            isActive ? CoderColor.surfaceQuaternary.opacity(0.5) : CoderColor.surfaceSecondary
        }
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

    private func rowIDs(_ chats: [Chat], content: ChatListContent) -> [String] {
        chats.flatMap { chat in
            [chat.id] + (!isReordering && model.expandedChatIDs.contains(chat.id) ? content.tree.children(of: chat.id).map(\.id) : [])
        }
    }

    /// Of a section's rows in display order, the ones that draw a separator
    /// under themselves: not the last row, and none that touches the open
    /// chat, whose fill covers both edges as a system list selection does.
    nonisolated static func separatedRowIDs(_ ids: [String], active: String?) -> Set<String> {
        Set(zip(ids, ids.dropFirst()).filter { $0 != active && $1 != active }.map(\.0))
    }

    @ViewBuilder
    private func chatRows(
        _ chat: Chat, content: ChatListContent, names: ChatModelNames, now: Date, separated: Set<String>,
        cards: [String: CardPosition], pinMoves: PinMoves
    ) -> some View {
        let children = content.tree.children(of: chat.id)
        // While reordering, every row of Pinned is one pinned chat.
        let isExpanded = !isReordering && model.expandedChatIDs.contains(chat.id)
        let root = row(chat, project: content.project(of: chat), names: names, now: now,
            isExpanded: children.isEmpty ? nil : isExpanded, childCount: children.count,
            showsSeparator: separated.contains(chat.id), card: cards[chat.id] ?? .only, pinMoves: pinMoves)
        if layout == .regular, chat.pinOrder > 0, chat.ownerID == model.currentUserID {
            root.modifier(ChatPinDrop(list: dragListID) { pin($0, in: content) })
        } else {
            root
        }
        if isExpanded {
            ForEach(children) { child in
                // Sub-agents sit under their tagged parent.
                row(child, project: nil, names: names, now: now, isExpanded: nil, childCount: 0,
                    showsSeparator: separated.contains(child.id), card: cards[child.id] ?? .only)
                    // Children indent one level (`ChatTreeNode.tsx:53`).
                    .padding(.leading, 26)
            }
        }
    }

    @ViewBuilder
    private func row(
        _ chat: Chat, project: ChatProject?, names: ChatModelNames, now: Date, isExpanded: Bool?, childCount: Int,
        showsSeparator: Bool, card: CardPosition, pinMoves: PinMoves = .none
    ) -> some View {
        let surface = ChatMenuSurface.list(
            isActive: chat.id == activeChatID, subagentCount: childCount, isExpanded: isExpanded == true, pinMoves: pinMoves
        )
        let menu = actions.menu(for: chat, surface: surface)
        let verticalInset: CGFloat = layout == .regular ? 8 : 10
        let horizontalInset: CGFloat = layout == .regular ? 12 : 16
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
        .listRowBackground(rowBackground(card, isActive: chat.id == activeChatID))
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
            if showsSeparator, layout == .compact {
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
                PlaceSectionLabel(label)
                Spacer(minLength: 0)
            }
            .frame(minHeight: layout == .regular ? 36 : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .padding(.horizontal, layout == .regular ? 0 : -16)
        .listRowInsets(layout == .regular ? PlaceSectionLabel.insets : nil)
        .accessibilityLabel(L10n.format(isCollapsed ? "section.expand" : "section.collapse", label))
    }
}

struct LoadErrorView: View {
    let error: (any Error)?
    let onRetry: () -> Void

    var body: some View {
        let apiError = error as? APIError
        RetryNotice(title: apiError?.message ?? L10n.string("error.fallback"), detail: apiError?.detail, retryTitle: L10n.string("error.retry"), onRetry: onRetry)
    }
}

struct NeedsConnectionView: View {
    let onRetry: () -> Void

    var body: some View {
        RetryNotice(title: L10n.string("offline.list"), retryTitle: L10n.string("error.retry"), onRetry: onRetry)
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
        modifier(AgentsListPresentations(model: model, onOpenChat: onOpenChat))
    }
}

private struct AgentsListPresentations: ViewModifier {
    @Bindable var model: AgentsListModel
    let onOpenChat: (Chat) -> Void
    @Environment(\.shellLayout) private var layout

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $model.isFilterPresented) {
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
