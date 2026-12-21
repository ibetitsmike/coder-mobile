import CoderModels
import DesignKit
import SwiftUI

/// An agent's startup logs: the web's `AgentRow` logs panel as a
/// screen, pushed on a phone and in a sheet on a wide screen (DECISIONS P21).
struct AgentLogsScreen: View {
    let detail: WorkspaceDetailModel
    @Bindable var logs: AgentLogsModel
    let isSheet: Bool

    @State private var toast: CoderToast?
    @State private var exported: ExportedFile?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let agent = detail.agent(logs.agentID)
        content(agent)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(CoderColor.surfacePrimary.ignoresSafeArea())
            .navigationTitle(L10n.string("agentLogs.title"))
            .navigationSubtitle(agent?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarVisibility(.hidden, for: .tabBar)
            .searchable(text: $logs.search, placement: .navigationBarDrawer(displayMode: .always), prompt: L10n.string("agentLogs.search"))
            .toolbar { toolbar(agent) }
            .overlay(alignment: .top) { CoderToastOverlay(toast: $toast) }
            .exportSheet($exported)
            .onAppear { logs.start() }
            .onDisappear { logs.stop() }
    }

    @ViewBuilder
    private func content(_ agent: WorkspaceAgent?) -> some View {
        if let agent {
            let lines = logs.lines(agent)
            VStack(spacing: 0) {
                if !logs.entries.isEmpty {
                    AgentLogTabsBar(tabs: logs.tabs(agent), selected: logs.selectedTab(agent).id) { logs.chosenTab = $0 }
                }
                if agent.logsOverflowed {
                    AgentLogsNotice(systemImage: "exclamationmark.triangle", tint: CoderColor.warning,
                                    title: L10n.string("agentLogs.overflowed"), detail: L10n.string("agentLogs.overflowedDetail"))
                }
                if logs.failed {
                    AgentLogsNotice(systemImage: "xmark.octagon", tint: CoderColor.destructive,
                                    title: L10n.format("agentLogs.watchFailed", agent.name), detail: nil,
                                    action: (L10n.string("action.retry"), logs.retry))
                }
                if logs.isLoading && logs.entries.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if logs.hasNoLogs {
                    emptyState(agent.lifecycleState == .starting || agent.lifecycleState == .created
                        ? L10n.string("agentLogs.emptyStarting") : L10n.string("agentLogs.empty"))
                } else if logs.entries.isEmpty {
                    Spacer()
                } else if lines.isEmpty {
                    emptyState(L10n.string("agentLogs.noMatches"))
                } else {
                    AgentLogLines(lines: lines, showsSources: logs.selectedTab(agent).id == AgentLogTab.all.id, follows: $logs.follows)
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func emptyState(_ text: String) -> some View {
        Text(verbatim: text)
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentSecondary)
            .multilineTextAlignment(.center)
            .padding(CoderMetrics.space20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder
    private func toolbar(_ agent: WorkspaceAgent?) -> some ToolbarContent {
        let lines = agent.map(logs.lines) ?? []
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                UIPasteboard.general.string = AgentLogsModel.text(lines)
                toast = CoderToast(style: .success, text: L10n.string("agentLogs.copied"))
            } label: {
                Image(systemName: "doc.on.doc").foregroundStyle(CoderColor.contentPrimary)
            }
            .disabled(lines.isEmpty)
            .accessibilityLabel(L10n.string("agentLogs.copy"))
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                guard let agent else { return }
                let name = AgentLogsModel.fileName(agentName: agent.name, tab: logs.selectedTab(agent))
                exported = try? FileExport.file(named: name, text: AgentLogsModel.text(lines))
            } label: {
                Image(systemName: "square.and.arrow.up").foregroundStyle(CoderColor.contentPrimary)
            }
            .disabled(lines.isEmpty)
            .accessibilityLabel(L10n.string("agentLogs.share"))
        }
        if isSheet {
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .confirm) { dismiss() }
            }
        }
    }
}

