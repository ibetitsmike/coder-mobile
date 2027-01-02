import CoderModels
import DesignKit
import SkillsKit
import SwiftUI

/// Screen 16, one project (docs/10 screen 16, docs/06 section 7.5). One
/// scrolling column on a phone; chats beside setup on regular width.
public struct ProjectPageView: View {
    let model: ProjectPageModel
    let onOpenChat: (Chat) -> Void
    /// "New Chat in Project": the app opens screen 09 with the project set.
    let onNewChat: ((ChatProject) -> Void)?
    /// The chat actions menu content for a row, from the Agents feature.
    let chatMenu: ((Chat) -> AnyView)?
    /// Opens an automation in its own place. Nil where the deployment has none.
    let onOpenAutomation: ((Automation) -> Void)?
    let isOffline: Bool
    /// A page of the project, such as its instructions, lies over it.
    let onCovered: (Bool) -> Void
    /// The project was deleted; the app leaves the page.
    let onDeleted: () -> Void

    @Environment(\.shellLayout) private var layout
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var form: ProjectFormModel?
    @State private var destination: Destination?
    @State private var confirmsDelete = false
    @State private var pageWidth: CGFloat = 0
    /// Keeps the words of the setup rows and the costs of the chats whole. It grows with the text.
    @ScaledMetric(relativeTo: .body) private var narrowestColumn: CGFloat = 280
    @State private var showsSearch = false
    @FocusState private var searchFocused: Bool

    enum Destination: Hashable, Identifiable {
        case instructions(ProjectInstructionsModel)
        case readInstructions(String)
        case skills
        case access(ProjectAccessModel)

        var id: String {
            switch self {
            case .instructions(let model): "instructions-\(model.id)"
            case .readInstructions: "read-instructions"
            case .skills: "skills"
            case .access(let model): "access-\(model.id)"
            }
        }

