import Foundation

// A port of the web's smooth streaming text (`ChatConversation/SmoothText.ts`).
// Lengths are UTF-16 code units, as `String.length` is there, so the cadence
// matches the web's. `tools/smoothtext` checks the port against the real
// engine.

/// `STREAM_SMOOTHING` (`SmoothText.ts:6-27`).
enum StreamSmoothing {
    /// Baseline reveal speed in characters per second.
    static let baseCharsPerSec = 72.0
    /// Never slower than this, even when the backlog is nearly empty.
    static let minCharsPerSec = 24.0
    /// Hard cap, so the markdown renderer is not overwhelmed.
    static let maxCharsPerSec = 420.0
    /// The backlog at which the adaptive reveal runs at `maxCharsPerSec`.
    static let catchupBacklogChars = 180.0
    /// Keeps the rendered transcript close to live output during bursts.
    static let maxVisualLagChars = 120
    /// The most characters revealed in one frame.
    static let maxFrameChars = 48
    /// The fewest characters revealed per tick once the budget allows.
    static let minFrameChars = 1
}

private func clamp(_ value: Double, _ min: Double, _ max: Double) -> Double {
    Swift.max(min, Swift.min(max, value))
}

/// `getAdaptiveRate` (`SmoothText.ts:33-50`).
func getAdaptiveRate(_ backlog: Int) -> Double {
    let backlogPressure = clamp(Double(backlog) / StreamSmoothing.catchupBacklogChars, 0, 1)
    let targetRate = StreamSmoothing.baseCharsPerSec
        + backlogPressure * (StreamSmoothing.maxCharsPerSec - StreamSmoothing.baseCharsPerSec)
    return clamp(targetRate, StreamSmoothing.minCharsPerSec, StreamSmoothing.maxCharsPerSec)
}

/// `requestAnimationFrame` and `cancelAnimationFrame` for the engine: one
/// callback per request, with the frame's timestamp in milliseconds.
@MainActor
protocol SmoothTextFrameScheduler: AnyObject {
    func requestFrame(_ callback: @escaping @MainActor (_ timestampMs: Double) -> Void) -> Int
    func cancelFrame(_ id: Int)
}

/// `SmoothTextEngine` (`SmoothText.ts:52-302`): the presentation clock (the
/// visible prefix length) under a character budget, and the frame loop that
/// drives it. The ingested text is external.
@MainActor
final class SmoothTextEngine {
    private var fullLength = 0
    private var visibleLengthValue = 0
    private var charBudget = 0.0
    private var isStreaming = false
    private var bypassSmoothing = false

    private var rafID: Int?
    private var previousTimestamp: Double?
    private var listeners: [Int: () -> Void] = [:]
    private var nextListenerID = 0
    private let scheduler: SmoothTextFrameScheduler

    init(scheduler: SmoothTextFrameScheduler) {
        self.scheduler = scheduler
    }

    /// Keeps the visible output near the ingested stream, so an interrupt
    /// does not reveal a large hidden tail at once.
    private func enforceMaxVisualLag() {
        if !isStreaming || bypassSmoothing {
            return
        }
        let minVisibleLength = max(0, fullLength - StreamSmoothing.maxVisualLagChars)
        if visibleLengthValue < minVisibleLength {
            visibleLengthValue = minVisibleLength
            charBudget = 0
        }
    }

    private func notify() {
        for listener in listeners.values {
            listener()
        }
    }

    private func stopLoop() {
        if let rafID {
            scheduler.cancelFrame(rafID)
            self.rafID = nil
        }
        previousTimestamp = nil
    }

    private func startLoop() {
        if rafID != nil {
            return
        }
        rafID = scheduler.requestFrame { [weak self] in self?.frame($0) }
    }

    private func frame(_ timestampMs: Double) {
        if let previousTimestamp {
            let dtMs = timestampMs - previousTimestamp
            let prevLength = visibleLengthValue
            tick(dtMs)
            if visibleLengthValue != prevLength {
                notify()
            }
        }
        previousTimestamp = timestampMs

        if !isCaughtUp {
            rafID = scheduler.requestFrame { [weak self] in self?.frame($0) }
        } else {
            rafID = nil
            previousTimestamp = nil
        }
    }

    /// Takes the ingested text's length and the stream state, starts or
    /// stops the loop, and notifies when the visible length changes at once
    /// (bypass, stream end, a shrink).
    func update(fullLength newFullLength: Int, isStreaming: Bool, bypassSmoothing: Bool) {
        let prevVisible = visibleLengthValue

        fullLength = newFullLength
        self.isStreaming = isStreaming
        self.bypassSmoothing = bypassSmoothing

        if fullLength < visibleLengthValue {
            visibleLengthValue = fullLength
            charBudget = 0
        }

        if !isStreaming || bypassSmoothing {
            visibleLengthValue = fullLength
            charBudget = 0
            stopLoop()
        } else {
            enforceMaxVisualLag()
            if !isCaughtUp {
                startLoop()
            }
        }

        if visibleLengthValue != prevVisible {
            notify()
        }
    }

