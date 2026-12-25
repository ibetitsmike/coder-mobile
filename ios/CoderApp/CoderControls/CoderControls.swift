import AppIntents
import SwiftUI
import WidgetKit

@main
struct CoderControls: WidgetBundle {
    var body: some Widget {
        VoiceModeControl()
        AgentActivityWidget()
        AgentsWidget()
    }
}

/// Control Center, the Lock Screen and the Action button.
struct VoiceModeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.coder.ios.controls.voiceMode") {
            ControlWidgetButton(action: StartVoiceModeIntent()) {
                Label("Talk to Coder", systemImage: "waveform")
            }
        }
        .displayName("Talk to Coder")
        .description("Dictate a new chat, then talk with the agent hands-free.")
    }
}