        static func == (lhs: Destination, rhs: Destination) -> Bool { lhs.id == rhs.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    public init(
        model: ProjectPageModel,
        onOpenChat: @escaping (Chat) -> Void,
        onNewChat: ((ChatProject) -> Void)?,
        chatMenu: ((Chat) -> AnyView)? = nil,
        onOpenAutomation: ((Automation) -> Void)? = nil,
        isOffline: Bool = false,
        onCovered: @escaping (Bool) -> Void = { _ in },
        onDeleted: @escaping () -> Void
    ) {
        self.model = model
        self.onOpenChat = onOpenChat
        self.onNewChat = onNewChat
        self.chatMenu = chatMenu
        self.onOpenAutomation = onOpenAutomation
        self.isOffline = isOffline
        self.onCovered = onCovered
        self.onDeleted = onDeleted
    }

    public var body: some View {
        Group {
            switch model.content {
            case .loading:
                ProgressView(L10n.string("page.loading"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .notFound:
                VStack(spacing: CoderMetrics.space12) {
                    Text(L10n.string("page.notFound")).coderTextStyle(.rowTitle)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                ProjectLoadErrorView(error: error, fallback: L10n.string("page.failed"), onRetry: model.retryProject)
                    .padding(CoderMetrics.listMargin)
                    .frame(maxHeight: .infinity, alignment: .top)
            case .loaded(let project):
                page(project)
            }
        }
        .pageBackButton()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbar { toolbar }
        // Regular shows the actions in the header (screen 31).
        .toolbar(layout == .regular ? .hidden : .automatic, for: .navigationBar)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onChange(of: onOpenAutomation != nil, initial: true) { _, offers in model.setOffersAutomations(offers) }
        .onChange(of: model.project) { _, _ in model.syncProjectQueries() }
        .onChange(of: scenePhase) { old, new in
            if old == .background, new != .background { model.cache.refetchOnForeground() }
        }
        .sheet(item: $form) { form in
            ProjectFormSheet(model: form) { _ in self.form = nil }
        }
        .sheet(isPresented: $confirmsDelete) {
            DeleteProjectSheet(projectName: model.project?.name ?? "", isDeleting: { model.isDeleting }, delete: model.delete) { deleted in
                confirmsDelete = false
                if deleted { onDeleted() }
            }
        }
        // The first value too, so that a new visit starts without one.
        .onChange(of: destination != nil, initial: true) { _, isCovered in onCovered(isCovered) }
        .navigationDestination(item: $destination) { destination in
            switch destination {
            case .instructions(let editor):
                ProjectInstructionsView(model: editor) { self.destination = nil }
            case .readInstructions(let text):
                ProjectInstructionsReadView(text: text).barBackButton()
            case .skills:
                if let skills = model.skills { SkillsListScreen(model: skills).barBackButton() }
            case .access(let access):
                ProjectAccessView(model: access).barBackButton()
            }
        }
        .overlay(alignment: .top) {
            CoderToastOverlay(toast: Binding(get: { model.toast }, set: { model.toast = $0 }))
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if model.project != nil {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L10n.string("search.title"), systemImage: "magnifyingglass") {
                    let shows = !showsSearchField
                    withAnimation { showsSearch = shows }
                    searchFocused = shows
                    if !shows { model.search.setText("") }
                }
                .foregroundStyle(CoderColor.contentPrimary)
            }
        }
        if model.canEdit || model.canDelete || model.canPin {
            ToolbarItem(placement: .topBarTrailing) {
                if model.canEdit, !model.canDelete, !model.canPin {
                    Button(L10n.string("page.edit")) { form = model.makeEditForm() }
                        .foregroundStyle(CoderColor.contentLink)
                } else {
                    actionsMenu
                }
            }
        }
    }

    private var actionsMenu: some View {
        Menu {
            if model.canEdit {
                Button { form = model.makeEditForm() } label: {
                    Label(L10n.string("page.edit"), systemImage: "pencil")
                }
            }
            if model.canPin { pinButton }
            if model.canDelete { deleteButton }
        } label: {
            Image(systemName: "ellipsis").foregroundStyle(CoderColor.contentPrimary)
        }
        .accessibilityLabel(L10n.string("page.actions"))
    }

    /// Screen 31: "Edit project" beside "New Chat". Pin and delete, which
    /// the design leaves out, stay one long press away on the edit button.
    @ViewBuilder private var regularActions: some View {
        if model.canEdit, model.canDelete || model.canPin {
            Menu {
                if model.canPin { pinButton }
                if model.canDelete { deleteButton }
            } label: {
                Text(L10n.string("page.edit"))
            } primaryAction: {
                form = model.makeEditForm()
            }
            .secondaryActionStyle(controlSize: .large)
            .fixedSize(horizontal: !stacksActions, vertical: !stacksActions)
        } else if model.canEdit {
            Button(L10n.string("page.edit")) { form = model.makeEditForm() }
                .secondaryActionStyle(controlSize: .large)
                .fixedSize(horizontal: !stacksActions, vertical: !stacksActions)
        } else if model.canDelete || model.canPin {
            GlassCircleMenu {
                if model.canPin { pinButton }
                if model.canDelete { deleteButton }
            }
            .accessibilityLabel(L10n.string("page.actions"))
        }
    }

    private var pinButton: some View {
        Button(
            L10n.string(model.isPinned ? "pin.unpin" : "pin.pin"),
            systemImage: model.isPinned ? "pin.slash" : "pin",
            action: model.togglePin
        )
    }

    private var deleteButton: some View {
        Button(role: .destructive) { confirmsDelete = true } label: {
            Label(L10n.string("page.delete"), systemImage: "trash")
        }
    }

    private func page(_ project: ChatProject) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CoderMetrics.space24) {
                // The results need the room above the keyboard.
                if !showsOnlyResults { header(project) }
                if layout == .regular, !stacksActions, Self.fitsTwoColumns(pageWidth, narrowest: narrowestColumn) {
                    HStack(alignment: .top, spacing: CoderMetrics.space20) {
                        searchableChats.frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: CoderMetrics.space24) {
                            setupBlock(project)
                            automationsBlock
                            detailsBlock(project)
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else if showsOnlyResults {
                    searchResults
                } else {
                    if layout != .regular, let onNewChat {
                        Button { onNewChat(project) } label: {
                            ActionLabel(title: L10n.string("page.newChat"), systemImage: "square.and.pencil")
                        }
                        .primaryActionStyle()
                    }
                    setupBlock(project)
                    automationsBlock
                    if layout == .regular { searchableChats } else { chatsBlock }
                    detailsBlock(project)
                }
            }
            .padding(.horizontal, CoderMetrics.listMargin)
            .padding(.top, showsOnlyResults ? CoderMetrics.space8 : 0)
            .padding(.bottom, CoderMetrics.space32)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if layout == .compact, showsSearchField {
                searchField
                    .padding(.horizontal, CoderMetrics.listMargin)
                    .padding(.vertical, CoderMetrics.space8)
                    .background(CoderColor.surfacePrimary)
            }
        }
        .scrollTopFade()
        .refreshable { await model.refresh() }
    }

    // MARK: Header

    private func header(_ project: ChatProject) -> some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space12) {
            if layout == .regular, stacksActions {
                identity(project)
                VStack(alignment: .leading, spacing: CoderMetrics.space12) { actionRow(project) }
            } else if layout == .regular {
                // The actions move under the name when one row is too narrow.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: CoderMetrics.space12) {
                        identity(project).fixedSize()
                        Spacer(minLength: 0)
                        actionRow(project)
                    }
                    VStack(alignment: .leading, spacing: CoderMetrics.space12) {
                        identity(project)
                        HStack(spacing: CoderMetrics.space12) { actionRow(project) }
                    }
                }
            } else {
                identity(project)
            }
            if !project.description.isEmpty {
                Text(verbatim: project.description)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        // Regular: the pane starts at the window's top, not under a
        // navigation bar, so the header keeps the design's gap below it.
        .padding(.top, layout == .regular ? CoderMetrics.space20 : CoderMetrics.space8)
    }

