#if canImport(UIKit)
import DesignKit
import Foundation
import Observation
import UIKit

/// The text size of every terminal on this device. It follows Dynamic Type
/// until a pinch or VoiceOver changes it.
@MainActor
@Observable
public final class TerminalTextSize {
    public static let shared = TerminalTextSize()

    static let range: ClosedRange<CGFloat> = 8...32
    static let key = "terminal.textSize"

    @ObservationIgnored private let defaults: UserDefaults
    private var chosen: CGFloat?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.double(forKey: Self.key)
        chosen = saved > 0 ? Self.clamped(saved) : nil
    }

    var points: CGFloat {
        chosen ?? UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 13), maximumPointSize: 22).pointSize
    }

    /// Sizes are whole points, so a pinch resizes the session in steps.
    func set(_ size: CGFloat) {
        let size = Self.clamped(size)
        guard size != points else { return }
        chosen = size
        defaults.set(Double(size), forKey: Self.key)
    }

    private static func clamped(_ size: CGFloat) -> CGFloat {
        min(max(size.rounded(), range.lowerBound), range.upperBound)
    }
}
#endif
