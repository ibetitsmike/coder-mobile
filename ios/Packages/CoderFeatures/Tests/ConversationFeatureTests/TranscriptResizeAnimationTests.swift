@testable import ConversationFeature
import Foundation
import Testing

@Suite("Stream growth and toggles resize without UIKit's animation (D79, D103)")
struct TranscriptResizeAnimationTests {
    let now = Date(timeIntervalSinceReferenceDate: 1000)

    @Test func liveGrowthIsQuiet() {
        #expect(TranscriptResizeAnimation.isQuietResize(isLive: true, inSizeTransition: false, lastIntent: nil, now: now))
    }

    @Test func aFinishedRowKeepsItsAnimation() {
        #expect(!TranscriptResizeAnimation.isQuietResize(isLive: false, inSizeTransition: false, lastIntent: nil, now: now))
    }

    @Test func aRotationOrWindowResizeKeepsTheAnimation() {
        #expect(!TranscriptResizeAnimation.isQuietResize(isLive: true, inSizeTransition: true, lastIntent: nil, now: now))
        #expect(!TranscriptResizeAnimation.isQuietResize(isLive: false, inSizeTransition: true, lastIntent: now, now: now))
    }

    @Test(arguments: [false, true])
    func aToggleResizesAtOnceForTheIntentWindow(isLive: Bool) {
        let window = TranscriptResizeAnimation.intentWindow
        #expect(TranscriptResizeAnimation.isQuietResize(isLive: isLive, inSizeTransition: false, lastIntent: now, now: now))
        #expect(TranscriptResizeAnimation.isQuietResize(
            isLive: isLive, inSizeTransition: false, lastIntent: now.addingTimeInterval(-window + 0.05), now: now))
        #expect(TranscriptResizeAnimation.isQuietResize(
            isLive: isLive, inSizeTransition: false, lastIntent: now.addingTimeInterval(-window), now: now) == isLive)
    }

    @Test func onlyAPassOfQuietResizesAloneIsQuiet() {
        #expect(TranscriptResizeAnimation.isQuietPass(quietResize: true, otherResize: false, inheritedAnimationDuration: 0))
        #expect(!TranscriptResizeAnimation.isQuietPass(quietResize: false, otherResize: false, inheritedAnimationDuration: 0))
        #expect(!TranscriptResizeAnimation.isQuietPass(quietResize: true, otherResize: true, inheritedAnimationDuration: 0))
        #expect(!TranscriptResizeAnimation.isQuietPass(quietResize: false, otherResize: true, inheritedAnimationDuration: 0))
    }

    @Test func aQuietResizeInsideAnOuterAnimationKeepsIt() {
        #expect(!TranscriptResizeAnimation.isQuietPass(quietResize: true, otherResize: false, inheritedAnimationDuration: 0.3))
    }
}