    private func identity(_ project: ChatProject) -> some View {
        HStack(spacing: CoderMetrics.space16) {
            ProjectIcon(name: project.name, icon: project.icon, size: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: project.name)
                    .coderTextStyle(.title, size: layout == .regular ? 26 : nil)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(2)
                SeparatedText(headerLabel)
                    .coderTextStyle(.label)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .lineLimit(1, atAccessibilitySizes: nil)
            }
        }
    }

    @ViewBuilder private func actionRow(_ project: ChatProject) -> some View {
        regularActions
        if let onNewChat {
            Button { onNewChat(project) } label: {
                Label(L10n.string("page.newChat.short"), systemImage: "square.and.pencil")
            }
            .primaryActionStyle(controlSize: .large)
            .fixedSize(horizontal: !stacksActions, vertical: !stacksActions)
        }
    }

    nonisolated static func fitsTwoColumns(_ width: CGFloat, narrowest: CGFloat) -> Bool {
        width >= 2 * narrowest + CoderMetrics.space20 + 2 * CoderMetrics.listMargin
    }

    /// At accessibility sizes a regular pane takes the compact page's one
    /// column with the actions stacked at full width: the fixed-size buttons
    /// on one row were wider than the pane and clipped both its edges, and
    /// the setup column broke "Instructions" inside the word.
    private var stacksActions: Bool { dynamicTypeSize.isAccessibilitySize }

    /// "{ORGANIZATION} · {n} CHATS" from the loaded project chats.
    private var headerLabel: String {
        let organization = model.organizationLabel.uppercased()
        guard let count = model.chats?.count else { return organization }
        let chats = count == 1 ? L10n.string("page.oneChat") : L10n.format("page.chats", count)
        return L10n.format("page.headerLabel", organization, chats.uppercased())
    }

    // MARK: Setup

    private func setupBlock(_ project: ChatProject) -> some View {
        CardBlock(title: L10n.string("setup.title")) {
            instructionsRow(project)
            CardDivider()
            SetupRow(systemImage: "sparkle", title: L10n.string("setup.skills"), value: model.skillsSummary, isLoading: model.skillsSummary == nil) {
                destination = .skills
            }
            if !model.isSharingDisabled {
                CardDivider()
                accessRow(project)
            }
        }
    }

