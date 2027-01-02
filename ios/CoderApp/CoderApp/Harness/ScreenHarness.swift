#if DEBUG
import CoderAuth
import CoderModels
import CoderNotifications
import ConversationFeature
import DesignKit
import OnboardingFeature
import SettingsFeature
import SwiftUI

/// Debug-only design screen harness. `-CoderScreen <id>` renders one screen
/// from `handoff/design/screens.json` with bundled fixture data and no network
/// access, so it can be compared with the design render.
enum ScreenHarness {
    /// The value of `-CoderScreen`, read from the launch arguments.
    static var requestedScreen: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-CoderScreen"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// One harness screen: the ids it answers to and how it is built.
    struct Route {
        let ids: [String]
        let make: @MainActor (String) -> AnyView?
    }

    /// Every harness screen: the ids in `handoff/design/screens.json` and
    /// the debug-only ones. This is the only list of ids.
    @MainActor static let routes: [Route] = [
        Route(ids: ["Onboarding-Welcome"]) { _ in
            AnyView(NavigationStack { WelcomeView(animation: StartAnimation(plays: false), onConnect: {}, onTryDemo: {}) })
        },
        Route(ids: ["Debug-StartAnimation"]) { _ in
            AnyView(NavigationStack { WelcomeView(animation: StartAnimation(plays: true), onConnect: {}, onTryDemo: {}) })
        },
        Route(ids: ["Debug-Demo"]) { _ in AnyView(HarnessDemo()) },
        Route(ids: ["Debug-BottomBar"]) { _ in AnyView(BottomBarHarness()) },
        Route(ids: ["Onboarding-URL", "DuoClosed-URL"]) { _ in
            AnyView(ConnectSheetHarness { ConnectView(model: HarnessFixtures.connectModel(.editing)) })
        },
        Route(ids: ["Debug-ConnectChecking"]) { _ in
            AnyView(ConnectSheetHarness { ConnectView(model: HarnessFixtures.connectModel(.checking)) })
        },
        Route(ids: ["Debug-ConnectRecents"]) { _ in
            AnyView(NavigationStack { ConnectView(model: HarnessFixtures.recentsModel()) })
        },
        Route(ids: ["Onboarding-Error"]) { _ in
            AnyView(ConnectSheetHarness { ConnectView(model: HarnessFixtures.errorModel()) })
        },
        Route(ids: ["Onboarding-Found", "Onboarding-SignInError", "Onboarding-Authorize"]) { id in
            AnyView(ConnectSheetHarness {
                ConnectView(
                    model: HarnessFixtures.connectModel(.found), report: HarnessFixtures.foundReport(),
                    isSigningIn: id == "Onboarding-Authorize",
                    signInError: id == "Onboarding-SignInError" ? SignInFailureMessage.message(for: .denied, host: "coder.example.com") : nil,
                    onUseToken: {}
                )
            })
        },
        Route(ids: ["Debug-Token", "Debug-Token-Error"]) { id in
            AnyView(PushedHarness {
                SessionTokenView(
                    host: "coder.example.com",
                    pageURL: URL(string: "https://coder.example.com/cli-auth")!,
                    isSigningIn: false,
                    errorMessage: id == "Debug-Token-Error" ? "coder.example.com did not accept this token. It may have expired. Copy a new one and try again." : nil,
                    onSignIn: { _ in false },
                    onBack: {}
                )
            })
        },
        Route(ids: ["Debug-OAuthDisabled"]) { _ in
            AnyView(ConnectSheetHarness { ConnectView(model: HarnessFixtures.oauthDisabledModel(), onUseToken: {}) })
        },
        Route(ids: ["Onboarding-Ready", "Debug-Ready-TouchID"]) { id in
            AnyView(PushedHarness {
                ReadyView(
                    identity: HarnessFixtures.identity,
                    unlockMethod: .biometry(id == "Debug-Ready-TouchID" ? .touchID : .faceID),
                    requireBiometry: .constant(true),
                    notifications: .constant(NotificationSettings(questions: true, finishedTurns: true)),
                    onContinue: {},
                    onNotNow: {}
                )
            })
        },
        Route(ids: ["Agents-Chats", "DuoClosed-Chats"]) { _ in
            AnyView(HarnessAgents())
        },
        Route(ids: ["Debug-Agents-UsageBoth"]) { _ in
            AnyView(HarnessAgents(usage: UsageHarness.model(
                spendMicros: 18_420_000, quota: WorkspaceQuota(creditsConsumed: 112, budget: 120)
            )))
        },
        Route(ids: ["Debug-AgentsPaging"]) { _ in
            AnyView(HarnessAgents(paging: true))
        },
        Route(ids: ["Debug-AgentsUnreadFiled"]) { _ in
            AnyView(HarnessAgents(unreadFiled: true))
        },
        Route(ids: ["Agents-ChatsFilter"]) { _ in
            AnyView(HarnessAgents(presentsFilter: true))
        },
        Route(ids: ["Debug-AgentsLoading"]) { _ in
            AnyView(HarnessAgents(loads: false))
        },
        Route(ids: ["Debug-AgentsOffline"]) { _ in
            AnyView(HarnessAgents(connected: false))
        },
        Route(ids: ["Debug-AgentsSearch"]) { _ in
            AnyView(HarnessAgents(presentsSearch: true))
        },
        Route(ids: ["Debug-AgentsSearchLoading"]) { _ in
            AnyView(HarnessAgents(presentsSearch: true, searchLoads: false))
        },
        Route(ids: ["Debug-AgentsOfflineLoading"]) { _ in
            AnyView(HarnessAgents(connected: false, loads: false))
        },
        Route(ids: ["Agents-ChatActions"]) { _ in
            AnyView(HarnessAgents(presentsMenu: true))
        },
        Route(ids: ["Agents-NewChat"]) { _ in
            AnyView(HarnessNewChat())
        },
        Route(ids: ["Debug-NewChatOrganizations"]) { _ in
            AnyView(HarnessNewChat(access: .multiple).remoteIconStore(IconPickerHarness.store))
        },
        Route(ids: ["Debug-NewChatControls"]) { _ in
            let catalog = ConversationHarness.modelCatalog(now: Date(), modelName: HarnessDictationEngine.longModelName)
            let model = NewChatHarness.model(prompt: "Fix the flaky test and verify the result.", models: catalog, startsWithMCPs: false)
            model.selectProject(nil)
            return AnyView(HarnessNewChat(model: model).remoteIconStore(IconPickerHarness.store))
        },
        Route(ids: ["NewChat-Workspace"]) { _ in
            AnyView(HarnessNewChat(attachesWorkspace: true))
        },
        Route(ids: ["NewChat-SlashMenu"]) { _ in
            AnyView(HarnessNewChat(prompt: "/"))
        },
        Route(ids: ["NewChat-SlashMenuQuery"]) { _ in
            AnyView(HarnessNewChat(prompt: "Before the release /dep"))
        },
        Route(ids: ["NewChat-ProjectActions"]) { _ in
            AnyView(HarnessNewChat(inProject: true))
        },
        Route(ids: ["NewChat-PickedProjectActions"]) { _ in
            AnyView(HarnessNewChat(projectActions: true))
        },
        Route(ids: ["Debug-NewChat-Denied"]) { _ in
            AnyView(HarnessNewChat(prompt: "", access: .none))
        },
        Route(ids: ["Debug-NewChat-DeniedProject"]) { _ in
            AnyView(HarnessNewChat(prompt: "", inProject: true, access: .otherOrganization))
        },
        Route(ids: ["Debug-NewChat-DeniedProjectUnknown"]) { _ in
            AnyView(HarnessNewChat(prompt: "", inProject: true, access: .unlistedOrganization))
        },
        Route(ids: ["Debug-NewChat-BuildLoading"]) { _ in
            AnyView(HarnessNewChat(debug: .loading))
        },
        Route(ids: ["Debug-NewChat-BuildReady"]) { _ in
            AnyView(HarnessNewChat(debug: .ready))
        },
        Route(ids: ["Debug-NewChat-BuildNotFailed"]) { _ in
            AnyView(HarnessNewChat(debug: .notFailed))
        },
        Route(ids: ["Debug-NewChat-BuildLoadFailed"]) { _ in
            AnyView(HarnessNewChat(debug: .loadFailed))
        },
        Route(ids: ["Debug-NewChat-PromptLink"]) { _ in
            AnyView(HarnessNewChat(link: NewChatHarness.linkPrompt))
        },
        Route(ids: ["Debug-NewChat-PromptLinkInvisible"]) { _ in
            AnyView(HarnessNewChat(link: NewChatHarness.linkPromptInvisible))
        },
        Route(ids: ["Debug-NewChat-PromptLinkLong"]) { _ in
            AnyView(HarnessNewChat(link: NewChatHarness.linkPromptLong))
        },
        Route(ids: ["Debug-NewChat-PromptLinkEdited"]) { _ in
            AnyView(HarnessNewChat(link: NewChatHarness.linkPrompt, edit: " Skip drafts."))
        },
        Route(ids: ["Debug-NewChat-InvisibleTyped"]) { _ in
            AnyView(HarnessNewChat(prompt: "Fix the flaky provisioner test\u{200B} and add a regression test."))
        },
        Route(ids: ["Composer-ProjectActions"]) { _ in
            AnyView(HarnessConversation(
                model: ConversationHarness.model(queued: false, idle: true, inProject: true),
                composer: { ConversationHarness.projectActionsComposer(for: $0) }
            ))
        },
        Route(ids: ["Agents-Conversation", "DuoClosed-Conversation"]) { _ in
            AnyView(HarnessConversation())
        },
        Route(ids: ["Debug-StreamStopped"]) { _ in
            AnyView(HarnessConversation(model: ConversationHarness.model(queued: false, idle: true, undecodableStream: true)))
        },
        Route(ids: ["Debug-ContextChanged"]) { _ in
            ConversationHarness.contextScreen(["dirty": true])
        },
        Route(ids: ["Debug-ContextChangedLongModel"]) { _ in
            ConversationHarness.contextScreen(["dirty": true], modelName: "GLM-5.3 Flash (256K)")
        },
        Route(ids: ["Debug-ContextResources"]) { _ in
            ConversationHarness.contextScreen(["dirty": false, "resources": ConversationHarness.contextResources])
        },
        Route(ids: ["Debug-ContextIdle"]) { _ in
            ConversationHarness.contextScreen(["dirty": false, "resources": ConversationHarness.contextResources], inProject: true, idle: true)
        },
        Route(ids: ["Debug-ContextRunning"]) { _ in
            ConversationHarness.contextScreen(["dirty": false, "resources": ConversationHarness.contextResources], inProject: true)
        },
        Route(ids: ["Debug-ContextReadOnly"]) { _ in
            ConversationHarness.contextScreen(
                ["dirty": false, "resources": ConversationHarness.contextResources], inProject: true,
                chatExtra: ["owner_id": "6f1c2a0e-0000-4000-8000-000000000002", "owner_name": "Jordan Lee"]
            )
        },
        Route(ids: ["Debug-ContextResourcesIssuesOnly"]) { _ in
            ConversationHarness.contextScreen(["dirty": false, "resources": ConversationHarness.contextResourceFailures])
        },
        Route(ids: ["Debug-ContextLongModel"]) { _ in
            ConversationHarness.contextScreen(["dirty": false], modelName: "GLM-5.3 Flash (256K)")
        },
        Route(ids: ["Debug-ContextCompaction"]) { _ in
            ConversationHarness.contextScreen(["dirty": false], compactionThresholds: ConversationHarness.userCompactionThreshold(40), idle: true)
        },
        Route(ids: ["Debug-ContextCompactionOff"]) { _ in
            ConversationHarness.contextScreen(["dirty": false], compactionThresholds: ConversationHarness.userCompactionThreshold(100), idle: true)
        },
        Route(ids: ["Debug-ContextCompactionOrg"]) { _ in
            ConversationHarness.compactionOverrideScreen()
        },
        Route(ids: ["Debug-ContextEstimated"]) { _ in
            ConversationHarness.contextScreen(["dirty": false], estimated: true)
        },
        Route(ids: ["Debug-ContextError"]) { _ in
            ConversationHarness.contextScreen([
                "dirty": true,
                "error": "failed to read workspace context: dial tcp 10.0.4.17:4113: connect: connection refused; agent 7d2c reported "
                    + "an error while listing instruction files under /home/coder/coder: open /home/coder/coder/.agents/skills: "
                    + "permission denied (retried 3 times over 45s before giving up)",
            ])
        },
        Route(ids: ["Voice-Recording"]) { _ in
            AnyView(HarnessConversation(composer: { HarnessDictationEngine.recording(.phrase("Also add a changelog entry for the"), in: $0) }))
        },
        Route(ids: ["Regular-VoiceMode"]) { _ in
            AnyView(HarnessRegular(variant: .chats, voice: .speaking))
        },
        Route(ids: ["Debug-VoiceLoop"]) { _ in
            AnyView(VoiceLoopHarness.screen())
        },
        Route(ids: ["Voice-ModeListening"]) { _ in
            AnyView(VoiceModeHarness.screen(.listening))
        },
        Route(ids: ["Voice-ModeWorking"]) { _ in
            AnyView(VoiceModeHarness.screen(.working))
        },
        Route(ids: ["Voice-ModeSpeaking"]) { _ in
            AnyView(VoiceModeHarness.screen(.speaking))
        },
        Route(ids: ["Voice-ModeQuestion"]) { _ in
            AnyView(VoiceModeHarness.screen(.question))
        },
        Route(ids: ["Debug-VoiceModeFailures"]) { _ in
            AnyView(VoiceModeHarness.screen(.failures))
        },
        Route(ids: ["Composer-LongModel"]) { _ in
            AnyView(HarnessConversation(composer: { ConversationHarness.composer(for: $0, modelName: HarnessDictationEngine.longModelName) }))
        },
        Route(ids: ["Composer-MCP"]) { _ in
            // The D92 case: Opus 5.5 at Xhigh with GitHub and Coder Docs
            // on; `-CoderLongModel` takes the long name instead.
            AnyView(HarnessConversation(
                model: ConversationHarness.model(chatExtra: [
                    "last_reasoning_effort": "xhigh",
                    "mcp_server_ids": ["6f1c2a0e-0000-4000-8000-0000000001c0", "6f1c2a0e-0000-4000-8000-0000000001c2"],
                ]),
                composer: {
                    let isLong = ProcessInfo.processInfo.arguments.contains("-CoderLongModel")
                    return ConversationHarness.composer(for: $0, modelName: isLong ? HarnessDictationEngine.longModelName : "Opus 5.5")
                }
            ).remoteIconStore(IconPickerHarness.store))
        },
        Route(ids: ["Debug-ToolMCPIcons"]) { _ in
            AnyView(HarnessConversation(model: ToolMediaHarness.mcpToolsModel()).remoteIconStore(IconPickerHarness.store))
        },
        Route(ids: ["Composer-SlashMenu"]) { _ in
            AnyView(HarnessConversation(composer: { ConversationHarness.slashComposer(for: $0, text: "/") }))
        },
        Route(ids: ["Conversation-SkillMessage"]) { _ in
            AnyView(HarnessConversation(model: ConversationHarness.model(skills: true)))
        },
        Route(ids: ["Composer-SlashMenuIdle"]) { _ in
            AnyView(HarnessConversation(
                model: ConversationHarness.model(queued: false, idle: true),
                composer: { ConversationHarness.slashComposer(for: $0, text: "/") }
            ))
        },
        Route(ids: ["Composer-SlashMenuQuery"]) { _ in
            AnyView(HarnessConversation(composer: { ConversationHarness.slashComposer(for: $0, text: "/dep") }))
        },
        Route(ids: ["Composer-LongModelRecording"]) { _ in
            AnyView(HarnessConversation(composer: {
                HarnessDictationEngine.recording(.phrase("Also add a changelog entry"), in: $0, modelName: HarnessDictationEngine.longModelName)
            }))
        },
        Route(ids: ["Voice-Denied"]) { _ in
            AnyView(HarnessConversation(composer: { HarnessDictationEngine.recording(.denied, in: $0) }))
        },
        Route(ids: ["Agents-PanelGit"]) { _ in
            AnyView(HarnessPanelConversation(variant: .gitSheet))
        },
        Route(ids: ["Debug-PanelGitDiffError"]) { _ in
            AnyView(HarnessPanelConversation(variant: .gitDiffError))
        },
        Route(ids: ["Agents-PanelTerminal"]) { _ in
            AnyView(HarnessPanelConversation(variant: .terminalSheet))
        },
        Route(ids: ["Debug-PanelTerminalExited0", "Debug-PanelTerminalExited1", "Debug-PanelTerminalExitedUnknown"]) { id in
            let reasons = ["Debug-PanelTerminalExited0": "0", "Debug-PanelTerminalExited1": "1", "Debug-PanelTerminalExitedUnknown": ""]
            return AnyView(HarnessPanelConversation(variant: .terminalExited(reason: reasons[id] ?? "")))
        },
        Route(ids: ["Debug-PanelTerminalDisconnected", "Debug-PanelTerminalStartError", "Debug-PanelTerminalStarting", "Debug-PanelTerminalLoaded"]) { id in
            let alerts: [String: HarnessPanelConversation.TerminalAlertFixture] = [
                "Debug-PanelTerminalDisconnected": .disconnected, "Debug-PanelTerminalStartError": .startError,
                "Debug-PanelTerminalStarting": .starting, "Debug-PanelTerminalLoaded": .loaded,
            ]
            return AnyView(HarnessPanelConversation(variant: .terminalAlert(alerts[id] ?? .starting)))
        },
        Route(ids: ["Agents-Diff"]) { _ in
            AnyView(HarnessPanelConversation(variant: .diffSheet))
        },
        Route(ids: ["Debug-DiffEdge"]) { _ in
            AnyView(HarnessPanelConversation(variant: .diffEdge))
        },
        Route(ids: ["Debug-PanelSummary"]) { _ in
            AnyView(HarnessPanelConversation(variant: .summarySheet))
        },
        Route(ids: ["Debug-WorkspaceMenu"]) { _ in
            AnyView(HarnessPanelConversation(variant: .workspaceMenu))
        },
        Route(ids: ["Debug-WorkspaceMenuLong"]) { _ in
            AnyView(HarnessPanelConversation(variant: .workspaceMenuLong))
        },
        Route(ids: ["Debug-PanelSummaryAttachments"]) { _ in
            AnyView(HarnessPanelConversation(variant: .summaryAttachments))
        },
        Route(ids: ["DuoOpen-Onboarding"]) { _ in
            AnyView(OnboardingSplitView(animation: StartAnimation(plays: false), onTryDemo: {}) {
                NavigationStack {
                    ConnectView(model: HarnessFixtures.connectModel(.found), report: HarnessFixtures.foundReport(), onUseToken: {})
                }
            })
        },
        Route(ids: ["DuoOpen-Chats"]) { _ in
            AnyView(HarnessRegular(variant: .chats))
        },
        Route(ids: ["Debug-RegularAgentsOffline"]) { _ in
            AnyView(HarnessRegular(variant: .chats, agents: AgentsHarness.model(connected: false)))
        },
        Route(ids: ["Debug-RegularAgentsOfflineLoading"]) { _ in
            AnyView(HarnessRegular(variant: .chats, agents: AgentsHarness.model(connected: false, loads: false)))
        },
        Route(ids: ["Debug-AISpend"]) { _ in
            AnyView(HarnessRegular(variant: .chats, usage: UsageHarness.model(spendMicros: 12_400_000, limitMicros: 50_000_000)))
        },
        Route(ids: ["Debug-AISpendWarning"]) { _ in
            AnyView(HarnessRegular(variant: .chats, usage: UsageHarness.model(spendMicros: 45_000_000, limitMicros: 50_000_000)))
        },
        Route(ids: ["Debug-AISpendExceeded"]) { _ in
            AnyView(HarnessRegular(variant: .chats, usage: UsageHarness.model(spendMicros: 52_100_000, limitMicros: 50_000_000)))
        },
        Route(ids: ["Debug-UsageQuota"]) { _ in
            AnyView(HarnessRegular(variant: .chats, usage: UsageHarness.model(quota: WorkspaceQuota(creditsConsumed: 12, budget: 20))))
        },
        Route(ids: ["Debug-UsageQuotaWarning"]) { _ in
            AnyView(HarnessRegular(variant: .chats, usage: UsageHarness.model(quota: WorkspaceQuota(creditsConsumed: 18, budget: 20))))
        },
        Route(ids: ["Debug-AISpendOrganizations"]) { _ in
            AnyView(HarnessRegular(variant: .chats, usage: UsageHarness.model(
                spendMicros: 0, quota: WorkspaceQuota(creditsConsumed: 24, budget: 120), organizations: .multiple
            )))
        },
        Route(ids: ["Debug-AISpendRefreshFails"]) { _ in
            AnyView(HarnessRegular(variant: .chats, usage: UsageHarness.model(spendMicros: 12_400_000, refreshFails: true)))
        },
        Route(ids: ["Debug-UsageBoth"]) { _ in
            AnyView(HarnessRegular(variant: .chats, usage: UsageHarness.model(
                spendMicros: 12_400_000, quota: WorkspaceQuota(creditsConsumed: 12, budget: 20)
            )))
        },
        Route(ids: ["Debug-RegularLongChat"]) { _ in
            AnyView(HarnessRegular(variant: .chats, conversation: LongConversationHarness.regularPerfModel()))
        },
        Route(ids: ["Debug-StreamPerf"]) { _ in
            AnyView(HarnessRegular(variant: .chats, conversation: StreamPerfHarness.model()))
        },
        Route(ids: ["Debug-ListPerf"]) { _ in AnyView(HarnessListPerf()) },
        Route(ids: ["Debug-GitPerf"]) { _ in AnyView(HarnessGitPerf()) },
        Route(ids: ["Debug-WorkspaceDetailPerf"]) { _ in AnyView(HarnessWorkspaceDetailPerf()) },
        Route(ids: ["Debug-ToolImagePerf"]) { _ in AnyView(HarnessToolImagePerf()) },
        Route(ids: ["Debug-ComposerTypingPerf"]) { _ in AnyView(HarnessComposerTypingPerf()) },
        Route(ids: ["Debug-Spinners"]) { _ in AnyView(HarnessSpinners()) },
        Route(ids: ["DuoOpen-Panel"]) { _ in
            AnyView(HarnessRegular(variant: .panel))
        },
        Route(ids: ["DuoOpen-Project"]) { _ in
            AnyView(HarnessRegular(variant: .project))
        },
        Route(ids: ["DuoOpen-Workspaces"]) { _ in
            AnyView(HarnessRegular(variant: .workspaces))
        },
        Route(ids: ["DuoOpen-AgentLogs"]) { _ in
            AnyView(HarnessRegular(variant: .workspaces, startupLogs: HarnessStartupLogs()))
        },
        Route(ids: ["Regular-Settings"]) { _ in
            AnyView(HarnessRegular(variant: .settings))
        },
        Route(ids: ["DuoOpen-SettingsUsage"]) { _ in
            AnyView(HarnessRegular(
                variant: .settings,
                usage: UsageHarness.model(spendMicros: 0, quota: WorkspaceQuota(creditsConsumed: 24, budget: 120), organizations: .multiple),
                settingsRoute: .usage
            ))
        },
        Route(ids: ["DuoOpen-SettingsSkills"]) { _ in
            AnyView(HarnessRegular(variant: .settings, settingsRoute: .agents(.skills)))
        },
        Route(ids: ["Agents-NeedsInput", "Agents-NeedsInput-Streaming"]) { id in
            AnyView(NeedsInputHarness.view(streaming: id == "Agents-NeedsInput-Streaming"))
        },
        Route(ids: ["Agents-Conversation-Receipts"]) { _ in
            AnyView(HarnessConversation(model: ConversationHarness.receipts()))
        },
        Route(ids: ["Debug-StepRows"]) { _ in
            AnyView(HarnessConversation(model: ConversationHarness.stepRows()))
        },
        Route(ids: [
            "Debug-Block-Finished", "Debug-Block-Two", "Debug-Block-One",
            "Debug-Block-Long", "Debug-Block-None", "Debug-Block-Ends",
        ]) { id in
            ConversationHarness.workingBlock(id).map { AnyView(HarnessConversation(model: $0)) }
        },
        Route(ids: ["Debug-WorkingPeek"]) { _ in
            AnyView(HarnessConversation(model: ConversationHarness.workingPeek()))
        },
        Route(ids: ["Agents-Conversation-Steps"]) { _ in
            // `-CoderIdle`: the same chat with its turn finished.
            let idle = ProcessInfo.processInfo.arguments.contains("-CoderIdle")
            return AnyView(HarnessConversation(model: ConversationHarness.model(queued: !idle, idle: idle)))
        },
        Route(ids: ["Debug-QuestionBesideCalls"]) { _ in
            AnyView(NeedsInputHarness.view(besideCalls: true))
        },
        Route(ids: ["Debug-QuestionsGathered"]) { _ in
            AnyView(NeedsInputHarness.view(asksAgain: true))
        },
        Route(ids: ["Agents-NeedsInput-Steps"]) { _ in
            AnyView(NeedsInputHarness.view(expandsSteps: true))
        },
        Route(ids: ["Workspaces-List", "DuoClosed-Workspaces"]) { _ in
            AnyView(HarnessWorkspaces(variant: .list))
        },
        Route(ids: ["Workspaces-Select-Entry"]) { _ in AnyView(HarnessWorkspaces(variant: .list, batch: HarnessBatch(scenario: .entry))) },
        Route(ids: ["Workspaces-Select-Menu"]) { _ in AnyView(HarnessWorkspaces(variant: .actions, batch: HarnessBatch(scenario: .entry))) },
        Route(ids: ["Workspaces-Select"]) { _ in AnyView(HarnessWorkspaces(variant: .list, batch: HarnessBatch(scenario: .select))) },
        Route(ids: ["Workspaces-Select-All"]) { _ in AnyView(HarnessWorkspaces(variant: .list, batch: HarnessBatch(scenario: .selectAll))) },
        Route(ids: ["Workspaces-Select-Delete"]) { _ in AnyView(HarnessWorkspaces(variant: .list, batch: HarnessBatch(scenario: .deleteReview))) },
        Route(ids: ["Workspaces-Select-DeleteResources"]) { _ in AnyView(HarnessWorkspaces(variant: .list, batch: HarnessBatch(scenario: .deleteResources))) },
        Route(ids: ["DuoOpen-Workspaces-Select-DeleteResources"]) { _ in AnyView(HarnessRegular(variant: .workspaces, batch: HarnessBatch(scenario: .deleteResources))) },
        Route(ids: ["Workspaces-Select-DeleteRetry"]) { _ in AnyView(HarnessWorkspaces(variant: .list, batch: HarnessBatch(scenario: .deleteRetry))) },
        Route(ids: ["Workspaces-Select-DeleteCancel"]) { _ in AnyView(HarnessWorkspaces(variant: .list, batch: HarnessBatch(scenario: .deleteCancel))) },
        Route(ids: ["DuoOpen-Workspaces-Select-Delete"]) { _ in AnyView(HarnessRegular(variant: .workspaces, batch: HarnessBatch(scenario: .deleteReview))) },
        Route(ids: ["Workspaces-Select-StopConfirm"]) { _ in AnyView(HarnessWorkspaces(variant: .list, batch: HarnessBatch(scenario: .stopConfirm))) },
        Route(ids: ["Workspaces-Select-UpdateReview"]) { _ in AnyView(HarnessWorkspaces(variant: .list, batch: HarnessBatch(scenario: .updateReview))) },
        Route(ids: ["Workspaces-Select-UpdateAck"]) { _ in AnyView(HarnessWorkspaces(variant: .list, batch: HarnessBatch(scenario: .updateRunningAck))) },
        Route(ids: ["Workspaces-Select-UpToDate"]) { _ in AnyView(HarnessWorkspaces(variant: .list, batch: HarnessBatch(scenario: .upToDate))) },
        Route(ids: ["Workspaces-Select-Running"]) { _ in AnyView(HarnessWorkspaces(variant: .list, batch: HarnessBatch(scenario: .running))) },
        Route(ids: ["Workspaces-Select-Partial"]) { _ in AnyView(HarnessWorkspaces(variant: .list, batch: HarnessBatch(scenario: .partial))) },
        Route(ids: ["DuoOpen-Workspaces-Select-Entry"]) { _ in AnyView(HarnessRegular(variant: .workspaces, batch: HarnessBatch(scenario: .entry))) },
        Route(ids: ["DuoOpen-Workspaces-Select-All"]) { _ in AnyView(HarnessRegular(variant: .workspaces, batch: HarnessBatch(scenario: .selectAll))) },
        Route(ids: ["DuoOpen-Workspaces-Select-Running"]) { _ in AnyView(HarnessRegular(variant: .workspaces, batch: HarnessBatch(scenario: .running))) },
        Route(ids: ["DuoOpen-Workspaces-Select-Partial"]) { _ in AnyView(HarnessRegular(variant: .workspaces, batch: HarnessBatch(scenario: .partial))) },
        Route(ids: ["Workspaces-Filter"]) { _ in
            AnyView(HarnessWorkspaces(variant: .filter))
        },
        Route(ids: ["Workspaces-Actions"]) { _ in
            AnyView(HarnessWorkspaces(variant: .actions))
        },
        Route(ids: ["Workspaces-Detail"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan")))
        },
        Route(ids: ["Workspaces-AgentLogs"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), startupLogs: HarnessStartupLogs()))
        },
        Route(ids: ["Debug-Workspace-AgentLogsSearch"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), startupLogs: HarnessStartupLogs(search: "server")))
        },
        Route(ids: ["Debug-Workspace-AgentLogsFailed"]) { _ in
            AnyView(HarnessWorkspaces(variant: .edited("coder-dev-jordan", edit: HarnessStartupLogs.failing), startupLogs: HarnessStartupLogs(logs: .failing)))
        },
        Route(ids: ["Debug-Workspace-AgentLogsFailedRow"]) { _ in
            AnyView(HarnessWorkspaces(variant: .edited("coder-dev-jordan", edit: HarnessStartupLogs.failing), startupLogs: HarnessStartupLogs(logs: .failing, opens: false)))
        },
        Route(ids: ["Debug-Workspace-AgentLogsStarting"]) { _ in
            AnyView(HarnessWorkspaces(variant: .edited("coder-dev-jordan", edit: HarnessStartupLogs.starting), startupLogs: HarnessStartupLogs(logs: .partial)))
        },
        Route(ids: ["Debug-Workspace-AgentLogsStartingRow"]) { _ in
            AnyView(HarnessWorkspaces(variant: .edited("coder-dev-jordan", edit: HarnessStartupLogs.starting), startupLogs: HarnessStartupLogs(logs: .partial, opens: false)))
        },
        Route(ids: ["Debug-Workspace-AgentLogsEmpty"]) { _ in
            AnyView(HarnessWorkspaces(variant: .edited("coder-dev-jordan", edit: HarnessStartupLogs.starting), startupLogs: HarnessStartupLogs(logs: .none)))
        },
        Route(ids: ["Debug-Workspace-AgentLogsNone"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), startupLogs: HarnessStartupLogs(logs: .none)))
        },
        Route(ids: ["Debug-Workspace-AgentLogsOverflow"]) { _ in
            AnyView(HarnessWorkspaces(variant: .edited("coder-dev-jordan", edit: HarnessStartupLogs.agent { $0.logsOverflowed = true }), startupLogs: HarnessStartupLogs()))
        },
        Route(ids: ["Debug-Workspace-AgentLogsWatchFailed"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), startupLogs: HarnessStartupLogs(logs: .dropped)))
        },
        Route(ids: ["Debug-Workspace-Ephemeral"]) { _ in
            AnyView(HarnessWorkspaces(variant: .start("gpu-sandbox", parameters: [
                PreviewParameter(name: "scratch_disk_gb", displayName: "Scratch disk size", description: "Reset to 50 GB on every start.", ephemeral: true),
                PreviewParameter(name: "debug_logging", ephemeral: true),
                PreviewParameter(name: "region", displayName: "Region", ephemeral: false),
            ])))
        },
        Route(ids: ["Debug-Workspace-EphemeralNone"]) { _ in
            AnyView(HarnessWorkspaces(variant: .start("gpu-sandbox", parameters: [
                PreviewParameter(name: "region", displayName: "Region", ephemeral: false),
            ])))
        },
        Route(ids: ["Debug-Workspace-LongNames"]) { _ in
            AnyView(HarnessWorkspaces(variant: .edited("gpu-sandbox") { workspace in
                workspace.templateDisplayName = "Machine Learning GPU Workstation"
                workspace.organizationName = "Example Corp Research Platform"
            }))
        },
        Route(ids: ["Debug-Workspace-Stopped"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("gpu-sandbox")))
        },
        Route(ids: ["Debug-Workspace-BuildFailed"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("legacy-auth"), debugsBuilds: true))
        },
        Route(ids: ["Debug-Workspace-DeleteOrphan"]) { _ in
            AnyView(HarnessWorkspaces(variant: .deleteRefused("legacy-auth")))
        },
        Route(ids: ["Debug-Workspace-BuildFailedNoDebug"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("legacy-auth")))
        },
        Route(ids: ["Debug-Workspace-BuildFailedLong"]) { _ in
            AnyView(HarnessWorkspaces(variant: .edited("legacy-auth") {
                $0.latestBuild.job.error = "terraform apply: exit status 1\n\nError: creating container \"coder-jordan-legacy-auth\": Error response from daemon: pull access denied for registry.example.com/legacy/auth-service, repository does not exist or may require 'docker login'"
            }, debugsBuilds: true))
        },
        Route(ids: ["Debug-Workspace-BuildFailedLongLog"]) { _ in
            AnyView(HarnessWorkspaces(variant: .edited("legacy-auth") {
                $0.latestBuild.job.error = "terraform plan: exit status 1"
            }, debugsBuilds: true, buildLog: WorkspacesHarness.failedPlanLog(now: .now)))
        },
        Route(ids: ["Debug-Workspace-RunningOutdated"]) { _ in
            AnyView(HarnessWorkspaces(variant: .edited("coder-dev-jordan") { $0.outdated = true }))
        },
        Route(ids: ["Debug-Workspace-Restarting"]) { _ in
            AnyView(HarnessWorkspaces(variant: .restarting("coder-dev-jordan")))
        },
        Route(ids: ["Debug-WorkspaceTerminal"]) { _ in
            AnyView(HarnessWorkspaces(variant: .terminal("coder-dev-jordan")))
        },
        Route(ids: ["Debug-WorkspaceTerminalCopy"]) { _ in
            AnyView(HarnessWorkspaces(variant: .terminal("coder-dev-jordan"), terminal: PanelHarness.copyingTerminal))
        },
        Route(ids: ["Debug-WorkspaceTerminalDisconnected"]) { _ in
            AnyView(HarnessWorkspaces(variant: .terminal("coder-dev-jordan"), terminal: PanelHarness.logged(PanelHarness.droppingTerminal)))
        },
        Route(ids: ["Debug-WorkspaceTerminalStartError", "Debug-WorkspaceTerminalStarting"]) { id in
            let lifecycle: WorkspaceAgentLifecycle = id == "Debug-WorkspaceTerminalStarting" ? .starting : .startError
            return AnyView(HarnessWorkspaces(variant: .terminal("coder-dev-jordan", edit: HarnessStartupLogs.agent { $0.lifecycleState = lifecycle })))
        },
        Route(ids: ["Debug-WorkspaceTerminalExited1"]) { _ in
            AnyView(HarnessWorkspaces(variant: .terminal("coder-dev-jordan"), terminal: PanelHarness.exitingTerminal(reason: "1")))
        },
        Route(ids: ["Debug-WorkspaceSharing"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), sharing: HarnessSharing(fixture: .shared)).remoteIconStore(IconPickerHarness.store))
        },
        Route(ids: ["Debug-WorkspaceSharing-Entry"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), sharing: HarnessSharing(fixture: .shared, opens: false)))
        },
        Route(ids: ["Debug-WorkspaceSharing-Empty"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), sharing: HarnessSharing(fixture: .empty)))
        },
        Route(ids: ["Debug-WorkspaceSharing-Disabled"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), sharing: HarnessSharing(fixture: .disabled)))
        },
        Route(ids: ["Debug-WorkspaceSharing-Error"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), sharing: HarnessSharing(fixture: .settingsError)))
        },
        Route(ids: ["Debug-WorkspaceSharing-ReadOnly"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), sharing: HarnessSharing(fixture: .readOnly)))
        },
        Route(ids: ["Debug-WorkspaceSharing-ReadOnlyEntry"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), sharing: HarnessSharing(fixture: .readOnly, opens: false)))
        },
        Route(ids: ["Debug-WorkspaceSharing-ReadOnlyDisabled"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), sharing: HarnessSharing(fixture: .readOnlyDisabled, opens: false)))
        },
        Route(ids: HarnessSchedule.screenIDs) { id in HarnessSchedule.screen(id) },
        Route(ids: FilesHarness.screenIDs) { id in FilesHarness.screen(id) },
        Route(ids: DefaultScheduleHarness.screenIDs) { id in DefaultScheduleHarness.screen(id) },
        Route(ids: AutomationsHarness.screenIDs) { id in AutomationsHarness.screen(id) },
        Route(ids: ["DuoOpen-WorkspaceSharing"]) { _ in
            AnyView(HarnessRegular(variant: .workspaces, sharing: HarnessSharing(fixture: .shared, opens: false)))
        },
        Route(ids: ["DuoOpen-WorkspaceSharingSheet"]) { _ in
            AnyView(HarnessRegular(variant: .workspaces, sharing: HarnessSharing(fixture: .shared)))
        },
        Route(ids: ["Debug-Ports-Entry"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), ports: HarnessPorts(fixture: .shared, opens: false)))
        },
        Route(ids: ["Debug-Ports"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), ports: HarnessPorts(fixture: .shared)))
        },
        Route(ids: ["Debug-Ports-HTTPS"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), ports: HarnessPorts(fixture: .shared, https: true)))
        },
        Route(ids: ["Debug-Ports-Typed"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), ports: HarnessPorts(fixture: .shared, query: "8081")))
        },
        Route(ids: ["Debug-Ports-Invalid"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), ports: HarnessPorts(fixture: .shared, query: "70000")))
        },
        Route(ids: ["Debug-Ports-Empty"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), ports: HarnessPorts(fixture: .empty)))
        },
        Route(ids: ["Debug-Ports-OwnerMax"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), ports: HarnessPorts(fixture: .ownerMax)))
        },
        Route(ids: ["Debug-Ports-OrgMax"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), ports: HarnessPorts(fixture: .organizationMax)))
        },
        Route(ids: ["Debug-Ports-ReadOnly"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), ports: HarnessPorts(fixture: .readOnly)))
        },
        Route(ids: ["Debug-Ports-Error"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), ports: HarnessPorts(fixture: .changeError)))
        },
        Route(ids: ["DuoOpen-Ports"]) { _ in
            AnyView(HarnessRegular(variant: .workspaces, ports: HarnessPorts(fixture: .shared, opens: false)))
        },
        Route(ids: ["DuoOpen-PortsSheet"]) { _ in
            AnyView(HarnessRegular(variant: .workspaces, ports: HarnessPorts(fixture: .shared)))
        },
        Route(ids: ["Debug-CreateWorkspace-Templates"]) { _ in
            AnyView(HarnessCreateWorkspace(opensForm: false))
        },
        Route(ids: ["Debug-CreateWorkspace"]) { _ in
            AnyView(HarnessCreateWorkspace(opensForm: true))
        },
        Route(ids: ["Debug-BuildHistory-Entry"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), builds: HarnessBuilds(opens: .nothing)))
        },
        Route(ids: ["Debug-BuildHistory"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), builds: HarnessBuilds(opens: .history)))
        },
        Route(ids: ["Debug-BuildHistory-More"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), builds: HarnessBuilds(opens: .more)))
        },
        Route(ids: ["Debug-BuildHistory-Error"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), builds: HarnessBuilds(opens: .more, failingPage: true)))
        },
        Route(ids: ["Debug-BuildHistory-Loading"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), builds: HarnessBuilds(opens: .history, slow: true)))
        },
        Route(ids: ["Debug-Build"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), builds: HarnessBuilds(opens: .build(41))))
        },
        Route(ids: ["Debug-Build-Start"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), builds: HarnessBuilds(opens: .build(40))))
        },
        Route(ids: ["Debug-Build-Failed"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), builds: HarnessBuilds(opens: .build(39))))
        },
        Route(ids: ["Debug-Build-DeleteFailed"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), builds: HarnessBuilds(opens: .build(38))))
        },
        Route(ids: ["Debug-Build-Running"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), builds: HarnessBuilds(opens: .build(42), runningLatest: true)))
        },
        Route(ids: ["Debug-Timeline"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), builds: HarnessBuilds(opens: .timeline)))
        },
        Route(ids: ["Debug-Timeline-Stage"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), builds: HarnessBuilds(opens: .stage)))
        },
        Route(ids: ["Debug-Timeline-Scripts"]) { _ in
            AnyView(HarnessWorkspaces(variant: .edited("coder-dev-jordan", edit: HarnessStartupLogs.failing), builds: HarnessBuilds(opens: .scripts)))
        },
        Route(ids: ["Debug-Notices-Update"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .update)))
        },
        Route(ids: ["Debug-Notices-UpdateLong"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .updateLong)))
        },
        Route(ids: ["Debug-Notices-AutostartDisabled"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .autostartDisabled)))
        },
        Route(ids: ["Debug-Notices-Unhealthy"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .unhealthy)))
        },
        Route(ids: ["Debug-Notices-StartupScript"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .startupScript)))
        },
        Route(ids: ["Debug-Notices-ReadOnly"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .readOnly)))
        },
        Route(ids: ["Debug-Notices-Dormant"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .dormant)))
        },
        Route(ids: ["Debug-Notices-DormantDelete"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .dormantDelete)))
        },
        Route(ids: ["Debug-Notices-Pending"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .pending)))
        },
        Route(ids: ["Debug-Notices-Deprecated"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .deprecated)))
        },
        Route(ids: ["Debug-Notices-All"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .all)))
        },
        Route(ids: ["Debug-Parameters"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .parameters)))
        },
        Route(ids: ["Debug-Parameters-Empty"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .parametersEmpty)))
        },
        Route(ids: ["Debug-Parameters-Error"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .parametersError)))
        },
        Route(ids: ["Debug-Parameters-Loading"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("coder-dev-jordan"), notices: HarnessNotices(fixture: .parametersLoading)))
        },
        Route(ids: ["DuoOpen-Notices"]) { _ in
            AnyView(HarnessRegular(variant: .workspaces, notices: HarnessNotices(fixture: .all)))
        },
        Route(ids: ["DuoOpen-Parameters"]) { _ in
            AnyView(HarnessRegular(variant: .workspaces, notices: HarnessNotices(fixture: .parameters)))
        },
        Route(ids: ["DuoOpen-BuildHistory"]) { _ in
            AnyView(HarnessRegular(variant: .workspaces, builds: HarnessBuilds(opens: .history)))
        },
        Route(ids: ["DuoOpen-Build"]) { _ in
            AnyView(HarnessRegular(variant: .workspaces, builds: HarnessBuilds(opens: .build(39))))
        },
        Route(ids: ["DuoOpen-Timeline-Stage"]) { _ in
            AnyView(HarnessRegular(variant: .workspaces, builds: HarnessBuilds(opens: .stage)))
        },
        Route(ids: ["Workspaces-Build"]) { _ in
            AnyView(HarnessWorkspaces(variant: .detail("docs-preview")))
        },
        Route(ids: ["Agents-Projects"]) { _ in
            AnyView(HarnessProjects(variant: .list))
        },
        Route(ids: ["Agents-Project"]) { _ in
            AnyView(HarnessProjects(variant: .page))
        },
        Route(ids: ["Debug-Project-Automations"]) { _ in
            AnyView(HarnessProjects(variant: .page, offersAutomations: true))
        },
        Route(ids: ["Debug-ProjectWide-Automations"]) { _ in
            AnyView(HarnessRegular(variant: .project, offersAutomations: true))
        },
        // One for each `ProjectsHarness.Search`, as in Debug-Project-Search-results.
        Route(ids: ProjectsHarness.Search.allCases.map { "Debug-Project-Search-\($0.rawValue)" }) { id in
            let search = ProjectsHarness.Search(rawValue: String(id.dropFirst("Debug-Project-Search-".count)))
            return AnyView(HarnessProjects(variant: .page, offersAutomations: true, search: search))
        },
        Route(ids: ProjectsHarness.Search.allCases.map { "Debug-ProjectWide-Search-\($0.rawValue)" }) { id in
            let search = ProjectsHarness.Search(rawValue: String(id.dropFirst("Debug-ProjectWide-Search-".count)))
            return AnyView(HarnessRegular(variant: .project, offersAutomations: true, projectSearch: search))
        },
        Route(ids: ["Agents-Settings"]) { _ in
            AnyView(HarnessSettings())
        },
        Route(ids: ["Debug-Settings-Picture"]) { _ in
            AnyView(HarnessSettings().remoteIconStore(IconPickerHarness.store))
        },
        Route(ids: ["Debug-Settings-TouchID"]) { _ in
            AnyView(HarnessSettings(unlockMethod: .biometry(.touchID)))
        },
        Route(ids: ["Debug-Lock-FaceID", "Debug-Lock-TouchID", "Debug-Lock-Passcode"]) { id in
            let methods: [String: UnlockMethod] = [
                "Debug-Lock-FaceID": .biometry(.faceID),
                "Debug-Lock-TouchID": .biometry(.touchID),
                "Debug-Lock-Passcode": .passcode,
            ]
            return methods[id].map { AnyView(AppLockScreen(method: $0, host: "dev.coder.com", isEvaluating: false, onUnlock: {}, onSignOut: {})) }
        },
        Route(ids: ["Agents-SettingsGeneral"]) { _ in
            AnyView(HarnessSettings(section: .general))
        },
        Route(ids: ["Settings-Agents"]) { _ in
            AnyView(HarnessSettings(section: .agents))
        },
        Route(ids: ["Settings-Skills"]) { _ in
            AnyView(HarnessSettings(section: .skills))
        },
        Route(ids: ["Debug-Settings-SkillsOrgs"]) { _ in
            AnyView(HarnessSettings(section: .skills, service: SettingsHarness.skillOrganizationService()))
        },
        Route(ids: ["Debug-Settings-SkillEditorPersonal"]) { _ in
            AnyView(HarnessSkillEditor(kind: .personal))
        },
        Route(ids: ["Debug-Settings-SkillViewOrg"]) { _ in
            AnyView(HarnessSkillEditor(kind: .organization))
        },
        Route(ids: ["Settings-MCP"]) { _ in
            AnyView(HarnessSettings(section: .mcpConnections).remoteIconStore(IconPickerHarness.store))
        },
        Route(ids: ["Settings-Compaction"]) { _ in
            AnyView(HarnessSettings(section: .compaction))
        },
        Route(ids: ["Settings-Voice"]) { _ in
            AnyView(HarnessSettings(route: .voice))
        },
        Route(ids: ["Settings-Notifications"]) { _ in
            AnyView(HarnessSettings(route: .notifications))
        },
        // Donates and lists two chats; the share sheet of another app then
        // offers them.
        Route(ids: ["Debug-ShareSuggestions"]) { _ in
            AnyView(Text(verbatim: "Share something from another app").onAppear {
                let chats = [("chat-1", "Fix flaky provisioner test"), ("chat-2", "Migrate auth callbacks to OIDC")]
                for (id, title) in chats { ShareSuggestions.donate(chatID: id, title: title, accountID: "harness") }
                ShareSuggestions.recentChats?.save(chats.map {
                    .init(target: .init(accountID: "harness", chatID: $0.0), title: $0.1)
                })
            })
        },
        Route(ids: LiveActivitiesHarness.screenIDs) { id in LiveActivitiesHarness.screen(id) },
        Route(ids: ["Settings-UsageRow", "Settings-Usage"]) { id in
            AnyView(HarnessSettings(
                route: id == "Settings-Usage" ? .usage : nil,
                usage: UsageHarness.model(spendMicros: 18_420_000, quota: WorkspaceQuota(creditsConsumed: 24, budget: 120))
            ))
        },
        Route(ids: ["Settings-UsageOrganizationsRow", "Settings-UsageOrganizations"]) { id in
            AnyView(HarnessSettings(
                route: id == "Settings-UsageOrganizations" ? .usage : nil,
                usage: UsageHarness.model(spendMicros: 0, quota: WorkspaceQuota(creditsConsumed: 24, budget: 120), organizations: .multiple)
            ))
        },
        Route(ids: ["Settings-UsageZeroBudgetRow", "Settings-UsageZeroBudget"]) { id in
            AnyView(HarnessSettings(
                route: id == "Settings-UsageZeroBudget" ? .usage : nil,
                usage: UsageHarness.model(spendMicros: 0, limitMicros: 0)
            ))
        },
        Route(ids: ["Settings-UsageRefreshFails"]) { _ in
            AnyView(HarnessSettings(route: .usage, usage: UsageHarness.model(spendMicros: 0, organizations: .multiple, refreshFails: true)))
        },
        Route(ids: ["Settings-UsageNotFound"]) { _ in
            AnyView(HarnessSettings(route: .usage, usage: UsageHarness.model(spendMicros: 18_420_000, organizations: .notFound)))
        },
        Route(ids: ["Settings-UsageQuotaRow"]) { _ in
            AnyView(HarnessSettings(usage: UsageHarness.model(quota: WorkspaceQuota(creditsConsumed: 24, budget: 120))))
        },
        Route(ids: ["Settings-Secrets"]) { _ in
            AnyView(HarnessSettings(section: .secrets))
        },
        Route(ids: ["Settings-Deployments"]) { _ in
            AnyView(NavigationStack {
                AccountSwitcherView(
                    current: HarnessFixtures.accounts[0].deployment,
                    accounts: HarnessFixtures.accounts,
                    onSelect: { _ in }, onAdd: {}, onRemove: { _ in }
                )
            })
        },
        Route(ids: ["Debug-DeploymentSwitcher"]) { _ in
            AnyView(HarnessDeploymentSwitcher())
        },
        Route(ids: ["Settings-SessionEnded"]) { _ in
            AnyView(CoderColor.surfacePrimary.ignoresSafeArea().sheet(isPresented: .constant(true)) {
                SessionExpiredView(host: "coder.example.com", onSignIn: {}, onSwitch: {})
            })
        },
        Route(ids: ["Debug-Start-Held"]) { _ in
            AnyView(StartHeldView(host: "coder.example.com", hasOthers: true, isSigningOut: false, onRetry: {}, onSwitch: {}, onSignOut: {}))
        },
        Route(ids: ["Debug-Keychain"]) { _ in
            AnyView(KeychainCheck())
        },
        Route(ids: ["DesignKit-Gallery"]) { _ in
            AnyView(NavigationStack { DesignKitGallery() })
        },
        Route(ids: ["Debug-LongConversation"]) { _ in
            AnyView(HarnessConversation(model: LongConversationHarness.model()))
        },
        Route(ids: ["Debug-FixtureReplay"]) { _ in
            LongConversationHarness.fixtureModel().map { AnyView(HarnessConversation(model: $0)) }
                ?? AnyView(Text(verbatim: "Debug-FixtureReplay needs the CODER_FIXTURE_DIR launch environment variable: a directory with chat.json and page-1.json, page-2.json and so on.").padding())
        },
        Route(ids: ["Debug-ToolHeaders"]) { _ in
            AnyView(HarnessConversation(model: ToolHeadersHarness.model()))
        },
        Route(ids: ["Debug-ToolShimmerMany"]) { _ in
            AnyView(HarnessConversation(model: ToolShimmerHarness.model(.many)))
        },
        Route(ids: ["Debug-ToolShimmerFinished"]) { _ in
            AnyView(HarnessConversation(model: ToolShimmerHarness.model(.finished)))
        },
        Route(ids: ["Debug-ToolShimmerFinishing"]) { _ in
            AnyView(HarnessConversation(model: ToolShimmerHarness.model(.finishing)))
        },
        Route(ids: ["Debug-ToolShimmerThinking"]) { _ in
            AnyView(HarnessConversation(model: ToolShimmerHarness.model(.thinking)))
        },
        Route(ids: ["Debug-ToolRun"]) { _ in
            AnyView(HarnessConversation(model: LongConversationHarness.toolRunModel()))
        },
        Route(ids: ["Debug-SetupNotice-Member", "Debug-SetupNotice-Admin", "Debug-SetupNotice-AdminNoModel", "Debug-SetupNotice-Unsupported", "Debug-SetupNotice-GatewayDisabled", "Debug-SetupNotice-NewChat", "Debug-Chat-GatewayDisabled", "Debug-Chat-GatewayRecovers"]) { id in
            SetupNoticeHarness.screen(id)
        },
        Route(ids: QueuedCapacityHarness.screenIDs) { id in
            QueuedCapacityHarness.screen(id)
        },
        Route(ids: MarkdownImagesHarness.screenIDs) { id in
            MarkdownImagesHarness.screen(id)
        },
        Route(ids: JumpHarness.screenIDs) { id in
            JumpHarness.screen(id)
        },
        Route(ids: ReadOnlyHarness.screenIDs) { id in
            ReadOnlyHarness.screen(id)
        },
        Route(ids: QueuePermissionHarness.screenIDs) { id in
            QueuePermissionHarness.screen(id)
        },
        Route(ids: InvisibleUnicodeHarness.screenIDs) { id in
            InvisibleUnicodeHarness.screen(id)
        },
        Route(ids: PastedFilesHarness.screenIDs) { id in
            PastedFilesHarness.screen(id)
        },
        Route(ids: AgentsWidgetHarness.screenIDs) { id in AgentsWidgetHarness.screen(id) },
        Route(ids: AgentsDigestHarness.screenIDs) { id in
            AgentsDigestHarness.screen(id)
        },
        Route(ids: IconPickerHarness.screenIDs) { id in
            IconPickerHarness.screen(id)
        },
        Route(ids: ProxyHarness.screenIDs) { id in
            ProxyHarness.screen(id)
        },
        Route(ids: InboxHarness.screenIDs) { id in
            InboxHarness.screen(id)
        },
        Route(ids: SlashMenuHarness.screenIDs) { id in
            SlashMenuHarness.screen(id)
        },
        Route(ids: ComposerRoomHarness.screenIDs) { id in
            ComposerRoomHarness.screen(id)
        },
        Route(ids: AutolinkHarness.screenIDs) { id in
            AutolinkHarness.screen(id)
        },
        Route(ids: NestedQuestionsHarness.screenIDs) { id in
            NestedQuestionsHarness.screen(id)
        },
        Route(ids: WorkspaceRequestHarness.screenIDs) { id in
            WorkspaceRequestHarness.screen(id)
        },
        Route(ids: InnerToolsHarness.screenIDs) { id in
            InnerToolsHarness.screen(id)
        },
        Route(ids: LocalhostLinksHarness.screenIDs) { id in
            LocalhostLinksHarness.screen(id)
        },
        Route(ids: ACPSessionsHarness.screenIDs) { id in
            ACPSessionsHarness.screen(id)
        },
        Route(ids: ACPHarnessIconsHarness.screenIDs) { id in
            ACPHarnessIconsHarness.screen(id)
        },
        Route(ids: ToolDiffHeaderHarness.screenIDs) { id in
            ToolDiffHeaderHarness.screen(id)
        },
        Route(ids: GitChangeBadgesHarness.screenIDs) { id in
            GitChangeBadgesHarness.screen(id)
        },
        Route(ids: GitPRStatesHarness.screenIDs) { id in
            GitPRStatesHarness.screen(id)
        },
        Route(ids: ToolDiffNumbersHarness.screenIDs) { id in
            ToolDiffNumbersHarness.screen(id)
        },
        Route(ids: DiffGutterHarness.screenIDs) { id in
            DiffGutterHarness.screen(id)
        },
        Route(ids: HiddenLinesHarness.screenIDs) { id in HiddenLinesHarness.screen(id) },
        Route(ids: WordEmphasisHarness.screenIDs) { id in
            WordEmphasisHarness.screen(id)
        },
        Route(ids: RowOrderHarness.screenIDs) { id in
            RowOrderHarness.screen(id)
        },
        Route(ids: CodeHighlightHarness.screenIDs) { id in
            CodeHighlightHarness.screen(id)
        },
        Route(ids: MermaidHarness.screenIDs) { id in
            MermaidHarness.screen(id)
        },
        Route(ids: NotificationActionsHarness.screenIDs) { id in
            NotificationActionsHarness.screen(id)
        },
        Route(ids: DisplayModesHarness.screenIDs) { id in
            DisplayModesHarness.screen(id)
        },
        Route(ids: SpawnModelsHarness.screenIDs) { id in
            SpawnModelsHarness.screen(id)
        },
        Route(ids: ComposerBriefHarness.screenIDs) { id in
            ComposerBriefHarness.screen(id)
        },
        Route(ids: ModelNoticeHarness.screenIDs) { id in
            ModelNoticeHarness.screen(id)
        },
        Route(ids: LongModelNamesHarness.screenIDs) { id in
            LongModelNamesHarness.screen(id)
        },
        Route(ids: PolicyHarness.screenIDs) { id in
            PolicyHarness.screen(id)
        },
        Route(ids: PreviewHarness.screenIDs) { id in
            PreviewHarness.screen(id)
        },
        Route(ids: OverviewHarness.screenIDs) { id in
            OverviewHarness.screen(id)
        },
        Route(ids: ["Debug-Subagent"]) { _ in
            AnyView(HarnessConversation(model: ConversationHarness.subagentModel()))
        },
        Route(ids: ["Debug-SubagentLong"]) { _ in
            AnyView(HarnessConversation(model: ConversationHarness.subagentModel(longTitle: true)))
        },
        Route(ids: ["Debug-SubagentPRs"]) { _ in
            AnyView(HarnessConversation(model: ConversationHarness.subagentModel(prCount: 3)))
        },
        Route(ids: ["Debug-PinnedMoveMenu"]) { _ in
            AnyView(HarnessAgents(presentsMenu: true, pinsThree: true, menuRow: IndexPath(item: 1, section: 0)))
        },
        Route(ids: ["Debug-PinnedMoveMenuFirst"]) { _ in
            AnyView(HarnessAgents(presentsMenu: true, pinsThree: true, menuRow: IndexPath(item: 0, section: 0)))
        },
        Route(ids: ["Debug-PinnedToggle"]) { _ in
            AnyView(HarnessConversation(model: LongConversationHarness.pinnedToggleModel()))
        },
        Route(ids: ["Debug-SmoothStream"]) { _ in
            AnyView(HarnessConversation(model: SmoothStreamHarness.model()))
        },
        Route(ids: ["Debug-NewChatCreate"]) { _ in
            AnyView(HarnessNewChatCreate())
        },
        Route(ids: ["Debug-ChatLoading"]) { _ in
            ChatLoadingHarness.screen()
        },
        Route(ids: ["Debug-TurnSources"]) { _ in
            AnyView(HarnessConversation(model: ToolMediaHarness.turnSourcesModel()))
        },
        Route(ids: ["Debug-ToolImages"]) { _ in
            AnyView(HarnessConversation(model: ToolMediaHarness.toolImagesModel(), attachments: ToolMediaHarness.recordingLoader()))
        },
        Route(ids: ["Debug-ToolImageSizes"]) { _ in
            AnyView(HarnessConversation(model: ToolMediaHarness.toolImageSizesModel()))
        },
        Route(ids: ["Debug-WorkspaceBuildLogs"]) { _ in
            AnyView(HarnessConversation(model: BuildLogHarness.model()))
        },
        Route(ids: ["Debug-WorkspaceAgentLogs"]) { _ in
            AnyView(HarnessConversation(model: AgentLogHarness.model(running: false)))
        },
        Route(ids: ["Debug-WorkspaceAgentLogsRunning"]) { _ in
            AnyView(HarnessConversation(model: AgentLogHarness.model(running: true)))
        },
        Route(ids: ["Debug-ToolLinks"]) { _ in
            // Links print where they go; a template link opens its web page
            // as in the app.
            AnyView(HarnessConversation(model: ToolMediaHarness.toolLinksModel())
                .environment(\.openToolLink, OpenToolLinkAction { link in
                    print("DBG open \(link)")
                    fflush(stdout)
                    if case .template(let name) = link {
                        UIApplication.shared.open(URL(string: "https://coder.example.com")!.appending(path: "templates").appending(path: name))
                    }
                }))
        },
        Route(ids: ["Debug-VariedConversation"]) { _ in
            AnyView(HarnessConversation(model: LongConversationHarness.variedModel()))
        },
        Route(ids: ["Debug-LongAttachments"]) { _ in
            AnyView(AttachmentsHarness.longThread())
        },
        Route(ids: ["Debug-ShowInChat"]) { _ in
            AnyView(AttachmentsHarness.pagedThread())
        },
        Route(ids: ["Attachments-Image"]) { _ in
            AnyView(AttachmentsHarness.image())
        },
        Route(ids: ["Attachments-ImageGrid"]) { _ in
            AnyView(AttachmentsHarness.imageGrid())
        },
        Route(ids: ["Attachments-Files"]) { _ in
            AnyView(AttachmentsHarness.files())
        },
        Route(ids: ["Attachments-Failures"]) { _ in
            AnyView(AttachmentsHarness.failures())
        },
        Route(ids: ["Attachments-TurnPill"]) { _ in
            AnyView(AttachmentsHarness.turnPill())
        },
        Route(ids: ["Debug-TurnActions"]) { _ in
            AnyView(AttachmentsHarness.turnActions())
        },
        Route(ids: ["Attachments-TurnPill-Many"]) { _ in
            AnyView(AttachmentsHarness.turnPillMany())
        },
        Route(ids: ["Attachments-BrowserPhotos"]) { _ in
            AnyView(HarnessAttachmentsBrowser(segment: .photos))
        },
        Route(ids: ["Attachments-Panel"]) { _ in
            AnyView(HarnessPanelConversation(variant: .overviewAttachments))
        },
        Route(ids: HarnessAttachmentViewer.screenIDs) { id in
            AnyView(HarnessAttachmentViewer(id: id))
        },
        Route(ids: ["Attachments-BrowserFiles"]) { _ in
            AnyView(HarnessAttachmentsBrowser(segment: .files))
        },
    ]

    @MainActor static var screenIDs: [String] { routes.flatMap(\.ids) }

    @MainActor
    static func view(for id: String) -> AnyView? {
        routes.first { $0.ids.contains(id) }?.make(id)
    }
}

