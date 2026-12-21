@testable import ConversationFeature
import Foundation
import SwiftUI
import UIKit
import Testing

/// `requestAnimationFrame` for the engine: holds the one pending callback,
/// fired by the test.
@MainActor
final class FakeFrameScheduler: SmoothTextFrameScheduler {
    private(set) var requests = 0
    private var pending: (id: Int, callback: @MainActor (Double) -> Void)?

    var hasPendingFrame: Bool { pending != nil }

    func requestFrame(_ callback: @escaping @MainActor (Double) -> Void) -> Int {
        requests += 1
        pending = (requests, callback)
        return requests
    }

    func cancelFrame(_ id: Int) {
        if pending?.id == id { pending = nil }
    }

    /// Fires the pending frame, if any.
    func fire(at timestampMs: Double) {
        guard let callback = pending?.callback else { return }
        pending = nil
        callback(timestampMs)
    }
}

private func makeText(_ length: Int) -> String {
    String(repeating: "x", count: length)
}

/// The web's engine cases (`SmoothText.test.ts`), one for one.
@Suite("Smooth streaming text engine (SmoothText.test.ts)")
@MainActor
struct SmoothTextEngineTests {
    private func makeEngine() -> (SmoothTextEngine, FakeFrameScheduler) {
        let scheduler = FakeFrameScheduler()
        return (SmoothTextEngine(scheduler: scheduler), scheduler)
    }

    @Test("reveals text steadily and reaches full length")
    func revealsSteadily() {
        let (engine, _) = makeEngine()
        let fullText = makeText(200)
        engine.update(fullText, isStreaming: true, bypassSmoothing: false)

        var previousLength = engine.visibleLength
        var reachedFullLength = false
        for _ in 0..<600 {
            let nextLength = engine.tick(16)
            #expect(nextLength >= previousLength)
            previousLength = nextLength
            if nextLength == fullText.utf16.count {
                reachedFullLength = true
                break
            }
        }
        #expect(reachedFullLength)
        #expect(engine.visibleLength == fullText.utf16.count)
        #expect(engine.isCaughtUp)
    }

    @Test("accelerates reveal speed when backlog is large")
    func accelerates() {
        let (engine, _) = makeEngine()
        engine.update(makeText(500), isStreaming: true, bypassSmoothing: false)

        var previousLength = engine.visibleLength
        var revealedCharsInFirst20Ticks = 0
        for _ in 0..<20 {
            let nextLength = engine.tick(16)
            revealedCharsInFirst20Ticks += nextLength - previousLength
            previousLength = nextLength
        }
        #expect(revealedCharsInFirst20Ticks > 20)
    }

    @Test("caps visual lag when incoming text jumps ahead")
    func capsLag() {
        let (engine, _) = makeEngine()
        engine.update(makeText(40), isStreaming: true, bypassSmoothing: false)
        while !engine.isCaughtUp {
            engine.tick(16)
        }
        engine.update(makeText(420), isStreaming: true, bypassSmoothing: false)
        #expect(420 - engine.visibleLength <= StreamSmoothing.maxVisualLagChars)
    }

    @Test("flushes immediately when streaming ends")
    func flushesOnEnd() {
        let (engine, _) = makeEngine()
        let fullText = makeText(120)
        engine.update(fullText, isStreaming: true, bypassSmoothing: false)
        for _ in 0..<15 {
            engine.tick(16)
        }
        #expect(engine.visibleLength < 120)

        engine.update(fullText, isStreaming: false, bypassSmoothing: false)
        #expect(engine.visibleLength == 120)
        #expect(engine.isCaughtUp)
    }

    @Test("bypasses smoothing and returns full length immediately")
    func bypasses() {
        let (engine, _) = makeEngine()
        engine.update(makeText(80), isStreaming: true, bypassSmoothing: true)
        #expect(engine.visibleLength == 80)
        #expect(engine.isCaughtUp)
    }

