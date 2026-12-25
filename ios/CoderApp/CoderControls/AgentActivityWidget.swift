import ActivityKit
import SwiftUI
import WidgetKit

struct AgentActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentActivityAttributes.self) { context in
            LockScreenActivity(shown: ShownActivity(context))
                .activityBackgroundTint(Palette.surface)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let shown = ShownActivity(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PhaseIcon(shown: shown).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Elapsed(shown: shown).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 12) {
                        ActivityText(shown: shown)
                        StopButton(shown: shown)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                PhaseIcon(shown: shown)
            } compactTrailing: {
                Elapsed(shown: shown)
            } minimal: {
                PhaseIcon(shown: shown)
            }
            .widgetURL(shown.link)
        }
    }
}

/// The web's dark tokens (O1), as in DesignKit's `CoderColor`.
private enum Palette {
    static let surface = Color(red: 0x09 / 255, green: 0x09 / 255, blue: 0x0B / 255)
    static let secondary = Color(red: 0xA1 / 255, green: 0xA1 / 255, blue: 0xAA / 255)
    static let warning = Color(red: 0xFD / 255, green: 0xBA / 255, blue: 0x72 / 255)
    static let destructive = Color(red: 0xF8 / 255, green: 0x72 / 255, blue: 0x72 / 255)
}

private struct ShownActivity {
    let attributes: AgentActivityAttributes
    let state: AgentActivityAttributes.ContentState
    /// The app has not checked the turn for a while. iOS can take minutes
    /// longer than the stale date to say so.
    let isUnsure: Bool

    init(_ context: ActivityViewContext<AgentActivityAttributes>) {
        attributes = context.attributes
        state = context.state
        isUnsure = context.isStale && context.state.phase.isBusy
    }

    var link: URL? { URL(string: "coder-ios://chat/\(attributes.chatID)") }
}

private struct LockScreenActivity: View {
    let shown: ShownActivity

    var body: some View {
        HStack(spacing: 12) {
            PhaseIcon(shown: shown).font(.title3)
            ActivityText(shown: shown)
            if shown.state.phase == .working, shown.state.title != nil {
                StopButton(shown: shown)
            } else {
                Elapsed(shown: shown)
            }
        }
        .padding(16)
        .widgetURL(shown.link)
    }
}

private struct PhaseIcon: View {
    let shown: ShownActivity

    var body: some View {
        icon.accessibilityLabel("Coder")
    }

    @ViewBuilder private var icon: some View {
        switch shown.state.phase {
        case .working, .stopping: Image("coder.agents").foregroundStyle(shown.isUnsure ? Palette.secondary : .white)
        case .needsYou: Image(systemName: "questionmark.circle.fill").foregroundStyle(Palette.warning)
        case .finished: Image(systemName: "checkmark.circle.fill").foregroundStyle(.white)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.destructive)
        }
    }
}

private struct ActivityText: View {
    let shown: ShownActivity

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)
            status
                .font(.subheadline)
                .foregroundStyle(shown.state.stopFailed ? Palette.destructive : Palette.secondary)
                .lineLimit(1)
            if shown.state.title != nil {
                Text(shown.attributes.host)
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        shown.state.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Coder"
    }

    private var status: Text {
        if shown.state.stopFailed { return Text("Could not confirm the stop") }
        let checked = Text(shown.state.checkedAt, style: .time)
        switch shown.state.phase {
        case .working where shown.isUnsure: return Text("Was working at \(checked)")
        case .working: return Text("Working")
        case .stopping where shown.isUnsure: return Text("Was stopping at \(checked)")
        case .stopping: return Text("Stopping")
        case .needsYou: return Text("Needs you")
        case .finished: return Text("Finished")
        case .failed: return Text("Hit an error")
        }
    }
}

/// How long the turn runs. It counts by itself, so it stops being shown once
/// the turn may be over.
private struct Elapsed: View {
    let shown: ShownActivity

    var body: some View {
        if shown.state.phase == .working, !shown.isUnsure {
            Text(timerInterval: shown.state.since...Date.distantFuture, countsDown: false)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(Palette.secondary)
                .frame(maxWidth: 56)
        }
    }
}

private struct StopButton: View {
    let shown: ShownActivity

    var body: some View {
        if shown.state.phase == .working, shown.state.title != nil {
            Button(intent: StopAgentIntent(chatID: shown.attributes.chatID, accountID: shown.attributes.accountID)) {
                Label("Stop", systemImage: "stop.fill")
            }
            .tint(.white)
        }
    }
}