    @ViewBuilder private func instructionsRow(_ project: ChatProject) -> some View {
        let state = model.instructionsState
        if let instructions = model.instructions {
            let text = instructions.instructions
            let subtitle = text.isEmpty
                ? L10n.string(project.permissions.update ? "instructions.empty.editor" : "instructions.empty.readOnly")
                : text
            SetupRow(
                systemImage: "doc.text",
                title: L10n.string("setup.instructions"),
                subtitle: subtitle,
                subtitleLines: project.permissions.update ? 3 : nil,
                showsChevron: project.permissions.update || !text.isEmpty
            ) {
                if let editor = model.makeInstructionsEditor() {
                    destination = .instructions(editor)
                } else if !text.isEmpty {
                    destination = .readInstructions(text)
                }
            }
            .accessibilityHint(project.permissions.update ? L10n.string(text.isEmpty ? "instructions.add" : "instructions.edit") : "")
        } else if state.error != nil {
            VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                Text(L10n.string("setup.instructions")).coderTextStyle(.rowTitle)
                ProjectLoadErrorView(error: state.error, onRetry: model.retryInstructions)
            }
            .padding(CoderMetrics.space16)
        } else {
            SetupRow(systemImage: "doc.text", title: L10n.string("setup.instructions"), isLoading: true, showsChevron: false) {}
        }
    }

    private func accessRow(_ project: ChatProject) -> some View {
        SetupRow(
            systemImage: "person.2",
            title: L10n.string(project.permissions.share ? "access.manage" : "access.view"),
            value: model.accessEntries.map(ProjectAccessEntry.heading) ?? (model.aclState.error != nil ? L10n.string("details.unknown") : nil),
            isLoading: model.accessEntries == nil && model.aclState.error == nil
        ) {
            if let access = model.makeAccessModel() {
                access.open()
                destination = .access(access)
            }
        }
    }

    // MARK: Automations

    /// As in the chat overview: only when there are some, or when they could not be read.
    @ViewBuilder private var automationsBlock: some View {
        let rows = model.automations
        let error = model.automationsError
        if let onOpenAutomation, !rows.isEmpty || error != nil {
            CardBlock(title: L10n.string("automations.title")) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, automation in
                    if index > 0 { CardDivider() }
                    SetupRow(
                        systemImage: automation.kind == .schedule ? "clock" : "bolt",
                        title: automation.name,
                        value: automation.isEnabled ? nil : L10n.string("automations.paused"),
                        valueColor: CoderColor.warning
                    ) { onOpenAutomation(automation) }
                }
                if let error {
                    if !rows.isEmpty { CardDivider() }
                    ProjectLoadErrorView(error: error, fallback: L10n.string("automations.failed"), onRetry: model.retryAutomations)
                        .padding(CoderMetrics.space16)
                }
            }
        }
    }

    // MARK: Search

    /// Phones show the field from the button in the bar (DECISIONS O19).
    private var showsSearchField: Bool { showsSearch || !model.search.text.isEmpty }

    private var showsOnlyResults: Bool { layout == .compact && model.search.isSearching }

    private var searchField: some View {
        PageSearchField(
            L10n.string("search.title"), clearLabel: L10n.string("search.clear"),
            text: Binding(get: { model.search.text }, set: model.search.setText),
            isFocused: $searchFocused, onSubmit: model.search.search, onClear: { model.search.setText("") }
        )
    }

    private var searchableChats: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space24) {
            searchField
            if model.search.isSearching { searchResults } else { chatsBlock }
        }
    }

    private var searchResults: some View {
        CardBlock(title: model.search.resultCountText ?? L10n.string("chats.title")) {
            if let results = model.search.results {
                if results.isEmpty {
                    VStack(spacing: CoderMetrics.space8) {
                        Text(L10n.string("search.noResults")).coderTextStyle(.callout)
                        Text(L10n.string("search.indexingNote")).coderTextStyle(.caption)
                    }
                    .foregroundStyle(CoderColor.contentSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(CoderMetrics.space16)
                } else {
                    chatRows(results)
                }
            } else if isOffline {
                RetryNotice(title: L10n.string("offline.list"), retryTitle: L10n.string("error.retry"), onRetry: model.search.retry)
                    .padding(CoderMetrics.space16)
            } else if let error = model.search.error {
                ProjectLoadErrorView(error: error, onRetry: model.search.retry).padding(CoderMetrics.space16)
            } else {
                chatPlaceholders
            }
        }
    }

    // MARK: Chats

    private var chatsBlock: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space24) {
            let pinned = model.pinnedChats
            if !pinned.isEmpty {
                CardBlock(title: L10n.string("chats.pinned")) {
                    chatRows(pinned)
                }
            }
            CardBlock(title: L10n.string("chats.title")) {
                if let chats = model.chats {
                    let rows = model.unpinnedChats
                    if chats.isEmpty {
                        Text(L10n.string("chats.empty"))
                            .coderTextStyle(.callout)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(CoderMetrics.space16)
                    } else {
                        chatRows(rows)
                    }
                    if model.chatsState.hasNextPage || model.chatsState.fetchStatus == .fetchingNextPage {
                        LoadMoreSentinel(
                            hasNextPage: model.chatsState.hasNextPage,
                            isFetchingNextPage: model.chatsState.fetchStatus == .fetchingNextPage,
                            lastFetchFailed: model.chatsState.status == .error,
                            onLoadMore: model.loadMoreChats
                        )
                        .padding(CoderMetrics.space12)
                    }
                } else if let error = model.chatsState.error {
                    ProjectLoadErrorView(error: error, onRetry: model.retryChats).padding(CoderMetrics.space16)
                } else {
                    chatPlaceholders
                }
            }
        }
    }

    private var chatPlaceholders: some View {
        ForEach(0..<3, id: \.self) { index in
            if index > 0 { CardDivider() }
            ProjectChatRowPlaceholder()
        }
    }

    @ViewBuilder private func chatRows(_ chats: [Chat]) -> some View {
        ForEach(Array(chats.enumerated()), id: \.element.id) { index, chat in
            if index > 0 { CardDivider() }
            Button { onOpenChat(chat) } label: {
                ProjectChatRow(
                    chat: chat,
                    ownerLabel: model.ownerLabel(for: chat),
                    cost: model.costBadge(for: chat)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .task(id: model.showsCost ? chat.costTreeID : nil) { await model.observeCost(of: chat) }
            .contextMenu {
                if let chatMenu { chatMenu(chat) }
            }
        }
    }

    // MARK: Details

    private func detailsBlock(_ project: ChatProject) -> some View {
        CardBlock(title: L10n.string("details.title")) {
            DetailRow(label: L10n.string("details.owner"), value: model.ownerLabel)
            CardDivider()
            DetailRow(label: L10n.string("details.created"), value: project.createdAt.date.formatted(.dateTime.month(.abbreviated).day().year()))
                .accessibilityHint(project.createdAt.date.formatted(date: .complete, time: .shortened))
            if model.showsOrganization {
                CardDivider()
                DetailRow(label: L10n.string("details.organization"), value: model.organizationLabel)
            }
        }
    }
}

/// A titled group of rows on the surface color, like an inset grouped
/// section (`k-group`).
struct CardBlock<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            SectionLabel(title).padding(.horizontal, CoderMetrics.space4)
            VStack(spacing: 0) { content }
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(CoderColor.surfaceSecondary))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(CoderColor.border))
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }
}

