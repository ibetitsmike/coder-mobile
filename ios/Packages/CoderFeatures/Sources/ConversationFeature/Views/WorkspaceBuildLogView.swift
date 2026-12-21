import CoderModels
import DesignKit
import SwiftUI

/// `WorkspaceBuildLogSection` (`tools/WorkspaceBuildLogSection.tsx`): the
/// build log inside a workspace tool card, or a notice while it loads.
struct WorkspaceBuildLogView: View {
    let log: ToolBuildLog
    @Environment(WorkspaceBuildLogStore.self) private var store: WorkspaceBuildLogStore?
    @State private var timedOut = false

    /// `LOG_LOAD_TIMEOUT_MS`.
    private static let timeout: Duration = .seconds(30)

    var body: some View {
        if let store {
            content(store)
        }
    }

    private struct FollowKey: Hashable {
        var log: ToolBuildLog
        var buildID: String?
    }

    private struct TimeoutKey: Hashable {
        var buildID: String?
        var hasLogs: Bool
    }

    @ViewBuilder
    private func content(_ store: WorkspaceBuildLogStore) -> some View {
        let buildID = store.buildID(for: log)
        let state = buildID.map(store.state) ?? WorkspaceBuildLogStore.Build()
        let hasLogs = !state.logs.isEmpty
        Group {
            if let buildID {
                VStack(alignment: .leading, spacing: 0) {
                    if store.metadataFailed(buildID, isRunning: log.isRunning) {
                        LogNotice(icon: .warning, text: L10n.string("tool.buildLog.truncationUnknown"))
                    }
                    if store.metadata(buildID)?.job.logsOverflowed == true {
                        LogOverflowAlert(text: L10n.string("tool.buildLog.overflowed"))
                    }
                    if !log.isRunning && state.logsLoad == .failed {
                        LogNotice(icon: .warning, text: L10n.string("tool.buildLog.failed"))
                    } else if timedOut && !hasLogs {
                        LogNotice(icon: .warning, text: L10n.string("tool.buildLog.slow"))
                    } else if !log.isRunning && state.logsLoad == .loaded && !hasLogs {
                        LogNotice(icon: nil, text: L10n.string("tool.buildLog.empty"))
                    } else if !hasLogs {
                        LogNotice(icon: .loading, text: L10n.string("tool.buildLog.loading"))
                    } else {
                        BuildLogBox(logs: state.logs)
                    }
                }
            } else if log.isRunning && store.workspaceID != nil {
                LogNotice(icon: .loading, text: L10n.string("tool.buildLog.loading"))
            }
        }
        .task(id: FollowKey(log: log, buildID: buildID)) {
            await store.follow(log)
        }
        .task(id: TimeoutKey(buildID: buildID, hasLogs: hasLogs)) {
            timedOut = false
            guard buildID != nil, !hasLogs else { return }
            do { try await Task.sleep(for: Self.timeout) } catch { return }
            timedOut = true
        }
    }
}

/// `LogNotice` (`tools/LogNotice.tsx`).
struct LogNotice: View {
    enum Icon {
        case loading
        case warning
    }

    let icon: Icon?
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            switch icon {
            case .loading?:
                ProgressView().controlSize(.mini)
            case .warning?:
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .accessibilityHidden(true)
            case nil:
                EmptyView()
            }
            Text(text).coderTextStyle(.caption)
        }
        .foregroundStyle(CoderColor.contentSecondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The `Alert severity="warning"` for `logs_overflowed`. Markdown code
/// spans render as code.
struct LogOverflowAlert: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(CoderColor.warning)
                .accessibilityHidden(true)
            Text((try? AttributedString(markdown: text)) ?? AttributedString(text))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: CoderMetrics.tileSmallRadius, style: .continuous)
                .fill(CoderColor.surfaceOrange)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CoderMetrics.tileSmallRadius, style: .continuous)
                .strokeBorder(CoderColor.borderWarning)
        )
        .padding(.horizontal, CoderMetrics.space12)
        .padding(.top, 10)
    }
}

/// `WorkspaceBuildLogs` (`modules/workspaces/WorkspaceBuildLogs/WorkspaceBuildLogs.tsx`)
/// in a log box.
private struct BuildLogBox: View {
    let logs: [ProvisionerJobLog]

    var body: some View {
        LogScrollBox(lastID: logs.last?.id, label: L10n.string("tool.buildLog.a11y")) {
            let stages = BuildLogStage.stages(logs, jobStatus: .succeeded)
            ForEach(Array(stages.enumerated()), id: \.element.id) { index, stage in
                BuildLogStageRows(stage: stage, isLast: index == stages.count - 1)
            }
        }
    }
}

/// A `ToolCall.Scrollable` box 256 pt high at most that keeps the newest
/// line in view unless the reader scrolls up (`followEnd`). Its rows are
/// lazy, so `content` should list lines as direct rows, not inside a stack.
struct LogScrollBox<Content: View>: View {
    let lastID: Int64?
    let label: String
    @ViewBuilder let content: Content
    @State private var contentHeight: CGFloat = 0
    @State private var follows = true

