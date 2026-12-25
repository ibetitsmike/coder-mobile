import DesignKit
import SwiftUI

/// The turn's attachments, then its sources pill, in the web's action bar
/// order (`MessageActions.tsx:163-176`).
struct TurnPills: View {
    let attachments: [MessageAttachment]?
    let sources: [SourceLink]
    let evictedFileIDs: Set<String>

    var body: some View {
        if attachments != nil || !sources.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if let attachments {
                    TurnAttachmentsView(attachments: attachments, evictedFileIDs: evictedFileIDs)
                }
                TurnSourcesPill(sources: sources)
            }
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
                                .foregroundStyle(CoderColor.contentSecondary)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(CoderColor.surfaceSecondary))
                                .overlay(Circle().strokeBorder(CoderColor.surfaceSecondary, lineWidth: 1))
                        }
                        let overflow = unique.count - Self.stackMax
                        if overflow > 0 {
                            Text(verbatim: "+\(overflow)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(CoderColor.contentSecondary)
                                .frame(minWidth: 20, minHeight: 20)
                                .padding(.horizontal, 2)
                                .background(Capsule().fill(CoderColor.surfaceSecondary))
                                .fixedSize()
                        }
                    }
                    .accessibilityHidden(true)
                    Text(L10n.string("message.sources.title"))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .padding(.leading, 2)
                .padding(.trailing, 8)
                .frame(minHeight: 24)
                .background(Capsule().fill(CoderColor.surfaceSecondary))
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
