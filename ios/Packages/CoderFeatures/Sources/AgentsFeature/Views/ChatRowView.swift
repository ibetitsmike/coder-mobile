import CoderModels
import DesignKit
import SwiftUI
import UIKit

/// One chat row (docs/10 screen 07 row anatomy, docs/06 section 3).
struct ChatRowView: View {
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

    @State private var summaryGate: TurnSummaryGate
    @Environment(\.isShortCompact) private var isShortCompact
    @Environment(\.shellLayout) private var layout
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        chat: Chat,
        isActive: Bool,
        modelName: String?,
        now: Date,
        isExpanded: Bool?,
        onToggleExpanded: @escaping () -> Void,
        fixedSubtitle: String? = nil,
        projectName: String? = nil,
        isStale: Bool = false,
        isMissing: Bool = false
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

    /// Where the title starts: the status glyph and the gap after it.
    static func titleLeading(for layout: ShellLayout) -> CGFloat {
        20 + (layout == .regular ? CoderMetrics.space8 : CoderMetrics.space12)
    }

    var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.ChatRow")
#endif
        let content = content
        HStack(spacing: layout == .regular ? CoderMetrics.space8 : CoderMetrics.space12) {
            ChatStatusGlyph(content.status)
            if dynamicTypeSize.isAccessibilitySize {
                accessibilityLines(content)
            } else if layout == .regular {
                lines(content)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    title(content)
                    subtitleLine(content)
                    if movesDiffStat(content), let diffStat = content.diffStat {
                        DiffStatText(additions: diffStat.additions, deletions: diffStat.deletions)
                    }
                }
                Spacer(minLength: 0)
                trailingColumn(content)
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
            .lineLimit(1, atAccessibilitySizes: 3)
            .accessibilityLabel(content.showsUnreadDot ? "\(content.title) \(L10n.string("row.unread"))" : content.title)
    }