    func update(_ fullText: String, isStreaming: Bool, bypassSmoothing: Bool) {
        update(fullLength: fullText.utf16.count, isStreaming: isStreaming, bypassSmoothing: bypassSmoothing)
    }

    /// Advances the presentation clock by a timestep.
    @discardableResult
    func tick(_ dtMs: Double) -> Int {
        if dtMs <= 0 || dtMs.isNaN {
            return visibleLengthValue
        }
        // Clamped so the budget does not inflate after a long pause.
        let dtMs = min(100, dtMs)

        if !isStreaming || bypassSmoothing {
            return visibleLengthValue
        }

        if visibleLengthValue > fullLength {
            visibleLengthValue = fullLength
            charBudget = 0
        }

        if visibleLengthValue == fullLength {
            return visibleLengthValue
        }

        let backlog = fullLength - visibleLengthValue
        let adaptiveRate = getAdaptiveRate(backlog)
        charBudget += adaptiveRate * (dtMs / 1000)

        // Reveals only whole characters, so the cadence does not depend on
        // the frame rate.
        let wholeCharsReady = Int(charBudget.rounded(.down))
        if wholeCharsReady < StreamSmoothing.minFrameChars {
            return visibleLengthValue
        }

        let reveal = min(wholeCharsReady, StreamSmoothing.maxFrameChars)
        visibleLengthValue = min(fullLength, visibleLengthValue + reveal)
        charBudget -= Double(reveal)

        return visibleLengthValue
    }

    var visibleLength: Int { visibleLengthValue }

    var isCaughtUp: Bool { visibleLengthValue == fullLength }

    /// Calls `listener` when the visible length changes; the returned
    /// closure unsubscribes.
    func subscribe(_ listener: @escaping () -> Void) -> () -> Void {
        let id = nextListenerID
        nextListenerID += 1
        listeners[id] = listener
        return { [weak self] in self?.listeners[id] = nil }
    }

    /// Clears every field, as when a new stream starts.
    func reset() {
        stopLoop()
        fullLength = 0
        visibleLengthValue = 0
        charBudget = 0
        isStreaming = false
        bypassSmoothing = false
    }

    /// Stops the loop and drops the listeners.
    func dispose() {
        stopLoop()
        listeners.removeAll()
    }

    /// Restarts the loop after a dispose that was not final.
    func resume() {
        if isStreaming && !bypassSmoothing && !isCaughtUp {
            startLoop()
        }
    }
}

/// `sliceAtGraphemeBoundary` (`SmoothText.ts:319-370`): the longest prefix of
/// whole characters within `maxCodeUnitLength` UTF-16 code units.
func sliceAtGraphemeBoundary(_ text: String, _ maxCodeUnitLength: Int) -> Substring {
    if maxCodeUnitLength <= 0 {
        return text[text.startIndex..<text.startIndex]
    }
    if maxCodeUnitLength >= text.utf16.count {
        return text[...]
    }
    var safeEnd = text.startIndex
    var length = 0
    for index in text.indices {
        let segmentEnd = text.index(after: index)
        length += text.utf16.distance(from: index, to: segmentEnd)
        if length > maxCodeUnitLength {
            break
        }
        safeEnd = segmentEnd
    }
    return text[..<safeEnd]
}

/// `sliceAtGraphemeBoundary` for text that streams in: while the text only
/// grows and the cut only advances, it resumes from the previous cut instead
/// of walking every character again. A boundary before the text's end
/// depends only on the characters up to the one after it, so appending
/// keeps it a boundary.
final class GraphemeSlicer {
    private var last: (text: String, utf8Offset: Int, utf16Length: Int)?

    func slice(_ text: String, _ maxCodeUnitLength: Int) -> Substring {
        if maxCodeUnitLength <= 0 || maxCodeUnitLength >= text.utf16.count {
            return sliceAtGraphemeBoundary(text, maxCodeUnitLength)
        }
        var safeEnd = text.startIndex
        var safeLength = 0
        if let last, last.utf16Length <= maxCodeUnitLength, Self.text(text, startsWith: last.text) {
            safeEnd = text.utf8.index(text.startIndex, offsetBy: last.utf8Offset)
            safeLength = last.utf16Length
        }
        while safeEnd < text.endIndex {
            let segmentEnd = text.index(after: safeEnd)
            let length = safeLength + text.utf16.distance(from: safeEnd, to: segmentEnd)
            if length > maxCodeUnitLength { break }
            safeEnd = segmentEnd
            safeLength = length
        }
        // The cut is short of the end, so the character after it is known.
        last = (text, text.utf8.distance(from: text.startIndex, to: safeEnd), safeLength)
        return text[..<safeEnd]
    }

    private static func text(_ text: String, startsWith prefix: String) -> Bool {
        let count = prefix.utf8.count
        guard text.utf8.count >= count else { return false }
        let compared = text.utf8.withContiguousStorageIfAvailable { bytes in
            prefix.utf8.withContiguousStorageIfAvailable { prefixBytes in
                count == 0 || memcmp(bytes.baseAddress!, prefixBytes.baseAddress!, count) == 0
            }
        }
        return compared.flatMap { $0 } ?? text.utf8.prefix(count).elementsEqual(prefix.utf8)
    }
}
