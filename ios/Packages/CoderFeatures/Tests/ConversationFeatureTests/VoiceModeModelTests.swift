import CoderAPI
import CoderModels
import CoderVoice
import Foundation
import Testing
@testable import ConversationFeature

@MainActor
final class RecordingSpeech: SpeechOutput {
    var spoken: [[String]] = []

    func speak(_ utterances: [String]) async { spoken.append(utterances) }
    func stop() {}
}

/// A synthesizer stuck on a device that never plays.
@MainActor
final class StuckSpeech: SpeechOutput {
    var stops = 0
    private var pending: CheckedContinuation<Void, Never>?

    func speak(_ utterances: [String]) async {
        await withCheckedContinuation { pending = $0 }
    }

    func stop() {
        stops += 1
        pending?.resume()
        pending = nil
    }
}

@MainActor
final class RecordingAudio {
    var events: [String] = []

    var audio: VoiceModeAudio {
        VoiceModeAudio(begin: { self.events.append($0 ? "begin" : "begin without mic") }, end: { self.events.append("end") }, earcon: { self.events.append("earcon") })
    }
}

final class NestedCallGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<ChatNestedCallSnapshot, Never>?
    private var started = false

    var hasStarted: Bool { lock.withLock { started } }

    func wait() async -> ChatNestedCallSnapshot {
        await withCheckedContinuation { continuation in
            lock.withLock {
                started = true
                self.continuation = continuation
            }
        }
    }

    func release(_ snapshot: ChatNestedCallSnapshot) {
        let continuation = lock.withLock {
            defer { self.continuation = nil }
            return self.continuation
        }
        continuation?.resume(returning: snapshot)
    }
}

@MainActor
@Suite struct VoiceModeModelTests {
    func voiceMode(_ fixture: ComposerFixture, hears script: String, speech: RecordingSpeech, audio: RecordingAudio) -> VoiceModeModel {
        VoiceModeModel(
            composer: fixture.composer,
            conversation: fixture.conversation,
            engine: ScriptedDictationEngine(scripts: PromptQueue([script]), wordInterval: .milliseconds(1)),
            speech: speech,
            settings: VoiceSettings(sendAfterPause: .oneSecond),
            context: ToolPresentationContext(),
            audio: audio.audio
        )
    }

