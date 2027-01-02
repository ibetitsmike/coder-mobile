import Observation
import UIKit

/// Whether the software keyboard is on screen. With a hardware keyboard
/// iOS shows at most the shortcuts bar, and `GCKeyboard` cannot tell the
/// two apart in the simulator, where a keyboard is always connected.
@MainActor
@Observable
public final class SoftwareKeyboard {
    public static let shared = SoftwareKeyboard()

    public private(set) var isShown = false
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    /// Taller than the shortcuts bar, shorter than any software keyboard.
    nonisolated static let minimumHeight: CGFloat = 120

    nonisolated static func isSoftware(frame: CGRect, screenBounds: CGRect) -> Bool {
        frame.intersection(screenBounds).height >= minimumHeight
    }

    /// The keyboard's frame is in the coordinates of the screen it is on.
    private static var screenBounds: CGRect {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.screen.bounds ?? .infinite
    }

    private init() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] note in
                let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
                MainActor.assumeIsolated {
                    self?.isShown = Self.isSoftware(frame: frame, screenBounds: Self.screenBounds)
                }
            },
            center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isShown = false }
            },
        ]
    }
}