/// The form in the sheet of the real flow, without its address check.
private struct ConnectSheetHarness<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        WelcomeView(animation: StartAnimation(plays: false), isCovered: true, onConnect: {}, onTryDemo: {})
            .connectSheet(isPresented: .constant(true)) { NavigationStack { content.toolbar(.hidden, for: .navigationBar) } }
    }
}

/// Shows `content` pushed onto a stack whose root is Welcome, so the system
/// back button appears as it does in the real flow.
struct PushedHarness<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var path: [Int] = [0]

    var body: some View {
        NavigationStack(path: $path) {
            WelcomeView(animation: StartAnimation(plays: false), onConnect: {})
                .navigationDestination(for: Int.self) { _ in content }
        }
    }
}

/// Writes, reads and deletes a Keychain item, to check that this build can
/// use the Keychain at all.
struct KeychainCheck: View {
    @State private var result = "running"

    var body: some View {
        Text(verbatim: "Keychain: \(result)")
            .accessibilityIdentifier("keychain-result")
            .task {
                let store = KeychainSecureStore(service: "com.coder.ios.harness")
                let key = SecureStoreKey(deployment: DeploymentID(baseURL: URL(string: "https://coder.example.com")!)!, item: .tokens)
                do {
                    try store.write(Data("ok".utf8), for: key)
                    let read = try store.read(key)
                    try store.delete(key)
                    result = read == Data("ok".utf8) ? "ok" : "mismatch"
                } catch {
                    result = String(describing: error)
                }
            }
    }
}

