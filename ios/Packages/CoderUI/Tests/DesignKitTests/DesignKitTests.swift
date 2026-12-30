import Foundation
import CoderModels
import CoreText
import Testing
@testable import DesignKit

@Suite("DesignKit")
struct DesignKitTests {
    @Test("Every face renders with a registered font: its own when bundled, else its Geist fallback")
    func fonts() {
        #expect(CoderFonts.register())
        for face in CoderFonts.Face.allCases {
            let font = CTFontCreateWithName(face.name as CFString, 12, nil)
            #expect(CTFontCopyPostScriptName(font) as String == face.name)
            let expected = CoderFonts.fileURL(face) == nil ? face.fallback?.rawValue : face.rawValue
            #expect(face.name == expected)
        }
    }

    @Test("Chat status labels match statusConfig.ts")
    func statusLabels() {
        #expect(ChatStatusAppearance(.waiting).label == "Idle")
        #expect(ChatStatusAppearance(.running).label == "Working")
        #expect(ChatStatusAppearance(.interrupting).label == "Interrupting")
        #expect(ChatStatusAppearance(.requiresAction).label == "Requires action")
        #expect(ChatStatusAppearance(.error).label == "Error")
        #expect(ChatStatusAppearance(.paused).label == "Paused")
        #expect(ChatStatusAppearance(.unknown("new")) == ChatStatusAppearance(.waiting))
    }

    @Test("Chat status glyphs distinguish action required from paused")
    func statusGlyphs() {
        #expect(ChatStatusAppearance(.requiresAction).glyph == .agents)
        #expect(ChatStatusAppearance(.paused).glyph == .pause)
    }

    @Test("Pull request labels match ChatNodePRIcon and statusConfig")
    func prLabels() {
        #expect(PullRequestIndicator.open.accessibilityLabel == "Pull request open")
        #expect(PullRequestIndicator.draft.accessibilityLabel == "Draft pull request")
        #expect(PullRequestIndicator.merged.accessibilityLabel == "Pull request merged")
        #expect(PullRequestIndicator.closed.accessibilityLabel == "Pull request closed")
        #expect(PullRequestIndicator.count(3).accessibilityLabel == "3 pull requests")
    }

    @Test("getPRIconConfig: merged, closed, draft, open, and nothing without a state")
    func prIndicatorFromDiffStatus() throws {
        func status(_ state: String?, draft: Bool = false) throws -> ChatDiffStatus {
            var object: [String: Any] = [
                "chat_id": "c", "pull_request_title": "", "pull_request_draft": draft, "changes_requested": false,
                "additions": 0, "deletions": 0, "changed_files": 0,
            ]
            if let state { object["pull_request_state"] = state }
            return try WireJSON.decoder.decode(ChatDiffStatus.self, from: JSONSerialization.data(withJSONObject: object))
        }
        #expect(try PullRequestIndicator(diffStatus: status("merged", draft: true)) == .merged)
        #expect(try PullRequestIndicator(diffStatus: status("closed", draft: true)) == .closed)
        #expect(try PullRequestIndicator(diffStatus: status("open", draft: true)) == .draft)
        #expect(try PullRequestIndicator(diffStatus: status("open")) == .open)
        #expect(try PullRequestIndicator(diffStatus: status(nil)) == nil)
        #expect(try PullRequestIndicator(diffStatus: status("")) == nil)
        #expect(PullRequestIndicator(diffStatus: nil) == nil)
    }

    @Test("A deployment's icon or emoji keeps its corners in an avatar; a photo fills it")
    func avatarIcons() {
        #expect(AvatarView.isIcon("/icon/docker.svg"))
        #expect(AvatarView.isIcon("https://coder.example.com/emojis/1f916.png"))
        #expect(!AvatarView.isIcon("https://avatars.example.com/u/1?v=4"))
        #expect(!AvatarView.isIcon(""))
    }

    @Test("Avatar initials")
    func initials() {
        #expect(Initials.from("Jordan Lee") == "JL")
        #expect(Initials.from("jordan") == "J")
        #expect(Initials.from("") == "?")
    }
}
