import CoderAPI
import CoderModels
import DesignKit
import SwiftUI

/// Select mode's actions: Start, Stop, Update… and the More menu, or
/// the run's progress with Cancel Remaining. In the compact bottom toolbar
/// and in the regular sidebar's glass bar.
struct WorkspaceBatchBar: View {
    let batch: WorkspaceBatchModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if batch.isRunning {
            progress
        } else {
            HStack(spacing: CoderMetrics.space8) {
                item(.start)
                Spacer(minLength: 0)
                item(.stop)
                    .modifier(WorkspaceBatchStopConfirmation(batch: batch))
                Spacer(minLength: 0)
                item(.update)
                Spacer(minLength: 0)
                moreActions
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func item(_ action: WorkspaceBatchAction) -> some View {
        let title = batch.label(action)
        let accessibilityLabel = batch.accessibilityLabel(action)
        return Button { batch.perform(action) } label: {
            WorkspaceBatchBarLabel(
                systemImage: action.systemImage, title: title, count: batch.shownCount(action),
                iconOnly: dynamicTypeSize.isAccessibilitySize
            )
        }
        .buttonStyle(.plain)
        .disabled(batch.eligible(action).isEmpty)
        .accessibilityLabel(Text(verbatim: accessibilityLabel))
        .accessibilityShowsLargeContentViewer { Label(accessibilityLabel, systemImage: action.systemImage) }
    }

    private var moreActions: some View {
        let name = L10n.string(batch.allowsDelete ? "batch.more" : "batch.favorites")
        let image = batch.allowsDelete ? "ellipsis" : "star"
        let canDelete = !batch.eligible(.delete).isEmpty
        let favorite = batch.eligible(.favorite).count
        let unfavorite = batch.eligible(.unfavorite).count
        return Menu {
            Button { batch.perform(.favorite) } label: { Label(batch.label(.favorite), systemImage: "star") }
                .disabled(favorite == 0)
                .accessibilityLabel(Text(verbatim: batch.accessibilityLabel(.favorite)))
            Button { batch.perform(.unfavorite) } label: { Label(batch.label(.unfavorite), systemImage: "star.slash") }
                .disabled(unfavorite == 0)
                .accessibilityLabel(Text(verbatim: batch.accessibilityLabel(.unfavorite)))
            if batch.allowsDelete {
                Divider()
                Button(role: .destructive) { batch.perform(.delete) } label: {
                    Label(batch.label(.delete), systemImage: WorkspaceBatchAction.delete.systemImage)
                }
                .disabled(!canDelete)
                .accessibilityLabel(Text(verbatim: batch.accessibilityLabel(.delete)))
            }
        } label: {
            WorkspaceBatchBarLabel(systemImage: image, title: name, count: nil, iconOnly: dynamicTypeSize.isAccessibilitySize)
        }
        .buttonStyle(.plain)
        .disabled(favorite == 0 && unfavorite == 0 && !canDelete)
        .accessibilityLabel(Text(name))
        .accessibilityShowsLargeContentViewer { Label(name, systemImage: image) }
    }

    private var progress: some View {
        // At accessibility sizes Cancel Remaining goes under the text,
        // which beside it had a column too narrow for a word.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space8))
            : AnyLayout(HStackLayout(spacing: CoderMetrics.space12))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                if let progress = batch.progress {
                    ProgressView(value: Double(progress.completed), total: Double(max(progress.total, 1)))
                        .tint(CoderColor.contentPrimary)
                }
                Text(verbatim: batch.progressText ?? "")
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button(action: batch.cancelRemaining) {
                Text(L10n.string("batch.cancelRemaining")).multilineTextAlignment(.leading)
            }
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentPrimary)
            .frame(minHeight: CoderMetrics.touchTarget)
            .accessibilityLabel(Text(L10n.string("batch.cancelRemaining.accessibility")))
        }
    }
}

/// An icon over a short label; at accessibility sizes the icon and the
/// label's count, if any, which the Large Content Viewer names. Always at
/// least 44 pt square.
struct WorkspaceBatchBarLabel: View {
    let systemImage: String
    let title: String
    let count: Int?
    let iconOnly: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: systemImage)
                .scaledGlyph(size: 17, weight: .medium)
            if !iconOnly {
                Text(verbatim: title)
                    .font(.caption2)
                    .lineLimit(1)
            } else if let count {
                Text(count, format: .number)
                    .font(.caption2.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(CoderColor.contentPrimary.opacity(isEnabled ? 1 : 0.35))
        .frame(minWidth: CoderMetrics.touchTarget, minHeight: CoderMetrics.touchTarget)
        .contentShape(Rectangle())
    }
}

