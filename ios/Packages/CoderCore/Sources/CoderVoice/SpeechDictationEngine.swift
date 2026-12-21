import AVFoundation
import Foundation
import os
import Speech

let voiceLog = Logger(subsystem: "com.coder.ios", category: "voice")

/// Dictation with `SpeechAnalyzer` and `DictationTranscriber`, falling back
/// to `SFSpeechRecognizer` on the device only.
public struct SpeechDictationEngine: DictationEngine {
    public enum Source: Sendable {
        case microphone
        /// Recorded prompts in place of the mic, for debug builds: each
        /// recording plays the next file, paced as if spoken, then silence.
        case files(PromptQueue<URL>)
    }

    public enum Profile: Sendable {
        /// The recording owns a record-only audio session.
        case dictation
        /// Voice mode owns a voice chat session (`VoiceAudioSession`); the
        /// mic runs with echo cancellation so playback is not heard.
        case conversation
    }

    public let source: Source
    public let profile: Profile
    public let locale: Locale

    public init(source: Source = .microphone, profile: Profile = .dictation, locale: Locale = .dictation) {
        self.source = source
        self.profile = profile
        self.locale = locale
    }

    public func with(profile: Profile) -> SpeechDictationEngine {
        SpeechDictationEngine(source: source, profile: profile, locale: locale)
    }

    public func isSupported() async -> Bool {
        if await DictationTranscriber.supportedLocale(equivalentTo: locale) != nil { return true }
        return SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition ?? false
    }

    public var usesMicrophone: Bool {
        if case .microphone = source { true } else { false }
    }

    public func record() -> AsyncThrowingStream<DictationEvent, any Error> {
        let input: AudioFeed.Input = switch source {
        case .microphone: .microphone(profile)
        case .files(let queue): .file(queue.next())
        }
        let recording = Recording(input: input, locale: locale)
        return AsyncThrowingStream { events in
            let task = Task {
                do {
                    try await recording.run(events)
                    events.finish()
                } catch let failure as DictationFailure {
                    events.finish(throwing: failure)
                } catch {
                    if !Task.isCancelled {
                        voiceLog.error("Dictation failed: \(error.localizedDescription, privacy: .public)")
                    }
                    events.finish(throwing: Task.isCancelled ? nil : DictationFailure.failed)
                }
            }
            events.onTermination = { _ in task.cancel() }
        }
    }
}

private struct Recording: Sendable {
    typealias Events = AsyncThrowingStream<DictationEvent, any Error>.Continuation

    let input: AudioFeed.Input
    let locale: Locale

    func run(_ events: Events) async throws {
        if case .microphone = input, await !AVAudioApplication.requestRecordPermission() {
            throw DictationFailure.notAllowed
        }
        if let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale),
           try await analyze(locale: supported, events) {
            return
        }
        try await recognize(events)
    }

    /// False when the analyzer has no model for the locale after all, as on
    /// the simulator, so the recognizer gets a turn.
    private func analyze(locale: Locale, _ events: Events) async throws -> Bool {
        let transcriber = DictationTranscriber(
            locale: locale,
            contentHints: [],
            transcriptionOptions: [.punctuation],
            reportingOptions: [.volatileResults, .frequentFinalization],
            attributeOptions: []
        )
        try await installAssets(for: transcriber, events)
        guard await AssetInventory.status(forModules: [transcriber]) == .installed,
              let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            voiceLog.info("No dictation model for \(locale.identifier, privacy: .public)")
            return false
        }
        let (analyzerInput, inputBuilder) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.start(inputSequence: analyzerInput)
        let converter = BufferConverter(to: format)
        let feed = try AudioFeed(input) { buffer in
            events.yield(.level(buffer.level))
            if let converted = converter.convert(buffer) {
                inputBuilder.yield(AnalyzerInput(buffer: converted))
            }
        } onEnd: {
            inputBuilder.finish()
            Task { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
        }
        defer { feed.stop() }
        events.yield(.recording)
        try await withTaskCancellationHandler {
            var transcript = DictationTranscript()
            for try await result in transcriber.results {
                transcript.apply(String(result.text.characters), isFinal: result.isFinal)
                events.yield(.transcript(transcript.text))
            }
        } onCancel: {
            feed.stop()
            Task { await analyzer.cancelAndFinishNow() }
        }
        return true
    }

    /// The first recording in a language downloads its model.
    private func installAssets(for module: DictationTranscriber, _ events: Events) async throws {
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else { return }
        events.yield(.preparing(fractionCompleted: 0))
        let observation = request.progress.observe(\.fractionCompleted) { progress, _ in
            events.yield(.preparing(fractionCompleted: progress.fractionCompleted))
        }
        defer { observation.invalidate() }
        try await request.downloadAndInstall()
    }

    private func recognize(_ events: Events) async throws {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            voiceLog.error("No on-device recognizer for \(locale.identifier, privacy: .public)")
            throw DictationFailure.failed
        }
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else { throw DictationFailure.notAllowed }
        let request = Unchecked(SFSpeechAudioBufferRecognitionRequest())
        request.value.requiresOnDeviceRecognition = true
        request.value.shouldReportPartialResults = true
        request.value.addsPunctuation = true
        let (results, resultsBuilder) = AsyncThrowingStream.makeStream(of: String.self)
        let task = Unchecked(recognizer.recognitionTask(with: request.value) { result, error in
            if let result {
                resultsBuilder.yield(result.bestTranscription.formattedString)
                if result.isFinal { resultsBuilder.finish() }
            } else if let error {
                resultsBuilder.finish(throwing: error)
            }
        })
        let feed = try AudioFeed(input) { buffer in
            events.yield(.level(buffer.level))
            request.value.append(buffer)
        } onEnd: {
            request.value.endAudio()
        }
        defer { feed.stop() }
        events.yield(.recording)
        try await withTaskCancellationHandler {
            for try await text in results {
                events.yield(.transcript(text))
            }
        } onCancel: {
            feed.stop()
            task.value.cancel()
        }
    }
}

/// Speech objects used from one recording's callbacks, never concurrently.
private final class Unchecked<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// Hands out items in order across recordings, then nil, or the last item
/// again when `repeatsLast`.
public final class PromptQueue<Item: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Item]
    private let repeatsLast: Bool

    public init(_ items: [Item], repeatsLast: Bool = false) {
        self.items = items
        self.repeatsLast = repeatsLast
    }

    public func next() -> Item? {
        lock.withLock {
            if items.count == 1, repeatsLast { return items[0] }
            return items.isEmpty ? nil : items.removeFirst()
        }
    }
}
