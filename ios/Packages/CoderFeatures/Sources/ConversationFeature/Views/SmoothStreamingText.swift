import Foundation
import os
import QuartzCore
import SwiftUI
import UIKit
#if DEBUG
import CoderModels
#endif

private let log = Logger(subsystem: "com.coder.ios", category: "SmoothText")

/// The app's `requestAnimationFrame`: one CADisplayLink shared by every
/// revealing block. It runs only while some block has a frame requested,
/// and not while the app is in the background, as a browser holds frames
/// for a hidden tab.
@MainActor
final class SmoothTextDisplayLink: SmoothTextFrameScheduler {
    static let shared = SmoothTextDisplayLink()

    private var link: CADisplayLink?
    private var callbacks: [Int: @MainActor (Double) -> Void] = [:]
    private var flushes: [@MainActor () -> Void] = []
    private var nextID = 0
    private var isInBackground = false
    private var observers: [NSObjectProtocol] = []

    var isRunning: Bool { link != nil }

    init(center: NotificationCenter = .default) {
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setInBackground(true) }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setInBackground(false) }
            },
        ]
    }

    func requestFrame(_ callback: @escaping @MainActor (Double) -> Void) -> Int {
        nextID += 1
        callbacks[nextID] = callback
        updateLink(reason: "caught up")
        return nextID
    }

    func cancelFrame(_ id: Int) {
        callbacks[id] = nil
        updateLink(reason: "caught up")
    }

    /// Runs `flush` at the start of the next frame. No frames come in the
    /// background, so there it runs on the next main-actor turn.
    func requestFlush(_ flush: @escaping @MainActor () -> Void) {
        if isInBackground {
            ChatStreamController.flushOnNextTurn(flush)
            return
        }
        flushes.append(flush)
        updateLink(reason: "caught up")
    }

    private func setInBackground(_ value: Bool) {
        isInBackground = value
        if value {
            let held = flushes
            flushes.removeAll()
            for flush in held { ChatStreamController.flushOnNextTurn(flush) }
        }
        updateLink(reason: "background")
    }

    private func updateLink(reason: String) {
        let shouldRun = !(callbacks.isEmpty && flushes.isEmpty) && !isInBackground
        if shouldRun, link == nil {
            let link = CADisplayLink(target: Target(owner: self), selector: #selector(Target.fire(_:)))
            // The reveal is budget based, so a lower rate shows the same
            // characters per second in larger steps. Capping at 60 Hz halves
            // the markdown layouts on a 120 Hz display.
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            self.link = link
            log.debug("frame loop started")
        } else if !shouldRun, let link {
            link.invalidate()
            self.link = nil
            log.debug("frame loop stopped (\(reason, privacy: .public))")
        }
    }

    fileprivate func fire(_ link: CADisplayLink) {
        let dueFlushes = flushes
        flushes.removeAll()
        for flush in dueFlushes { flush() }
        let due = callbacks
        callbacks.removeAll()
        let timestampMs = link.timestamp * 1000
        for callback in due.values {
            callback(timestampMs)
        }
        updateLink(reason: "caught up")
    }

    /// CADisplayLink retains its target. The link fires on the main run
    /// loop.
    @MainActor
    private final class Target: NSObject {
        weak var owner: SmoothTextDisplayLink?

        init(owner: SmoothTextDisplayLink) {
            self.owner = owner
        }

        @objc func fire(_ link: CADisplayLink) {
            if let owner {
                owner.fire(link)
            } else {
                link.invalidate()
            }
        }
    }
}

/// One block's frames: forwards the engine's single pending request to the
/// shared clock, and holds it while the block is off screen.
@MainActor
final class SmoothTextBlockScheduler: SmoothTextFrameScheduler {
    private let clock: SmoothTextFrameScheduler
    private var pending: (id: Int, callback: @MainActor (Double) -> Void)?
    private var clockRequest: Int?
    private var nextID = 0
    private(set) var isSuspended = false

    init(clock: SmoothTextFrameScheduler) {
        self.clock = clock
    }

    func requestFrame(_ callback: @escaping @MainActor (Double) -> Void) -> Int {
        nextID += 1
        pending = (nextID, callback)
        forward()
        return nextID
    }

    func cancelFrame(_ id: Int) {
        guard pending?.id == id else { return }
        pending = nil
        withdraw()
    }

    func suspend() {
        isSuspended = true
        if pending != nil { log.debug("block off screen, frame held") }
        withdraw()
    }

    func unsuspend() {
        isSuspended = false
        if pending != nil { log.debug("block on screen, frame resumed") }
        forward()
    }

