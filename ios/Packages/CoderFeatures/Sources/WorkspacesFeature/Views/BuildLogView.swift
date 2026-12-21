import CoderModels
import DesignKit
import SwiftUI

/// Screen 23's sections: the build progress and stages, the streamed log,
/// and Cancel while running or Retry and Download logs after a failure.
struct BuildSections: View {
    let model: WorkspaceDetailModel
    let workspace: Workspace

    private var actions: WorkspaceActionsModel { model.actions }

    var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.BuildSections")
#endif
        let jobStatus = workspace.latestBuild.job.status
        let stages = model.buildLog.stages(jobStatus: jobStatus)
        // Whether there is a progress row does not depend on the time.
        let hasProgress = BuildProgress(workspace: workspace, template: model.template, now: .now) != nil
        if hasProgress || !stages.isEmpty {
            Section {
                if hasProgress { BuildProgressRow(workspace: workspace, template: model.template) }
                ForEach(stages) { stage in
                    BuildStageRow(stage: stage)
                }
            }
        }
        BuildLogSection(log: model.buildLog, isActive: jobStatus == .running || jobStatus == .pending)
        let items = actions.items(for: workspace, surface: .detail)
        Section {
            if let cancel = items.first(where: { $0.command == .cancel }) {
                Button(role: .destructive) {
                    actions.perform(.cancel, on: workspace, surface: .detail)
                } label: {
                    Text(L10n.string("build.cancel")).frame(maxWidth: .infinity)
                }
                .buttonStyle(DestructiveCapsuleStyle())
                .disabled(cancel.disabled)
            }
            if workspace.latestBuild.status == .failed {
                ActionRowLayout(spacing: CoderMetrics.space8) {
                    if let retry = items.first(where: { $0.command == .retry }) {
                        Button { actions.perform(.retry, on: workspace, surface: .detail) } label: {
                            ActionButtonLabel(title: L10n.string("build.retry"), systemImage: "arrow.counterclockwise")
                        }
                        .buttonStyle(DetailActionStyle(prominent: true, horizontalPadding: CoderMetrics.space16))
                        .disabled(retry.disabled)
                    }
                    Button { actions.downloadLogs(workspace) } label: {
                        ActionButtonLabel(title: L10n.string("menu.downloadLogs"), systemImage: "arrow.down.to.line")
                    }
                    .buttonStyle(DetailActionStyle(prominent: false, horizontalPadding: CoderMetrics.space16))
                    .disabled(actions.downloadingLogs.contains(workspace.id))
                }
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }
}

/// "Starting workspace..." with the estimate against the template's
/// build time stats (docs/08 section 4.3), updated every second.
struct BuildProgressRow: View {
    let workspace: Workspace
    let template: Template?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let progress = BuildProgress(workspace: workspace, template: template, now: context.date) {
                BuildProgressContent(progress: progress)
            }
        }
    }
}

struct BuildProgressContent: View {
    let progress: BuildProgress

    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            HStack {
                Text(verbatim: progress.label)
                    .coderTextStyle(.rowTitle, size: 15)
                    .foregroundStyle(CoderColor.contentPrimary)
                Spacer()
                if let eta = progress.eta {
                    Text(verbatim: eta)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
            }
            if let fraction = progress.fraction {
                ProgressView(value: fraction).tint(CoderColor.contentLink)
            } else {
                ProgressView().progressViewStyle(.linear).tint(CoderColor.contentLink)
            }
        }
        .padding(.vertical, CoderMetrics.space8)
    }
}

struct BuildStageRow: View {
    let stage: BuildStageSummary

