import CoderModels
import DesignKit
import SwiftUI

extension EnvironmentValues {
    @Entry var toolPresentationContext = ToolPresentationContext()
}

/// The tools that a command of a `bash` call ran, in the opened card of the call (DECISIONS O17).
struct InnerToolCards: View {
    let host: InnerCallHost
    @Environment(InnerCallReader.self) private var reader: InnerCallReader?
    @Environment(\.toolPresentationContext) private var context

    private struct ReadKey: Hashable {
        var messageID: Int64
        var bashID: String
        var visit: Int
        /// The watch brings the calls, and before its end the command has no result to read.
        var reads: Bool
    }

    private struct FollowKey: Hashable {
        var messageID: Int64
        var follows: Bool
    }

    var body: some View {
        if let reader {
            let journal = reader.messages[host.messageID]
            let reads = host.hasEnded && !reader.isPaused && !reader.isLive(host.messageID)
            let follows = host.bash.status == .running || journal?.runs(host.bash.id) == true
            // The task needs a view also while there is nothing to show.
            VStack(alignment: .leading, spacing: 0) {
                if let journal { content(journal, reader: reader) }
            }
            .task(id: ReadKey(messageID: host.messageID, bashID: host.bash.id, visit: reader.visit, reads: reads)) {
                if reads { reader.open(host.messageID, bashID: host.bash.id) }
            }
            .task(id: FollowKey(messageID: host.messageID, follows: follows)) {
                if follows { await reader.follow(host.messageID) }
            }
        }
    }

    @ViewBuilder
    private func content(_ journal: InnerCallReader.Journal, reader: InnerCallReader) -> some View {
        let calls = innerTools(journal.calls, reader: reader)
        let isLoading = journal.isLoading && host.hasEnded
        if !calls.isEmpty || journal.hasFailed || isLoading {
            VStack(alignment: .leading, spacing: 4) {
                if !calls.isEmpty {
                    InnerToolGroup(calls: calls, context: context)
                } else if isLoading {
                    InnerLoadingLine()
                }
                if journal.hasFailed {
                    HStack(spacing: CoderMetrics.space8) {
                        InnerNoteText(text: L10n.string("tool.inner.loadFailed"))
                        Spacer(minLength: 0)
                        Button(L10n.string("tool.inner.retry")) {
                            if host.hasEnded { reader.open(host.messageID, bashID: host.bash.id) } else { reader.retry(host.messageID) }
                        }
                        .coderTextStyle(.callout)
                        .frame(minHeight: CoderMetrics.touchTarget)
                    }
                }
            }
            .padding(.horizontal, CoderMetrics.space12)
            .padding(.bottom, CoderMetrics.space8)
        }
    }

    private func innerTools(_ calls: [ChatNestedCall], reader: InnerCallReader) -> [InnerTool] {
        var tools = calls.filter { $0.key.providerCallID == host.bash.id && !showsOutside($0, bash: host.bash) }
            .map { $0.innerTool(bash: host.bash, slugs: context.mcpSlugs) }
        if tools.contains(where: \.tool.hasProcess) {
            let signals = reader.signals(slugs: context.mcpSlugs)
            for index in tools.indices { tools[index].tool.markStopped(by: signals) }
        }
        return tools
    }
}

private struct InnerLoadingLine: View {
    @State private var isLate = false

    var body: some View {
        // Most commands run no tool, so a quick answer shows no line that goes at once.
        VStack {
            if isLate { InnerNoteText(text: L10n.string("tool.inner.loading")).padding(.top, CoderMetrics.space8) }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(400))
            isLate = !Task.isCancelled
        }
    }
}

private struct InnerToolGroup: View {
    let calls: [InnerTool]
    let context: ToolPresentationContext
    @RowState("innerOpen") private var choice: Bool? = nil
    @RowState("innerLimit") private var limit = InnerGroup.step
    @Environment(\.transcriptLayoutIntent) private var layoutIntent
    @ScaledMetric(relativeTo: .footnote) private var symbol: CGFloat = StepRowMetrics.symbol

    var body: some View {
        let group = InnerGroup(calls, choice: choice, limit: limit)
        if group.isFoldable {
            Button {
                layoutIntent?()
                withoutDisclosureAnimation { choice = !group.isOpen }
            } label: {
                HStack(spacing: CoderMetrics.space8) {
                    label(group)
                    StepSlotChevron(isExpanded: group.isOpen, size: min(22, symbol))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(L10n.string(group.isOpen ? "receipt.expanded" : "receipt.collapsed"))
        } else {
            label(group)
        }
        cards(group.first)
        if group.isOpen, group.hidden > 0 {
            Button(L10n.format("tool.inner.more", group.hidden)) {
                layoutIntent?()
                limit += InnerGroup.step
            }
            .coderTextStyle(.callout)
            .frame(minHeight: CoderMetrics.touchTarget)
        }
        cards(group.pinned)
    }

    private func label(_ group: InnerGroup) -> some View {
        let count = L10n.format(calls.count == 1 ? "tool.inner.count.one" : "tool.inner.count.other", calls.count)
        return Text(group.failures == 0 ? count : L10n.format("tool.inner.failed", count, group.failures))
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentSecondary)
            .frame(maxWidth: .infinity, minHeight: CoderMetrics.touchTarget, alignment: .leading)
    }

    private func cards(_ calls: [InnerTool]) -> some View {
        ForEach(groupedReads(calls), id: \.[0].tool.id) { group in
            let call = group[0]
            if group.count > 1, let reads = presentReadFileGroup(group.map(\.tool)) {
                ToolCardSlot(presentation: reads).rowStateScope(toolCallID: "group:\(call.tool.id)")
            } else if let presentation = presentTool(call.tool, context: context) {
                ToolCardSlot(presentation: presentation).rowStateScope(toolCallID: call.tool.id)
            }
            if !call.notes.isEmpty { InnerNoteText(text: call.notes.map(\.text).joined(separator: " ")) }
        }
    }
}

struct InnerNoteText: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .coderTextStyle(.caption)
            .foregroundStyle(CoderColor.contentSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension InnerNote {
    var text: String {
        switch self {
        case .canceled(let reason): outcome("tool.inner.canceled", reason)
        case .denied(let reason): outcome("tool.inner.denied", reason)
        case .uncertain(let reason): outcome("tool.inner.uncertain", reason)
        case .dropped: L10n.string("tool.inner.dropped")
        case .inputOmitted: L10n.string("tool.inner.inputOmitted")
        case .policyPaths: L10n.string("tool.inner.policyPaths")
        case .policyInput: L10n.string("tool.inner.policyInput")
        case .notice(let text): HiddenCharacters.shown(text)
        }
    }

    private func outcome(_ key: String, _ reason: String?) -> String {
        reason.map { L10n.format("\(key).reason", HiddenCharacters.shown($0)) } ?? L10n.string(key)
    }
}