    private func forward() {
        guard !isSuspended, clockRequest == nil, pending != nil else { return }
        clockRequest = clock.requestFrame { [weak self] timestamp in
            guard let self else { return }
            clockRequest = nil
            let due = pending
            pending = nil
            due?.callback(timestamp)
        }
    }

    private func withdraw() {
        if let clockRequest {
            clock.cancelFrame(clockRequest)
            self.clockRequest = nil
        }
    }
}

/// `useSmoothStreamingText`'s store: an engine whose visible length SwiftUI
/// observes.
@MainActor
@Observable
final class SmoothTextReveal {
    private(set) var visibleLength = 0
    @ObservationIgnored private let scheduler: SmoothTextBlockScheduler
    @ObservationIgnored private let engine: SmoothTextEngine
    /// Every frame cuts the text again, so it resumes from the last cut.
    @ObservationIgnored let slicer = GraphemeSlicer()

    init(clock: SmoothTextFrameScheduler = SmoothTextDisplayLink.shared) {
        scheduler = SmoothTextBlockScheduler(clock: clock)
        engine = SmoothTextEngine(scheduler: scheduler)
        _ = engine.subscribe { [weak self] in self?.publish() }
    }

    func update(fullLength: Int, isStreaming: Bool, bypassSmoothing: Bool) {
        engine.update(fullLength: fullLength, isStreaming: isStreaming, bypassSmoothing: bypassSmoothing)
        publish()
    }

    /// Off screen: holds the frame loop.
    func pause() {
        scheduler.suspend()
    }

    func resume() {
        scheduler.unsuspend()
    }

    private func publish() {
        if visibleLength != engine.visibleLength {
            visibleLength = engine.visibleLength
        }
    }
}

enum SmoothStreaming {
    /// The visible prefix's UTF-16 length for a render, before the engine
    /// has taken the newest text: the reveal's length, held to the visual
    /// lag cap as `enforceMaxVisualLag` will hold it.
    static func visiblePrefixLength(revealed: Int?, fullLength: Int) -> Int {
        min(fullLength, max(revealed ?? 0, fullLength - StreamSmoothing.maxVisualLagChars))
    }

    /// `bypassSmoothing`: the web's `!isStreaming`, and on iOS also Reduce
    /// Motion and VoiceOver, so VoiceOver reads the text received so far,
    /// not a prefix that changes every frame.
    static func bypasses(isStreaming: Bool, reduceMotion: Bool, voiceOverEnabled: Bool) -> Bool {
        !isStreaming || reduceMotion || voiceOverEnabled
    }

    #if DEBUG
    /// `-CoderDisableSmoothText` shows text as it arrives, for profiling
    /// the reveal against the unsmoothed stream.
    static let isDisabledByLaunchArgument = ProcessInfo.processInfo.arguments.contains("-CoderDisableSmoothText")
    #endif
}

/// Reveals streamed text at a steady cadence (`MessageText.tsx:57-65,
/// 130-146`); `content` draws the visible prefix. Text that is not
/// streaming shows in full at once.
///
/// iOS addition: with Reduce Motion or VoiceOver on, text shows as it
/// arrives.
struct SmoothStreamingText<Content: View>: View {
    let text: String
    let isStreaming: Bool
    @ViewBuilder let content: (String) -> Content

    @State private var reveal: SmoothTextReveal?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    private var bypassSmoothing: Bool {
        #if DEBUG
        if SmoothStreaming.isDisabledByLaunchArgument { return true }
        #endif
        return SmoothStreaming.bypasses(isStreaming: isStreaming, reduceMotion: reduceMotion, voiceOverEnabled: voiceOverEnabled)
    }

    var body: some View {
        content(visibleText)
            .onChange(of: text, initial: true) { sync() }
            .onChange(of: bypassSmoothing) { sync() }
            .onAppear { reveal?.resume() }
            .onDisappear { reveal?.pause() }
    }

    private var visibleText: String {
        guard !bypassSmoothing else { return text }
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("smooth.visibleText", span) }
        #endif
        let length = SmoothStreaming.visiblePrefixLength(revealed: reveal?.visibleLength, fullLength: text.utf16.count)
        return String(reveal?.slicer.slice(text, length) ?? sliceAtGraphemeBoundary(text, length))
    }

    private func sync() {
        if reveal == nil {
            // A block that never streams needs no engine.
            guard !bypassSmoothing else { return }
            reveal = SmoothTextReveal()
        }
        reveal?.update(fullLength: text.utf16.count, isStreaming: isStreaming, bypassSmoothing: bypassSmoothing)
    }
}