struct ScreenHarnessView: View {
    let screenID: String
    /// Built once, outside `body`: building a screen reads its models, and a
    /// read in `body` would rebuild the screen, and its models, on every
    /// change they make while loading.
    @State private var screen: AnyView??

    var body: some View {
        Group {
            switch screen {
            case .some(.some(let view)): view
            case .some(.none): unknownScreen
            case .none: Color.clear
            }
        }
        .onAppear {
            if screen == nil { screen = .some(ScreenHarness.view(for: screenID)) }
        }
        .environment(\.mcpConnectionsPage, MCPConnectionsPage { organizationID, isPushed in
            AnyView(MCPConnectionsSheet(settings: SettingsHarness.model(), organizationID: organizationID, isPushed: isPushed))
        })
        .environment(\.compactionSettingsPage, CompactionSettingsPage {
            AnyView(CompactionSettingsScreen(settings: SettingsHarness.model()))
        })
        .environment(\.accountButton, AccountButtonContext(name: "Jordan Lee", host: "coder.example.com", open: {}))
    }

    private var unknownScreen: some View {
        NavigationStack {
            List {
                Section {
                    Text(verbatim: "Unknown or unimplemented screen id: \(screenID)")
                }
                Section {
                    ForEach(ScreenHarness.screenIDs, id: \.self) { id in
                        Text(verbatim: id)
                    }
                } header: {
                    SectionLabel("Screens")
                }
            }
            .navigationTitle(Text(verbatim: "Screen Harness"))
        }
    }
}
#endif
