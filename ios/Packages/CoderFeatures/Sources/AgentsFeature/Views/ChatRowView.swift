import CoderModels
import DesignKit
import SwiftUI
import UIKit

/// One chat row (DECISIONS O19): its symbol, the title, and one line with the
/// project, the pull request and the last message.
public struct ChatRowView: View {
    let chat: Chat
    let isActive: Bool
    let modelName: String?
    let now: Date
    /// Nil for a row without sub-agents.
    let isExpanded: Bool?
    let onToggleExpanded: () -> Void
    /// Replaces the list's subtitle precedence; search rows show only the
    /// summary (docs/06 section 4.2).
    let fixedSubtitle: String?
    /// The project tag of a chat listed outside its project (DECISIONS.md O7).
    let projectName: String?
    let isStale: Bool
    let isMissing: Bool
    /// What only screen readers say, after the time.
    let spokenDetails: [String]

    @State private var summaryGate: TurnSummaryGate
    @ScaledMetric(relativeTo: .body) private var titleHeight: CGFloat = 20

    public init(
        chat: Chat,
        isActive: Bool,
        modelName: String?,
        now: Date,
        isExpanded: Bool? = nil,
        onToggleExpanded: @escaping () -> Void = {},
        fixedSubtitle: String? = nil,
        projectName: String? = nil,
        isStale: Bool = false,
        isMissing: Bool = false,
        spokenDetails: [String] = []
    ) {
        self.chat = chat
        self.isActive = isActive
        self.modelName = modelName
        self.now = now
        self.isExpanded = isExpanded
        self.onToggleExpanded = onToggleExpanded
        self.fixedSubtitle = fixedSubtitle
        self.projectName = projectName
        self.isStale = isStale
        self.isMissing = isMissing
        self.spokenDetails = spokenDetails
        _summaryGate = State(initialValue: TurnSummaryGate(
            isStreaming: chat.status == .running && !isStale,
            summary: chat.lastTurnSummary
        ))
    }

    private var isStreaming: Bool { chat.status == .running && !isStale }

    private var missingText: String? {
        guard isMissing else { return nil }
        let key = UIDevice.current.userInterfaceIdiom == .pad ? "row.notSaved.ipad" : "row.notSaved"
        return L10n.string(key)
    }

    private var content: ChatRowContent {
        var content = ChatRowContent(
            chat: chat,
            isActive: isActive,
            displayedTurnSummary: summaryGate.displayed(isStreaming: isStreaming, summary: chat.lastTurnSummary),
            modelName: modelName,
            isStale: isStale,
            missingText: missingText
        )
        if let fixedSubtitle, !isMissing, !(isStale && chat.status == .running) {
            content.subtitle = fixedSubtitle
            content.subtitleIsError = false
        }
        return content
    }

    public var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.ChatRow")
#endif
        let content = content
        HStack(spacing: CoderMetrics.space12) {
            HStack(alignment: .top, spacing: CoderMetrics.space12) {
                ChatRowSymbol(content: content)
                    .frame(width: ChatRowSymbol.size, height: titleHeight)
                VStack(alignment: .leading, spacing: 2) {
                    title(content)
                    details(content)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .bottomTrailing) { spokenOnly }
            }
            if let isExpanded { disclosure(isExpanded) }
        }
        .opacity(isMissing ? 0.6 : 1)
        .onChange(of: isStreaming) { summaryGate.update(isStreaming: isStreaming, summary: chat.lastTurnSummary) }
        .onChange(of: chat.lastTurnSummary) { summaryGate.update(isStreaming: isStreaming, summary: chat.lastTurnSummary) }
        .task(id: summaryGate.isStale(isStreaming: isStreaming, summary: chat.lastTurnSummary)) {
            guard summaryGate.isStale(isStreaming: isStreaming, summary: chat.lastTurnSummary) else { return }
            try? await Task.sleep(for: TurnSummaryGate.releaseInterval)
            if !Task.isCancelled { summaryGate.expire() }
        }
    }

    private func disclosure(_ isExpanded: Bool) -> some View {
        Button(action: onToggleExpanded) {
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .hoverEffect(.highlight)
        .padding(.horizontal, -10)
        .accessibilityLabel(L10n.string(isExpanded ? "row.collapse" : "row.expand"))
    }

    private func title(_ content: ChatRowContent) -> some View {
        Text(verbatim: content.title)
            .coderTextStyle(.rowTitle)
            .foregroundStyle(CoderColor.contentPrimary)
            .lineLimit(1, atAccessibilitySizes: nil)
            .accessibilityLabel(content.showsUnreadDot ? "\(content.title) \(L10n.string("row.unread"))" : content.title)
    }

    private func details(_ content: ChatRowContent) -> some View {
        RowDetails {
            if content.saysNeedsYou {
                Text(verbatim: NeedsYouBadge.label)
                    .foregroundStyle(CoderColor.warning)
                    // The symbol says it.
                    .accessibilityHidden(true)
            }
            if let projectName { ProjectTag(name: projectName).rowDetailRank(.name) }
            if content.pullRequest != nil || content.diffStat != nil {
                HStack(spacing: CoderMetrics.space4) {
                    if let pullRequest = content.pullRequest { PullRequestGlyph(pullRequest) }
                    if let stat = content.diffStat {
                        Text(verbatim: "+\(stat.additions)").foregroundStyle(CoderColor.gitAddedBright)
                        Text(verbatim: "\u{2212}\(stat.deletions)").foregroundStyle(CoderColor.gitDeletedBright)
                    }
                }
                .monospacedDigit()
                .fixedSize()
            }
            if content.isShared {
                Image(systemName: "person.2").imageScale(.small).accessibilityLabel(L10n.string("row.shared"))
            }
            if content.showsQuestion { OpenQuestionGlyph() }
            if let subtitle = content.subtitle {
                Text(verbatim: subtitle)
                    .foregroundStyle(content.subtitleIsError ? CoderColor.destructive : CoderColor.contentSecondary)
                    .rowDetailRank(.text)
            }
        }
    }

    private var spokenOnly: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: ([shortRelativeTime(chat.updatedAt.date, now: now)] + spokenDetails).joined(separator: ", ")))
    }
}

/// The start of a row: the blue dot of an unread chat takes the place of the
/// check mark and of the figure. Any other symbol stays, with the dot at its corner.
private struct ChatRowSymbol: View {
    static let size: CGFloat = 20
    let content: ChatRowContent

    var body: some View {
        ZStack {
            if content.unreadDot == .replacesSymbol {
                Circle().fill(CoderColor.contentLink).frame(width: 10, height: 10)
            } else {
                ChatStatusGlyph(content.status, size: Self.size, isInList: true)
                    .overlay(alignment: .topTrailing) {
                        if content.unreadDot == .corner {
                            Circle().fill(CoderColor.contentLink)
                                .frame(width: 8, height: 8)
                                .padding(1)
                                .background(Circle().fill(CoderColor.surfacePrimary))
                                .offset(x: 3, y: -3)
                        }
                    }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(ChatStatusGlyph.label(content.status))
    }
}

/// A chat's project on its row: a folder and the project name.
struct ProjectTag: View {
    let name: String

    var body: some View {
        HStack(spacing: CoderMetrics.space4) {
            Image(systemName: "folder").imageScale(.small)
            Text(verbatim: name)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.format("row.project", name))
    }
}
