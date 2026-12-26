import CoderVoice
import DesignKit
import SwiftUI

/// The Settings "Voice" screen.
public struct VoiceSettingsView: View {
    @Bindable var model: VoiceSettingsModel

    public init(model: VoiceSettingsModel) {
        self.model = model
    }

    public var body: some View {
        List {
            pauseSection
            speedSection
            voiceSection
            stepsSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("voice.title"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.reloadVoices() }
        .onDisappear { model.stopSample() }
    }

    private var pauseSection: some View {
        Section {
            ForEach(VoiceSettings.SendAfterPause.allCases, id: \.self) { pause in
                choiceRow(L10n.string(pauseLabelKey(pause)), isSelected: model.settings.sendAfterPause == pause) {
                    model.settings.sendAfterPause = pause
                }
            }
        } header: {
            SectionLabel(L10n.string("voice.pause.header")).padding(.horizontal, -16)
        } footer: {
            Text(L10n.string("voice.pause.footer"))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }

    private var voiceSection: some View {
        Section {
            voiceRow(identifier: nil, title: L10n.string("voice.voice.default"), caption: nil)
            ForEach(model.voices) { voice in
                voiceRow(
                    identifier: voice.id,
                    title: voice.name,
                    caption: voice.isPersonal
                        ? L10n.string("voice.voice.personal")
                        : voice.isEnhanced ? L10n.string("voice.voice.enhanced") : nil
                )
            }
            if !model.hasPersonalVoice {
                Button {
                    Task { await model.requestPersonalVoice() }
                } label: {
                    Text(L10n.string("voice.voice.usePersonal"))
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.string("voice.voice.usePersonal"))
                .surfaceListRow(minHeight: 48)
            }
        } header: {
            SectionLabel(L10n.string("voice.voice.header")).padding(.horizontal, -16)
        } footer: {
            if model.isPersonalVoiceDenied {
                Text(L10n.string("voice.voice.denied"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
    }

    private func voiceRow(identifier: String?, title: String, caption: String?) -> some View {
        let isSelected = model.settings.voiceIdentifier == identifier
        return Button {
            model.settings.voiceIdentifier = identifier
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                    if let caption {
                        Text(caption)
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CoderColor.contentPrimary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(caption.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .surfaceListRow(minHeight: 48)
    }

    private var speedSection: some View {
        Section {
            ForEach(VoiceSettings.Speed.allCases, id: \.self) { speed in
                let multiple = (Double(speed.rawValue) ?? 1).formatted()
                choiceRow(L10n.format("voice.speed.value", multiple), isSelected: model.settings.speed == speed) {
                    model.choose(speed)
                }
            }
        } header: {
            SectionLabel(L10n.string("voice.speed.header")).padding(.horizontal, -16)
        }
    }

    private func choiceRow(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CoderColor.contentPrimary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .surfaceListRow(minHeight: 48)
    }

    private var stepsSection: some View {
        Section {
            Toggle(isOn: $model.settings.speaksSteps) {
                Text(L10n.string("voice.steps"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
            }
            .toggleStyle(.coderSwitch)
            .accessibilityLabel(L10n.string("voice.steps"))
            .surfaceListRow(minHeight: 50)
        } footer: {
            Text(L10n.string("voice.steps.footer"))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }

    private func pauseLabelKey(_ pause: VoiceSettings.SendAfterPause) -> String {
        switch pause {
        case .oneSecond: "voice.pause.1"
        case .oneAndAHalfSeconds: "voice.pause.1_5"
        case .twoAndAHalfSeconds: "voice.pause.2_5"
        case .tapToSend: "voice.pause.tap"
        }
    }
}