    @Test("resumes a disposed loop only while a reveal is pending")
    func resumesOnlyWhilePending() {
        let (engine, scheduler) = makeEngine()
        engine.update(makeText(80), isStreaming: true, bypassSmoothing: false)
        #expect(scheduler.requests == 1)

        engine.dispose()
        engine.resume()
        #expect(scheduler.requests == 2)

        engine.resume()
        #expect(scheduler.requests == 2)

        engine.update(makeText(80), isStreaming: false, bypassSmoothing: false)
        engine.dispose()
        engine.resume()
        #expect(scheduler.requests == 2)
    }

    @Test("clamps visible length when content shrinks")
    func clampsOnShrink() {
        let (engine, _) = makeEngine()
        engine.update(makeText(100), isStreaming: true, bypassSmoothing: false)
        while engine.visibleLength < 50 {
            engine.tick(16)
        }
        engine.update(makeText(30), isStreaming: true, bypassSmoothing: false)
        #expect(engine.visibleLength == 30)
    }

    @Test("does not force reveal when budget is below one char")
    func waitsForWholeChar() {
        let (engine, _) = makeEngine()
        engine.update("x", isStreaming: true, bypassSmoothing: false)

        #expect(engine.tick(4) == 0)
        engine.tick(4)
        engine.tick(4)
        #expect(engine.visibleLength == 0)

        for _ in 0..<20 {
            engine.tick(4)
        }
        #expect(engine.visibleLength > 0)
    }

    @Test("keeps reveal near frame-rate invariant over equal wall time")
    func frameRateInvariant() {
        func run(_ frameMs: Int) -> Int {
            let (engine, _) = makeEngine()
            engine.update(makeText(400), isStreaming: true, bypassSmoothing: false)
            for _ in stride(from: 0, to: 1000, by: frameMs) {
                engine.tick(Double(frameMs))
            }
            return engine.visibleLength
        }
        #expect(abs(run(16) - run(4)) <= 2)
    }
}

