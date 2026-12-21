import CoderModels
import DesignKit
import SwiftUI

/// "Build timeline" (`WorkspaceTimings.tsx:101-140`): a header with the
/// total that opens the stages, each a bar against the whole build. A
/// stage with more than one resource or script opens them through
/// `model.selectedStage`, which the hosting screen presents.
struct BuildTimelineSection: View {
    @Bindable var model: BuildTimingsModel

    @Environment(\.shellLayout) private var layout

    var body: some View {
        if model.hasNoTimeline {
            if layout == .regular {
                Section {
                    Text(L10n.string("timeline.empty"))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .surfaceListRow()
                }
            }
        } else if model.failed {
            Section {
                HStack {
                    Text(L10n.string("timeline.loadFailed"))
                    Spacer()
                    Button(L10n.string("error.retry")) { model.retry() }
                        .buttonStyle(.plain)
                        .foregroundStyle(CoderColor.contentLink)
                        .frame(minHeight: CoderMetrics.touchTarget)
                }
                .coderTextStyle(.callout)
                .surfaceListRow()
            }
        } else if let timeline = model.timeline, !timeline.isLoading {
            section(timeline)
        } else {
            Section {
                HStack(spacing: CoderMetrics.space12) {
                    ProgressView().controlSize(.small)
                    Text(L10n.string("timeline.loadingBuild"))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .accessibilityElement(children: .combine)
                .surfaceListRow()
            }
        }
    }

    private func section(_ timeline: BuildTimeline) -> some View {
        Section {
            header(timeline)
            if model.isExpanded {
                ForEach(timeline.sections, id: \.section) { group in
                    Text(verbatim: group.section.label)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .accessibilityAddTraits(.isHeader)
                        .surfaceListRow(minHeight: 32)
                    ForEach(group.stages) { stage in
                        BuildTimelineStageRow(stage: stage, chartRange: timeline.chartRange) {
                            model.selectedStage = stage
                        }
                    }
                }
            }
        }
    }

    private func header(_ timeline: BuildTimeline) -> some View {
        Button {
            withAnimation(.snappy) { model.isExpanded.toggle() }
        } label: {
            HStack(spacing: CoderMetrics.space12) {
                Image(systemName: "chevron.right")
                    .coderTextStyle(.caption)
                    .rotationEffect(.degrees(model.isExpanded ? 90 : 0))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(L10n.string("timeline.title"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                Spacer(minLength: 0)
                if let total = timeline.totalText {
                    Text(verbatim: total)
                        .coderTextStyle(.code, size: 13)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityValue(L10n.string(model.isExpanded ? "timeline.expanded" : "timeline.collapsed"))
        .surfaceListRow()
    }
}

/// One stage: its label and duration over a bar placed in the build's
/// range, stacked so neither crowds the other at large text sizes.
struct BuildTimelineStageRow: View {
    let stage: BuildTimeline.Stage
    let chartRange: TimeRange?
    let onSelect: () -> Void

    var body: some View {
        if stage.drillsDown {
            Button(action: onSelect) { content }
                .buttonStyle(.plain)
                .accessibilityHint(L10n.string(stage.section == .provisioning ? "timeline.showResources" : "timeline.showScripts"))
                .surfaceListRow()
        } else {
            content.surfaceListRow()
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            HStack(spacing: CoderMetrics.space8) {
                if stage.failed {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(CoderColor.destructive)
                        .accessibilityHidden(true)
                }
                Text(verbatim: stage.label)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                Spacer(minLength: 0)
                if stage.range != nil {
                    Text(verbatim: stage.durationText ?? L10n.string("timeline.invalid"))
                        .coderTextStyle(.code, size: 13)
                        .foregroundStyle(stage.durationText == nil ? CoderColor.destructive : CoderColor.contentSecondary)
                }
                if stage.drillsDown {
                    Image(systemName: "chevron.right")
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .accessibilityHidden(true)
                }
            }
            if let range = stage.range {
                TimelineBar(range: range, total: chartRange, color: stage.failed ? CoderColor.destructive : CoderColor.contentLink)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stage.accessibilityLabel)
    }
}

/// A bar at its offset and width within the track, never thinner than a
/// visible sliver and never past the track's end.
struct TimelineBar: View {
    let range: TimeRange
    let total: TimeRange?
    let color: Color

    private static let minWidth: CGFloat = 4

    var body: some View {
        let geometry = total.map { range.bar(in: $0) } ?? (offset: 0, width: 0)
        GeometryReader { proxy in
            let track = proxy.size.width
            let width = min(track, max(Self.minWidth, track * geometry.width))
            let x = min(track * geometry.offset, track - width)
            Capsule()
                .fill(color)
                .frame(width: width, height: proxy.size.height)
                .offset(x: max(0, x))
        }
        .frame(height: 6)
        .background(Capsule().fill(CoderColor.surfaceTertiary))
        .accessibilityHidden(true)
    }
}

extension BuildTimeline.Tone {
    var color: Color {
        switch self {
        case .neutral: CoderColor.contentSecondary
        case .success: CoderColor.success
        case .failure: CoderColor.destructive
        case .warning: CoderColor.warning
        case .inactive: CoderColor.contentDisabled
        case .notice: CoderColor.contentLink
        case .active: CoderColor.highlightSky
        }
    }
}

/// A stage's resources or startup scripts (`ResourcesChart.tsx`,
/// `ScriptsChart.tsx`), each with its bar in the stage's range.
struct BuildTimelineStageScreen: View {
    let timeline: BuildTimeline
    let stage: BuildTimeline.Stage
    let isSheet: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var filter = ""

    var body: some View {
        List {
            Section {
                if stage.section == .provisioning {
                    let resources = timeline.resources(stage)
                    let rows = resources.rows.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }
                    ForEach(rows) { row in
                        resourceRow(row, range: resources.range)
                    }
                } else {
                    let scripts = timeline.scripts(stage)
                    let rows = scripts.rows.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }
                    ForEach(rows) { row in
                        scriptRow(row, range: scripts.range)
                    }
                }
            } header: {
                SectionLabel(L10n.format("timeline.stageHeader", stage.section.label, stage.label))
                    .padding(.horizontal, -16)
            } footer: {
                let help = stage.help
                Text(verbatim: [help.heading, help.description].filter { !$0.isEmpty }.joined(separator: ". "))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .padding(.horizontal, -16)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .searchable(text: $filter, prompt: Text(L10n.string("timeline.filter")))
        .navigationTitle(stage.label)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { dismiss() }
                }
            }
        }
    }

    private func resourceRow(_ row: BuildTimeline.ResourceRow, range: TimeRange?) -> some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space4) {
            StackingRow(alignment: .firstTextBaseline, spacing: CoderMetrics.space8, fills: true, spacerMinLength: 0) {
                BreakingText(row.label, at: .identifier, breaks: dynamicTypeSize.isAccessibilitySize)
                    .coderTextStyle(.code, size: 14)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(3, atAccessibilitySizes: nil)
            } trailing: {
                Text(verbatim: row.durationText)
                    .coderTextStyle(.code, size: 13)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            Text(verbatim: [row.action, row.source].filter { !$0.isEmpty }.joined(separator: " · "))
                .coderTextStyle(.caption)
                .foregroundStyle(row.tone == .neutral ? CoderColor.contentSecondary : row.tone.color)
            TimelineBar(range: row.range, total: range, color: row.tone == .neutral ? CoderColor.contentLink : row.tone.color)
                .padding(.top, CoderMetrics.space4)
        }
        .surfaceListRow()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([row.label, row.action, row.source, row.durationText].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private func scriptRow(_ row: BuildTimeline.ScriptRow, range: TimeRange?) -> some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space4) {
            StackingRow(alignment: .firstTextBaseline, spacing: CoderMetrics.space8, fills: true, spacerMinLength: 0) {
                Text(verbatim: row.name)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
            } trailing: {
                Text(verbatim: row.durationText)
                    .coderTextStyle(.code, size: 13)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            Text(verbatim: row.statusLabel)
                .coderTextStyle(.caption)
                .foregroundStyle(row.tone.color)
            Text(verbatim: row.detail)
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
            TimelineBar(range: row.range, total: range, color: row.tone.color)
                .padding(.top, CoderMetrics.space4)
        }
        .surfaceListRow()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([row.name, row.statusLabel, row.detail, row.durationText].joined(separator: ", "))
    }
}
