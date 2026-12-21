import CoderVoice
import DesignKit
import SwiftUI
import UIKit

/// The microphone next to Send (docs/10 screen 09), named "Voice input"; an
/// X named "Cancel voice input" while recording (`AgentChatInput.tsx:1385-1407`).
struct DictationButton: View {
    let dictation: DictationModel
    let isDisabled: Bool
    let start: () -> Void
    let accept: () -> Void
    let cancel: () -> Void
    /// Set where a long press offers voice mode.
    var openVoiceMode: (() -> Void)?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let openVoiceMode, !dictation.isRecording {
                Menu {
                    Button(L10n.string("voice.mode.open"), systemImage: "waveform", action: openVoiceMode)
                } label: {
                    label
                } primaryAction: {
                    start()
                }
                .accessibilityAction(named: L10n.string("voice.mode.open"), openVoiceMode)
            } else {
                Button {
                    dictation.isRecording ? cancel() : start()
                } label: {
                    label
                }
                .buttonStyle(.plain)
            }
        }
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.4 : 1)
        .hoverEffect(.highlight)
        .help(L10n.string(dictation.isRecording ? "voice.cancel" : "voice.start"))
        .accessibilityLabel(L10n.string(dictation.isRecording ? "voice.cancel" : "voice.start"))
        .accessibilityValue(dictation.downloadProgress == nil ? "" : L10n.string("voice.downloading"))
        .sensoryFeedback(trigger: dictation.isRecording) { _, isRecording in isRecording ? .start : .stop }
        .onChange(of: dictation.isRecording) {
            AccessibilityNotification.Announcement(L10n.string(dictation.isRecording ? "voice.recording" : "voice.stopped")).post()
        }
        // A recording keeps its text when the app leaves the foreground or
        // the composer leaves the screen.
        .onChange(of: scenePhase) {
            if scenePhase == .background, dictation.isRecording { accept() }
        }
        .onDisappear {
            if dictation.isRecording { accept() }
        }
    }

    private var label: some View {
        Group {
            if let progress = dictation.downloadProgress {
                DownloadRing(progress: progress)
            } else {
                Image(systemName: dictation.isRecording ? "xmark" : "mic")
            }
        }
        .composerRoundButton()
    }
}

private struct DownloadRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(CoderColor.border, lineWidth: 2)
            Circle()
                .trim(from: 0, to: max(progress, 0.02))
                .stroke(CoderColor.contentPrimary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 18, height: 18)
    }
}

/// The Send slot while recording: a check mark named "Accept voice input",
/// always enabled (`AgentChatSendButton.tsx:88-101`).
struct DictationAcceptButton: View {
    let accept: () -> Void

    var body: some View {
        Button(action: accept) {
            Image(systemName: "checkmark")
                .composerRoundButton(prominent: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.string("voice.accept"))
    }
}

/// "Mic access denied", with a way to Settings, or "Voice input failed"
/// (`AgentChatInput.tsx:1408-1417`). Shown until the next recording starts.
struct DictationErrorView: View {
    let error: DictationFailure
    @Environment(\.openURL) private var openURL

    var body: some View {
        StackingRow(spacing: 8) {
            Text(L10n.string(error == .notAllowed ? "voice.error.denied" : "voice.error.failed"))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.destructive)
        } trailing: {
            if error == .notAllowed, let url = URL(string: UIApplication.openSettingsURLString) {
                Button(L10n.string("voice.openSettings")) { openURL(url) }
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentLink)
            }
        }
        .onAppear {
            AccessibilityNotification.Announcement(L10n.string(error == .notAllowed ? "voice.error.denied" : "voice.error.failed")).post()
        }
    }
}

/// The input level while recording: bars that follow the last few levels,
/// or a still waveform glyph with Reduce Motion. It reads the level itself,
/// so a level change redraws only the bars, not the composer.
struct DictationLevelView: View {
    let dictation: DictationModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var history = Array(repeating: 0.0, count: Self.barCount)

    private static let barCount = 11

    var body: some View {
        Group {
            if reduceMotion {
                Image(systemName: "waveform")
                    .font(.system(size: 16, weight: .medium))
            } else {
                HStack(spacing: 3) {
                    ForEach(history.indices, id: \.self) { index in
                        Capsule()
                            .frame(width: 3, height: 4 + 22 * history[index])
                    }
                }
                .frame(height: 26)
                .animation(.easeOut(duration: 0.1), value: history)
            }
        }
        .foregroundStyle(CoderColor.contentSecondary)
        .frame(minHeight: ComposerMetrics.roundButton)
        .onChange(of: dictation.level) { _, level in
            history.removeFirst()
            history.append(level)
        }
        .accessibilityHidden(true)
    }
}