struct CardDivider: View {
    var body: some View {
        Rectangle().fill(CoderColor.border).frame(height: 1)
    }
}

/// An icon tile, a title, an optional subtitle or trailing value and a chevron.
/// At accessibility sizes the tile, decorative, is left out and the value
/// goes under the title: beside them the title broke inside its words
/// ("Instructio" over "ns").
struct SetupRow: View {
    let systemImage: String
    let title: String
    var subtitle: String?
    var subtitleLines: Int? = 1
    var value: String?
    var valueColor = CoderColor.contentSecondary
    var isLoading = false
    var showsChevron = true
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let stacks = dynamicTypeSize.isAccessibilitySize
        Button(action: action) {
            HStack(spacing: CoderMetrics.space12) {
                if !stacks {
                    Image(systemName: systemImage)
                        .font(.system(size: 17))
                        .foregroundStyle(CoderColor.contentPrimary)
                        .frame(width: CoderMetrics.tileSize, height: CoderMetrics.tileSize)
                        .background(RoundedRectangle(cornerRadius: CoderMetrics.tileRadius).fill(CoderColor.surfaceTertiary))
                        .accessibilityHidden(true)
                }
                if !stacks, value != nil {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: CoderMetrics.space12) {
                            heading
                            Spacer(minLength: 0)
                            trailing
                        }
                        stackedHeading
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    if stacks { stackedHeading } else { heading }
                    Spacer(minLength: 0)
                    if !stacks { trailing }
                }
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CoderColor.contentSecondary)
                }
            }
            .padding(.horizontal, CoderMetrics.space16)
            .padding(.vertical, CoderMetrics.space12)
            .frame(minHeight: CoderMetrics.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!showsChevron)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
            if let subtitle {
                Text(verbatim: subtitle)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .lineLimit(subtitleLines)
                    .multilineTextAlignment(.leading)
            }
        }
    }

    private var stackedHeading: some View {
        VStack(alignment: .leading, spacing: 2) {
            heading
            trailing
        }
    }

    @ViewBuilder private var trailing: some View {
        if isLoading {
            ProgressView().controlSize(.small)
        } else if let value {
            Text(verbatim: value)
                .coderTextStyle(.callout)
                .foregroundStyle(valueColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A label and its value; at accessibility sizes the value goes under the
/// label, which beside it cut the date to "1 Nov 2…".
struct DetailRow: View {
    let label: String
    let value: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout())
        layout {
            Text(verbatim: label).coderTextStyle(.body).foregroundStyle(CoderColor.contentPrimary)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: CoderMetrics.space12) }
            if let value {
                Text(verbatim: value).coderTextStyle(.callout).foregroundStyle(CoderColor.contentSecondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, alignment: .leading)
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? CoderMetrics.space8 : 0)
        .frame(minHeight: CoderMetrics.rowMinHeight - 8)
        .accessibilityElement(children: .combine)
    }
}

