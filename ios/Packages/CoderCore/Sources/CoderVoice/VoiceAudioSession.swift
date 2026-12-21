import AVFoundation
import Foundation

/// Voice mode's audio session, for as long as voice mode is open: voice chat
/// mode for echo cancellation, AirPods and other Bluetooth headsets, and
/// other audio ducked.
public enum VoiceAudioSession {
    /// Activating and deactivating wait on the audio hardware, so they run
    /// in order on this queue and never on the main actor.
    private static let queue = DispatchQueue(label: "com.coder.ios.voice.session")

    /// Throws `DictationFailure.failed` when the hardware does not answer
    /// within `timeout`; the activation may still finish later.
    /// `recordsMicrophone` is false when debug builds feed recorded speech
    /// in place of the mic: a session that records also waits on the input
    /// device before any playback starts, which never happens on the
    /// simulator.
    public static func begin(recordsMicrophone: Bool = true, timeout: Duration = .seconds(5)) async throws {
        let once = OnceContinuation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            once.set(continuation)
            queue.async {
                do {
                    try activate(recordsMicrophone: recordsMicrophone)
                    once.resume(with: .success(()))
                } catch {
                    once.resume(with: .failure(error))
                }
            }
            Task {
                try? await Task.sleep(for: timeout)
                if once.resume(with: .failure(DictationFailure.failed)) {
                    voiceLog.error("The audio session did not activate in time")
                }
            }
        }
    }

    public static func end() {
        queue.async {
            #if os(iOS)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            #endif
        }
    }

    private static func activate(recordsMicrophone: Bool) throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if recordsMicrophone {
            try session.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [.allowBluetoothHFP, .allowBluetoothA2DP, .duckOthers, .defaultToSpeaker]
            )
        } else {
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        }
        try session.setActive(true)
        #endif
    }
}

/// A continuation that the first of several racers resumes.
private final class OnceContinuation: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, any Error>?

    func set(_ continuation: CheckedContinuation<Void, any Error>) {
        lock.withLock { self.continuation = continuation }
    }

    /// True for the racer that resumed it.
    @discardableResult
    func resume(with result: Result<Void, any Error>) -> Bool {
        let continuation = lock.withLock {
            defer { self.continuation = nil }
            return self.continuation
        }
        continuation?.resume(with: result)
        return continuation != nil
    }
}

/// The quiet two-note earcon voice mode plays when the agent starts working.
///
/// Starting playback can wait on the audio hardware for good while the
/// microphone runs (seen on the simulator), so the player lives on its own
/// queue and the caller never waits. A play that is still stuck skips the
/// next one instead of queueing behind it.
public final class Earcon: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.coder.ios.voice.earcon")
    private let lock = NSLock()
    private var isBusy = false
    private var player: AVAudioPlayer?

    public init() {
        queue.async { [self] in
            player = try? AVAudioPlayer(data: Self.wave())
            player?.volume = 0.25
            player?.prepareToPlay()
        }
    }

    public func play() {
        let started = lock.withLock {
            guard !isBusy else { return false }
            isBusy = true
            return true
        }
        guard started else {
            voiceLog.info("Earcon skipped: the last one has not started yet")
            return
        }
        queue.async { [self] in
            player?.currentTime = 0
            player?.play()
            lock.withLock { isBusy = false }
        }
    }

    /// 16-bit mono WAV: 660 Hz then 880 Hz, 90 ms each, faded in and out.
    static func wave() -> Data {
        let rate = 22_050
        let noteFrames = rate * 90 / 1000
        var samples: [Int16] = []
        for frequency in [660.0, 880.0] {
            for frame in 0..<noteFrames {
                let fade = min(Double(frame), Double(noteFrames - frame)) / Double(noteFrames / 4)
                let value = sin(2 * .pi * frequency * Double(frame) / Double(rate)) * min(fade, 1) * 0.5
                samples.append(Int16(value * Double(Int16.max)))
            }
        }
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let byteCount = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + byteCount))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(rate)); append(UInt32(rate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(byteCount))
        samples.forEach(append)
        return data
    }
}