    var body: some View {
        HStack(spacing: CoderMetrics.space12) {
            Group {
                switch stage.state {
                case .done: Image(systemName: "checkmark").foregroundStyle(Self.tint(.done))
                case .active: WorkingSpinner(color: Self.tint(.active), size: 18)
                case .failed: Image(systemName: "xmark").foregroundStyle(Self.tint(.failed))
                }
            }
            .frame(width: 24)
            .accessibilityHidden(true)
            Text(verbatim: stage.name)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
            Spacer(minLength: 0)
            if let duration = stage.durationText {
                Text(verbatim: duration)
                    .coderTextStyle(.code, size: 13)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .surfaceListRow(minHeight: 48)
        .accessibilityElement(children: .combine)
    }

    static func tint(_ state: BuildLogStage.State) -> Color {
        switch state {
        case .done: CoderColor.success
        case .active: CoderColor.contentLink
        case .failed: CoderColor.destructive
        }
    }
}

/// The streamed log, monospaced with time and level. "Follow" keeps the
/// newest line in view and turns off when the reader scrolls up.
struct BuildLogSection: View {
    @Bindable var log: BuildLogModel
    let isActive: Bool

    var body: some View {
        Section {
            if log.failed {
                Text(L10n.string("build.logFailed"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.destructive)
            } else if log.isLoading && !log.hasLogs {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                BuildLogLines(log: log, isActive: isActive)
                    .cardChrome()
                    .cardListRow()
            }
        } header: {
            SectionLabelRow(L10n.string("build.log"), pushesAccessory: true) {
                Button {
                    log.follows.toggle()
                } label: {
                    Label(L10n.string("build.follow"), systemImage: "arrow.down")
                        .labelStyle(TrailingIconLabelStyle())
                        .coderTextStyle(.rowTitle, size: 15)
                        .foregroundStyle(log.follows ? CoderColor.contentLink : CoderColor.contentSecondary)
                }
                .textCase(nil)
                .accessibilityAddTraits(log.follows ? .isSelected : [])
            }
            .padding(.horizontal, -16)
        }
    }
}

struct BuildLogLines: View {
    @Bindable var log: BuildLogModel
    let isActive: Bool
    /// How many lines there were at the last follow.
    @State private var followed = 0
    /// More new lines than this jump to the newest rather than animate.
    private static let jumpLines = 50

    var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.BuildLogLines")
#endif
        let current = isActive ? log.logs.last?.id : nil
        let lastChunk = log.chunks.last?.id
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(log.chunks) { chunk in
                        BuildLogChunkView(lines: chunk.lines, current: chunk.id == lastChunk ? current : nil)
                    }
                }
                .padding(CoderMetrics.space16)
                .textSelection(.enabled)
            }
            // Twenty lines are taller than the frame at any text size, so
            // from then on the row stops measuring the whole log.
            .frame(minHeight: 120, maxHeight: 320)
            .frame(height: log.logs.count > 20 ? 320 : nil)
            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { value in
                if value.translation.height > 0 { log.follows = false }
            })
            .onChange(of: log.logs.count) { _, count in
                if log.follows { follow(count, proxy) }
            }
            .onChange(of: log.follows) { _, follows in
                if follows { follow(log.logs.count, proxy) }
            }
            .onAppear {
                followed = log.logs.count
                if log.follows, let lastChunk { proxy.scrollTo(lastChunk, anchor: .bottom) }
            }
        }
    }

    /// A flush adds lines the lazy stack has only estimated, so the
    /// animated scroll can stop short of the newest; once it ends they are
    /// measured and a plain scroll reaches it. A replay of many lines jumps
    /// instead: animating would draw every line on the way.
    private func follow(_ count: Int, _ proxy: ScrollViewProxy) {
        guard let chunk = log.chunks.last?.id else { return }
        defer { followed = count }
        guard count - followed <= Self.jumpLines else {
            proxy.scrollTo(chunk, anchor: .bottom)
            return
        }
        withAnimation {
            proxy.scrollTo(chunk, anchor: .bottom)
        } completion: {
            guard log.follows, log.logs.count == count else { return }
            proxy.scrollTo(chunk, anchor: .bottom)
        }
    }
}

/// A chunk's lines. Only the newest chunk changes as lines arrive, so the
/// others are left as they were.
struct BuildLogChunkView: View {
    let lines: [ProvisionerJobLog]
    /// The running job's newest line, when it is in this chunk.
    let current: Int64?

    var body: some View {
        LogLinesLayout {
            ForEach(lines, id: \.id) { line in
#if DEBUG
                let _ = StreamPerfSpans.count("row.BuildLogLine")
#endif
                BuildLogLineRow(line: line, isCurrent: line.id == current)
            }
        }
    }
}

/// One log line, redrawn only when its line or highlight changes.
struct BuildLogLineRow: View {
    let line: ProvisionerJobLog
    /// The running job's newest line, highlighted.
    let isCurrent: Bool

