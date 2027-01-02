import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// Lays the right panel out once per launch before it first opens. SwiftUI
/// looks up each view type at its first use, which made the first opening
/// block the main thread twice as long as the later ones.
@MainActor
final class PanelWarmUp {
    static let shared = PanelWarmUp()

    /// What the app did since the last look.
    struct Moment {
        var busy = Duration.zero
        /// How often the main thread woke up. An animation wakes it for every frame.
        var wakes = 0
        /// A finger is or was down, or a text field has the keyboard.
        var hasInput = false

        var isQuiet: Bool { busy < .milliseconds(5) && wakes < 8 && !hasInput }
    }

    private static let moment = Duration.milliseconds(250)
    /// A second, which is longer than any transition.
    private static let quietMoments = 4

    private(set) var isDone = false
    private var built = 0
    private let build: @MainActor (AnyView) -> Void

    init(build: @escaping @MainActor (AnyView) -> Void = PanelWarmUp.layOut) {
        self.build = build
    }

    /// The panel opened, so there is nothing left to prepare.
    func finish() { isDone = true }

    /// Builds one part at a time, each once the app was quiet.
    func run(parts: () -> [AnyView]) async {
        guard !isDone else { return }
        let activity = AppActivity()
        defer { activity.stop() }
        await run(moments: {
            activity.reset()
            do { try await Task.sleep(for: Self.moment) } catch { return nil }
            return activity.moment
        }, parts: parts)
    }

    /// `moments` is nil once the chat left the screen.
    func run(moments: @MainActor () async -> Moment?, parts: () -> [AnyView]) async {
        var quiet = 0
        while !isDone, let moment = await moments(), !isDone {
            quiet = moment.isQuiet ? quiet + 1 : 0
            guard quiet >= Self.quietMoments else { continue }
            let parts = parts()
            if built < parts.count { build(parts[built]) }
            built += 1
            isDone = built >= parts.count
            // One more quiet moment between two parts.
            quiet = Self.quietMoments - 1
        }
    }

    /// Without a window nothing appears: no task starts, nothing takes the
    /// focus and VoiceOver does not see it.
    static func layOut(_ part: AnyView) {
        _ = UIHostingController(rootView: part).sizeThatFits(in: CGSize(width: 400, height: 800))
    }
}

/// Watches the main thread and every window's input.
@MainActor
final class AppActivity {
    private var busy = Duration.zero
    private var wakes = 0
    private var awakeSince: ContinuousClock.Instant? = .now
    private var observer: CFRunLoopObserver?
    private var touches: [TouchWatch] = []

    private var windows: [UIWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { !$0.isHidden }
    }

    init() {
        let activities = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.afterWaiting.rawValue
        observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 0) { [weak self] _, activity in
            MainActor.assumeIsolated { self?.note(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    var moment: PanelWarmUp.Moment {
        PanelWarmUp.Moment(
            busy: busy, wakes: wakes,
            hasInput: touches.contains(where: \.wasTouched) || RunLoop.main.currentMode == .tracking || windows.contains(where: hasKeyboard)
        )
    }

    func reset() {
        busy = .zero
        wakes = 0
        awakeSince = .now
        for touch in touches { touch.forget() }
        for window in windows where !touches.contains(where: { $0.view === window }) {
            let touch = TouchWatch()
            window.addGestureRecognizer(touch)
            touches.append(touch)
        }
    }

    func stop() {
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
        for touch in touches { touch.view?.removeGestureRecognizer(touch) }
        touches = []
    }

    private func note(_ activity: CFRunLoopActivity) {
        if activity == .afterWaiting {
            awakeSince = .now
            wakes += 1
        } else if let since = awakeSince {
            busy += since.duration(to: .now)
            awakeSince = nil
        }
    }

    /// The shell's own responder for shortcuts takes no text.
    private func hasKeyboard(_ view: UIView) -> Bool {
        (view.isFirstResponder && view is any UIKeyInput) || view.subviews.contains(where: hasKeyboard)
    }
}

/// Sees every touch of a window and takes none.
final class TouchWatch: UIGestureRecognizer {
    private var down: Set<UITouch> = []
    /// A menu took the finger, which can still be down. The next touch tells.
    private var isTaken = false
    private(set) var wasTouched = false

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    func forget() { wasTouched = isTaken || !down.isEmpty }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        down.formUnion(touches)
        isTaken = false
        wasTouched = true
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        isTaken = true
        lift(touches)
    }

    override func reset() {
        super.reset()
        down = []
    }

    private func lift(_ touches: Set<UITouch>) {
        down.subtract(touches)
        if down.isEmpty { state = .failed }
    }
}