    private let maxHeight: CGFloat = 256
    private let endID = "end"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    content
                    Color.clear.frame(height: 0).id(endID)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .frame(height: min(max(contentHeight, 1), maxHeight))
            .scrollBounceBehavior(.basedOnSize)
            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { value in
                if value.translation.height > 0 { follows = false }
            })
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.visibleRect.maxY >= geometry.contentSize.height - 4
            } action: { _, atEnd in
                if atEnd { follows = true }
            }
            .onChange(of: lastID) {
                guard follows else { return }
                proxy.scrollTo(endID, anchor: .bottom)
            }
            .onAppear { proxy.scrollTo(endID, anchor: .bottom) }
        }
        .background(CoderColor.surfacePrimary)
        .clipShape(RoundedRectangle(cornerRadius: CoderMetrics.tileSmallRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CoderMetrics.tileSmallRadius, style: .continuous)
                .strokeBorder(CoderColor.border)
        )
        .padding(.horizontal, CoderMetrics.space12)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// `LogsHeader` (`components/Logs/Logs.tsx`): a title and right-aligned detail.
struct LogsHeaderRow: View {
    let title: String
    let detail: String?

    var body: some View {
        StackingRow(fills: true, spacerMinLength: 8) {
            Text(verbatim: title)
                .coderTextStyle(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(CoderColor.contentPrimary)
        } trailing: {
            if let detail {
                Text(verbatim: detail)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

/// `LogLine` (`components/Logs/LogLine.tsx`): the `HH:mm:ss.SSS` time and
/// the output, colored by level, with its ANSI styles when `ansi`.
struct LogLineRow: View {
    let time: Timestamp
    let level: LogLevel
    let output: String
    var ansi = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let breaks = dynamicTypeSize.isAccessibilitySize
        LogLineLayout(spacing: 12) {
            Text(verbatim: logLineTime(time.date))
                .foregroundStyle(CoderColor.contentSecondary)
            if breaks {
                outputText(breaks: true)
                    .accessibilityLabel(Text(verbatim: ansi ? Ansi.spans(output).map(\.text).joined() : output))
            } else {
                outputText(breaks: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .coderTextStyle(.code, size: 11)
        .padding(.horizontal, 12)
        .padding(.vertical, 1)
        .background(Self.background(level))
        .textSelection(.enabled)
    }

    private func outputText(breaks: Bool) -> some View {
        Group {
            if ansi {
                Text(Ansi.attributed(output, defaultForeground: Self.foreground(level), breaksAddresses: breaks))
            } else {
                Text(verbatim: breaks ? output.breakingInAddresses : output)
            }
        }
        .foregroundStyle(Self.foreground(level))
    }

    static func foreground(_ level: LogLevel) -> Color {
        switch level {
        case .error: CoderColor.destructive
        case .debug: CoderColor.highlightSky
        case .warn: CoderColor.warning
        default: CoderColor.contentPrimary
        }
    }

    private static func background(_ level: LogLevel) -> Color {
        switch level {
        case .error: CoderColor.surfaceDestructive
        case .debug: CoderColor.surfaceSky
        case .warn: CoderColor.surfaceOrange
        default: .clear
        }
    }
}

/// One `LogsHeader` and its `Logs` lines, as rows of the box's lazy stack.
private struct BuildLogStageRows: View {
    let stage: BuildLogStage
    /// The box's border closes the last stage.
    let isLast: Bool

    var body: some View {
        LogsHeaderRow(
            title: stage.name,
            detail: stage.durationSeconds.map { L10n.format($0 == 1 ? "tool.buildLog.second" : "tool.buildLog.seconds", $0) }
        )
        if !(isLast && stage.isEmpty) {
            LogDivider()
        }
        if !stage.isEmpty {
            LogLinesPadding()
            ForEach(stage.logs, id: \.id) { line in
                LogLineRow(time: line.createdAt, level: line.logLevel, output: line.output)
            }
            LogLinesPadding()
            if !isLast {
                LogDivider()
            }
        }
    }
}

struct LogDivider: View {
    var body: some View {
        Rectangle().fill(CoderColor.border).frame(height: 1)
    }
}

/// The `Logs` list's 8 pt vertical padding.
struct LogLinesPadding: View {
    var body: some View {
        Color.clear.frame(height: 8)
    }
}

/// `dayjs(time).format("HH:mm:ss.SSS")` (`Logs.tsx:64`): 24-hour with a
/// "." whatever the locale.
func logLineTime(_ date: Date, timeZone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let format: Date.FormatString =
        "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits).\(secondFraction: .fractional(3))"
    return date.formatted(Date.VerbatimFormatStyle(format: format, timeZone: timeZone, calendar: calendar))
}
