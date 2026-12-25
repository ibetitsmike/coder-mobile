@testable import DesignKit
import QuartzCore
import SwiftUI
import Testing
import UIKit

/// The working spinner turns as one Core Animation rotation in phase with the
/// media clock, however often its row leaves and rejoins the window.
@Suite("Working spinner")
@MainActor
struct WorkingSpinnerTests {
    @Test("A turn starts on a whole second of media time")
    func phaseStart() {
        #expect(SpinnerArcView.phaseStart(mediaTime: 1234.56) == 1234)
        #expect(SpinnerArcView.phaseStart(mediaTime: 7) == 7)
        #expect(SpinnerArcView.phaseStart(mediaTime: 0.4) == 0)
    }

    @Test("Leaving and rejoining the window keeps one linear 1 s rotation, in phase")
    func rejoinKeepsOneRotation() throws {
        let window = spinnerWindow()
        let view = SpinnerArcView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        for _ in 0..<3 {
            window.addSubview(view)
            #expect(view.arc.animationKeys() == [SpinnerArcView.animationKey])
            view.removeFromSuperview()
            #expect(view.arc.animationKeys() == nil)
        }
        window.addSubview(view)
        let spin = try #require(view.arc.animation(forKey: SpinnerArcView.animationKey) as? CABasicAnimation)
        #expect(spin.keyPath == "transform.rotation.z")
        #expect(spin.duration == 1)
        #expect(spin.repeatCount == .infinity)
        #expect(spin.timingFunction == nil)
        let start = view.arc.convertTime(spin.beginTime, to: nil)
        #expect(abs(start - start.rounded()) < 1e-6)
    }

    @Test("The SwiftUI spinner hosts the rotating arc in its status color")
    func hostedArc() async throws {
        let window = spinnerWindow()
        let host = UIHostingController(rootView: WorkingSpinner(color: CoderColor.contentLink, size: 20))
        host.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.isHidden = false
        // The hosting view adds the representable on a later layout pass.
        var found: SpinnerArcView?
        for _ in 0..<100 where found == nil {
            host.view.layoutIfNeeded()
            found = firstSpinner(in: host.view)
            if found == nil { try await Task.sleep(for: .milliseconds(10)) }
        }
        let arc = try #require(found)
        #expect(arc.bounds.size == CGSize(width: 20, height: 20))
        #expect(arc.arc.animation(forKey: SpinnerArcView.animationKey) != nil)
        let resolved = CoderColor.contentLink.resolve(in: .init(.dark)).cgColor
        #expect(arc.arc.strokeColor == resolved)
        #expect(arc.arc.lineWidth == CGFloat(20) * 2 / 24)
        #expect(arc.arc.strokeEnd == 0.8)
    }

    private func firstSpinner(in view: UIView) -> SpinnerArcView? {
        if let spinner = view as? SpinnerArcView { return spinner }
        for subview in view.subviews {
            if let spinner = firstSpinner(in: subview) { return spinner }
        }
        return nil
    }
}

/// Tests run without a scene to give a window.
@diagnose(DeprecatedDeclaration, as: ignored)
@MainActor
private func spinnerWindow() -> UIWindow {
    UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
}
