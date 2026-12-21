import CoderModels
import Testing
@testable import ConversationFeature

struct ReceiptInputTests {
    let fx = WorkingFixture()

    @Test func resultTimesFollowCalls() throws {
        let call = fx.call("a", fx.at(1))
        let result = fx.result("a", fx.at(4))
        let state = try #require(applyMessagePart(applyMessagePart(nil, call), result))
        #expect(buildStreamTools(state).first?.endedAt == fx.at(4))
        let message = fx.message(.assistant, [call])
        let options = MergeToolsOptions(liveToolResults: state.toolResults)
        let mixed = parseMessagesWithMergedTools([message], options: options)
        #expect(mixed.first?.parsed.tools.first?.endedAt == fx.at(4))
        let durable = fx.message(.tool, [fx.result("a", fx.at(5))])
        let final = parseMessagesWithMergedTools([message, durable], options: options)
        #expect(final.first?.parsed.tools.first?.endedAt == fx.at(5))
    }

    @Test func thinkingClockRestartsAfterTools() {
        let parts = [fx.reasoning("Plan", fx.at(1)), fx.call("a", fx.at(2)), fx.result("a", fx.at(4)),
                     fx.reasoning("Now", fx.at(5)), fx.reasoning(" what?", fx.at(6)), fx.reasoning("", nil, fx.at(7))]
        let state = parts.reduce(nil as StreamState?, applyMessagePart)
        #expect(state?.startedAt == fx.at(1))
        #expect(state?.thinkingStartedAt == fx.at(5))
        #expect(state?.thinkingEndedAt == fx.at(7))
    }

    @Test func onlyKnownWorkspaceAliasesWithAServerAreMapped() {
        let name = "ws__coder_workspace_execute"
        #expect(workspaceToolName(name, serverID: nil) == name)
        #expect(workspaceToolName(name, serverID: "id") == "execute")
        #expect(workspaceToolName(name + "_more", serverID: "id") == name + "_more")
    }
}
