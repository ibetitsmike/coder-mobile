import CoderModels
import DesignKit
import QueryCache
import SwiftUI

struct InlineBuildHistory: View {
    let detail: WorkspaceDetailModel
    @State private var history: BuildHistoryModel

    init(detail: WorkspaceDetailModel, workspace: Workspace) {
        self.detail = detail
        _history = State(initialValue: BuildHistoryModel(
            workspaceID: workspace.id, workspaceKey: detail.key, cache: detail.cache, service: detail.service
        ))
    }

    var body: some View {
        Section {
            if let builds = history.builds {
                if builds.isEmpty {
                    Text(L10n.string("history.empty")).surfaceListRow()
                }
                ForEach(builds.prefix(3)) { build in
                    Button { history.open(build) } label: { row(build) }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                        .surfaceListRow()
                }
                if builds.count > 3 || history.hasMore {
                    Button(L10n.string("history.showMore")) { detail.showBuildHistory() }
                        .foregroundStyle(CoderColor.contentLink)
                        .hoverEffect(.highlight)
                        .surfaceListRow()
                }
            } else if history.state.status == .error {
                WorkspaceLoadErrorView(error: history.state.error, onRetry: history.retry).surfaceListRow()
            } else {
                ProgressView().surfaceListRow()
            }
        } header: {
            SectionLabel(L10n.string("history.title")).padding(.horizontal, -16)
        }
        .onAppear { history.start() }
        .onDisappear { history.stop() }
        .sheet(item: $history.openBuild) { build in
            NavigationStack {
                WorkspaceBuildScreen(model: build)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(role: .confirm) { history.openBuild = nil }
                        }
                    }
            }
        }
    }

    private func row(_ build: WorkspaceBuild) -> some View {
        let row = BuildHistoryRow(build)
        return StackingRow(fills: true, spacerMinLength: CoderMetrics.space8) {
            Text(verbatim: L10n.format("buildDetail.title", String(build.buildNumber)) + SeparatedText.separator + row.title)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
        } trailing: {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                SeparatedText([row.result, row.time(now: context.date), WorkspaceBuildDetailModel.duration(build)]
                    .joined(separator: SeparatedText.separator))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .contentShape(Rectangle())
    }
}

struct WorkspaceInfoSections: View {
    let workspace: Workspace
    let detail: WorkspaceDetailModel
    @State private var parameters: WorkspaceParametersModel

    init(workspace: Workspace, detail: WorkspaceDetailModel) {
        self.workspace = workspace
        self.detail = detail
        _parameters = State(initialValue: WorkspaceParametersModel(
            workspace: workspace, service: detail.service,
            dashboardURL: detail.actions.dashboardURL(workspace, path: "/settings/parameters"),
            permissions: { [weak detail] in detail?.permissions }
        ))
    }

    var body: some View {
        Section {
            info("filter.status", WorkspaceStatusDisplay(workspace).label)
            info("filter.template", templateDisplayName(workspace))
            TimelineView(.periodic(from: .now, by: 30)) { context in
                info("detail.lastUsed", lastUsedText(workspace.lastUsedAt.date, now: context.date))
            }
            .surfaceListRow()
            if let deletion = workspace.deletingAt {
                info("detail.deletion", deletion.date.formatted(date: .abbreviated, time: .shortened))
            }
        } header: {
            SectionLabel(L10n.string("detail.details")).padding(.horizontal, -16)
        }
        .onChange(of: detail.isOffline) {
            if !detail.isOffline, parameters.phase == .failed {
                parameters.retry()
            }
        }
        if !detail.isOffline {
            Section {
                switch parameters.phase {
                case .loading:
                    ProgressView().surfaceListRow()
                case .failed:
                    WorkspaceLoadErrorView(error: parameters.error, onRetry: parameters.retry).surfaceListRow()
                case .loaded:
                    let rows = parameters.form.rows
                    if let version = parameters.versionNote {
                        Text(verbatim: version).coderTextStyle(.caption).surfaceListRow()
                    }
                    if rows.isEmpty {
                        Text(L10n.string("parameters.empty")).coderTextStyle(.callout).surfaceListRow()
                    }
                    ForEach(rows) { row in
                        LabeledContent {
                            WorkspaceParameterValueText(row: row)
                        } label: {
                            Text(verbatim: row.title)
                                .coderTextStyle(.callout)
                                .foregroundStyle(CoderColor.contentSecondary)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(row.accessibilityTitle)
                        .accessibilityValue(row.accessibilityValue)
                        .surfaceListRow()
                    }
                }
            } header: {
                Button { detail.showParameters() } label: {
                    HStack {
                        SectionLabel(L10n.string("parameters.screenTitle"))
                        Spacer()
                        Image(systemName: "slider.horizontal.3")
                    }
                    .frame(minHeight: CoderMetrics.touchTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .padding(.horizontal, -16)
            }
            .onAppear { parameters.load() }
        }
    }

    private func info(_ label: String, _ value: String) -> some View {
        LabeledContent {
            Text(verbatim: value).foregroundStyle(CoderColor.contentPrimary)
        } label: {
            Text(L10n.string(label)).foregroundStyle(CoderColor.contentSecondary)
        }
        .coderTextStyle(.callout)
        .surfaceListRow()
    }
}
