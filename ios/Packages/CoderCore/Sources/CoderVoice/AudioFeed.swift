import AVFoundation
import Foundation

/// Delivers audio buffers from the mic or a file until stopped. It stops by
/// itself, keeping what was heard, when a call or Siri interrupts or the
/// audio route changes.
final class AudioFeed: @unchecked Sendable {
    typealias BufferHandler = @Sendable (AVAudioPCMBuffer) -> Void

    enum Input: Sendable {
        case microphone(SpeechDictationEngine.Profile)
        /// nil is silence.
        case file(URL?)
    }

    private let lock = NSLock()
    private var state = State()
    private let onEnd: @Sendable () -> Void

    private struct State {
        var isStopped = false
        var engine: AVAudioEngine?
        var ownsSession = false
        var fileTask: Task<Void, Never>?
        var observers: [any NSObjectProtocol] = []
    }

    init(
        _ input: Input,
        onBuffer: @escaping BufferHandler,
        onEnd: @escaping @Sendable () -> Void
    ) throws {
        self.onEnd = onEnd
        switch input {
        case .microphone(let profile): try startMicrophone(profile, onBuffer)
        case .file(let url): try startFile(url, onBuffer)
        }
    }

    /// Idempotent.
    func stop() {
        let stopped = lock.withLock { () -> State? in
            guard !state.isStopped else { return nil }
            state.isStopped = true
            let stopped = state
            state.engine = nil
            state.fileTask = nil
            state.observers = []
            return stopped
        }
        guard let stopped else { return }
        stopped.fileTask?.cancel()
        stopped.observers.forEach(NotificationCenter.default.removeObserver)
        if let engine = stopped.engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            #if os(iOS)
            if stopped.ownsSession {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
            #endif
        }
        onEnd()
    }

    private func startMicrophone(_ profile: SpeechDictationEngine.Profile, _ onBuffer: @escaping BufferHandler) throws {
        let ownsSession = profile == .dictation
        #if os(iOS)
        if ownsSession {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default, options: [.allowBluetoothHFP])
            try session.setActive(true)
        }
        #endif
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if profile == .conversation { try input.setVoiceProcessingEnabled(true) }
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw DictationFailure.failed }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in onBuffer(buffer) }
        engine.prepare()
        try engine.start()
        let observers = observeInterruptions(engine)
        lock.withLock {
            state.engine = engine
            state.ownsSession = ownsSession
            state.observers = observers
        }
    }

    private func observeInterruptions(_ engine: AVAudioEngine) -> [any NSObjectProtocol] {
        let center = NotificationCenter.default
        var observers = [
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
                self?.stop()
            },
        ]
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        observers += [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: nil) { [weak self] note in
                let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
                if type == .began { self?.stop() }
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: nil) { [weak self] note in
                let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
                if reason == .newDeviceAvailable || reason == .oldDeviceUnavailable { self?.stop() }
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: nil) { [weak self] _ in
                self?.stop()
            },
        ]
        #endif
        return observers
    }

    private func startFile(_ url: URL?, _ onBuffer: @escaping BufferHandler) throws {
        let reader = try FileReader(url.map(AVAudioFile.init(forReading:)))
        let task = Task.detached {
            while !Task.isCancelled {
                guard let buffer = reader.next() else { return }
                onBuffer(buffer)
                try? await Task.sleep(for: .seconds(FileReader.chunkSeconds))
            }
        }
        lock.withLock { state.fileTask = task }
    }
}

/// Reads a file in real-time sized chunks, then silence.
private final class FileReader: @unchecked Sendable {
    static let chunkSeconds = 0.1
    private let file: AVAudioFile?
    private let format: AVAudioFormat

    init(_ file: AVAudioFile?) throws {
        self.file = file
        guard let format = file?.processingFormat ?? AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1) else {
            throw DictationFailure.failed
        }
        self.format = format
    }

    func next() -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(format.sampleRate * Self.chunkSeconds)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        if let file, file.framePosition < file.length, (try? file.read(into: buffer, frameCount: frames)) != nil {
            return buffer
        }
        buffer.frameLength = frames
        for channel in 0..<Int(format.channelCount) {
            buffer.floatChannelData?[channel].update(repeating: 0, count: Int(frames))
        }
        return buffer
    }
}

/// Converts the source's buffers to the analyzer's format. Used from one
/// audio thread at a time.
final class BufferConverter: @unchecked Sendable {
    private let format: AVAudioFormat
    private var converter: AVAudioConverter?

    init(to format: AVAudioFormat) { self.format = format }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
        }
        guard let converter else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var isConsumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if isConsumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            isConsumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, output.frameLength > 0 else { return nil }
        return output
    }
}

extension AVAudioPCMBuffer {
    /// The first channel's RMS level, from -50 dB (0) to 0 dB (1).
    var level: Double {
        guard let samples = floatChannelData?[0], frameLength > 0 else { return 0 }
        let count = Int(frameLength)
        var sum: Double = 0
        for index in 0..<count {
            let sample = Double(samples[index])
            sum += sample * sample
        }
        let decibels = 20 * log10(max((sum / Double(count)).squareRoot(), 1e-7))
        return min(max((decibels + 50) / 50, 0), 1)
    }
}
