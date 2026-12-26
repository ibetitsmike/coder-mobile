import DesignKit
import SwiftUI
import UIKit

/// Copy message, the turn's attachments and sources pills and the time it
/// ended, in the web's action bar order (`MessageActions.tsx`).
struct TurnPills: View {
    /// The answer's Markdown, when it can be copied.
    var copyText: String?
    let attachments: [MessageAttachment]?
    let sources: [SourceLink]
    var completedAt: Date?
    let evictedFileIDs: Set<String>

    var body: some View {
        if copyText != nil || attachments != nil || !sources.isEmpty || completedAt != nil {
            FlowRow(lineSpacing: 0) {
                if let copyText { CopyMessageButton(text: copyText) }
                if let attachments {
                    TurnAttachmentsPill(attachments: attachments, evictedFileIDs: evictedFileIDs)
                }
                TurnSourcesPill(sources: sources)
                if let completedAt { TurnTimeLabel(date: completedAt) }
            }
        }
    }
}

/// `CopyButton`: a check mark confirms the copy for a moment.
private struct CopyMessageButton: View {
    let text: String
    @State private var copies = 0
    @State private var showsCheck = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            copies += 1
            showsCheck = true
            AccessibilityNotification.Announcement(L10n.string("message.copied")).post()
        } label: {
            Image(systemName: showsCheck ? "checkmark" : "doc.on.doc")
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
                .contentTransition(.symbolEffect(.replace))
                // The icon lines up with the answer's text.
                .frame(minWidth: CoderMetrics.touchTarget, minHeight: CoderMetrics.touchTarget, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The target takes the row's gap, so the pills stay close to the icon.
        .padding(.trailing, -8)
        .accessibilityLabel(L10n.string("message.copy"))
        .sensoryFeedback(.success, trigger: copies)
        .task(id: copies) {
            guard copies > 0, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            showsCheck = false
        }
    }
}

private struct TurnTimeLabel: View {
    let date: Date

    var body: some View {
        // A chat left open past midnight changes to the weekday.
        TimelineView(.everyMinute) { timeline in
            Text(verbatim: turnTimeLabel(date, now: timeline.date))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
                .monospacedDigit()
                .lineLimit(1)
                .accessibilityLabel(L10n.format("message.finished", turnTimeDetail(date)))
        }
    }
}

/// The turn's "Sources" pill under the answer (`tools/WebSearchSources.tsx`):
/// up to three globes, the overflow count, and the cited pages on tap.
/// The web's favicons are not loaded.
struct TurnSourcesPill: View {
    static let stackMax = 3
    let sources: [SourceLink]
    @State private var showsList = false

    var body: some View {
        let unique = uniqueSources(sources)
        if !unique.isEmpty {
            Button {
                showsList = true
            } label: {
                HStack(spacing: 6) {
                    HStack(spacing: -6) {
                        ForEach(unique.prefix(Self.stackMax), id: \.url) { _ in
                            Image(systemName: "globe")
                                .font(.system(size: 11))
                                .foregroundStyle(CoderColor.contentPrimary)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(CoderColor.surfaceTertiary))
                                .overlay(Circle().strokeBorder(CoderColor.surfaceTertiary, lineWidth: 1))
                        }
                        let overflow = unique.count - Self.stackMax
                        if overflow > 0 {
                            Text(verbatim: "+\(overflow)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(CoderColor.contentPrimary)
                                .frame(minWidth: 20, minHeight: 20)
                                .padding(.horizontal, 2)
                                .background(Capsule().fill(CoderColor.surfaceTertiary))
                                .fixedSize()
                        }
                    }
                    .accessibilityHidden(true)
                    Text(L10n.string("message.sources.title"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentPrimary)
                }
                .padding(.leading, 2)
                .padding(.trailing, 8)
                .frame(minHeight: 24)
                .background(Capsule().fill(CoderColor.surfaceTertiary))
                .frame(minHeight: CoderMetrics.touchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.format("message.sources", unique.count))
            .sheet(isPresented: $showsList) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(unique, id: \.url) { SourceListRow(source: $0) }
                        }
                        .padding(CoderMetrics.space16)
                    }
                    .background(CoderColor.surfacePrimary.ignoresSafeArea())
                    .navigationTitle(L10n.string("message.sources.title"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(L10n.string("attachment.done")) { showsList = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }
}

/// `SourceListItem` (`tools/WebSearchSources.tsx:189-225`): a link for an
/// http or https page, plain text otherwise.
private struct SourceListRow: View {
    let source: SourceLink

    var body: some View {
        let display = SourceDisplay(source)
        if let link = display.link {
            Link(destination: link) { row(display) }
                .buttonStyle(.plain)
        } else {
            row(display)
        }
    }

    private func row(_ display: SourceDisplay) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "globe")
                .font(.system(size: 15))
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: display.label)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
                Text(verbatim: display.subtitle)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if display.link != nil {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 13))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(8)
        .frame(minHeight: CoderMetrics.touchTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