/// A project chat: status, title, the primary diff status's pull request
/// icon and the owner (`ProjectChatRow.tsx:172-195`). No subtitle, time or
/// unread dot. When the title does not fit beside the metadata, the
/// metadata moves under it, as on screen 16.
struct ProjectChatRow: View {
    let chat: Chat
    let ownerLabel: String
    var cost: ProjectPageModel.CostBadge?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: CoderMetrics.space12) {
                ChatStatusGlyph(chat.shownStatus)
                if chat.asksWhileWorking { OpenQuestionGlyph() }
                title.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                metadata(avatarSize: 26)
            }
            HStack(spacing: CoderMetrics.space12) {
                ChatStatusGlyph(chat.shownStatus)
                if chat.asksWhileWorking { OpenQuestionGlyph() }
                VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                    title
                    HStack(spacing: CoderMetrics.space8) { metadata(avatarSize: 20) }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, CoderMetrics.space8)
        }
        .padding(.horizontal, CoderMetrics.space16)
        .frame(minHeight: CoderMetrics.rowMinHeight)
    }

    private var title: some View {
        Text(verbatim: chat.title)
            .coderTextStyle(.rowTitle)
            .foregroundStyle(CoderColor.contentPrimary)
            .lineLimit(1, atAccessibilitySizes: 3)
    }

    @ViewBuilder private func metadata(avatarSize: CGFloat) -> some View {
        if chat.shownStatus == .requiresAction { NeedsYouBadge() }
        if let indicator = PullRequestIndicator(diffStatus: chat.diffStatus) {
            PullRequestGlyph(indicator)
        }
        switch cost {
        case .loading:
            Capsule().fill(CoderColor.surfaceTertiary).frame(width: 40, height: 12)
                .accessibilityHidden(true)
        case .value(let total, let note):
            ChatCostValue(total: total, note: note, style: .badge)
        case nil:
            EmptyView()
        }
        AvatarView(name: ownerName, size: avatarSize)
            .accessibilityHidden(false)
            .accessibilityLabel(ownerLabel)
    }

    private var ownerName: String {
        [chat.ownerName, chat.ownerUsername].compactMap { $0 }.first { !$0.isEmpty } ?? "?"
    }
}

struct ProjectChatRowPlaceholder: View {
    var body: some View {
        HStack(spacing: CoderMetrics.space12) {
            Circle().fill(CoderColor.surfaceTertiary).frame(width: 20, height: 20)
            Capsule().fill(CoderColor.surfaceTertiary).frame(width: 180, height: 12)
            Spacer()
        }
        .padding(.horizontal, CoderMetrics.space16)
        .frame(minHeight: CoderMetrics.rowMinHeight)
        .redacted(reason: .placeholder)
        .accessibilityHidden(true)
    }
}