    @Test func whatIsSaidIsSentAfterThePauseWithTheComposersRequest() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = voiceMode(fixture, hears: "Run the tests again", speech: speech, audio: audio)
        let run = Task { await model.run() }
        try await fixture.until { model.machine.transcript == "Run the tests again" }
        #expect(fixture.server.calls.isEmpty)
        for _ in 0..<300 where fixture.server.calls.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(fixture.server.calls == [.send(textBody("Run the tests again"))])
        run.cancel()
        try await fixture.until { audio.events.last == "end" }
        #expect(audio.events == ["begin without mic", "end"])
    }

    @Test func theAnswerIsReadWhenTheTurnEnds() async throws {
        let fixture = try ComposerFixture(chat: ["status": "running"])
        try await fixture.start()
        defer { fixture.stop() }
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = voiceMode(fixture, hears: "", speech: speech, audio: audio)
        #expect(model.machine.isAgentBusy)
        let run = Task { await model.run() }
        defer { run.cancel() }
        fixture.conversation.store?.batch { $0.applyServerChatStatus(.waiting) }
        for _ in 0..<300 where speech.spoken.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        let reading = voiceTurnReading(fixture.conversation.transcript?.parsedMessages ?? [])
        #expect(!reading.utterances.isEmpty)
        #expect(speech.spoken == [reading.utterances])
        #expect(reading.question == nil)
        #expect(!audio.events.contains("earcon"))
    }

    @Test func aToolStartingMidTurnIsSpokenAsAStep() async throws {
        let fixture = try ComposerFixture(chat: ["status": "running"])
        try await fixture.start()
        defer { fixture.stop() }
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = VoiceModeModel(
            composer: fixture.composer,
            conversation: fixture.conversation,
            engine: ScriptedDictationEngine(scripts: PromptQueue([""]), wordInterval: .milliseconds(1)),
            speech: speech,
            settings: VoiceSettings(sendAfterPause: .oneSecond, speaksSteps: true),
            context: ToolPresentationContext(),
            audio: audio.audio
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await fixture.until { !audio.events.isEmpty }
        let part = try WireJSON.decoder.decode(ChatMessagePart.self, from: Data(
            #"{"type":"tool-call","tool_call_id":"t","tool_name":"execute","args":{"command":"go test ./..."}}"#.utf8
        ))
        fixture.conversation.store?.batch { $0.applyMessageParts([part]) }
        try await fixture.until { !speech.spoken.isEmpty }
        #expect(speech.spoken == [["Running go test"]])
    }

    @Test func speechThatNeverFinishesGivesWayToListening() async throws {
        let fixture = try ComposerFixture(chat: ["status": "running"])
        try await fixture.start()
        defer { fixture.stop() }
        let speech = StuckSpeech()
        let model = VoiceModeModel(
            composer: fixture.composer,
            conversation: fixture.conversation,
            engine: ScriptedDictationEngine(scripts: PromptQueue([""]), wordInterval: .milliseconds(1)),
            speech: speech,
            settings: VoiceSettings(sendAfterPause: .oneSecond),
            context: ToolPresentationContext(),
            audio: RecordingAudio().audio,
            speechAllowance: { _ in .milliseconds(50) }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        fixture.conversation.store?.batch { $0.applyServerChatStatus(.waiting) }
        try await fixture.until { model.machine.phase == .speaking }
        try await fixture.until { model.machine.phase == .listening }
        #expect(speech.stops >= 1)
        #expect(model.caption == nil)
    }

    /// The view restarts `run` when the layout changes mid-answer.
    @Test func endingWhileSpeakingListensOnTheNextRun() async throws {
        let fixture = try ComposerFixture(chat: ["status": "running"])
        try await fixture.start()
        defer { fixture.stop() }
        let speech = StuckSpeech(), audio = RecordingAudio()
        let model = VoiceModeModel(
            composer: fixture.composer,
            conversation: fixture.conversation,
            engine: ScriptedDictationEngine(scripts: PromptQueue([""]), wordInterval: .milliseconds(1)),
            speech: speech,
            settings: VoiceSettings(sendAfterPause: .oneSecond),
            context: ToolPresentationContext(),
            audio: audio.audio,
            speechAllowance: { _ in .seconds(3600) }
        )
        let first = Task { await model.run() }
        fixture.conversation.store?.batch { $0.applyServerChatStatus(.waiting) }
        try await fixture.until { model.machine.phase == .speaking }
        first.cancel()
        try await fixture.until { audio.events.last == "end" }
        #expect(model.machine.phase == .listening)
        #expect(model.caption == nil)
    }

    /// A layout change runs two views at once for a moment, and either
    /// may leave first.
    @Test(arguments: [true, false])
    func oneOfTwoRunsEndingLeavesTheOtherAlone(olderLeavesFirst: Bool) async throws {
        let fixture = try ComposerFixture(chat: ["status": "running"])
        try await fixture.start()
        defer { fixture.stop() }
        let speech = StuckSpeech(), audio = RecordingAudio()
        let model = VoiceModeModel(
            composer: fixture.composer,
            conversation: fixture.conversation,
            engine: ScriptedDictationEngine(scripts: PromptQueue(["", ""]), wordInterval: .milliseconds(1)),
            speech: speech,
            settings: VoiceSettings(sendAfterPause: .oneSecond),
            context: ToolPresentationContext(),
            audio: audio.audio,
            speechAllowance: { _ in .seconds(3600) }
        )
        let older = Task { await model.run() }
        fixture.conversation.store?.batch { $0.applyServerChatStatus(.waiting) }
        try await fixture.until { model.machine.phase == .speaking }
        let newer = Task { await model.run() }
        try await fixture.until { audio.events.count == 2 }
        let (first, second) = olderLeavesFirst ? (older, newer) : (newer, older)
        first.cancel()
        await first.value
        #expect(model.machine.phase == .speaking)
        #expect(model.caption != nil)
        #expect(!audio.events.contains("end"))
        second.cancel()
        try await fixture.until { audio.events.last == "end" }
    }

    @Test func theAppLockEndsVoiceModeAndKeepsWhatWasHeard() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.text = "Please"
        fixture.composer.isVoiceModePresented = true
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = voiceMode(fixture, hears: "Fix the test", speech: speech, audio: audio)
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await fixture.until { model.machine.transcript == "Fix the test" }
        model.closeForLock()
        #expect(!fixture.composer.isVoiceModePresented)
        #expect(audio.events.contains("end"))
        #expect(fixture.composer.text.contains("Please"))
        #expect(fixture.composer.text.contains("Fix the test"))
        #expect(model.machine.transcript.isEmpty)
        try await Task.sleep(for: .milliseconds(1100))
        #expect(fixture.server.calls.isEmpty)
    }

    @Test func theAppLockStopsTheAnswer() async throws {
        let fixture = try ComposerFixture(chat: ["status": "running"])
        try await fixture.start()
        defer { fixture.stop() }
        let speech = StuckSpeech(), audio = RecordingAudio()
        let model = VoiceModeModel(
            composer: fixture.composer,
            conversation: fixture.conversation,
            engine: ScriptedDictationEngine(scripts: PromptQueue([""]), wordInterval: .milliseconds(1)),
            speech: speech,
            settings: VoiceSettings(sendAfterPause: .oneSecond),
            context: ToolPresentationContext(),
            audio: audio.audio,
            speechAllowance: { _ in .seconds(3600) }
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        fixture.conversation.store?.batch { $0.applyServerChatStatus(.waiting) }
        try await fixture.until { model.machine.phase == .speaking }
        model.closeForLock()
        #expect(speech.stops > 0)
        #expect(model.machine.phase != .speaking)
    }

    @Test(arguments: [true, false])
    func openingOnAFreshSecretQuestion(_ secret: Bool) async throws {
        let fixture = try ComposerFixture(chat: ["status": "waiting"])
        try await fixture.start()
        defer { fixture.stop() }
        let chatID = try #require(fixture.conversation.chat?.id)
        let rows = #"""
        [
            {"id":1,"chat_id":"\#(chatID)","created_at":"2026-11-20T10:00:01Z","role":"user","content":[{"type":"text","text":"Ask"}]},
            {"id":2,"chat_id":"\#(chatID)","created_at":"2026-11-20T10:00:02Z","role":"assistant","content":[
                {"type":"tool-call","tool_call_id":"q","tool_name":"ask_user_question","args":{"questions":[{"header":"Store","question":"Which database?","secret":\#(secret),"options":[{"label":"Postgres","description":""}]}]}},
                {"type":"text","text":"Choose one."}
            ]},
            {"id":3,"chat_id":"\#(chatID)","created_at":"2026-11-20T10:00:03Z","role":"tool","content":[
                {"type":"tool-result","tool_call_id":"q","tool_name":"ask_user_question","result":{}}
            ]}
        ]
        """#
        let messages = try WireJSON.decoder.decode([ChatMessage].self, from: Data(rows.utf8))
        let store = try #require(fixture.conversation.store)
        store.batch {
            $0.replaceHistory(with: ChatMessagesResponse(messages: messages, queuedMessages: [], hasMore: false, turnStartID: 1))
        }
        #expect(!fixture.composer.isBusy)
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = voiceMode(fixture, hears: "Postgres", speech: speech, audio: audio)
        let run = Task { await model.run() }
        defer { run.cancel() }
        let transcript = try #require(fixture.conversation.transcript)
        let reading = voiceTurnReading(transcript.parsedMessages)
        #expect(reading.asksForSecret == secret)
        let secretLine = L10n.string("voice.question.secret")
        if secret {
            #expect(reading.secretLines == ["Which database?", secretLine])
            #expect(reading.utterances == ["Choose one.", "Which database?", secretLine])
        } else {
            #expect(reading.secretLines.isEmpty)
            #expect(reading.question?.isSecret == false)
        }
        try await fixture.until { model.machine.transcript == "Postgres" }
        if secret {
            try await fixture.until { !speech.spoken.isEmpty }
            #expect(speech.spoken.first == reading.secretLines)
            try await Task.sleep(for: .milliseconds(1100))
            #expect(fixture.server.calls.isEmpty)
        } else {
            #expect(speech.spoken.isEmpty)
            for _ in 0..<300 where fixture.server.calls.isEmpty {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(fixture.server.calls == [.send(textBody("Postgres"))])
        }
    }

    @Test func openingOnANestedSecretQuestionWaitsForTheCall() async throws {
        let gate = NestedCallGate()
        let secretResult = #"{"questions":[{"header":"Store","question":"Which database?","secret":true,"options":[{"label":"Postgres","description":""}]}]}"#
        let call = nestedFetchCall(input: nestedFetchQuestionInput, result: nestedFetchTextResult(secretResult))
        let snapshot = ChatNestedCallSnapshot(calls: [call])
        let fixture = try ComposerFixture(chat: ["status": "waiting"], fetchNestedCalls: { _ in
            await gate.wait()
        })
        try await fixture.start()
        defer { fixture.stop() }
        let store = try #require(fixture.conversation.store)
        store.batch {
            $0.replaceHistory(with: ChatMessagesResponse(
                messages: nestedFetchMessages(), queuedMessages: [], hasMore: false, turnStartID: 1
            ))
        }
        try await fixture.until { gate.hasStarted }
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = voiceMode(fixture, hears: "Postgres", speech: speech, audio: audio)
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await Task.sleep(for: .milliseconds(1500))
        #expect(fixture.server.calls.isEmpty)
        gate.release(snapshot)
        let secretLine = L10n.string("voice.question.secret")
        try await fixture.until { speech.spoken.contains([secretLine]) }
        try await Task.sleep(for: .milliseconds(1100))
        #expect(fixture.server.calls.isEmpty)
    }

    @Test func runWaitsForTheConversationBeforeListening() async throws {
        let fixture = try ComposerFixture()
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = voiceMode(fixture, hears: "Run the tests", speech: speech, audio: audio)
        let run = Task { await model.run() }
        defer { run.cancel(); fixture.stop() }
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.machine.transcript.isEmpty)
        try await fixture.start()
        try await fixture.until { model.machine.transcript == "Run the tests" }
        #expect(model.machine.transcript == "Run the tests")
    }

    func directQuestionMessages(chatID: String, secret: Bool = false, isAsync: Bool = false) -> [ChatMessage] {
        let question = JSONValue.object([
            "header": .string("Store"),
            "question": .string("Which database?"),
            "secret": .bool(secret),
            "options": .array([.object([
                "label": .string("Postgres"),
                "description": .string(""),
            ])]),
        ])
        var result: [String: JSONValue] = ["questions": .array([question])]
        if isAsync { result["async"] = .bool(true) }
        func message(_ id: Int64, _ role: ChatMessageRole, _ content: [ChatMessagePart]) -> ChatMessage {
            ChatMessage(
                id: id, chatID: chatID, createdAt: Timestamp(date: Date(timeIntervalSince1970: Double(id))),
                role: role, content: content
            )
        }
        return [
            message(1, .user, [.text(ChatTextPart(text: "Ask"))]),
            message(2, .assistant, [
                .toolCall(ChatToolCallPart(
                    toolCallID: "q", toolName: "ask_user_question", args: .object(["questions": .array([question])])
                )),
                .text(ChatTextPart(text: "Choose one.")),
            ]),
            message(3, .tool, [.toolResult(ChatToolResultPart(
                toolCallID: "q", toolName: "ask_user_question", result: .object(result), isError: false
            ))]),
        ]
    }

    @Test func anUnreadNestedSecretBlocksVoiceUntilItIsRead() async throws {
        let gate = NestedCallGate()
        let secretResult = #"{"questions":[{"header":"Store","question":"Which database?","secret":true,"options":[{"label":"Postgres","description":""}]}]}"#
        let call = nestedFetchCall(input: nestedFetchQuestionInput, result: nestedFetchTextResult(secretResult))
        let snapshot = ChatNestedCallSnapshot(calls: [call])
        let fixture = try ComposerFixture(chat: ["status": "waiting"], fetchNestedCalls: { _ in
            await gate.wait()
        })
        try await fixture.start()
        defer { fixture.stop() }
        let store = try #require(fixture.conversation.store)
        store.batch {
            $0.replaceHistory(with: ChatMessagesResponse(
                messages: nestedFetchMessages(), queuedMessages: [], hasMore: false, turnStartID: 1
            ))
        }
        try await fixture.until { gate.hasStarted }
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = voiceMode(fixture, hears: "Postgres", speech: speech, audio: audio)
        let run = Task { await model.run() }
        defer { run.cancel() }
        // The waits before this add up to about 7 seconds, and to much more when the whole suite runs beside it.
        for _ in 0..<2_000 where !model.machine.sendFailed { try await Task.sleep(for: .milliseconds(10)) }
        #expect(fixture.server.calls.isEmpty)
        #expect(model.machine.sendFailed)
        #expect(model.isChatLoading)
        #expect(model.machine.canRetry)
        gate.release(snapshot)
        try await fixture.until { !model.isChatLoading }
        let transcript = try #require(fixture.conversation.transcript)
        let reading = voiceTurnReading(transcript.parsedMessages)
        #expect(reading.asksForSecret)
        model.retry()
        try await fixture.until { speech.spoken.contains(reading.secretLines) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(fixture.server.calls.isEmpty)
        #expect(!model.machine.canRetry)
    }

    @Test func retrySendsAfterANonSecretNestedQuestionIsRead() async throws {
        let gate = NestedCallGate()
        let result = #"{"questions":[{"header":"Store","question":"Which database?","options":[{"label":"Postgres","description":""}]}],"async":true}"#
        let call = nestedFetchCall(input: nestedFetchQuestionInput, result: nestedFetchTextResult(result))
        let snapshot = ChatNestedCallSnapshot(calls: [call])
        let fixture = try ComposerFixture(chat: ["status": "waiting"], fetchNestedCalls: { _ in
            await gate.wait()
        })
        try await fixture.start()
        defer { fixture.stop() }
        let store = try #require(fixture.conversation.store)
        store.batch {
            $0.replaceHistory(with: ChatMessagesResponse(
                messages: nestedFetchMessages(), queuedMessages: [], hasMore: false, turnStartID: 1
            ))
        }
        try await fixture.until { gate.hasStarted }
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = voiceMode(fixture, hears: "Postgres", speech: speech, audio: audio)
        let run = Task { await model.run() }
        defer { run.cancel() }
        for _ in 0..<2_000 where !model.machine.sendFailed { try await Task.sleep(for: .milliseconds(10)) }
        #expect(fixture.server.calls.isEmpty)
        #expect(model.machine.sendFailed)
        gate.release(snapshot)
        try await fixture.until { !model.isChatLoading }
        model.retry()
        try await fixture.until { fixture.server.calls.count == 1 }
        try await Task.sleep(for: .milliseconds(300))
        #expect(fixture.server.calls == [.send(textBody("Postgres"))])
    }

    @Test func aNilNestedCallResponseDoesNotDelayVoiceSend() async throws {
        let gate = NestedCallGate()
        let fixture = try ComposerFixture(chat: ["status": "waiting"], fetchNestedCalls: { _ in
            _ = await gate.wait()
            throw APIError.http(status: 404, response: nil, body: nil)
        })
        try await fixture.start()
        defer { fixture.stop() }
        let store = try #require(fixture.conversation.store)
        store.batch {
            $0.replaceHistory(with: ChatMessagesResponse(
                messages: nestedFetchMessages(), queuedMessages: [], hasMore: false, turnStartID: 1
            ))
        }
        try await fixture.until { gate.hasStarted }
        gate.release(.init(calls: []))
        try await fixture.until { !fixture.conversation.isReadingLastTurn }
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = voiceMode(fixture, hears: "Postgres", speech: speech, audio: audio)
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await fixture.until { fixture.server.calls.count == 1 }
        #expect(fixture.server.calls == [.send(textBody("Postgres"))])
        #expect(!model.machine.sendFailed)
    }

    @Test func anUnreadCallFromAnEarlierTurnDoesNotBlockVoiceSend() async throws {
        let gate = NestedCallGate()
        let laterUser = ChatMessage(
            id: 4, chatID: "c", createdAt: Timestamp(date: Date(timeIntervalSince1970: 4)),
            role: .user, content: [.text(ChatTextPart(text: "Next"))]
        )
        let laterAnswer = ChatMessage(
            id: 5, chatID: "c", createdAt: Timestamp(date: Date(timeIntervalSince1970: 5)),
            role: .assistant, content: [.text(ChatTextPart(text: "Done."))]
        )
        let fixture = try ComposerFixture(chat: ["status": "waiting"], fetchNestedCalls: { _ in
            await gate.wait()
        })
        try await fixture.start()
        defer { fixture.stop() }
        let store = try #require(fixture.conversation.store)
        store.batch {
            $0.replaceHistory(with: ChatMessagesResponse(
                messages: nestedFetchMessages() + [laterUser, laterAnswer],
                queuedMessages: [], hasMore: false, turnStartID: 1
            ))
        }
        try await fixture.until { gate.hasStarted }
        #expect(!fixture.conversation.isReadingLastTurn)
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = voiceMode(fixture, hears: "Postgres", speech: speech, audio: audio)
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await fixture.until { fixture.server.calls.count == 1 }
        #expect(fixture.server.calls == [.send(textBody("Postgres"))])
    }

    @Test func aSecretQuestionArrivingBeforeReadTurnBlocksSend() async throws {
        let fixture = try ComposerFixture(chat: ["status": "waiting"])
        try await fixture.start()
        defer { fixture.stop() }
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = voiceMode(fixture, hears: "Postgres", speech: speech, audio: audio)
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await fixture.until { model.machine.transcript == "Postgres" }
        let chatID = try #require(fixture.conversation.chat?.id)
        let messages = directQuestionMessages(chatID: chatID, secret: true)
        let store = try #require(fixture.conversation.store)
        store.batch {
            $0.replaceHistory(with: ChatMessagesResponse(
                messages: messages, queuedMessages: [], hasMore: false, turnStartID: 1
            ))
        }
        let transcript = try #require(fixture.conversation.transcript)
        let reading = voiceTurnReading(transcript.parsedMessages)
        #expect(reading.asksForSecret)
        model.sendNow()
        try await fixture.until { speech.spoken.contains(reading.secretLines) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(fixture.server.calls.isEmpty)
    }

    @Test(arguments: [true, false])
    func readTurnOmitsAnAsyncQuestionWithAQueuedAnswer(hasQueuedAnswer: Bool) async throws {
        let fixture = try ComposerFixture(chat: ["status": "running"])
        try await fixture.start()
        defer { fixture.stop() }
        let chatID = try #require(fixture.conversation.chat?.id)
        let messages = directQuestionMessages(chatID: chatID, isAsync: true)
        let queued: [ChatQueuedMessage] = hasQueuedAnswer ? [ChatQueuedMessage(
            id: 10, chatID: chatID,
            content: [.text(ChatTextPart(text: asyncAnswerPrefix("q") + "Postgres"))],
            busyBehavior: .queue, createdAt: Timestamp(date: Date(timeIntervalSince1970: 10))
        )] : []
        let store = try #require(fixture.conversation.store)
        store.batch {
            $0.replaceHistory(with: ChatMessagesResponse(
                messages: messages, queuedMessages: queued, hasMore: false, turnStartID: 1
            ))
            $0.applyServerChatStatus(.running)
        }
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = voiceMode(fixture, hears: "", speech: speech, audio: audio)
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await fixture.until { !audio.events.isEmpty }
        store.batch { $0.applyServerChatStatus(.waiting) }
        try await fixture.until { !speech.spoken.isEmpty }
        if hasQueuedAnswer {
            #expect(model.machine.question == nil)
        } else {
            #expect(model.machine.question?.toolID == "q")
        }
    }

    @Test func aBusyChatChecksASecretAgainAfterANewUserMessage() async throws {
        let fixture = try ComposerFixture(chat: ["status": "running"])
        try await fixture.start()
        defer { fixture.stop() }
        let speech = RecordingSpeech(), audio = RecordingAudio()
        let model = VoiceModeModel(
            composer: fixture.composer,
            conversation: fixture.conversation,
            engine: ScriptedDictationEngine(
                scripts: PromptQueue(["Postgres", "[[slnc 2000]]Next"]), wordInterval: .milliseconds(1)
            ),
            speech: speech,
            settings: VoiceSettings(sendAfterPause: .oneSecond),
            context: ToolPresentationContext(),
            audio: audio.audio
        )
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await fixture.until { model.machine.transcript == "Postgres" }
        let chatID = try #require(fixture.conversation.chat?.id)
        let messages = directQuestionMessages(chatID: chatID, secret: true, isAsync: true)
        let store = try #require(fixture.conversation.store)
        store.batch {
            $0.replaceHistory(with: ChatMessagesResponse(
                messages: messages, queuedMessages: [], hasMore: false, turnStartID: 1
            ))
            $0.applyServerChatStatus(.running)
        }
        let transcript = try #require(fixture.conversation.transcript)
        let reading = voiceTurnReading(transcript.parsedMessages)
        #expect(reading.asksForSecret)
        model.sendNow()
        try await fixture.until { speech.spoken.contains(reading.secretLines) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(fixture.server.calls.isEmpty)
        let laterUser = ChatMessage(
            id: 4, chatID: chatID, createdAt: Timestamp(date: Date(timeIntervalSince1970: 4)),
            role: .user, content: [.text(ChatTextPart(text: "Next"))]
        )
        store.batch {
            $0.replaceHistory(with: ChatMessagesResponse(
                messages: messages + [laterUser], queuedMessages: [], hasMore: false, turnStartID: 1
            ))
            $0.applyServerChatStatus(.running)
        }
        try await fixture.until { fixture.conversation.transcript?.parsedMessages.last?.message.role == .user }
        #expect(fixture.composer.isBusy)
        try await fixture.until { model.machine.transcript == "Next" }
        model.sendNow()
        try await fixture.until { fixture.server.calls.count == 1 }
        #expect(fixture.server.calls == [.send(textBody("Next", busy: "queue"))])
    }
}
