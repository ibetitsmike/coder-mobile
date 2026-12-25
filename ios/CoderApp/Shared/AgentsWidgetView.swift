import SwiftUI
import WidgetKit

/// The Home Screen widget's content. The app compiles it too, for the screen
/// harness.
struct AgentsWidgetView: View {
    let snapshot: AgentsWidgetSnapshot?
    let family: WidgetFamily
    let date: Date
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The chat needs the small widget's room at the largest sizes.
            if family != .systemSmall || shown.isEmpty || !textSize.isAccessibilitySize { header }
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .foregroundStyle(WidgetPalette.primary)
        // The small widget is one button.
        .widgetURL(family == .systemSmall ? shown.first?.link ?? AgentsWidgetSnapshot.newChatLink : nil)
    }

    private var shown: [AgentsWidgetSnapshot.Chat] { snapshot?.chats ?? [] }

    private var isUnsure: Bool {
        snapshot.map { date >= $0.checkedAt.addingTimeInterval(AgentsWidgetSnapshot.freshness) } ?? false
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image("coder.agents").accessibilityHidden(true)
            Text("Agents").lineLimit(1)
            Spacer(minLength: 0)
            if family != .systemSmall, let link = AgentsWidgetSnapshot.newChatLink {
                Link(destination: link) {
                    Image(systemName: "square.and.pencil")
                        .padding(8)
                        .contentShape(Rectangle())
                }
                .padding(-8)
                .accessibilityLabel("New chat")
            }
        }
        .font(.headline)
    }

    @ViewBuilder private var content: some View {
        if shown.isEmpty {
            Text(emptyText)
                .font(.subheadline)
                .foregroundStyle(WidgetPalette.secondary)
                .minimumScaleFactor(0.7)
        } else if family == .systemSmall, let first = shown.first {
            VStack(alignment: .leading, spacing: 4) {
                PhaseLabel(phase: first.phase, isUnsure: isUnsure).font(.caption)
                Text(first.title).font(.subheadline.weight(.medium)).privacySensitive()
            }
            .accessibilityElement(children: .combine)
        } else {
            // As many rows as fit at the text size in use.
            ViewThatFits(in: .vertical) {
                ForEach((1...limit).reversed(), id: \.self) { rows($0) }
            }
        }
    }

    private var limit: Int {
        min(shown.count, family == .systemMedium ? 3 : AgentsWidgetSnapshot.maxChats)
    }

    private func rows(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: family == .systemMedium ? 6 : 12) {
            ForEach(shown.prefix(count)) { chat in
                if let link = chat.link {
                    Link(destination: link) {
                        HStack(spacing: 8) {
                            Text(chat.title).font(.subheadline.weight(.medium)).lineLimit(1).privacySensitive()
                            Spacer(minLength: 0)
                            PhaseLabel(phase: chat.phase, isUnsure: isUnsure).font(.caption).layoutPriority(1)
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var emptyText: LocalizedStringKey {
        guard let snapshot else { return "Open Coder to see your agents" }
        return snapshot.host == nil ? "The app lock hides your chats" : "No agents need you"
    }

    @ViewBuilder private var footer: some View {
        if let snapshot, let host = snapshot.host {
            HStack(spacing: 8) {
                if family != .systemSmall {
                    Text(host).truncationMode(.head).privacySensitive()
                    Spacer(minLength: 0)
                }
                Text("Updated \(Text(snapshot.checkedAt, style: .time))").layoutPriority(1)
            }
            .font(.caption2)
            .foregroundStyle(WidgetPalette.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }
}

private struct PhaseLabel: View {
    let phase: AgentsWidgetSnapshot.Phase
    let isUnsure: Bool

    var body: some View {
        text.foregroundStyle(color).lineLimit(1)
    }

    private var text: Text {
        switch phase {
        case .needsYou: Text("Needs you")
        case .failed: Text("Hit an error")
        case .working: isUnsure ? Text("Was working") : Text("Working")
        }
    }

    private var color: Color {
        switch phase {
        case .needsYou: WidgetPalette.warning
        case .failed: WidgetPalette.destructive
        case .working: WidgetPalette.secondary
        }
    }
}

/// The web's tokens (O1), as in DesignKit's `CoderColor`.
enum WidgetPalette {
    static let surface = color(0x09090B, light: 0xFFFFFF)
    static let primary = color(0xFFFFFF, light: 0x09090B)
    static let secondary = color(0xA1A1AA, light: 0x52525B)
    static let warning = color(0xFDBA72, light: 0xC03F0C)
    static let destructive = color(0xF87272, light: 0xDC2626)

    private static func color(_ dark: Int, light: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .light ? light : dark
            return UIColor(
                red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1
            )
        })
    }
}
