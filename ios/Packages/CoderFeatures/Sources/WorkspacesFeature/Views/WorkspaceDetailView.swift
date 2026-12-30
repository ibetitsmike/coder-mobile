import CoderModels
import DesignKit
import PortsFeature
import QueryCache
import SwiftUI

/// Screens 22 and 23: one workspace, kept live by its model (docs/10,
/// docs/08 section 4). While a build runs, or after it failed, the build's
/// stages and log replace the agent sections.
public struct WorkspaceDetailView: View {
    @Bindable var model: WorkspaceDetailModel
    /// Nil when the user may not use Agents.
    let onAttachToChat: ((Workspace) -> Void)?
    let onOpenChat: (Chat) -> Void
    /// "Debug with Coder Agents"; nil hides it.
    let onDebugBuild: ((WorkspaceBuild) -> Void)?
    /// Closes the page once its workspace is gone (DECISIONS O13).
    let onDeleted: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.shellLayout) private var layout
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.toggleInspector) private var toggleInspector
    @SceneStorage("workspace.showsDetails") private var showsDetails = true
    @SceneStorage("workspace.detailsWidth") private var detailsWidth = 340.0
    @State private var paneWidth: CGFloat = 0
    @State private var showingBuildLog = false
    @State private var isVisible = false
    /// Build history, Build #N and timeline screens pushed over the detail.
    @State private var pushedScreens = 0
    /// At accessibility sizes, whether the name heading has scrolled under
    /// the bar, which then shows the name.
    @State private var headingScrolledAway = false
    @State private var headingHeight: CGFloat = 0

    public init(
        model: WorkspaceDetailModel,
        onAttachToChat: ((Workspace) -> Void)?,
        onOpenChat: @escaping (Chat) -> Void,
        onDebugBuild: ((WorkspaceBuild) -> Void)? = nil,
        onDeleted: @escaping () -> Void = {}
    ) {
        self.model = model
        self.onAttachToChat = onAttachToChat
        self.onOpenChat = onOpenChat
        self.onDebugBuild = onDebugBuild
        self.onDeleted = onDeleted
    }

    private var actions: WorkspaceActionsModel { model.actions }

    public var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.WorkspaceDetail")
