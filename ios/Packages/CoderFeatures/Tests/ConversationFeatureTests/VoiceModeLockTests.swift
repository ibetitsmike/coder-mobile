import Foundation
import SwiftUI
import Testing
import UIKit
@testable import ConversationFeature

@MainActor
@Suite struct VoiceModeLockTests {
    @Test(arguments: [true, false])
    func voiceModePresentedWhileLockedStartsNoEngine(presentedBeforeAppearance: Bool) async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let engine = CountingEngine(firstEnds: false)
        let composer = ComposerModel(
            conversation: fixture.conversation,
            service: fixture.composer.service,
            cache: fixture.cache,
            currentUserID: ownerID,
            drafts: fixture.drafts,
            voiceModeEngine: engine
        )
        composer.isVoiceModePresented = presentedBeforeAppearance
        let window = sceneLessWindow(CGRect(x: 0, y: 0, width: 390, height: 844))
        defer { window.isHidden = true }
        let host = UIHostingController(rootView: ConversationView(
            model: fixture.conversation,
            composer: composer,
            runsModel: false
        ).environment(\.isAppLocked, true))
        window.rootViewController = host
        window.makeKeyAndVisible()
        if !presentedBeforeAppearance {
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
            composer.isVoiceModePresented = true
        }
        try await fixture.until { !composer.isVoiceModePresented }
        #expect(engine.records == 0)
    }
}
