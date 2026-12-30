import CoderVoice
import DesignKit
import SwiftUI

/// Hands-free voice mode: full screen on compact,
/// a panel in the composer's place on regular, where the transcript stays
/// in view. There is no design screen; native components and the O1
/// palette are the design.
public struct VoiceModeView: View {
    public enum Style: Sendable {
        case fullScreen
        case panel
    }

    let model: VoiceModeModel
    let style: Style
    let onClose: () -> Void
    let onKeyboard: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(model: VoiceModeModel, style: Style, onClose: @escaping () -> Void, onKeyboard: @escaping () -> Void) {
        self.model = model
        self.style = style
        self.onClose = onClose
        self.onKeyboard = onKeyboard
    }

    private var machine: VoiceModeMachine { model.machine }

    public var body: some View {
        Group {
            switch style {
            case .fullScreen: fullScreen
            case .panel: panel
            }
        }
        .task { await model.run() }
        .onChange(of: machine.isMuted) {
            AccessibilityNotification.Announcement(statusText).post()
        }
    }

    private var fullScreen: some View {
        VStack(spacing: CoderMetrics.space24) {
            HStack {
                closeButton
                Spacer()
                Text(L10n.string("voice.mode.title"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                keyboardButton
            }
            if dynamicTypeSize.isAccessibilitySize {
                // The screen's height cut a question and its options to a
                // line each, so between the title and the controls it
                // scrolls.
                ScrollView {
                    VStack(spacing: CoderMetrics.space24) {
                        orb(size: 132)
                        statusLabel
                        heardText(.title)
                        details
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, CoderMetrics.space8)
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                Spacer(minLength: 0)
                orb(size: 132)
                statusLabel
                heardText(.title)
                Spacer(minLength: 0)
                details
            }
            controls
        }
        .padding(.horizontal, CoderMetrics.space20)
        .padding(.vertical, CoderMetrics.space12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space12) {
            HStack(spacing: CoderMetrics.space12) {
                orb(size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    statusLabel
                    heardText(.body)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                keyboardButton
                closeButton
            }
            details
            controls
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 12))
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    // MARK: Status

    private var statusText: String {
        if machine.isMuted { return L10n.string("voice.mode.status.muted") }
        switch machine.phase {
        case .speaking: return L10n.string("voice.mode.status.speaking")
        case .sending: return L10n.string("voice.mode.status.sending")
        case .listening:
            return L10n.string(machine.isAgentBusy ? "voice.mode.status.working" : "voice.mode.status.listening")
        }
    }

    private var statusLabel: some View {
        HStack(spacing: 6) {
            if machine.isAgentBusy && machine.phase == .listening && !machine.isMuted {
                WorkingSpinner(color: CoderColor.contentLink, size: 12)
            }
            Text(statusText)
                .coderTextStyle(.label)
                .foregroundStyle(CoderColor.contentSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// The live transcript, the text being read aloud, or a hint.
    private func heardText(_ textStyle: CoderTextStyle) -> some View {
        let transcript = machine.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let text: String
        let isHint: Bool
        if let caption = model.caption {
            text = caption
            isHint = false
        } else if !transcript.isEmpty {
            text = transcript
            isHint = false
        } else {
            text = L10n.string(machine.question != nil ? "voice.mode.hint.question" : machine.waitsForTap ? "voice.mode.hint.tap" : "voice.mode.hint.pause")
            isHint = true
        }
        return Text(verbatim: text)
            .coderTextStyle(isHint ? .callout : textStyle)
            .foregroundStyle(isHint || model.caption != nil ? CoderColor.contentSecondary : CoderColor.contentPrimary)
            .multilineTextAlignment(style == .fullScreen ? .center : .leading)
            .lineLimit(style == .fullScreen ? 8 : 3)
            .frame(maxWidth: style == .fullScreen ? .infinity : nil, alignment: style == .fullScreen ? .center : .leading)
    }

    private func orb(size: CGFloat) -> some View {
        VoiceOrb(model: model, size: size, symbol: orbSymbol, isMuted: machine.isMuted)
    }

    private var orbSymbol: String {
        if machine.isMuted { return "mic.slash" }
        switch machine.phase {
        case .speaking: return "speaker.wave.2"
        case .sending: return "arrow.up"
        case .listening: return "waveform"
        }
    }

    // MARK: Question, notices, download

    @ViewBuilder
    private var details: some View {
        if let progress = model.downloadProgress {
            ProgressView(value: progress) {
                Text(L10n.string("voice.mode.preparing"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            .tint(CoderColor.contentPrimary)
        }
        if let flow = machine.question, let question = flow.current {
            questionCard(question, proposed: flow.proposed)
        }
        if machine.sendFailed {
            StackingRow(spacing: 8) {
                Text(L10n.string(model.isChatLoading ? "voice.mode.loading" : "voice.mode.sendFailed"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.destructive)
            } trailing: {
                if machine.canRetry {
                    Button(L10n.string("voice.mode.retry"), action: model.retry)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentLink)
                }
            }
        }
        if let failure = machine.micFailure {
            DictationErrorView(error: failure)
        }
    }

    private func questionCard(_ question: QuestionPrompt, proposed: Int?) -> some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            Text(verbatim: question.question)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
            ForEach(question.options.indices, id: \.self) { index in
                Button {
                    model.chooseOption(index)
                } label: {
                    HStack(spacing: CoderMetrics.space12) {
                        Text(verbatim: "\(index + 1)")
                            .coderTextStyle(.meta)
                            .foregroundStyle(CoderColor.contentSecondary)
                        Text(verbatim: question.options[index].label)
                            .coderTextStyle(.body)
                            .foregroundStyle(CoderColor.contentPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if proposed == index {
                            Image(systemName: "checkmark")
                                .foregroundStyle(CoderColor.contentPrimary)
                        }
                    }
                    .padding(.horizontal, CoderMetrics.space12)
                    .frame(minHeight: CoderMetrics.touchTarget)
                    .background(
                        RoundedRectangle(cornerRadius: CoderMetrics.tileRadius)
                            .fill(proposed == index ? CoderColor.surfaceQuaternary : CoderColor.surfaceSecondary)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.format("voice.question.option", index + 1, question.options[index].label))
                .accessibilityAddTraits(proposed == index ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: CoderMetrics.space16) {
            circleButton(
                machine.isMuted ? "mic.slash" : "mic",
                label: machine.isMuted ? "voice.mode.unmute" : "voice.mode.mute",
                action: model.toggleMute
            )
            .accessibilityAddTraits(machine.isMuted ? .isSelected : [])
            circleButton("speaker.slash", label: "voice.mode.stopSpeaking", action: model.stopSpeaking)
                .disabled(machine.phase != .speaking)
                .opacity(machine.phase == .speaking ? 1 : 0.4)
            if style == .panel { Spacer(minLength: 0) }
            primaryButton
        }
        .frame(maxWidth: .infinity, alignment: style == .panel ? .leading : .center)
    }

    /// Send while there is something to send; the composer's Stop while the
    /// agent works.
    @ViewBuilder
    private var primaryButton: some View {
        let composer = model.composer
        if machine.isAgentBusy && !machine.canSend {
            Button {
                Task { await model.interrupt() }
            } label: {
                invertCircle("stop.fill", size: 16)
            }
            .buttonStyle(.plain)
            .disabled(composer.isInterruptPending)
            .opacity(composer.isInterruptPending ? 0.4 : 1)
            .accessibilityLabel(L10n.string("voice.mode.stop"))
        } else {
            Button(action: model.sendNow) {
                invertCircle("arrow.up", size: 18)
            }
            .buttonStyle(.plain)
            .disabled(!machine.canSend)
            .opacity(machine.canSend ? 1 : 0.4)
            .accessibilityLabel(L10n.string("voice.mode.send"))
        }
    }

    private var closeButton: some View {
        circleButton("xmark", label: "voice.mode.close", action: onClose)
    }

    private var keyboardButton: some View {
        circleButton("keyboard", label: "voice.mode.keyboard", action: onKeyboard)
    }

    private func circleButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(CoderColor.contentPrimary)
                .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.string(label))
    }

    private func invertCircle(_ symbol: String, size: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(CoderColor.contentInvert)
            .frame(width: CoderMetrics.sendButton, height: CoderMetrics.sendButton)
            .background(Circle().fill(CoderColor.surfaceInvertPrimary))
            .contentShape(Circle())
    }
}

extension VoiceModeModel: Identifiable {}

extension VoiceModeModel {
    /// Voice mode with the system synthesizer, the audio session and the
    /// settings on this device. Nil when the composer offers no voice mode.
    public static func live(composer: ComposerModel, conversation: ConversationModel, context: ToolPresentationContext) -> VoiceModeModel? {
        guard let engine = composer.voiceModeEngine else { return nil }
        let settings = VoiceSettings.load()
        return VoiceModeModel(
            composer: composer,
            conversation: conversation,
            engine: engine,
            speech: SystemSpeechOutput(settings: settings),
            settings: settings,
            context: context,
            audio: .system()
        )
    }
}

/// The orb follows the input level. It reads the level itself, so a level
/// change redraws only the orb, not the rest of voice mode.
private struct VoiceOrb: View {
    let model: VoiceModeModel
    let size: CGFloat
    let symbol: String
    let isMuted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let scale = reduceMotion || isMuted ? 1 : 1 + 0.25 * min(max(model.level, 0), 1)
        ZStack {
            Circle()
                .fill(CoderColor.surfaceTertiary)
                .scaleEffect(scale)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: scale)
            Image(systemName: symbol)
                .font(.system(size: size * 0.32, weight: .medium))
                .foregroundStyle(CoderColor.contentPrimary)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