    private static let time: Date.FormatStyle = .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.BuildLogLineRow")
#endif
        LogLineLayout {
            Text(line.createdAt.date, format: Self.time)
                .foregroundStyle(CoderColor.contentSecondary)
            if dynamicTypeSize.isAccessibilitySize {
                Text(verbatim: line.output.breakingInAddresses)
                    .foregroundStyle(Self.color(level: line.logLevel, isCurrent: isCurrent))
                    .accessibilityLabel(Text(verbatim: line.output))
            } else {
                Text(verbatim: line.output)
                    .foregroundStyle(Self.color(level: line.logLevel, isCurrent: isCurrent))
            }
        }
        .coderTextStyle(.code, size: 13)
    }

    static func color(level: LogLevel, isCurrent: Bool) -> Color {
        switch level {
        case .error: CoderColor.destructive
        case .warn: CoderColor.warning
        default: isCurrent ? CoderColor.highlightSky : CoderColor.contentPrimary
        }
    }
}

/// The lines of a chunk, 4 points apart. Unlike a `VStack` it sizes each
/// line once per width rather than also probing how far it can grow, and
/// keeps the sizes until the lines change.
struct LogLinesLayout: Layout {
    private static let spacing: CGFloat = 4

    struct Cache {
        var width: CGFloat?
        var heights: [CGFloat]?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let heights = heights(width: proposal.width, subviews: subviews, cache: &cache)
        let height = heights.reduce(0, +) + Self.spacing * CGFloat(max(subviews.count - 1, 0))
        return CGSize(width: proposal.width ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let heights = heights(width: bounds.width, subviews: subviews, cache: &cache)
        var y = bounds.minY
        for (subview, height) in zip(subviews, heights) {
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height + Self.spacing
        }
    }

    private func heights(width: CGFloat?, subviews: Subviews, cache: inout Cache) -> [CGFloat] {
        if let heights = cache.heights, cache.width == width { return heights }
        let line = ProposedViewSize(width: width, height: nil)
        let heights = subviews.map { $0.sizeThatFits(line).height }
        cache = Cache(width: width, heights: heights)
        return heights
    }
}

/// "Build log" from the actions menu of a finished build (docs/10 screen 23).
struct BuildLogSheet: View {
    let model: WorkspaceDetailModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let workspace = model.workspace {
                    let jobStatus = workspace.latestBuild.job.status
                    Section {
                        ForEach(model.buildLog.stages(jobStatus: jobStatus)) { stage in
                            BuildStageRow(stage: stage)
                        }
                    }
                    BuildLogSection(log: model.buildLog, isActive: jobStatus == .running || jobStatus == .pending)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(CoderColor.surfacePrimary.ignoresSafeArea())
            .navigationTitle(L10n.string("detail.buildLog"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { dismiss() }
                }
            }
        }
    }
}

struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon
        }
    }
}

/// The design's "Cancel Build": destructive text on a dark red capsule.
struct DestructiveCapsuleStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .coderTextStyle(.rowTitle, size: 17)
            .foregroundStyle(isEnabled ? CoderColor.destructive : CoderColor.contentDisabled)
            .frame(minHeight: 52)
            .background(Capsule().fill(CoderColor.surfaceDestructive.opacity(configuration.isPressed ? 0.7 : 1)))
            .contentShape(Capsule())
    }
}

/// `WorkspaceBuildFailedAlert` (`WorkspaceBuildFailedAlert.tsx:16-58`): the
/// job's error, then "Debug with Coder Agents" where the deployment offers it.
struct BuildFailedAlert: View {
    let error: String
    let onDebug: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        CardIconStack {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(CoderColor.destructive)
                .accessibilityHidden(true)
        } content: {
            VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                Text(L10n.string("build.failedAlert.title"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                Text(verbatim: error)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let onDebug {
                    Button(action: onDebug) {
                        if dynamicTypeSize.isAccessibilitySize {
                            // The mark rides inline after the last word, so
                            // it takes no column from the wrapping label.
                            Text("\(L10n.string("build.debugWithAgents")) \(Image(systemName: "arrow.up.right.square"))")
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Label(L10n.string("build.debugWithAgents"), systemImage: "arrow.up.right.square")
                                .labelStyle(TrailingIconLabelStyle())
                        }
                    }
                    .primaryActionStyle(controlSize: .regular)
                    .padding(.top, CoderMetrics.space4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .cardChrome(border: CoderColor.destructive.opacity(0.5))
        .accessibilityElement(children: .contain)
    }
}