/// The port against the pinned web engine (`tools/smoothtext`).
@Suite("Smooth streaming text goldens")
@MainActor
struct SmoothTextGoldenTests {
    private func golden(_ name: String) throws -> Any {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "SmoothTextGoldens"))
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url))
    }

    /// Every step of the seeded schedule; after each one the visible length,
    /// caught up flag, pending frame and notify count match the web's.
    @Test("replays the web engine's seeded bursty schedule")
    func schedule() throws {
        let root = try #require(try golden("schedule") as? [String: Any])
        let streams = try #require(root["streams"] as? [[String: Any]])
        let expectedFrames = try #require(root["frames"] as? Int)
        var steps = 0
        var frames = 0
        var mismatches: [String] = []

        for stream in streams {
            let scheduler = FakeFrameScheduler()
            let engine = SmoothTextEngine(scheduler: scheduler)
            var notifications = 0
            let listen = { _ = engine.subscribe { notifications += 1 } }
            listen()
            for case let step as [Any] in try #require(stream["steps"] as? [Any]) {
                let op = try #require(step.first as? String)
                let number = { (index: Int) in (step[index] as? NSNumber)?.doubleValue ?? .nan }
                let argCount: Int
                switch op {
                case "u":
                    engine.update(
                        fullLength: Int(number(1)),
                        isStreaming: number(2) == 1,
                        bypassSmoothing: number(3) == 1
                    )
                    argCount = 3
                case "f":
                    if scheduler.hasPendingFrame { frames += 1 }
                    scheduler.fire(at: number(1))
                    argCount = 1
                case "t":
                    engine.tick(number(1))
                    argCount = 1
                case "d":
                    engine.dispose()
                    argCount = 0
                case "r":
                    listen()
                    engine.resume()
                    argCount = 0
                case "x":
                    engine.reset()
                    argCount = 0
                default:
                    Issue.record("unknown op \(op)")
                    return
                }
                steps += 1
                let expected = step[(1 + argCount)...].map { ($0 as? NSNumber)?.intValue ?? -1 }
                let actual = [
                    engine.visibleLength,
                    engine.isCaughtUp ? 1 : 0,
                    scheduler.hasPendingFrame ? 1 : 0,
                    notifications,
                ]
                if expected != actual {
                    mismatches.append("stream \(stream["seed"] ?? "?") step \(steps) \(op): web \(expected), port \(actual)")
                }
            }
        }
        #expect(frames == expectedFrames)
        #expect(frames >= 2000)
        #expect(mismatches.isEmpty, "\(mismatches.count) of \(steps) steps differ: \(mismatches.prefix(5))")
    }

    /// The prefix the port keeps for every cut matches Intl.Segmenter's.
    @Test("cuts at the same grapheme boundaries as Intl.Segmenter")
    func graphemes() throws {
        let root = try #require(try golden("graphemes") as? [String: Any])
        let strings = try #require(root["strings"] as? [[String: Any]])
        #expect(strings.count == 11)
        for entry in strings {
            let text = try #require(entry["text"] as? String)
            let expected = try #require(entry["prefixLengths"] as? [Int])
            let actual = (0..<expected.count).map { sliceAtGraphemeBoundary(text, $0).utf16.count }
            #expect(actual == expected, "\(text)")
        }
    }

    /// Streams each golden string in one scalar at a time, so chunks split
    /// CRLF pairs, ZWJ sequences, flags and combining marks, and cuts every
    /// prefix at every length, advancing and then retreating.
    @Test("the streaming slicer cuts where a fresh slice does")
    func streamingSlicer() throws {
        let root = try #require(try golden("graphemes") as? [String: Any])
        let strings = try #require(root["strings"] as? [[String: Any]])
        let slicer = GraphemeSlicer()
        var mismatches: [String] = []
        for entry in strings {
            let full = try #require(entry["text"] as? String)
            var text = ""
            for scalar in full.unicodeScalars {
                text.unicodeScalars.append(scalar)
                let total = text.utf16.count
                for cut in Array(0...total) + Array((0...total).reversed()) {
                    let expected = sliceAtGraphemeBoundary(text, cut)
                    if slicer.slice(text, cut) != expected {
                        mismatches.append("\(text.debugDescription) cut \(cut)")
                    }
                }
            }
        }
        #expect(mismatches.isEmpty, "\(mismatches.count) cuts differ: \(mismatches.prefix(5))")
    }

    @Test("the streaming slicer starts over when the text is replaced")
    func streamingSlicerReplacedText() {
        let slicer = GraphemeSlicer()
        #expect(slicer.slice("a\rb", 2) == "a\r")
        // The old cut sat before "b"; "\r\n" is one character.
        #expect(slicer.slice("a\r\nb", 2) == "a")
        #expect(slicer.slice("👨\u{200D}👩 x", 3) == "")
        #expect(slicer.slice("👨\u{200D}👩 x", 5) == "👨\u{200D}👩")
        #expect(slicer.slice("Wave 👋", 6) == "Wave ")
        #expect(slicer.slice("Wave 👋🏽 hi", 9) == "Wave 👋🏽")
    }
}

/// The frame loop runs only while a block is behind (D72 condition 2).
@Suite("Smooth streaming text frame loop")
@MainActor
struct SmoothTextFrameLoopTests {
    @Test("a block requests frames until it catches up, then none")
    func stopsWhenCaughtUp() {
        let clock = FakeFrameScheduler()
        let reveal = SmoothTextReveal(clock: clock)
        reveal.update(fullLength: 100, isStreaming: true, bypassSmoothing: false)
        #expect(clock.hasPendingFrame)

        var time = 0.0
        while clock.hasPendingFrame, time < 10000 {
            time += 16.6875
            clock.fire(at: time)
        }
        #expect(reveal.visibleLength == 100)
        #expect(!clock.hasPendingFrame)
    }

    @Test("an off screen block withdraws its frame and asks again on screen")
    func suspendsOffScreen() {
        let clock = FakeFrameScheduler()
        let reveal = SmoothTextReveal(clock: clock)
        reveal.update(fullLength: 100, isStreaming: true, bypassSmoothing: false)
        clock.fire(at: 0)
        clock.fire(at: 16.6875)
        let shown = reveal.visibleLength

        reveal.pause()
        #expect(!clock.hasPendingFrame)
        reveal.update(fullLength: 110, isStreaming: true, bypassSmoothing: false)
        #expect(!clock.hasPendingFrame)
        #expect(reveal.visibleLength == shown)

        reveal.resume()
        #expect(clock.hasPendingFrame)
        clock.fire(at: 33.375)
        #expect(reveal.visibleLength > shown)
    }