    /// At accessibility sizes the tag takes its own line, so the subtitle
    /// keeps room to read.
    @ViewBuilder
    private func subtitleLine(_ content: ChatRowContent) -> some View {
        if let projectName, dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                ProjectTag(name: projectName)
                subtitleText(content, tag: nil)
            }
        } else {
            subtitleText(content, tag: projectName)
        }
    }

    @ViewBuilder
    private func subtitleText(_ content: ChatRowContent, tag: String?) -> some View {
        if tag != nil || content.pullRequest != nil || content.subtitle != nil || content.showsQuestion {
            HStack(spacing: CoderMetrics.space4) {
                if content.showsQuestion { OpenQuestionGlyph() }
                if let tag {
                    // The tag stops at 140 pt, so the subtitle keeps room.
                    CappedWidth(maxWidth: 140) { ProjectTag(name: tag) }
                }
                if let pullRequest = content.pullRequest {
                    PullRequestGlyph(pullRequest)
                }
                if let subtitle = content.subtitle {
                    Text(verbatim: subtitle)
                        .coderTextStyle(.caption)
                        .foregroundStyle(content.subtitleIsError ? CoderColor.destructive : CoderColor.contentSecondary)
                        .lineLimit(1, atAccessibilitySizes: 2)
                }
            }
        }
    }

    /// Regular (screen 29): each line keeps its own trailing detail, the
    /// time beside the title and the diff stat or unread dot beside the
    /// subtitle, so a narrow sidebar column still shows most of the title.
    private func lines(_ content: ChatRowContent) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: CoderMetrics.space8) {
                title(content)
                Spacer(minLength: 0)
                sharedIcon(content)
                if needsYou(content), content.showsUnreadDot { marker(content) }
                time
            }
            HStack(spacing: CoderMetrics.space8) {
                subtitleLine(content)
                Spacer(minLength: 0)
                if needsYou(content) { NeedsYouBadge() } else { marker(content) }
            }
            if movesDiffStat(content), let diffStat = content.diffStat {
                DiffStatText(additions: diffStat.additions, deletions: diffStat.deletions)
            }
        }
    }

    private func needsYou(_ content: ChatRowContent) -> Bool { content.status == .requiresAction }

    /// At accessibility sizes the title has the row's width, and
    /// the time and the dot go beside the subtitle. Beside the title they
    /// left it a column that broke "workspace" inside the word.
    /// The badge has its own line too.
    private func accessibilityLines(_ content: ChatRowContent) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            title(content)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .top, spacing: CoderMetrics.space8) {
                subtitleLine(content)
                Spacer(minLength: 0)
                trailingColumn(content)
            }
            if needsYou(content) { NeedsYouBadge() }
            if movesDiffStat(content), let diffStat = content.diffStat {
                DiffStatText(additions: diffStat.additions, deletions: diffStat.deletions)
            }
        }
    }

    /// At accessibility sizes the diff stat beside the text leaves the title
    /// or the subtitle a few letters, so it takes its own line under them.
    private func movesDiffStat(_ content: ChatRowContent) -> Bool {
        dynamicTypeSize.isAccessibilitySize && !content.showsUnreadDot
    }

    @ViewBuilder private func marker(_ content: ChatRowContent) -> some View {
        if content.showsUnreadDot {
            unreadDot
        } else if !movesDiffStat(content), let diffStat = content.diffStat {
            DiffStatText(additions: diffStat.additions, deletions: diffStat.deletions)
        }
    }

    /// Time on top; the unread dot or the diff stat under it (docs/12 D5),
    /// and the shared icon (docs/06 section 3.6).
    /// On the Duo closed the wider row puts them on one line: the diff stat,
    /// the time, then the unread dot (docs/11 "Duo closed versus iPhone").
    @ViewBuilder
    private func trailingColumn(_ content: ChatRowContent) -> some View {
        let showsBadge = needsYou(content) && !dynamicTypeSize.isAccessibilitySize
        if isShortCompact {
            HStack(spacing: CoderMetrics.space12) {
                sharedIcon(content)
                if !content.showsUnreadDot { marker(content) }
                if showsBadge { NeedsYouBadge() }
                time
                if content.showsUnreadDot { unreadDot }
            }
        } else {
            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 6) {
                    if showsBadge { marker(content) }
                    time
                }
                HStack(spacing: CoderMetrics.space4) {
                    sharedIcon(content)
                    if showsBadge { NeedsYouBadge() } else { marker(content) }
                }
            }
        }
    }

    @ViewBuilder private var time: some View {
        if layout == .regular || !isActive {
            Text(verbatim: shortRelativeTime(chat.updatedAt.date, now: now))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
                .monospacedDigit()
                .fixedSize()
                .frame(minWidth: layout == .regular ? 30 : nil, alignment: .trailing)
        }
    }

    @ViewBuilder private func sharedIcon(_ content: ChatRowContent) -> some View {
        if content.isShared {
            Image(systemName: "person.2")
                .imageScale(.small)
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityLabel(L10n.string("row.shared"))
        }
    }

    private var unreadDot: some View {
        Circle()
            .fill(CoderColor.contentLink)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}

/// A chat's project on its row: a folder and the project name.
struct ProjectTag: View {
    let name: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "folder")
                .imageScale(.small)
            Text(verbatim: name)
                .lineLimit(1, atAccessibilitySizes: 2)
        }
        .coderTextStyle(.caption)
        .foregroundStyle(CoderColor.contentSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.format("row.project", name))
    }
}

/// Proposes at most `maxWidth` and takes the child's own width, where a
/// `frame(maxWidth:)` would take the whole cap.
private struct CappedWidth: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(capped(proposal)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: capped(proposal))
    }

    private func capped(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: min(proposal.width ?? maxWidth, maxWidth), height: proposal.height)
    }
}

/// The section label's place above the placeholder rows
/// (`AgentsSkeletons.tsx`), so they start where the first loaded section's
/// rows do.
struct SectionLabelPlaceholder: View {
    var body: some View {
        SectionLabel(" ")
            .hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                Capsule().fill(CoderColor.surfaceTertiary).frame(width: 64, height: 12)
            }
            .padding(.horizontal, -16)
            .accessibilityHidden(true)
    }
}

/// A redacted placeholder row for the first load (`ChatsPanel.tsx:647-667`).
struct ChatRowPlaceholder: View {
    let index: Int

    var body: some View {
        HStack(spacing: CoderMetrics.space12) {
            RoundedRectangle(cornerRadius: 6).fill(CoderColor.surfaceTertiary).frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { proxy in
                    Capsule().fill(CoderColor.surfaceTertiary)
                        .frame(width: proxy.size.width * CGFloat(55 + (index * 17) % 35) / 100, height: 12)
                }
                .frame(height: 12)
                Capsule().fill(CoderColor.surfaceTertiary).frame(width: 80, height: 10)
            }
        }
        .accessibilityHidden(true)
    }
}
