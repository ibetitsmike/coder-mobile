#if DEBUG
import QuartzCore
import UIKit

/// Counts the transcript's layout work and the main thread's frame pacing
/// between `begin` and `end`, for measuring a resize such as the sidebar
/// toggle (`-CoderAutoToggleSidebar` in the regular harness).
@MainActor
public final class TranscriptPerfProbe {
    public static let shared = TranscriptPerfProbe()

    private(set) var isActive = false
    weak var transcript: TranscriptViewController?
    private var layoutPasses = 0
    private var layoutTime: CFTimeInterval = 0
    private var widths: Set<Int> = []
    private var sizeCalls = 0
    private var sizeTime: CFTimeInterval = 0
    private var frames: [(timestamp: CFTimeInterval, target: CFTimeInterval)] = []
    private var link: CADisplayLink?
    private var observer: CFRunLoopObserver?
    private var awakeSince: CFTimeInterval?
    private var busy: CFTimeInterval = 0
    private var start: CFTimeInterval = 0
    private var before: TranscriptViewController.PerfAnchor?

    public func begin() {
        layoutPasses = 0; layoutTime = 0; widths = []; sizeCalls = 0; sizeTime = 0; frames = []; busy = 0
        before = transcript?.perfAnchor()
        start = CACurrentMediaTime()
        awakeSince = start
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.afterWaiting.rawValue, true, 0) { _, activity in
            MainActor.assumeIsolated {
                let probe = TranscriptPerfProbe.shared
                let now = CACurrentMediaTime()
                if activity == .beforeWaiting, let since = probe.awakeSince {
                    probe.busy += now - since
                    probe.awakeSince = nil
                } else if activity == .afterWaiting {
                    probe.awakeSince = now
                }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
        isActive = true
    }

    @discardableResult
    public func end(_ label: String) -> String {
        isActive = false
        let now = CACurrentMediaTime()
        if let since = awakeSince { busy += now - since }
        link?.invalidate()
        link = nil
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
        var hitch: CFTimeInterval = 0
        var worst: CFTimeInterval = 0
        var late = 0
        // The toggle's own commit lands before the first tick, so begin()
        // counts as the frame before it.
        let paced = [(timestamp: start, target: start + frameInterval)] + frames
        let firstFrame = (frames.first?.timestamp ?? now) - start
        for (previous, frame) in zip(paced, paced.dropFirst()) {
            worst = max(worst, frame.timestamp - previous.timestamp)
            let lateness = frame.timestamp - previous.target
            if lateness > 0.002 { hitch += lateness; late += 1 }
        }
        let after = transcript?.perfAnchor()
        var scroll = "scroll=?"
        if let before, let after {
            let shift = before.anchorID == after.anchorID ? String(format: "%.1f", after.anchorY - before.anchorY) : "row-changed"
            scroll = String(format: "gapBefore=%.1f gapAfter=%.1f anchorShift=%@", before.bottomGap, after.bottomGap, shift)
        }
        let window = now - start
        let line = String(
            format: "Probe %@ window=%.0fms frames=%d late=%d hitch=%.1fms worstFrame=%.1fms firstFrame=%.1fms busy=%.1fms layoutPasses=%d widths=%d layoutMs=%.1f sizeCalls=%d sizeMs=%.1f %@",
            label, window * 1000, frames.count, late, hitch * 1000, worst * 1000, firstFrame * 1000, busy * 1000,
            layoutPasses, widths.count, layoutTime * 1000, sizeCalls, sizeTime * 1000, scroll
        )
        print(line)
        return line
    }

    private var frameInterval: CFTimeInterval = 1.0 / 60

    @objc private func tick(_ link: CADisplayLink) {
        frameInterval = link.targetTimestamp - link.timestamp
        frames.append((link.timestamp, link.targetTimestamp))
    }

    func noteLayout(width: CGFloat, duration: CFTimeInterval) {
        guard isActive else { return }
        layoutPasses += 1
        layoutTime += duration
        widths.insert(Int(width.rounded()))
    }

    func noteSizing(duration: CFTimeInterval) {
        guard isActive else { return }
        sizeCalls += 1
        sizeTime += duration
    }
}
public extension TranscriptPerfProbe {
    /// Leaves the end for a row in the middle of the transcript.
    func readMiddle() {
        guard let transcript, !transcript.probeItemIDs.isEmpty else { return }
        transcript.scrollToItem(transcript.probeItemIDs[transcript.probeItemIDs.count / 2])
    }
}

extension TranscriptViewController {
    struct PerfAnchor {
        var bottomGap: CGFloat
        var anchorID: String
        var anchorY: CGFloat
    }

    /// The distance from the end and the first visible row's place in the
    /// viewport, for checking that a resize keeps the reader's position.
    func perfAnchor() -> PerfAnchor? {
        let geometry = self.geometry
        let top = geometry.offset + geometry.insetTop
        guard let first = laidOutItems().first(where: { $0.frame.maxY > top }) else { return nil }
        let gap = geometry.contentHeight + geometry.insetBottom - geometry.offset - geometry.viewportHeight
        return PerfAnchor(bottomGap: gap, anchorID: first.id, anchorY: first.frame.minY - top)
    }
}
#endif
