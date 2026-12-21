import AgentsFeature
import AppIntents
import CoderModels
import SwiftUI

/// Shortcuts can propose the screen width, then center the result in a
/// narrower panel beside the status bar on a folded phone.
struct AgentsDigestSnippet: View {
    let digest: AgentsDigest?
    @Environment(\.colorScheme) private var scheme

    private static let rowsPerGroup = 3
    private static let maximumWidth: CGFloat = 320

    // Keep the group name and counts readable together at accessibility sizes.
    @ScaledMetric(relativeTo: .subheadline) private var scaledTitle: CGFloat = 15
    @ScaledMetric(relativeTo: .footnote) private var scaledHeading: CGFloat = 13
    private var titleSize: CGFloat { min(scaledTitle, 24) }
    private var headingSize: CGFloat { min(scaledHeading, 18) }

    // The remote view's appearance can differ from the glass behind it.
    // Resolve both sides of the contrast pair in the same environment.
    private var ink: Color { scheme == .dark ? .white : .black }
    private var surface: Color { Color(white: scheme == .dark ? 0.12 : 0.98) }

    var body: some View {
        VStack(spacing: 0) {
            if let digest {
                group("Needs attention", systemImage: "questionmark.bubble.fill", tint: .orange, digest.needsYou)
                group("Failed", systemImage: "exclamationmark.triangle.fill", tint: .red, digest.failed)
                group("Finished", systemImage: "checkmark.circle.fill", tint: .green, digest.finished)
            }
            Button(intent: OpenCoderIntent()) {
                Label("Open Coder", systemImage: "arrow.up.forward.app")
                    .font(.system(size: titleSize, weight: .semibold))
                    .lineLimit(1)
                    .foregroundStyle(ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .frame(minWidth: 0, idealWidth: Self.maximumWidth, maxWidth: Self.maximumWidth)
        .background(surface, in: .rect(cornerRadius: 18))
        .padding(.vertical, 12)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func group(_ title: LocalizedStringKey, systemImage: String, tint: Color, _ chats: [Chat]) -> some View {
        if !chats.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: systemImage).foregroundStyle(tint)
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    if chats.count > Self.rowsPerGroup {
                        Text("\(Self.rowsPerGroup) of \(chats.count)")
                    } else {
                        Text(verbatim: "\(chats.count)")
                    }
                }
                .monospacedDigit()
                .foregroundStyle(ink.opacity(0.7))
                .fixedSize()
            }
            .font(.system(size: headingSize, weight: .semibold))
            .foregroundStyle(ink)
            .padding(.top, 12)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            ForEach(chats.prefix(Self.rowsPerGroup), id: \.id) { chat in
                Button(intent: OpenChatIntent(chat: ChatEntity(chat))) {
                    HStack(spacing: 8) {
                        Text(verbatim: chat.title)
                            .font(.system(size: titleSize))
                            .foregroundStyle(ink)
                            .lineLimit(chats.count == 1 ? 2 : 1)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right")
                            .font(.system(size: headingSize * 0.8, weight: .semibold))
                            .foregroundStyle(ink.opacity(0.6))
                    }
                    .padding(.vertical, 4)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            Rectangle().fill(ink.opacity(0.14)).frame(height: 1)
        }
    }
}
