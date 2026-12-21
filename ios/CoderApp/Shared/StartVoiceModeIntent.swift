import AppIntents

/// The Control Center control and the Action button: a new chat whose prompt is dictated, then voice mode on it. Both
/// the app and the controls extension compile it; opening the app makes
/// the system perform it in the app.
struct StartVoiceModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Voice Mode"
    static let description = IntentDescription("Dictates a new Coder chat, then opens voice mode on it.")
    static let supportedModes: IntentModes = .foreground(.immediate)
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    // Talk to Coder is the same action in Shortcuts.
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !CODER_WIDGET
        AppModel.shared.open(.newChat(voiceMode: true))
        #endif
        return .result()
    }
}