/// "All logs" then a tab per source, as capsules that scroll sideways. At
/// accessibility sizes, where the capsules ran past the screen's edge and
/// hid the sources there, tabs that do not fit become a menu of them.
struct AgentLogTabsBar: View {
    let tabs: [AgentLogTab]
    let selected: String
    let onSelect: (String) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            ViewThatFits(in: .horizontal) {
                capsules
                menu
            }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                capsules
            }
        }
    }

    private var capsules: some View {
        HStack(spacing: CoderMetrics.space8) {
            ForEach(tabs) { tab in
                let isSelected = tab.id == selected
                Button { onSelect(tab.id) } label: {
                    capsule(tab, isSelected: isSelected) {
                        Text(verbatim: tab.title).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityValue(failedValue(tab))
            }
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space8)
    }

    private var menu: some View {
        let current = tabs.first { $0.id == selected } ?? AgentLogTab.all
        return Menu {
            Picker(selection: Binding(get: { selected }, set: { onSelect($0) })) {
                ForEach(tabs) { tab in
                    if tab.isFailed {
                        // A button's second text is the item's subtitle.
                        Button {} label: {
                            Text(verbatim: tab.title)
                            Text(L10n.string("agentLogs.failedTab"))
                            Image(systemName: "exclamationmark.triangle.fill")
                        }
                        .tag(tab.id)
                    } else {
                        Text(verbatim: tab.title).tag(tab.id)
                    }
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)
        } label: {
            capsule(current, isSelected: true) {
                Text(verbatim: current.title)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(failedValue(current))
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space8)
    }

    private func capsule(_ tab: AgentLogTab, isSelected: Bool, @ViewBuilder title: () -> some View) -> some View {
        HStack(spacing: 6) {
            icon(tab)
            title()
        }
        .coderTextStyle(.rowTitle, size: 15)
        .foregroundStyle(isSelected ? CoderColor.contentPrimary : CoderColor.contentSecondary)
        .padding(.horizontal, CoderMetrics.space12)
        .frame(minHeight: 36)
        .background(Capsule().fill(isSelected ? CoderColor.surfaceTertiary : CoderColor.surfaceSecondary))
        .contentShape(Capsule())
    }

    private func failedValue(_ tab: AgentLogTab) -> String {
        tab.isFailed ? L10n.string("agentLogs.failedTab") : ""
    }

    @ViewBuilder
    private func icon(_ tab: AgentLogTab) -> some View {
        if tab.isFailed {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(CoderColor.warning).accessibilityHidden(true)
        } else if tab.id == AgentLogTab.all.id {
            Image(systemName: "shippingbox").accessibilityHidden(true)
        } else {
            AgentLogSourceIcon(marker: AgentLogSourceMarker(displayName: tab.title))
        }
    }
}

/// The play glyph of the startup script or the source's colored dot.
struct AgentLogSourceIcon: View {
    let marker: AgentLogSourceMarker

    /// `scriptDisplayColors` (`AgentLogs.tsx:385-396`).
    private static let colors: [Color] = [
        0x85A3B2, 0xA37EB2, 0xC29FDE, 0x90B3D7, 0x829AC7, 0x728B8E, 0x506080, 0x5654B0, 0x6B56D6, 0x7847CC,
    ].map { value in
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    var body: some View {
        Group {
            if marker.isStartupScript {
                Image(systemName: "play.fill").foregroundStyle(CoderColor.contentSecondary)
            } else {
                Image(systemName: "circle.fill").foregroundStyle(Self.colors[marker.colorIndex])
            }
        }
        .imageScale(.small)
        .accessibilityHidden(true)
    }
}

/// The overflow notice and the stream's failure, above the lines.
struct AgentLogsNotice: View {
    let systemImage: String
    let tint: Color
    let title: String
    let detail: String?
    var action: (title: String, perform: () -> Void)?

    var body: some View {
        CardIconStack(alignment: .firstTextBaseline) {
            Image(systemName: systemImage).foregroundStyle(tint).accessibilityHidden(true)
        } content: {
            VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                Text(verbatim: title)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                if let detail {
                    Text(verbatim: detail)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                if let action {
                    Button(action.title, action: action.perform)
                        .coderTextStyle(.rowTitle, size: 15)
                        .foregroundStyle(CoderColor.contentLink)
                        .padding(.top, 2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .cardChrome(border: tint.opacity(0.5))
        .accessibilityElement(children: .combine)
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.bottom, CoderMetrics.space8)
    }
}

/// The lines, following the newest until the reader scrolls up, the way
/// `BuildLogLines` does.
struct AgentLogLines: View {
    let lines: [AgentLogLine]
    let showsSources: Bool
    @Binding var follows: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(lines) { line in
                        AgentLogLineRow(line: line, showsSource: showsSources)
                    }
                }
                .padding(CoderMetrics.space16)
                .textSelection(.enabled)
            }
            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { value in
                if value.translation.height > 0 { follows = false }
            })
            .onChange(of: lines.last?.id) { _, last in
                if follows, let last { proxy.scrollTo(last, anchor: .bottom) }
            }
            .onChange(of: follows) { _, follows in
                if follows, let last = lines.last?.id { withAnimation { proxy.scrollTo(last, anchor: .bottom) } }
            }
            .onAppear {
                if follows, let last = lines.last?.id { proxy.scrollTo(last, anchor: .bottom) }
            }
            .overlay(alignment: .bottomTrailing) {
                if !follows {
                    Button { follows = true } label: {
                        Image(systemName: "arrow.down")
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                            .frame(width: 44, height: 44)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.string("build.follow"))
                    .padding(CoderMetrics.space16)
                }
            }
        }
    }
}

/// One line: its source in "All logs", the time, and the output in its
/// level's color with ANSI styles (`AgentLogLine.tsx`, `LogLine.tsx:22-30`).
struct AgentLogLineRow: View {
    let line: AgentLogLine
    let showsSource: Bool
    /// The source column, as wide as its glyph at every text size.
    @ScaledMetric(relativeTo: .footnote) private var sourceWidth: CGFloat = 12
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// `HH:mm:ss.SSS` whatever the locale, as the web prints it.
    private static let time = Date.VerbatimFormatStyle(
        format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits).\(secondFraction: .fractional(3))",
        timeZone: .current,
        calendar: Calendar(identifier: .gregorian)
    )

    var body: some View {
        let level = line.entry.log.level
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if showsSource {
                Group {
                    if let marker = line.marker {
                        AgentLogSourceIcon(marker: marker)
                    } else {
                        Image(systemName: "circle.fill").imageScale(.small).hidden()
                    }
                }
                .frame(width: sourceWidth)
            }
            LogLineLayout {
                Text(line.entry.log.createdAt.date, format: Self.time)
                    .foregroundStyle(CoderColor.contentSecondary)
                Text(Ansi.attributed(line.entry.output, defaultForeground: Self.color(level), breaksAddresses: dynamicTypeSize.isAccessibilitySize))
                    .foregroundStyle(Self.color(level))
            }
        }
        .coderTextStyle(.code, size: 13)
        .background(Self.background(level).map { RoundedRectangle(cornerRadius: 4).fill($0).padding(.horizontal, -4) })
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        [line.marker?.displayName, line.entry.plain].compactMap { $0 }.joined(separator: ", ")
    }

    static func color(_ level: LogLevel) -> Color {
        switch level {
        case .error: CoderColor.destructive
        case .warn: CoderColor.warning
        case .debug: CoderColor.highlightSky
        default: CoderColor.contentPrimary
        }
    }

    static func background(_ level: LogLevel) -> Color? {
        switch level {
        case .error: CoderColor.surfaceDestructive
        case .warn: CoderColor.surfaceOrange
        case .debug: CoderColor.surfaceSky
        default: nil
        }
    }
}