    @Test("the stream's end shows the full text and stops the loop")
    func stopsAtStreamEnd() {
        let clock = FakeFrameScheduler()
        let reveal = SmoothTextReveal(clock: clock)
        reveal.update(fullLength: 100, isStreaming: true, bypassSmoothing: false)
        reveal.update(fullLength: 100, isStreaming: false, bypassSmoothing: true)
        #expect(reveal.visibleLength == 100)
        #expect(!clock.hasPendingFrame)
    }

    @Test("the display link runs while a frame is requested and not in the background")
    func displayLinkLifetime() async throws {
        let center = NotificationCenter()
        let link = SmoothTextDisplayLink(center: center)
        #expect(!link.isRunning)

        var fired = 0
        _ = link.requestFrame { _ in fired += 1 }
        #expect(link.isRunning)
        for _ in 0..<100 where fired == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(fired == 1)
        #expect(!link.isRunning)

        let id = link.requestFrame { _ in fired += 1 }
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        #expect(!link.isRunning)
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        #expect(link.isRunning)
        link.cancelFrame(id)
        #expect(!link.isRunning)
        #expect(fired == 1)
    }

    @Test("a stream flush runs on the next frame, and without frames in the background")
    func displayLinkFlush() async throws {
        let center = NotificationCenter()
        let link = SmoothTextDisplayLink(center: center)
        var flushed = 0
        func waitForFlush(_ count: Int) async throws {
            for _ in 0..<100 where flushed < count {
                try await Task.sleep(for: .milliseconds(10))
            }
        }

        link.requestFlush { flushed += 1 }
        #expect(link.isRunning)
        try await waitForFlush(1)
        #expect(flushed == 1)
        #expect(!link.isRunning)

        // No frame comes in the background, so a held flush runs anyway.
        link.requestFlush { flushed += 1 }
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        #expect(!link.isRunning)
        try await waitForFlush(2)
        #expect(flushed == 2)

        link.requestFlush { flushed += 1 }
        #expect(!link.isRunning)
        try await waitForFlush(3)
        #expect(flushed == 3)
    }

    @Test("Reduce Motion and VoiceOver show text as it arrives")
    func bypasses() {
        #expect(!SmoothStreaming.bypasses(isStreaming: true, reduceMotion: false, voiceOverEnabled: false))
        #expect(SmoothStreaming.bypasses(isStreaming: false, reduceMotion: false, voiceOverEnabled: false))
        #expect(SmoothStreaming.bypasses(isStreaming: true, reduceMotion: true, voiceOverEnabled: false))
        #expect(SmoothStreaming.bypasses(isStreaming: true, reduceMotion: false, voiceOverEnabled: true))
    }

    @Test("a render before the engine takes new text holds the lag cap")
    func prefixBeforeSync() {
        #expect(SmoothStreaming.visiblePrefixLength(revealed: nil, fullLength: 50) == 0)
        #expect(SmoothStreaming.visiblePrefixLength(revealed: nil, fullLength: 500) == 380)
        #expect(SmoothStreaming.visiblePrefixLength(revealed: 400, fullLength: 450) == 400)
        #expect(SmoothStreaming.visiblePrefixLength(revealed: 400, fullLength: 300) == 300)
    }
}

/// The view holds the shared frame loop only while it is on screen.
@Suite("Smooth streaming text view")
@MainActor
struct SmoothStreamingTextViewTests {
    @Test("a revealing block that leaves the window stops the display link")
    func stopsOffScreen() async throws {
        let window = sceneLessWindow(CGRect(x: 0, y: 0, width: 390, height: 800))
        let host = UIHostingController(rootView: SmoothStreamingText(
            text: String(repeating: "word ", count: 100),
            isStreaming: true
        ) { Text(verbatim: $0) })
        window.rootViewController = host
        window.makeKeyAndVisible()
        for _ in 0..<50 where !SmoothTextDisplayLink.shared.isRunning {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(SmoothTextDisplayLink.shared.isRunning)

        window.rootViewController = nil
        window.isHidden = true
        for _ in 0..<50 where SmoothTextDisplayLink.shared.isRunning {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!SmoothTextDisplayLink.shared.isRunning)
        _ = host
    }
}