/// A row's result in the last run.
struct WorkspaceBatchOutcomeLine: View {
    let outcome: WorkspaceBatchOutcome

    var body: some View {
        switch outcome {
        case .succeeded:
            Label(L10n.string("batch.outcome.succeeded"), systemImage: "checkmark.circle")
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.success)
        case .failed(let message, let detail):
            VStack(alignment: .leading, spacing: 2) {
                Label(message, systemImage: "exclamationmark.circle")
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.destructive)
                if let detail {
                    Text(verbatim: detail)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
            }
        case .notStarted:
            Label(L10n.string("batch.outcome.notStarted"), systemImage: "pause.circle")
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        case .resumes:
            Label(L10n.string("batch.outcome.resumes"), systemImage: "arrow.clockwise.circle")
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }
}

/// The banner of a run that did not do everything, with Retry.
struct WorkspaceBatchSummaryBanner: View {
    let batch: WorkspaceBatchModel
    let summary: WorkspaceBatchModel.Summary
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ErrorAlertBox(message: batch.summaryText(summary), detail: detail, showsWorkspacesLink: false) {
            // Stacked at accessibility sizes, where side by side they ran
            // together.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space4))
                : AnyLayout(HStackLayout(spacing: CoderMetrics.space16))
            layout {
                if !summary.failed.isEmpty || !summary.notStarted.isEmpty {
                    Button(L10n.string("batch.retry"), action: batch.retry)
                        .disabled(batch.isRunning || batch.retryTargets(summary).isEmpty)
                }
                Button(L10n.string("batch.dismiss"), action: batch.dismissSummary)
            }
            .buttonStyle(.plain)
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentLink)
            .frame(minHeight: CoderMetrics.touchTarget)
        }
    }

    private var detail: String? {
        var lines = summary.failed.map { entry -> String in
            if case .failed(let message, _)? = batch.outcomes[entry.id] { return "\(entry.name): \(message)" }
            return entry.name
        }
        if !summary.notStarted.isEmpty {
            lines.append("\(L10n.string("batch.outcome.notStarted")): \(summary.notStarted.map(\.name).joined(separator: ", "))")
        }
        if !summary.resumes.isEmpty {
            lines.append("\(L10n.string("batch.outcome.resumes")): \(summary.resumes.map(\.name).joined(separator: ", "))")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

/// `BatchUpdateModalForm.tsx`: what will update, what is skipped, and the
/// acknowledgement for running workspaces.
struct WorkspaceBatchUpdateSheet: View {
    @Bindable var batch: WorkspaceBatchModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let review = batch.updateReview
        NavigationStack {
            Group {
                if review.ready.isEmpty && review.dormant.isEmpty {
                    nothingToUpdate(review)
                } else {
                    form(review)
                }
            }
            .background(CoderColor.surfacePrimary.ignoresSafeArea())
            .navigationTitle(L10n.string("batch.update.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if review.ready.isEmpty && review.dormant.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.string("batch.update.close")) { batch.isReviewingUpdate = false }
                    }
                } else {
                    if dynamicTypeSize.isAccessibilitySize {
                        // Between Cancel and Update the title showed
                        // "Review upd…"; the list heads with it instead.
                        ToolbarItem(placement: .principal) {
                            Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                        }
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L10n.string("batch.update.cancel")) { batch.isReviewingUpdate = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.string("batch.update.submit"), action: batch.confirmUpdate)
                            .disabled(!batch.canSubmitUpdate)
                    }
                }
            }
        }
    }

    private func nothingToUpdate(_ review: WorkspaceBatchUpdateReview) -> some View {
        let count = review.upToDate.count
        return VStack(spacing: CoderMetrics.space8) {
            Text(L10n.string(count > 0 ? "batch.update.none.title" : "batch.update.empty.title"))
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
            Text(count > 0 ? L10n.plural("batch.update.none.message", count) : L10n.string("batch.update.empty.message"))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
        }
        .multilineTextAlignment(.center)
        .padding(CoderMetrics.space24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func form(_ review: WorkspaceBatchUpdateReview) -> some View {
        List {
            if dynamicTypeSize.isAccessibilitySize {
                Section {} header: {
                    Text(L10n.string("batch.update.title"))
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .textCase(nil)
                        .padding(.horizontal, -16)
                        .accessibilityAddTraits(.isHeader)
                }
                .listSectionSpacing(0)
            }
            Section {
                Text(L10n.string("batch.update.description"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .listRowBackground(Color.clear)
            }
            if review.hasRunning {
                Section {
                    VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                        Label(L10n.string("batch.update.warning.title"), systemImage: "exclamationmark.triangle")
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                        ForEach(1...3, id: \.self) { index in
                            Text(verbatim: "• " + L10n.string("batch.update.warning.\(index)"))
                                .coderTextStyle(.callout)
                                .foregroundStyle(CoderColor.contentSecondary)
                        }
                    }
                    .padding(.vertical, CoderMetrics.space8)
                    .surfaceListRow()
                    Toggle(L10n.string("batch.update.ack"), isOn: $batch.acknowledgesRisks)
                        .toggleStyle(.coderSwitch)
                        .coderTextStyle(.rowTitle)
                        .surfaceListRow()
                }
            }
            if !review.ready.isEmpty {
                section(L10n.string("batch.update.ready"), L10n.string("batch.update.ready.caption"), review.ready, review: review, showsVersion: true)
            }
            if !review.upToDate.isEmpty {
                section(L10n.string("batch.update.upToDate"), L10n.string("batch.update.upToDate.caption"), review.upToDate, review: review, showsVersion: false)
            }
            if !review.dormant.isEmpty {
                section(L10n.string("batch.update.dormant"), L10n.string("batch.update.dormant.caption"), review.dormant, review: review, showsVersion: false)
            }
            if !review.transitioning.isEmpty {
                Section {
                    Label(L10n.string("batch.update.waiting"), systemImage: "hourglass")
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
    }

    private func section(
        _ title: String, _ caption: String, _ workspaces: [Workspace], review: WorkspaceBatchUpdateReview, showsVersion: Bool
    ) -> some View {
        Section {
            ForEach(workspaces) { workspace in
                row(workspace, transitioning: review.transitioning.contains(workspace), showsVersion: showsVersion)
                    .surfaceListRow()
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                SectionLabel(title)
                Text(verbatim: caption)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .textCase(nil)
            }
            .padding(.horizontal, -16)
        }
    }

    private func row(_ workspace: Workspace, transitioning: Bool, showsVersion: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            FlowRow {
                Text(verbatim: workspace.name)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                if showsVersion, workspace.latestBuild.status == .running {
                    CapsuleBadge(L10n.string("batch.update.running"), color: CoderColor.warning)
                }
                if transitioning {
                    CapsuleBadge(L10n.string("batch.update.transitioning"), color: CoderColor.warning)
                }
            }
            if showsVersion {
                let from = workspace.latestBuild.templateVersionName
                let to = batch.versionNames[workspace.templateActiveVersionID] ?? "…"
                Text(verbatim: L10n.format("batch.update.version", from, to))
                    .coderTextStyle(.code)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityLabel(Text(verbatim: L10n.format("batch.update.version.accessibility", from, to)))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// `BatchStopConfirmation.tsx`, on the Stop button so its popover points
/// at it.
private struct WorkspaceBatchStopConfirmation: ViewModifier {
    @Bindable var batch: WorkspaceBatchModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ViewBuilder
    func body(content: Content) -> some View {
        // At accessibility sizes the popover is a column a word wide that
        // hyphenates every line; an alert has the screen's width, and the
        // short copy keeps Stop and Cancel on screen.
        if dynamicTypeSize.isAccessibilitySize {
            content.alert(batch.stopTitle, isPresented: $batch.isConfirmingStop) {
                Button(L10n.string("batch.stop.confirm"), role: .destructive, action: batch.confirmStop)
                Button(L10n.string("dialog.cancel"), role: .cancel) {}
            } message: {
                Text(verbatim: batch.stopShortMessage)
            }
        } else {
            content.confirmationDialog(batch.stopTitle, isPresented: $batch.isConfirmingStop, titleVisibility: .visible) {
                Button(L10n.string("batch.stop.confirm"), role: .destructive, action: batch.confirmStop)
            } message: {
                Text(verbatim: batch.stopMessage)
            }
        }
    }
}

extension View {
    /// The review sheets and the announcements.
    func workspaceBatchPresentations(_ batch: WorkspaceBatchModel?) -> some View {
        modifier(WorkspaceBatchPresentations(batch: batch))
    }
}

private struct WorkspaceBatchPresentations: ViewModifier {
    let batch: WorkspaceBatchModel?

    func body(content: Content) -> some View {
        if let batch {
            @Bindable var batch = batch
            content
                .sheet(isPresented: $batch.isReviewingUpdate) {
                    WorkspaceBatchUpdateSheet(batch: batch)
                }
                .sheet(isPresented: Binding(
                    get: { batch.deleteReview != nil },
                    set: { if !$0 { batch.cancelDelete() } }
                )) {
                    WorkspaceBatchDeleteSheet(batch: batch)
                }
                .onChange(of: batch.announcement) { _, announcement in
                    if let announcement { AccessibilityNotification.Announcement(announcement.text).post() }
                }
        } else {
            content
        }
    }
}
