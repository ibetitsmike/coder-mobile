import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

private func json(_ text: String) -> JSONValue {
    try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

private func tool(
    _ name: String,
    args: String? = nil,
    result: String? = nil,
    status: ToolStatus = .completed,
    isError: Bool = false
) -> MergedTool {
    MergedTool(
        id: "call",
        name: name,
        args: args.map(json),
        result: result.map(json),
        isError: isError,
        status: status
    )
}

private func context(
    titles: [String: String] = [:],
    variants: [String: SubagentVariant] = [:],
    statusOverrides: [String: ChatStatus] = [:]
) -> ToolPresentationContext {
    var context = ToolPresentationContext()
    context.subagentTitles = titles
    context.subagentVariants = variants
    context.subagentStatusOverrides = statusOverrides
    return context
}

/// Sub-agent and ACP agent cards from `SubagentTool.tsx`, `Tool.tsx:454-538`
/// and `ACPTool.tsx`.
@Suite("Agent tool presenters")
struct AgentToolPresenterTests {
    // MARK: Sub-agent labels

    @Test("A finished spawn names the child and stacks prompt and report")
    func spawnCompleted() throws {
        let card = try #require(presentTool(tool(
            "spawn_agent",
            args: #"{"prompt":"Review the diff","title":"Refactor bot","type":"explore"}"#,
            result: #"{"chat_id":"c1","status":"completed","report":"All done"}"#
        )))
        #expect(card.label == "Spawned Refactor bot")
        #expect(card.icon == "person.crop.circle.badge")
        #expect(card.status == .completed)
        #expect(card.defaultState == .collapsed)
        guard case .stack(let sections)? = card.body else {
            Issue.record("expected a stacked body")
            return
        }
        #expect(sections == [.markdown("Review the diff"), .markdown("All done")])
    }

    @Test("A running spawn without a title uses the capitalized fallback")
    func spawnRunningFallbackTitle() throws {
        let card = try #require(presentTool(tool(
            "spawn_agent",
            args: #"{"prompt":"Do it"}"#,
            status: .running
        )))
        #expect(card.label == "Spawning Sub-agent")
        #expect(card.status == .running)
        #expect(card.body == .stack([.markdown("Do it")]))
    }

    @Test func staleSubAgentIsNotRunning() throws {
        let runningTool = tool("spawn_agent", args: #"{"prompt":"Do it"}"#, status: .running)
        #expect(try #require(presentTool(runningTool)).status == .running)
        var staleContext = ToolPresentationContext()
        staleContext.isStale = true
        #expect(try #require(presentTool(runningTool, context: staleContext)).status == .completed)
    }

    @Test("The explore spawn name implies the explore variant")
    func spawnExploreFallbackTitle() throws {
        let card = try #require(presentTool(tool(
            "spawn_explore_agent",
            args: #"{"prompt":"Look around"}"#,
            status: .running
        )))
        #expect(card.label == "Spawning Explore agent")
    }

    @Test("A failed spawn says so and shows the error cross")
    func spawnFailed() throws {
        let card = try #require(presentTool(tool(
            "spawn_agent",
            args: #"{"prompt":"p","title":"Refactor bot"}"#,
            status: .error,
            isError: true
        )))
        #expect(card.label == "Failed to spawn Refactor bot")
        #expect(card.icon == "xmark.circle")
        #expect(card.isFailed)
        #expect(card.errorMessage == "Tool call failed")
    }

    @Test("A timed_out result shows the clock and the timeout label")
    func spawnTimeoutStructured() throws {
        let card = try #require(presentTool(tool(
            "wait_agent",
            args: #"{"chat_id":"c1","title":"Refactor bot"}"#,
            result: #"{"chat_id":"c1","timed_out":true}"#
        )))
        #expect(card.label == "Timed out waiting for Refactor bot")
        #expect(card.icon == "clock")
        #expect(card.status == .completed)
        #expect(!card.isError)
    }

    @Test("An error containing timed out is a timeout too")
    func spawnTimeoutErrorText() throws {
        let card = try #require(presentTool(tool(
            "message_agent",
            args: #"{"chat_id":"c1","message":"hello","title":"Refactor bot"}"#,
            result: #"{"error":"The message agent timed out"}"#,
            status: .error,
            isError: true
        )))
        #expect(card.label == "Timed out messaging Refactor bot")
        #expect(card.icon == "clock")
    }

    @Test("The recorded child title wins over the variant fallback")
    func titleFromContext() throws {
        let card = try #require(presentTool(
            tool(
                "wait_agent",
                args: #"{"chat_id":"c1"}"#,
                result: #"{"chat_id":"c1","status":"completed"}"#
            ),
            context: context(titles: ["c1": "Docs agent"])
        ))
        #expect(card.label == "Waited for Docs agent")
    }

    @Test("A provided result title beats the recorded child title")
    func providedTitleBeatsContext() throws {
        let card = try #require(presentTool(
            tool(
                "wait_agent",
                args: #"{"chat_id":"c1"}"#,
                result: #"{"chat_id":"c1","status":"completed","title":"Result title"}"#
            ),
            context: context(titles: ["c1": "Recorded title"])
        ))
        #expect(card.label == "Waited for Result title")
    }

    @Test("A live status override can turn a finished call into a failure")
    func statusOverrideError() throws {
        let card = try #require(presentTool(
            tool(
                "wait_agent",
                args: #"{"chat_id":"c1"}"#,
                result: #"{"chat_id":"c1","status":"completed"}"#
            ),
            context: context(statusOverrides: ["c1": .error])
        ))
        #expect(card.label == "Failed waiting for Sub-agent")
        #expect(card.status == .error)
    }

    @Test("A running child keeps a completed call completed")
    func statusOverrideRunningWhileCompleted() throws {
        let card = try #require(presentTool(
            tool(
                "spawn_agent",
                args: #"{"prompt":"p","title":"Refactor bot"}"#,
                result: #"{"chat_id":"c1","status":"completed"}"#
            ),
            context: context(statusOverrides: ["c1": .running])
        ))
        #expect(card.label == "Spawned Refactor bot")
    }

    @Test("A completed computer-use wait says it used the computer")
    func computerUseWaitCompleted() throws {
        let card = try #require(presentTool(tool(
            "wait_agent",
            args: #"{"chat_id":"c1","type":"computer_use"}"#,
            result: #"{"chat_id":"c1","status":"completed"}"#
        )))
        #expect(card.label == "Used the computer Computer use sub-agent")
        #expect(card.icon == "display")
    }

    @Test("A finished wait carries its recording and thumbnail")
    func waitRecording() throws {
        let card = try #require(presentTool(tool(
            "wait_agent",
            args: #"{"chat_id":"c1","type":"computer_use"}"#,
            result: #"{"chat_id":"c1","status":"completed","recording_file_id":"rec","thumbnail_file_id":"thumb"}"#
        )))
        #expect(card.recording == ToolRecording(fileID: "rec", thumbnailFileID: "thumb"))
        let bare = try #require(presentTool(tool(
            "wait_agent",
            args: #"{"chat_id":"c1"}"#,
            result: #"{"chat_id":"c1","status":"completed","recording_file_id":"rec","thumbnail_file_id":""}"#
        )))
        #expect(bare.recording == ToolRecording(fileID: "rec", thumbnailFileID: nil))
    }

    @Test("A recording shows only once the sub-agent call completed")
    func recordingWaitsForCompletion() throws {
        let failed = try #require(presentTool(
            tool(
                "wait_agent",
                args: #"{"chat_id":"c1"}"#,
                result: #"{"chat_id":"c1","status":"completed","recording_file_id":"rec"}"#
            ),
            context: context(statusOverrides: ["c1": .error])
        ))
        #expect(failed.recording == nil)
        let none = try #require(presentTool(tool(
            "wait_agent",
            args: #"{"chat_id":"c1"}"#,
            result: #"{"chat_id":"c1","status":"completed"}"#
        )))
        #expect(none.recording == nil)
    }

    @Test("An unresolved spawn model names nothing, never its ID")
    func spawnModelUnresolved() throws {
        let card = try #require(presentTool(tool(
            "spawn_agent",
            args: #"{"prompt":"p","title":"Refactor bot","model_config_id":"5a3c1f9e-0000-4000-8000-0000000000a1","reasoning_effort":"high"}"#
        )))
        #expect(card.label == "Spawned Refactor bot")
    }

    @Test("A resolved spawn model appends its name and effort (SubagentTool.tsx:86-104)")
    func spawnModelSuffix() throws {
        var context = context()
        context.spawnModels = ["5a3c1f9e-0000-4000-8000-0000000000a1": try WireJSON.decoder.decode(ChatModel.self, from: Data(#"""
        {"id":"5a3c1f9e-0000-4000-8000-0000000000a1","organization_id":"o","ai_provider_id":"p","model":"gpt-5","display_name":"GPT-5",
         "enabled":true,"is_default":false,"context_limit":1,"compression_threshold":1,"created_at":"2026-11-01T00:00:00Z",
         "updated_at":"2026-11-01T00:00:00Z","model_config":{"reasoning_effort":{"default":"low","max":"xhigh"}}}
        """#.utf8))]
        let withEffort = try #require(presentTool(tool(
            "spawn_agent",
            args: #"{"prompt":"p","title":"Refactor bot","model_config_id":"5a3c1f9e-0000-4000-8000-0000000000a1","reasoning_effort":"high"}"#
        ), context: context))
        #expect(withEffort.label == "Spawned Refactor bot with GPT-5, high thinking")
        let byDefault = try #require(presentTool(tool(
            "spawn_agent",
            args: #"{"prompt":"p","title":"Refactor bot","model_config_id":"5a3c1f9e-0000-4000-8000-0000000000a1"}"#
        ), context: context))
        #expect(byDefault.label == "Spawned Refactor bot with GPT-5, low thinking")
    }

    @Test("Message and interrupt labels follow their action")
    func messageAndInterruptLabels() throws {
        let messaging = try #require(presentTool(tool(
            "message_agent",
            args: #"{"chat_id":"c1","message":"hello","title":"Refactor bot"}"#,
            status: .running
        )))
        #expect(messaging.label == "Messaging Refactor bot")
        #expect(messaging.body == .stack([.markdown("hello")]))
        let messaged = try #require(presentTool(tool(
            "message_agent",
            args: #"{"chat_id":"c1","message":"hello","title":"Refactor bot"}"#,
            result: #"{"chat_id":"c1","status":"completed"}"#
        )))
        #expect(messaged.label == "Messaged Refactor bot")
        let interrupted = try #require(presentTool(tool(
            "interrupt_agent",
            args: #"{"chat_id":"c1","title":"Refactor bot"}"#,
            result: #"{"chat_id":"c1","status":"completed"}"#
        )))
        #expect(interrupted.label == "Interrupted Refactor bot")
    }

    @Test("Legacy spawn_subagent and close_agent names still render")
    func legacyNames() throws {
        let spawned = try #require(presentTool(tool(
            "spawn_subagent",
            args: #"{"prompt":"p","title":"Refactor bot"}"#,
            result: #"{"chat_id":"c1","status":"completed"}"#
        )))
        #expect(spawned.label == "Spawned Refactor bot")
        let interrupted = try #require(presentTool(tool(
            "close_agent",
            args: #"{"chat_id":"c1","title":"Refactor bot"}"#,
            result: #"{"chat_id":"c1","status":"completed"}"#
        )))
        #expect(interrupted.label == "Interrupted Refactor bot")
    }

    @Test("An inferred variant from the context fills a missing type")
    func inferredVariantFromContext() throws {
        let card = try #require(presentTool(
            tool(
                "spawn_agent",
                args: #"{"prompt":"p"}"#,
                status: .running
            ),
            context: context(titles: ["c1": "Pointer"], variants: ["c1": .computerUse])
        ))
        // The chat ID is only known once the result arrives, so the first
        // render falls back to the general variant.
        #expect(card.label == "Spawning Sub-agent")
        let started = try #require(presentTool(
            tool(
                "wait_agent",
                args: #"{"chat_id":"c1"}"#,
                result: #"{"chat_id":"c1"}"#,
                status: .running
            ),
            context: context(titles: ["c1": "Pointer"], variants: ["c1": .computerUse])
        ))
        #expect(started.icon == "display")
        #expect(started.label == "Waiting for Pointer")
    }

    // MARK: Sub-agent links

    @Test("A sub-agent card links to its chat, even while running")
    func subagentLink() throws {
        let card = try #require(presentTool(tool(
            "wait_agent",
            args: #"{"chat_id":"c1"}"#,
            status: .running
        )))
        #expect(card.link == .chat(id: "c1"))
    }

    @Test("A sub-agent card without a chat ID has no link")
    func subagentNoLink() throws {
        let card = try #require(presentTool(tool("spawn_agent", args: #"{"prompt":"Go"}"#, status: .running)))
        #expect(card.link == nil)
    }

    @Test("safeBuildAgentChatPath keeps safe IDs, recovers a prefix before ? or whitespace, else rejects")
    func safeChatIDs() {
        #expect(safeAgentChatID("  abc-1._~  ") == "abc-1._~")
        #expect(safeAgentChatID("abc?x=1") == "abc")
        #expect(safeAgentChatID("abc def") == "abc")
        #expect(safeAgentChatID("abc/def") == nil)
        #expect(safeAgentChatID("?abc") == nil)
        #expect(safeAgentChatID("") == nil)
        #expect(safeAgentChatID("caf\u{E9}") == nil)
    }

    // MARK: ACP labels and bodies

    @Test("ACP labels use the action verb, agent badge and session title")
    func acpLabels() throws {
        let spawning = try #require(presentTool(tool(
            ACPToolName.spawnAgent,
            args: #"{"prompt":"Fix the bug","harness_id":"claude"}"#,
            result: #"{"harness_display_name":"Claude Code"}"#,
            status: .running
        )))
        #expect(spawning.label == "Spawning Claude Code Fix the bug")
        #expect(spawning.defaultState == .expanded)
        #expect(spawning.body == .markdown("Fix the bug"))

        let messaged = try #require(presentTool(tool(
            ACPToolName.messageAgent,
            args: #"{"message":"Try again","harness_id":"codex"}"#
        )))
        #expect(messaged.label == "Messaged codex ACP agent")
        #expect(messaged.body == .markdown("Try again"))

        let interrupted = try #require(presentTool(tool(
            ACPToolName.interruptAgent,
            args: #"{"harness_id":"gemini"}"#,
            status: .running
        )))
        #expect(interrupted.label == "Interrupting gemini ACP agent")

        let waited = try #require(presentTool(tool(
            ACPToolName.waitAgent,
            args: #"{"harness_id":"goose"}"#
        )))
        #expect(waited.label == "Waited for goose ACP agent")
    }

    @Test("A known ACP client gets its logo and keeps the same label")
    func acpHarnessIconCard() throws {
        let known = try #require(presentTool(tool(
            ACPToolName.spawnAgent,
            args: #"{"prompt":"Fix the bug","harness_id":"custom-agent"}"#,
            result: #"{"harness_display_name":"Claude Code"}"#
        )))
        #expect(known.harnessIcon == "harness-claude")
        #expect(known.icon == "person.crop.circle.badge")
        #expect(known.label == "Spawned Claude Code Fix the bug")
        #expect(known.spokenLabel == known.label)

        let unknown = try #require(presentTool(tool(
            ACPToolName.spawnAgent,
            args: #"{"prompt":"Fix the bug","harness_id":"custom-agent"}"#,
            result: #"{"harness_display_name":"Workspace Assistant"}"#
        )))
        #expect(unknown.harnessIcon == nil)
        #expect(unknown.icon == "person.crop.circle.badge")
    }

    @Test("An ACP result error becomes error text inside the card")
    func acpError() throws {
        let card = try #require(presentTool(tool(
            ACPToolName.interruptAgent,
            args: #"{"harness_id":"codex"}"#,
            result: #"{"error":"harness went away"}"#
        )))
        #expect(card.label == "Interrupted codex ACP agent")
        #expect(card.isError)
        #expect(card.errorMessage == "harness went away")
        #expect(card.body == .text("harness went away", isError: true))
    }

    @Test("An ACP wait renders the nested transcript as cards and text")
    func acpWaitNestedTranscript() throws {
        let card = try #require(presentTool(tool(
            ACPToolName.waitAgent,
            args: #"{"harness_id":"claude"}"#,
            result: #"{"messages":[{"role":"assistant","content":[{"type":"text","text":"Reading the file"},{"type":"tool-call","tool_call_id":"t1","tool_name":"read_file","args":{"path":"main.go"}},{"type":"tool-result","tool_call_id":"t1","result":"{\"status\":\"completed\"}"}]}]}"#
        )))
        #expect(card.label == "Waited for claude ACP agent")
        guard case .stack(let sections)? = card.body else {
            Issue.record("expected a stacked body")
            return
        }
        #expect(sections.count == 3)
        #expect(sections[0] == .markdown("Reading the file"))
        guard case .cards(let cards) = sections[1], cards.count == 1 else {
            Issue.record("expected one nested card")
            return
        }
        #expect(cards[0].label == "Read main.go")
        #expect(cards[0].status == .completed)
        #expect(sections[2] == .text(
            "The root agent sees the final text reply, not the full transcript.",
            isError: false
        ))
    }

    @Test("A running ACP wait with no transcript shows the waiting state")
    func acpWaitEmptyRunning() throws {
        let card = try #require(presentTool(tool(
            ACPToolName.waitAgent,
            args: #"{"harness_id":"claude"}"#,
            status: .running
        )))
        #expect(card.body == .text("Waiting for agent activity...", isError: false))
    }

    @Test("A finished ACP wait with no transcript shows the empty state")
    func acpWaitEmptyCompleted() throws {
        let card = try #require(presentTool(tool(
            ACPToolName.waitAgent,
            args: #"{"harness_id":"claude"}"#
        )))
        guard case .stack(let sections)? = card.body, sections.count == 2 else {
            Issue.record("expected the empty state and the transcript note")
            return
        }
        #expect(sections[0] == .text("No agent activity returned.", isError: false))
        #expect(sections[1] == .text(
            "The root agent sees the final text reply, not the full transcript.",
            isError: false
        ))
    }

    @Test("A timed out ACP wait notes that the agent is still running")
    func acpWaitTimedOut() throws {
        let card = try #require(presentTool(tool(
            ACPToolName.waitAgent,
            args: #"{"harness_id":"claude"}"#,
            result: #"{"timed_out":true}"#
        )))
        guard case .stack(let sections)? = card.body else {
            Issue.record("expected a stacked body")
            return
        }
        #expect(sections.contains(.text(
            "Wait timed out. The agent is still running.",
            isError: false
        )))
    }

    @Test("An ACP wait with a flat output falls back to it")
    func acpWaitFlatOutput() throws {
        let card = try #require(presentTool(tool(
            ACPToolName.waitAgent,
            args: #"{"harness_id":"claude"}"#,
            result: #"{"output":"Done."}"#
        )))
        guard case .stack(let sections)? = card.body, sections.count == 2 else {
            Issue.record("expected the flat output and the transcript note")
            return
        }
        #expect(sections[0] == .markdown("Done."))
        #expect(sections[1] == .text(
            "The root agent sees the final text reply, not the full transcript.",
            isError: false
        ))
    }

    // MARK: ACP session labels (`ACPContext.tsx`, `ACPTool.test.tsx:156-260`)

    private static let spawnArgs = #"{"agent":{"harness_id":"claude-code","config":{"model":"sonnet"}},"working_directory":"/home/coder/project","prompt":"Find why the unit tests are failing."}"#
    private static let session = #"{"session_id":"native/id?x=1 &雪","harness_id":"claude-code","harness_display_name":"Claude Code","status":"running"}"#
    private static let sessionArgs = #"{"harness_id":"claude-code","session_id":"native/id?x=1 &雪","working_directory":"/home/coder/project"}"#

    private static func sessionKey(_ args: String, _ result: String? = nil) -> ACPSessionKey? {
        ACPSessionKey(args: json(args), result: result.map(json))
    }

    @Test("Follow-up messages keep the spawn prompt as the session title")
    func acpSessionFollowUpKeepsPrompt() throws {
        let sessions = buildACPSessionDescriptors([
            tool(ACPToolName.spawnAgent, args: Self.spawnArgs, result: Self.session),
            tool(
                ACPToolName.messageAgent,
                args: #"{"harness_id":"claude-code","session_id":"native/id?x=1 &雪","working_directory":"/home/coder/project","message":"A new task"}"#,
                result: Self.sessionArgs
            ),
        ])
        let key = try #require(Self.sessionKey(Self.sessionArgs))
        #expect(sessions[key] == ACPSessionDescriptor(
            displayName: "Claude Code",
            prompt: "Find why the unit tests are failing."
        ))
    }

    @Test("Follow-up results name the session when the spawn is not loaded")
    func acpSessionWithoutSpawn() throws {
        let sessions = buildACPSessionDescriptors([
            tool(
                ACPToolName.messageAgent,
                args: #"{"harness_id":"claude-code","session_id":"native/id?x=1 &雪","working_directory":"/home/coder/project","message":"Check tests"}"#,
                result: #"{"harness_id":"claude-code","session_id":"native/id?x=1 &雪","working_directory":"/home/coder/project","harness_display_name":"Claude Code","status":"running"}"#
            ),
            tool(ACPToolName.waitAgent, args: Self.sessionArgs, result: #"{"messages":[]}"#, status: .running),
        ])
        let key = try #require(Self.sessionKey(Self.sessionArgs))
        #expect(sessions[key] == ACPSessionDescriptor(displayName: "Claude Code", prompt: ""))
    }

    @Test("Matching native session IDs in other harnesses and directories stay apart")
    func acpSessionKeysDistinct() throws {
        let variants: [(args: String, result: String, name: String, prompt: String)] = [
            (Self.spawnArgs, Self.session, "Claude Code", "Find why the unit tests are failing."),
            (
                #"{"agent":{"harness_id":"codex"},"working_directory":"/home/coder/project","prompt":"Codex task"}"#,
                #"{"session_id":"native/id?x=1 &雪","harness_id":"codex","harness_display_name":"Codex","status":"running"}"#,
                "Codex",
                "Codex task"
            ),
            (
                #"{"agent":{"harness_id":"claude-code","config":{"model":"sonnet"}},"working_directory":"/other","prompt":"Other directory"}"#,
                Self.session,
                "Claude Code",
                "Other directory"
            ),
        ]
        let sessions = buildACPSessionDescriptors(variants.map {
            tool(ACPToolName.spawnAgent, args: $0.args, result: $0.result)
        })
        #expect(sessions.count == 3)
        for variant in variants {
            let key = try #require(Self.sessionKey(variant.args, variant.result))
            #expect(sessions[key] == ACPSessionDescriptor(displayName: variant.name, prompt: variant.prompt))
        }
        #expect(
            Self.sessionKey(#"{"harness_id":"a","working_directory":"/b:c","session_id":"d"}"#)
                != Self.sessionKey(#"{"harness_id":"a","working_directory":"/b","session_id":"c:d"}"#)
        )
        #expect(Self.sessionKey(#"{"session_id":"native/id?x=1 &雪"}"#) == nil)
    }

    @Test("Later ACP calls show the session's display name and spawn prompt")
    func acpSessionLabelsOnFollowUps() throws {
        var context = ToolPresentationContext()
        context.acpSessions = buildACPSessionDescriptors([
            tool(ACPToolName.spawnAgent, args: Self.spawnArgs, result: Self.session),
        ])
        let waiting = try #require(presentTool(
            tool(ACPToolName.waitAgent, args: Self.sessionArgs, result: #"{"messages":[]}"#, status: .running),
            context: context
        ))
        #expect(waiting.label == "Waiting for Claude Code Find why the unit tests are failing.")

        let messaged = try #require(presentTool(
            tool(
                ACPToolName.messageAgent,
                args: #"{"harness_id":"claude-code","session_id":"native/id?x=1 &雪","working_directory":"/home/coder/project","message":"Also run lint"}"#
            ),
            context: context
        ))
        #expect(messaged.label == "Messaged Claude Code Find why the unit tests are failing.")
        #expect(messaged.body == .markdown("Also run lint"))

        let unknown = try #require(presentTool(
            tool(ACPToolName.waitAgent, args: Self.sessionArgs, status: .running)
        ))
        #expect(unknown.label == "Waiting for claude-code ACP agent")
    }
}