#endif
        HStack(alignment: .top, spacing: 0) {
            ScrollViewReader { proxy in
                content
                    .onChange(of: showsDetails) { _, showing in
                        if showing, !hasSideColumn, let id = model.workspace?.latestBuild.id {
                            proxy.scrollTo(id, anchor: .top)
                        }
                    }
            }
            .onScrollGeometryChange(for: Bool.self) { [headingHeight] geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > headingHeight
            } action: { _, scrolledAway in
                if wrapsTitle { headingScrolledAway = scrolledAway }
            }
            .frame(maxWidth: layout == .regular ? 760 : .infinity)
            if hasSideColumn, let workspace = model.workspace {
                PaneDivider(reset: { detailsWidth = 340 }) { delta in
                    detailsWidth = clampedWidth(columnWidth - delta)
                }
                .zIndex(1)
                List { infoSections(workspace) }
                    .frame(width: columnWidth)
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { paneWidth = $0 }
        .onChange(of: toggleInspector) {
            if layout == .regular { showsDetails.toggle() }
        }
        // Regular pins the name and actions above the scrolling
        // sections (screen 32), as a bar the sections scroll under
        // behind the soft scroll edge effect.
        .safeAreaBar(edge: .top, spacing: 0) {
            if layout == .regular, let workspace = model.workspace {
                regularHeader(workspace)
                    .frame(maxWidth: hasSideColumn ? 720 + columnWidth : 720)
                    .padding(.horizontal, CoderMetrics.space20)
                    .padding(.top, CoderMetrics.space16)
                    .padding(.bottom, CoderMetrics.space12)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.isOffline, model.workspace != nil {
                OfflineLine(savedAt: model.shownConfirmedAt).offlineBannerLayout()
            }
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(model.workspace?.name ?? model.workspaceName)
        .navigationBarTitleDisplayMode(wrapsTitle ? .inline : .large)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbar { toolbar }
        // Regular puts the name and actions in one header row (screen 32).
        .toolbar(layout == .regular ? .hidden : .automatic, for: .navigationBar)
        .paneListMargins()
        .refreshable { await model.refresh() }
        .sheet(isPresented: $showingBuildLog) {
            BuildLogSheet(model: model)
        }
        .navigationDestination(item: startupLogs(in: .compact)) { logs in
            AgentLogsScreen(detail: model, logs: logs, isSheet: false)
                // The detail keeps streaming under the pushed logs; it
                // stops here when the stack pops past both.
                .onDisappear { if !isVisible { model.stop() } }
        }
        .sheet(item: startupLogs(in: .regular)) { logs in
            NavigationStack {
                AgentLogsScreen(detail: model, logs: logs, isSheet: true)
            }
        }
        .navigationDestination(item: buildHistory(in: .compact)) { history in
            BuildHistoryScreen(model: history, isSheet: false, onScreenAppear: pushedAppeared, onScreenDisappear: pushedDisappeared)
        }
        .sheet(item: buildHistory(in: .regular)) { history in
            NavigationStack {
                BuildHistoryScreen(model: history, isSheet: true, onScreenAppear: {}, onScreenDisappear: {})
            }
        }
        .navigationDestination(item: parameters(in: .compact)) { parameters in
            WorkspaceParametersScreen(model: parameters, isSheet: false, onScreenAppear: pushedAppeared, onScreenDisappear: pushedDisappeared)
        }
        .sheet(item: parameters(in: .regular)) { parameters in
            NavigationStack {
                WorkspaceParametersScreen(model: parameters, isSheet: true, onScreenAppear: {}, onScreenDisappear: {})
            }
            // A page, not the default form sheet: the parameters are a form
            // with a field per row (DECISIONS P33).
            .presentationSizing(.page)
        }
        .navigationDestination(item: timelineStage(in: .compact)) { stage in
            if let timeline = model.timings.timeline {
                BuildTimelineStageScreen(timeline: timeline, stage: stage, isSheet: false)
                    .onAppear(perform: pushedAppeared)
                    .onDisappear(perform: pushedDisappeared)
            }
        }
        .sheet(item: timelineStage(in: .regular)) { stage in
            if let timeline = model.timings.timeline {
                NavigationStack {
                    BuildTimelineStageScreen(timeline: timeline, stage: stage, isSheet: true)
                }
            }
        }
        .sheet(item: $model.sharing) { sharing in
            WorkspaceSharingSheet(model: sharing)
        }
        .sheet(item: $model.schedule, onDismiss: model.scheduleClosed) { schedule in
            WorkspaceScheduleSheet(model: schedule, canEdit: model.canUpdateSchedule, onSaved: model.scheduleSaved)
        }
        .alert(L10n.string("schedule.restart.title"), isPresented: $model.asksScheduleRestart) {
            Button(L10n.string("schedule.restart.now")) { model.restartForSchedule() }
            Button(L10n.string("schedule.restart.later"), role: .cancel) {}
        } message: {
            Text(L10n.string("schedule.restart.detail"))
        }
        .sheet(item: $model.portsSheet) { ports in
            PortsSheet(model: ports)
        }
        .onAppear {
            isVisible = true
            model.start()
        }
        .onChange(of: model.isOffline) { model.showListed() }
        .onDisappear {
            isVisible = false
            if model.startupLogs == nil, model.buildHistory == nil, model.parameters == nil, model.timings.selectedStage == nil {
                model.stop()
            }
        }
        .onChange(of: scenePhase) { old, new in
            if old == .background, new != .background { Task { await model.refresh() } }
        }
        .onChange(of: model.actions.parametersRequest, initial: true) { model.takeParametersRequest() }
        .onChange(of: model.workspace?.id) { model.takeParametersRequest() }
        // Only a delete seen from here: a page opened on a deleted
        // workspace stays.
        .onChange(of: model.workspace?.latestBuild.status) { old, new in
            if let old, old != .deleted, new == .deleted { onDeleted() }
        }
        .environment(\.isStatusStale, model.isOffline)
    }

    /// The bar's large title keeps one line, which at accessibility sizes
    /// left "coder-dev-jor…"; there the name heads the list instead.
    private var wrapsTitle: Bool {
        layout == .compact && dynamicTypeSize.isAccessibilitySize
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if wrapsTitle {
            ToolbarItem(placement: .principal) {
                if headingScrolledAway {
                    Text(verbatim: model.workspace?.name ?? model.workspaceName)
                        .font(.headline)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityShowsLargeContentViewer()
                } else {
                    Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                }
            }
        }
        if let workspace = model.workspace {
            if canFavorite(workspace) {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { actions.toggleFavorite(workspace) } label: {
                        Image(systemName: workspace.favorite ? "star.fill" : "star").foregroundStyle(CoderColor.contentPrimary)
                    }
                    .accessibilityLabel(L10n.string(workspace.favorite ? "detail.unfavorite" : "detail.favorite"))
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ToolbarItem(placement: .topBarTrailing) {
                actionsMenu(workspace)
            }
        }
    }


    private func canFavorite(_ workspace: Workspace) -> Bool {
        !model.isOffline && !isBuildMode(workspace) && workspace.ownerID == actions.currentUserID
    }

    private func actionsMenu(_ workspace: Workspace) -> some View {
        Menu {
            actionsMenuItems(workspace, includesFavorite: false, includesSharing: true)
        } label: {
            Image(systemName: "ellipsis").foregroundStyle(CoderColor.contentPrimary)
        }
        .accessibilityLabel(L10n.string("detail.actions"))
    }

    @ViewBuilder
    private func actionsMenuItems(_ workspace: Workspace, includesFavorite: Bool, includesSharing: Bool) -> some View {
        if includesFavorite, canFavorite(workspace) {
            Button { actions.toggleFavorite(workspace) } label: {
                Label(
                    L10n.string(workspace.favorite ? "detail.unfavorite" : "detail.favorite"),
                    systemImage: workspace.favorite ? "star.slash" : "star"
                )
            }
        }
        WorkspaceActionsMenuContent(
            workspace: workspace,
            surface: .detail,
            actions: actions,
            onAttachToChat: onAttachToChat.map { attach in { attach(workspace) } },
            excluding: layout == .regular ? noticeCommands : []
        )
        if !model.isOffline {
            Section {
                if includesSharing, let access = model.sharingAccess {
                    Button { model.showSharing() } label: {
                        Label(Self.sharingLabel(access), systemImage: Self.sharingSymbol(access))
                    }
                }
                Button { showBuildLog() } label: {
                    Label(L10n.string("detail.buildLog"), systemImage: "list.bullet.rectangle")
                }
                Button { model.showBuildHistory() } label: {
                    Label(L10n.string("history.title"), systemImage: "clock.arrow.circlepath")
                }
                Button { model.showParameters() } label: {
                    Label(L10n.string("parameters.screenTitle"), systemImage: "slider.horizontal.3")
                }
                Button { model.showSchedule() } label: {
                    Label(L10n.string("schedule.form.title"), systemImage: "calendar.badge.clock")
                }
            }
        }
    }

    private static func sharingLabel(_ access: WorkspaceSharingAccess) -> String {
        L10n.string(access == .manage ? "sharing.share" : "sharing.viewAccess")
    }

    private static func sharingSymbol(_ access: WorkspaceSharingAccess) -> String {
        access == .manage ? "square.and.arrow.up" : "person.2"
    }

    @ViewBuilder
    private var sharingButton: some View {
        if !model.isOffline, let access = model.sharingAccess {
            Button(Self.sharingLabel(access)) { model.showSharing() }
                .buttonStyle(DetailActionStyle(prominent: false, height: CoderMetrics.touchTarget))
                .hoverEffect(.highlight)
        }
    }

    private var hasSideColumn: Bool {
        layout == .regular && showsDetails && paneWidth >= 800 && !dynamicTypeSize.isAccessibilitySize
    }

    private var columnWidth: CGFloat { clampedWidth(detailsWidth) }

    private func clampedWidth(_ width: CGFloat) -> CGFloat {
        min(560, max(300, min(width, paneWidth - 481)))
    }

    private func infoSections(_ workspace: Workspace) -> some View {
        WorkspaceInfoSections(workspace: workspace, detail: model)
            .id(workspace.latestBuild.id)
    }

    /// The build's stages and log stand in for the detail while the build
    /// runs and after it failed (docs/10 screen 23).
    private func isBuildMode(_ workspace: Workspace) -> Bool {
        !model.isOffline && (activeBuildStatuses.contains(workspace.latestBuild.status) || workspace.latestBuild.status == .failed)
    }

    private var content: some View {
        List {
            if let workspace = model.workspace {
                if wrapsTitle {
                    Section {} header: {
                        Text(verbatim: workspace.name)
                            .coderTextStyle(.title)
                            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                            .foregroundStyle(CoderColor.contentPrimary)
                            .textCase(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, -16)
                            .accessibilityAddTraits(.isHeader)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headingHeight = $0 }
                    }
                    .listSectionSpacing(0)
                }
                if layout == .compact {
                    // An inset grouped row clips to its rounded corners, which
                    // cut the leading pill and subtitle glyphs; a header is
                    // not clipped.
                    Section {} header: {
                        header(workspace)
                            .textCase(nil)
                            .padding(.horizontal, -16)
                            .padding(.bottom, CoderMetrics.space4)
                            .accessibilityRemoveTraits(.isHeader)
                    }
                    .listSectionSpacing(0)
                }
                let notices = model.notices
                if !model.isOffline, !notices.isEmpty { noticeSection(notices) }
                if let error = model.buildError {
                    let build = workspace.latestBuild
                    Section {
                        BuildFailedAlert(error: error, onDebug: (model.isOffline ? nil : onDebugBuild).map { debug in
                            {
                                model.reportDebugClick(build)
                                debug(build)
                            }
                        })
                    }
                    .cardListRow()
                }
                if isBuildMode(workspace) {
                    BuildSections(model: model, workspace: workspace)
                } else {
                    if !model.isOffline, layout == .compact {
                        Section { actionButtons(workspace) }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                    if let deadline = model.deadline {
                        Section { scheduleRow(workspace, deadline: deadline) }
                    }
                    ForEach(workspaceAgents(workspace)) { agent in
                        agentSections(agent, workspace: workspace)
                    }
                    if let chat = model.chat {
                        Section {
                            Button { onOpenChat(chat) } label: { WorkspaceChatRow(chat: chat) }
                                .buttonStyle(.plain)
                                .hoverEffect(.highlight)
                                .surfaceListRow()
                        } header: {
                            SectionLabel(L10n.string("detail.chats")).padding(.horizontal, -16)
                        }
                    }
                    if !model.isOffline, workspace.latestBuild.job.completedAt != nil {
                        BuildTimelineSection(model: model.timings)
                    }
                    if !model.isOffline, layout == .compact {
                        Section {
                            buildHistoryRow
                            parametersRow
                            scheduleFormRow
                        }
                    }
                }
                if layout == .regular {
                    if !model.isOffline {
                        InlineBuildHistory(detail: model, workspace: workspace)
                            .id(workspace.id)
                    }
                    if showsDetails && !hasSideColumn { infoSections(workspace) }
                }
            } else if model.isOffline {
                Section {
                    Text(L10n.string(UIDevice.current.userInterfaceIdiom == .pad ? "offline.workspace.ipad" : "offline.workspace"))
                        .coderTextStyle(.rowTitle, size: 15)
                        .foregroundStyle(CoderColor.contentPrimary)
                }
                .listRowBackground(Color.clear)
            } else if model.state.status == .error {
                Section {
                    WorkspaceLoadErrorView(error: model.state.error, onRetry: model.retry)
                        .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                }
            }
        }
    }

    @ViewBuilder
    private func noticeSection(_ notices: [WorkspaceNotice]) -> some View {
        if layout == .regular {
            Section {
                ForEach(notices) { notice in
                    noticeCard(notice).surfaceListRow()
                }
            } header: {
                SectionLabel(L10n.format("detail.attention", notices.count)).padding(.horizontal, -16)
            }
        } else {
            Section {
                VStack(spacing: CoderMetrics.space8) {
                    ForEach(notices) { notice in noticeCard(notice) }
                }
            }
            .cardListRow()
        }
    }

    private func noticeCard(_ notice: WorkspaceNotice) -> some View {
        let busy = model.workspace.map { actions.inFlight[$0.id] != nil || actions.sequences[$0.id] != nil } ?? false
        return WorkspaceNoticeCard(notice: notice, busy: busy) { action in
            model.runNoticeAction(action) { openURL($0) }
        }
    }

    // MARK: Header

    private func header(_ workspace: Workspace) -> some View {
        let status = WorkspaceStatusDisplay(workspace)
        return FlowRow {
            WorkspaceStatusBadge(label: status.label, variant: status.variant, mark: status.mark)
            if workspace.outdated { CapsuleBadge(L10n.string("badge.outdated"), color: CoderColor.contentLink) }
            if let dormancy = DormancyBadge(workspace) { CapsuleBadge(dormancy.label, color: CoderColor.warning) }
            if !workspace.health.healthy { CapsuleBadge(L10n.string("badge.unhealthy"), color: CoderColor.warning) }
            metaText(workspace)
        }
    }

    /// Only the elapsed build time changes with the clock, so only it
    /// redraws every second.
    @ViewBuilder
    private func metaText(_ workspace: Workspace) -> some View {
        if showsElapsed(workspace) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
#if DEBUG
                let _ = StreamPerfSpans.count("tick.WorkspaceDetail")
#endif
                metaLabel(meta(workspace, now: context.date))
            }
        } else {
            metaLabel(meta(workspace, now: .now))
        }
    }

    private func metaLabel(_ text: String) -> some View {
        SeparatedText(text)
            .coderTextStyle(.code, size: 13)
            .foregroundStyle(CoderColor.contentSecondary)
            .lineLimit(2, atAccessibilitySizes: nil)
    }

    private func showsElapsed(_ workspace: Workspace) -> Bool {
        !model.isOffline && activeBuildStatuses.contains(workspace.latestBuild.status) && workspace.latestBuild.job.startedAt != nil
    }

    /// Screen 32: the name and status beside the actions, which wrap under
    /// them when the pane is too narrow for one row.
    private func regularHeader(_ workspace: Workspace) -> some View {
        let title = VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            Text(verbatim: workspace.name)
                .coderTextStyle(.rowTitle, size: 22)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(2)
            header(workspace)
        }
        let menu = HStack(spacing: CoderMetrics.space8) {
            sharingButton
            Button { showsDetails.toggle() } label: {
                Image(systemName: "sidebar.right")
                    .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel(L10n.string("detail.details"))
            .accessibilityAddTraits(showsDetails ? .isSelected : [])
            GlassCircleMenu { actionsMenuItems(workspace, includesFavorite: true, includesSharing: false) }
                .accessibilityLabel(L10n.string("detail.actions"))
        }
        let items = actions.items(for: workspace, surface: .detail, excluding: noticeCommands)
        let hasTerminal = !model.isOffline && actions.terminalService != nil && WorkspaceTerminalRequest.canOpen(workspace)
        let showsActions = !isBuildMode(workspace) && (!items.isEmpty || hasTerminal)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: CoderMetrics.space12) {
                title.layoutPriority(1)
                Spacer(minLength: 0)
                if showsActions {
                    HStack(spacing: CoderMetrics.space8) { buttons(items, workspace: workspace) }
                        .fixedSize()
                }
                menu
            }
            VStack(alignment: .leading, spacing: CoderMetrics.space12) {
                HStack(alignment: .top, spacing: CoderMetrics.space12) {
                    title.frame(maxWidth: .infinity, alignment: .leading)
                    menu
                }
                if showsActions {
                    ActionRowLayout(spacing: CoderMetrics.space8) { buttons(items, workspace: workspace) }
                }
            }
        }
    }

    /// "template · organization", or the elapsed build time while building,
    /// counted from the job's start as `WorkspaceBuildProgress.tsx:39` does.
    private func meta(_ workspace: Workspace, now: Date) -> String {
        let template = templateDisplayName(workspace)
        if showsElapsed(workspace), let started = workspace.latestBuild.job.startedAt {
            let elapsed = humanDurationShort(now.timeIntervalSince(started.date))
            return L10n.format("detail.meta.elapsed", template, elapsed)
        }
        return L10n.format("detail.meta", template, workspace.organizationName)
    }

    // MARK: Actions

    private var noticeCommands: Set<WorkspaceCommand> {
        Set(model.notices.flatMap(\.actions).compactMap(\.command))
    }

    private func actionButtons(_ workspace: Workspace) -> some View {
        let items = actions.items(for: workspace, surface: .detail)
        return ActionRowLayout(spacing: CoderMetrics.space8) { buttons(items, workspace: workspace) }
    }

    @ViewBuilder
    private func buttons(_ items: [WorkspaceActionItem], workspace: Workspace) -> some View {
        ForEach(items) { item in
            Button {
                if let command = item.command { actions.perform(command, on: workspace, surface: .detail) }
            } label: {
                ActionButtonLabel(title: item.label, systemImage: item.command?.systemImage ?? "hourglass")
            }
            .buttonStyle(DetailActionStyle(prominent: false))
            .hoverEffect(.highlight)
            .disabled(item.disabled)
        }
        // Like the web's built-in terminal app, only while it can open.
        if !model.isOffline, actions.terminalService != nil, WorkspaceTerminalRequest.canOpen(workspace) {
            Button { actions.openTerminal(workspace) } label: {
                ActionButtonLabel(title: L10n.string("detail.terminal"), systemImage: "apple.terminal")
            }
            .buttonStyle(DetailActionStyle(prominent: true, horizontalPadding: CoderMetrics.space16))
            .hoverEffect(.highlight)
            .layoutValue(key: ActionRowLeadsWhenWrapped.self, value: true)
        }
    }

    // MARK: Schedule (docs/08 section 5)

    /// The relative stop time and whether an hour can come off change with
    /// the clock, so they redraw every second.
    private func scheduleRow(_ workspace: Workspace, deadline: Date) -> some View {
        // At accessibility sizes the buttons go under the text: beside it
        // they leave the title a column too narrow for one word.
        let stacked = dynamicTypeSize.isAccessibilitySize
        let hasReason = reason(workspace, now: Date()) != nil
        let layout = AnyLayout(stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space12)) : AnyLayout(HStackLayout(spacing: CoderMetrics.space12))) {
            if stacked {
                scheduleText(workspace, deadline: deadline)
                if hasReason { scheduleReason(workspace) }
            } else {
                Image(systemName: "clock")
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
                scheduleText(workspace, deadline: deadline)
                Spacer(minLength: 0)
            }
            if model.canUpdateSchedule {
                // The web's minus and plus pair; the minus is an icon so
                // the caption keeps its width on a phone.
                HStack(spacing: CoderMetrics.space8) {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Button(action: model.subtractHour) {
                            Image(systemName: "minus")
                                .frame(width: 40)
                        }
                        .buttonStyle(DetailActionStyle(prominent: false, height: 40, horizontalPadding: 0))
                        .disabled(model.isOffline || !model.canSubtractHour)
                        .accessibilityLabel(L10n.string("detail.subtractHour"))
                    }
                    Button(L10n.string("detail.addHour"), action: model.addHour)
                        .buttonStyle(DetailActionStyle(prominent: false, height: 40, horizontalPadding: CoderMetrics.space16))
                        .disabled(model.isOffline || !model.canAddHour)
                }
                .fixedSize()
            }
        }
        return VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            layout
            if hasReason, !stacked { scheduleReason(workspace) }
        }
        .surfaceListRow()
    }

    private func scheduleText(_ workspace: Workspace, deadline: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L10n.format("detail.stopsAt", deadline.formatted(date: .omitted, time: .shortened)))
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
            TimelineView(.periodic(from: .now, by: 1)) { context in
#if DEBUG
                let _ = StreamPerfSpans.count("tick.WorkspaceDetail")
#endif
                let now = context.date
                let autostop = WorkspaceSchedule.autostop(workspace, activity: WorkspaceActivityStatus(workspace, now: now), now: now)
                Text(verbatim: autostop.message)
                    .coderTextStyle(.caption)
                    .foregroundStyle(autostop.danger ? CoderColor.destructive : CoderColor.contentSecondary)
            }
        }
    }

    private func reason(_ workspace: Workspace, now: Date) -> String? {
        let autostop = WorkspaceSchedule.autostop(workspace, activity: WorkspaceActivityStatus(workspace, now: now), now: now)
        guard autostop.kind != .shuttingDown, let change = workspace.latestBuild.deadlineChange else { return nil }
        return WorkspaceSchedule.deadlineReason(change, template: templateDisplayName(workspace), isRequiredStop: autostop.kind == .requiredStopSoon, now: now)
    }

    private func scheduleReason(_ workspace: Workspace) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let reason = reason(workspace, now: context.date) {
                Text(verbatim: reason).coderTextStyle(.caption).foregroundStyle(CoderColor.contentSecondary)
            }
        }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Agents

    @ViewBuilder
    private func agentSections(_ agent: WorkspaceAgent, workspace: Workspace) -> some View {
        let status = AgentStatusDisplay(agent)
        let items = model.metadata[agent.id] ?? []
        let showFiles = actions.hasFiles && !model.isOffline
            && workspace.latestBuild.status == .running
            && agent.displayApps.contains(.webTerminal)
        Section {
            if !items.isEmpty {
                MetadataTiles(items: items).surfaceListRow()
            } else {
                Text(verbatim: status.label)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .surfaceListRow()
            }
            if showFiles {
                filesRow(agent, workspace)
            }
            if !model.isOffline { startupLogsRow(agent) }
        } header: {
            HStack {
                SectionLabel(L10n.format("detail.agent", agent.name))
                Spacer()
                // Without tiles the row below already reads the status.
                if status.tone != .ready, !items.isEmpty {
                    Text(verbatim: status.label)
                        .coderTextStyle(.caption)
                        .foregroundStyle(status.tone == .warning ? CoderColor.warning : CoderColor.contentSecondary)
                        .textCase(nil)
                }
            }
            .padding(.horizontal, -16)
        }
        let apps = WorkspaceAppLink.visibleApps(agent)
        let showsPorts = model.showsPorts(agent)
        let ports = showsPorts ? model.ports[agent.id] ?? [] : []
        if !apps.isEmpty || (showsPorts && !model.isOffline) {
            Section {
                ForEach(apps, id: \.id) { app in
                    appRow(app, agent: agent, workspace: workspace)
                }
                ForEach(ports, id: \.port) { port in
                    portRow(port, agent: agent)
                }
                if showsPorts, !model.isOffline {
                    portsRow(agent)
                }
            } header: {
                SectionLabel(L10n.string("detail.open")).padding(.horizontal, -16)
            }
        }
    }

    private func appRow(_ app: WorkspaceApp, agent: WorkspaceAgent, workspace: Workspace) -> some View {
        let link = WorkspaceAppLink(app: app, workspace: workspace, agent: agent, deployment: actions.deploymentURL, region: model.region)
        let url: URL? = if case .url(let url) = link { url } else { nil }
        let opensTerminal = link == .terminal && actions.terminalService != nil
        return Button {
            if let url {
                openURL(url)
            } else if opensTerminal {
                actions.openTerminal(workspace, app: app, agent: agent)
            }
        } label: {
            OpenRow(
                systemImage: opensTerminal ? "apple.terminal" : "chevron.left.forwardslash.chevron.right",
                title: app.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? app.slug,
                detail: nil,
                isEnabled: !model.isOffline && (url != nil || opensTerminal)
            )
        }
        .buttonStyle(.plain)
        .disabled(model.isOffline || (url == nil && !opensTerminal))
        .surfaceListRow()
    }

    private func portRow(_ port: WorkspaceAgentListeningPort, agent: WorkspaceAgent) -> some View {
        let url = model.portURL(port.port, agent: agent)
        return Button { if let url { openURL(url) } } label: {
            OpenRow(systemImage: "globe", title: L10n.format("detail.port", String(port.port)), detail: port.processName, isEnabled: !model.isOffline && url != nil)
        }
        .buttonStyle(.plain)
        .disabled(model.isOffline)
        .surfaceListRow()
    }

    /// "Open ports" with the listening count (`PortForwardButton.tsx:87-99`)
    /// opens the agent's Ports sheet.
    private func portsRow(_ agent: WorkspaceAgent) -> some View {
        let count = model.ports[agent.id]?.count
        return Button { model.showPorts(agent) } label: {
            HStack(spacing: CoderMetrics.space12) {
                DetailRowIcon(systemName: "network")
                Text(L10n.string("detail.ports"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                Spacer(minLength: 0)
                if let count {
                    Text(verbatim: String(count))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { L10n.format("detail.ports.count", $0) } ?? L10n.string("detail.ports"))
        .surfaceListRow()
    }

    private func filesRow(_ agent: WorkspaceAgent, _ workspace: Workspace) -> some View {
        Button { actions.openFiles(workspace, agent: agent) } label: {
            HStack(spacing: CoderMetrics.space12) {
                DetailRowIcon(systemName: "folder")
                Text(L10n.string("files.title"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .surfaceListRow()
    }

    /// The open startup logs, for the presentation `layout` uses.
    private func startupLogs(in presentation: ShellLayout) -> Binding<AgentLogsModel?> {
        Binding(
            get: { layout == presentation ? model.startupLogs : nil },
            set: { model.startupLogs = $0 }
        )
    }

    private func startupLogsRow(_ agent: WorkspaceAgent) -> some View {
        Button { model.showStartupLogs(agentID: agent.id) } label: {
            HStack(spacing: CoderMetrics.space12) {
                DetailRowIcon(systemName: "text.alignleft")
                Text(L10n.string("agentLogs.title"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                Spacer(minLength: 0)
                AgentLogsBadgeView(badge: AgentLogsBadge(agent))
                Image(systemName: "chevron.right")
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .surfaceListRow()
    }

    private func buildHistory(in presentation: ShellLayout) -> Binding<BuildHistoryModel?> {
        Binding(
            get: { layout == presentation ? model.buildHistory : nil },
            set: { model.buildHistory = $0 }
        )
    }

    private func parameters(in presentation: ShellLayout) -> Binding<WorkspaceParametersModel?> {
        Binding(
            get: { layout == presentation ? model.parameters : nil },
            set: { model.parameters = $0 }
        )
    }

    private func timelineStage(in presentation: ShellLayout) -> Binding<BuildTimeline.Stage?> {
        Binding(
            get: { layout == presentation ? model.timings.selectedStage : nil },
            set: { model.timings.selectedStage = $0 }
        )
    }

    /// A pushed screen restarts the detail if a pop stopped it; the detail
    /// stops once neither it nor any pushed screen shows. The check waits
    /// a moment because a pop can end one screen before the next appears.
    private func pushedAppeared() {
        pushedScreens += 1
        model.start()
    }

    private func pushedDisappeared() {
        pushedScreens -= 1
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            if !isVisible, pushedScreens == 0 { model.stop() }
        }
    }

    private var buildHistoryRow: some View {
        navigationRow(L10n.string("history.title"), systemImage: "clock.arrow.circlepath", action: model.showBuildHistory)
    }

    private var parametersRow: some View {
        navigationRow(L10n.string("parameters.screenTitle"), systemImage: "slider.horizontal.3") { model.showParameters() }
    }

    private var scheduleFormRow: some View {
        navigationRow(L10n.string("schedule.form.title"), systemImage: "calendar.badge.clock") { model.showSchedule() }
    }

    private func navigationRow(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: CoderMetrics.space12) {
                DetailRowIcon(systemName: systemImage)
                Text(verbatim: title)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .surfaceListRow()
    }

    private func showBuildLog() {
        model.showBuildLog()
        showingBuildLog = true
    }
}

/// Scripts still running, or that starting went wrong (`AgentRow.tsx:495-525`).
struct AgentLogsBadgeView: View {
    let badge: AgentLogsBadge

    var body: some View {
        switch badge {
        case .none:
            EmptyView()
        case .running(let count):
            HStack(spacing: CoderMetrics.space4) {
                ProgressView().controlSize(.mini)
                Text(verbatim: "\(count)")
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.format("agentLogs.running", count))
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(CoderColor.warning)
                .accessibilityLabel(L10n.string("agentLogs.problem"))
        }
    }
}

/// The detail screen's capsule buttons (screen 22): tighter than the
/// DesignKit action styles so three fit across a phone.
struct DetailActionStyle: ButtonStyle {
    let prominent: Bool
    var height: CGFloat = 52
    var horizontalPadding: CGFloat = CoderMetrics.space12
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        // A wrapped label in a capsule reads as a lozenge, so accessibility
        // sizes use DesignKit's rounded rectangle.
        if dynamicTypeSize.isAccessibilitySize {
            styled(configuration, in: RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous))
        } else {
            styled(configuration, in: Capsule())
        }
    }

    private func styled(_ configuration: Configuration, in shape: some Shape) -> some View {
        configuration.label
            .coderTextStyle(.rowTitle, size: 17)
            .foregroundStyle(prominent ? CoderColor.contentInvert : CoderColor.contentPrimary)
            .padding(.horizontal, horizontalPadding)
            .frame(minHeight: height)
            .background(shape.fill(prominent ? CoderColor.surfaceInvertPrimary : CoderColor.surfaceTertiary))
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

/// An icon and title that shrink a little before they truncate, which
/// only happens when one button is wider than the whole row. At
/// accessibility sizes the title wraps instead ("Update and r…").
struct ActionButtonLabel: View {
    let title: String
    let systemImage: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: CoderMetrics.space8) {
            Image(systemName: systemImage)
            if dynamicTypeSize.isAccessibilitySize {
                Text(title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(title).lineLimit(1).minimumScaleFactor(0.85)
            }
        }
        .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? CoderMetrics.space8 : 0)
        .frame(maxWidth: .infinity)
    }
}

/// Marks the button that moves to the front when the action row wraps.
struct ActionRowLeadsWhenWrapped: LayoutValueKey {
    static let defaultValue = false
}

/// Screen 22's action row: buttons in the web's order, wrapping onto a new
/// row like the web's `flex-wrap` (`WorkspaceActions.tsx:166-169`) instead
/// of truncating. Each row's buttons get their natural width plus an equal
/// share of the row's leftover width. Screen 22 ends its one row with the
/// prominent Terminal; once the row wraps, Terminal leads so it does not
/// end up last in a grid.
struct ActionRowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let natural = rows.map { $0.natural + spacing * CGFloat(max($0.indices.count - 1, 0)) }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? natural, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            let available = bounds.width - spacing * CGFloat(row.indices.count - 1)
            let extra = max(available - row.natural, 0) / CGFloat(row.indices.count)
            var x = bounds.minX
            for (index, natural) in zip(row.indices, row.widths) {
                let width = min(natural + extra, bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: row.height))
                x += width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var widths: [CGFloat] = []
        var natural: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        // A button wider than the row gets the row's width, so it is
        // measured there: a label that wraps (accessibility sizes) is taller.
        let sizes = subviews.map { subview in
            let natural = subview.sizeThatFits(.unspecified)
            guard natural.width > width else { return natural }
            return CGSize(width: width, height: subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
        }
        let oneRow = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(subviews.count - 1, 0))
        var order = Array(subviews.indices)
        if oneRow > width, let lead = order.firstIndex(where: { subviews[$0][ActionRowLeadsWhenWrapped.self] }) {
            order.insert(order.remove(at: lead), at: 0)
        }
        var rows: [Row] = []
        var current = Row()
        for index in order {
            let size = sizes[index]
            let needed = current.natural + spacing * CGFloat(current.indices.count) + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.indices.append(index)
            current.widths.append(size.width)
            current.natural += size.width
            current.height = max(current.height, size.height)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

/// A row's leading symbol. At accessibility sizes the symbol outgrows its
/// 24 pt column and runs into the title, or squeezes it until a word
/// breaks, so it is left out; the row's text still says what it is.
struct DetailRowIcon: View {
    let systemName: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if !dynamicTypeSize.isAccessibilitySize {
            Image(systemName: systemName)
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(width: 24)
                .accessibilityHidden(true)
        }
    }
}

/// An app or port row of the "Open" section. At accessibility sizes the
/// title wraps and the detail goes under it: on one line, the title
/// truncates after its first word.
struct OpenRow: View {
    let systemImage: String
    let title: String
    let detail: String?
    let isEnabled: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: CoderMetrics.space12) {
            DetailRowIcon(systemName: systemImage)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                    titleText.fixedSize(horizontal: false, vertical: true)
                    detailText?.fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            } else {
                titleText.lineLimit(1)
                Spacer(minLength: 0)
                detailText?.lineLimit(1)
            }
            if isEnabled {
                Image(systemName: "arrow.up.right.square")
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }

    private var titleText: some View {
        Text(verbatim: title)
            .coderTextStyle(.rowTitle)
            .foregroundStyle(CoderColor.contentPrimary)
    }

    private var detailText: (some View)? {
        detail.map {
            Text(verbatim: $0)
                .coderTextStyle(.code, size: 14)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }
}

/// The agent's metadata items as tiles; a bar only for a percentage or a ratio.
struct MetadataTiles: View {
    let items: [AgentMetadataItem]

    var body: some View {
        MetadataGrid(spacing: CoderMetrics.space16) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: item.label)
                        .coderTextStyle(.label)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(2)
                    TileValue(text: item.status == .loading ? "…" : item.value)
                        .coderTextStyle(.rowTitle, size: 17)
                        .foregroundStyle(item.status == .error ? CoderColor.destructive : item.status == .stale ? CoderColor.contentSecondary : CoderColor.contentPrimary)
                    if let meter = item.meter {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(CoderColor.surfaceTertiary)
                                Capsule().fill(CoderColor.contentLink).frame(width: proxy.size.width * min(max(meter, 0), 1))
                            }
                        }
                        .frame(height: 6)
                        .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, CoderMetrics.space12)
    }
}

/// A tile's value on one line, or else broken only between words: a
/// squeezed Text breaks inside a number ("41/10" over "0 GB"), so each
/// word stays whole and shrinks if it alone is too wide.
private struct TileValue: View {
    let text: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(verbatim: text).lineLimit(1)
            FlowRow(spacing: CoderMetrics.space4, lineSpacing: 0) {
                ForEach(Array(text.split(separator: " ").enumerated()), id: \.offset) { _, word in
                    Text(verbatim: String(word)).lineLimit(1).minimumScaleFactor(0.5)
                }
            }
        }
    }
}

/// The chat bound to this workspace (docs/10 screen 22, "Agent chats here").
/// At accessibility sizes the title and summary wrap and the diff goes
/// under them: on one line, the title shows only its first word.
struct WorkspaceChatRow: View {
    let chat: Chat
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                HStack(alignment: .firstTextBaseline, spacing: CoderMetrics.space12) {
                    ChatStatusGlyph(chat.shownStatus)
                    VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                        title.fixedSize(horizontal: false, vertical: true)
                        summary?.fixedSize(horizontal: false, vertical: true)
                        if chat.shownStatus == .requiresAction { NeedsYouBadge() }
                        diff
                    }
                    Spacer(minLength: 0)
                }
            } else {
                HStack(spacing: CoderMetrics.space12) {
                    ChatStatusGlyph(chat.shownStatus)
                    VStack(alignment: .leading, spacing: 2) {
                        title.lineLimit(1)
                        summary?.lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if chat.shownStatus == .requiresAction { NeedsYouBadge() }
                    diff
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var title: some View {
        Text(verbatim: chat.title)
            .coderTextStyle(.rowTitle)
            .foregroundStyle(CoderColor.contentPrimary)
    }

    private var summary: (some View)? {
        chat.lastTurnSummary.flatMap { $0.isEmpty ? nil : $0 }.map { summary in
            Text(verbatim: summary)
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }

    @ViewBuilder
    private var diff: some View {
        if let diff = chat.diffStatus, diff.additions > 0 || diff.deletions > 0 {
            HStack(spacing: 6) {
                Text(verbatim: "+\(diff.additions)").foregroundStyle(CoderColor.gitAddedBright)
                Text(verbatim: "\u{2212}\(diff.deletions)").foregroundStyle(CoderColor.gitDeletedBright)
            }
            .coderTextStyle(.code, size: 13)
        }
    }
}

/// Lays its children out in rows, wrapping when the width runs out.
/// Three equal columns, or two when the widest tile would not fit; text then
/// wraps to a second line. The web wraps tiles at their natural width
/// (`AgentMetadata.tsx`), and real templates have labels such as
/// "MEMORY USAGE (HOST)" that a fixed three column grid truncates.
struct MetadataGrid: Layout {
    var spacing: CGFloat
    var maxColumns = 3

    private func columns(for width: CGFloat, subviews: Subviews) -> Int {
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        guard widest > 0 else { return maxColumns }
        let fitting = Int(((width + spacing) / (widest + spacing)).rounded(.down))
        return min(maxColumns, max(min(2, subviews.count), fitting))
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let count = columns(for: width, subviews: subviews)
        let columnWidth = max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
        var frames: [CGRect] = []
        var y: CGFloat = 0
        for rowStart in stride(from: 0, to: subviews.count, by: count) {
            let row = rowStart..<min(rowStart + count, subviews.count)
            let heights = row.map { subviews[$0].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height }
            let rowHeight = heights.max() ?? 0
            for (offset, index) in row.enumerated() {
                let x = CGFloat(offset) * (columnWidth + spacing)
                frames.append(CGRect(x: x, y: y, width: columnWidth, height: heights[index - rowStart]))
            }
            y += rowHeight + spacing
        }
        return frames
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let height = frames(width: width, subviews: subviews).map(\.maxY).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }
}
