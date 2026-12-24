import CoderModels
import DesignKit
import QueryCache
import SwiftUI

/// "Build history" (`HistorySidebar.tsx`): the workspace's builds, newest
/// first, each opening its Build #N screen.
struct BuildHistoryScreen: View {
    @Bindable var model: BuildHistoryModel
    let isSheet: Bool
    /// The detail keeps streaming while this screen or a build it opened
    /// shows; these tell it when one appears or goes.
    let onScreenAppear: () -> Void
    let onScreenDisappear: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let builds = model.builds {
                if builds.isEmpty {
                    Section {
                        Text(L10n.string("history.empty"))
                            .coderTextStyle(.callout)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .listRowBackground(Color.clear)
                    }
                } else {
                    Section {
                        ForEach(builds) { build in
                            Button { model.open(build) } label: {
                                BuildHistoryRowView(row: BuildHistoryRow(build))
                            }
                            .buttonStyle(.plain)
                            .surfaceListRow()
                        }
                    }
                    footer
                }
            } else if model.state.status == .error {
                Section {
                    loadError(L10n.string("history.loadFailed"))
                        .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(0..<8, id: \.self) { _ in
                        BuildHistoryRowView(row: nil).surfaceListRow()
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.string("timeline.loading"))
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("history.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { dismiss() }
                }
            }
        }
        .navigationDestination(item: $model.openBuild) { build in
            WorkspaceBuildScreen(model: build)
                .onAppear(perform: onScreenAppear)
                .onDisappear(perform: onScreenDisappear)
        }
        .onAppear {
            model.start()
            onScreenAppear()
        }
        .onDisappear {
            if model.openBuild == nil { model.stop() }
            onScreenDisappear()
        }
    }

    @ViewBuilder
    private var footer: some View {
        if model.loadMoreFailed {
            Section {
                loadError(L10n.string("history.loadMoreFailed"))
                    .listRowBackground(Color.clear)
            }
        } else if model.hasMore {
            Section {
                Button { model.showMore() } label: {
                    HStack(spacing: CoderMetrics.space8) {
                        if model.isLoadingMore {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.down").accessibilityHidden(true)
                        }
                        Text(L10n.string("history.showMore"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(DetailActionStyle(prominent: false, horizontalPadding: CoderMetrics.space16))
                .disabled(model.isLoadingMore)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    private func loadError(_ message: String) -> some View {
        VStack(spacing: CoderMetrics.space12) {
            Text(verbatim: message)
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
                .multilineTextAlignment(.center)
            Button(L10n.string("error.retry")) { model.retry() }
                .buttonStyle(DetailActionStyle(prominent: false, horizontalPadding: CoderMetrics.space16))
        }
        .frame(maxWidth: .infinity)
    }
}

/// `WorkspaceBuildData`: the transition's icon in the job's color, who
/// started it and why, and when. A nil row draws the loading placeholder.
struct BuildHistoryRowView: View {
    let row: BuildHistoryRow?

    var body: some View {
        HStack(spacing: CoderMetrics.space12) {
            if let row {
                BuildIconView(transition: row.build.transition, jobStatus: row.build.job.status)
            } else {
                Circle().fill(CoderColor.surfaceTertiary).frame(width: 16, height: 16).frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 2) {
                if let row {
                    Text(verbatim: row.title)
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                    if let reason = row.reason {
                        Text(verbatim: reason)
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        SeparatedText(row.result + SeparatedText.separator + row.time(now: context.date))
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                } else {
                    Text(verbatim: "Start by coder").coderTextStyle(.rowTitle).redacted(reason: .placeholder)
                    Text(verbatim: "an hour ago").coderTextStyle(.caption).redacted(reason: .placeholder)
                }
            }
            Spacer(minLength: 0)
            if row != nil {
                Image(systemName: "chevron.right")
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row?.accessibilityLabel(now: .now) ?? "")
    }
}

/// `BuildIcon`: play, stop or trash in the job status's color
/// (`BuildIcon.tsx:20-38`).
struct BuildIconView: View {
    let transition: WorkspaceTransition
    let jobStatus: ProvisionerJobStatus
    var size: CGFloat = 15

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 24)
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch transition {
        case .start: "play.fill"
        case .stop: "stop.fill"
        case .delete: "trash"
        case .unknown: "questionmark"
        }
    }

    private var color: Color {
        switch jobStatus {
        case .pending: CoderColor.contentSecondary
        case .running: CoderColor.contentPrimary
        case .succeeded: CoderColor.success
        case .canceling, .canceled: CoderColor.warning
        case .failed: CoderColor.destructive
        case .unknownStatus, .unknown: CoderColor.contentDisabled
        }
    }
}

/// Build #N (`WorkspaceBuildPageView.tsx`): who ran it, its stats, the
/// warnings the web shows over the log, the timeline, then the stages and
/// log.
struct WorkspaceBuildScreen: View {
    @Bindable var model: WorkspaceBuildDetailModel
    @State private var copiedCommand = false

    var body: some View {
        let build = model.build
        let jobStatus = build.job.status
        List {
            Section {
                HStack(spacing: CoderMetrics.space12) {
                    BuildIconView(transition: build.transition, jobStatus: jobStatus, size: 20)
                    Text(verbatim: build.initiatorName)
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                }
                .accessibilityElement(children: .combine)
                .surfaceListRow()
                ForEach(model.stats()) { stat in
                    fact(stat.label, stat.value)
                }
            }
            if let command = model.orphanCommand {
                Section { orphanNotice(command) }
                    .cardListRow()
            }
            if model.logsOverflowed {
                Section { notice(Text(verbatim: L10n.string("buildDetail.overflowed")), tint: CoderColor.warning) }
                    .cardListRow()
            }
            if build.job.completedAt != nil {
                BuildTimelineSection(model: model.timings)
            }
            let stages = model.log.stages(jobStatus: jobStatus)
            if !stages.isEmpty {
                Section {
                    ForEach(stages) { stage in BuildStageRow(stage: stage) }
                }
            }
            BuildLogSection(log: model.log, isActive: jobStatus == .running || jobStatus == .pending)
            parameters
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: Binding(get: { model.timings.selectedStage }, set: { model.timings.selectedStage = $0 })) { stage in
            if let timeline = model.timings.timeline {
                BuildTimelineStageScreen(timeline: timeline, stage: stage, isSheet: false)
            }
        }
        .onAppear { model.start() }
    }

    private func fact(_ label: String, _ value: String?) -> some View {
        LabeledContent {
            Text(verbatim: value ?? L10n.string("parameters.hiddenValue"))
                .coderTextStyle(.callout)
                .foregroundStyle(value == nil ? CoderColor.contentSecondary : CoderColor.contentPrimary)
                .multilineTextAlignment(.trailing)
        } label: {
            Text(verbatim: label)
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
        }
        .surfaceListRow()
    }

    @ViewBuilder
    private var parameters: some View {
        if model.parametersFailed || !model.parameters.isEmpty {
            Section {
                if model.parametersFailed {
                    HStack {
                        Text(verbatim: L10n.string("buildDetail.parametersFailed"))
                            .coderTextStyle(.callout)
                            .foregroundStyle(CoderColor.contentSecondary)
                        Spacer(minLength: CoderMetrics.space8)
                        Button(L10n.string("error.retry")) { model.loadParameters() }
                            .buttonStyle(.plain)
                            .coderTextStyle(.rowTitle, size: 15)
                            .foregroundStyle(CoderColor.contentLink)
                    }
                    .surfaceListRow()
                }
                ForEach(model.parameters) { fact($0.title, $0.value) }
            } header: {
                SectionLabel(L10n.string("buildDetail.parameters")).padding(.horizontal, -16)
            }
        }
    }

    /// The web sets the command in code. Its hyphens do not break, so
    /// `--orphan` stays whole, and Copy puts the plain command on the
    /// pasteboard since a selection would carry the non-breaking hyphens.
    private func orphanNotice(_ command: String) -> some View {
        let shown = command.replacingOccurrences(of: "-", with: "\u{2011}")
        var text = AttributedString(L10n.format("buildDetail.orphan", shown))
        if let range = text.range(of: shown) {
            text[range].font = CoderTextStyle.code.font(size: 14)
        }
        return notice(Text(text), tint: CoderColor.destructive) {
            Button {
                UIPasteboard.general.string = command
                copiedCommand = true
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    copiedCommand = false
                }
            } label: {
                Label(L10n.string(copiedCommand ? "buildDetail.copied" : "buildDetail.copyCommand"), systemImage: copiedCommand ? "checkmark" : "doc.on.doc")
                    .coderTextStyle(.rowTitle, size: 15)
                    .foregroundStyle(CoderColor.contentLink)
            }
            .buttonStyle(.plain)
        }
    }

    private func notice(_ text: Text, tint: Color, @ViewBuilder accessory: () -> some View = { EmptyView() }) -> some View {
        CardIconStack {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(tint)
                .accessibilityHidden(true)
        } content: {
            VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                text
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                accessory()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .cardChrome(border: tint.opacity(0.5))
        .accessibilityElement(children: .contain)
    }
}
