import CoderVoice
import Foundation
import Testing
@testable import ConversationFeature

@Suite struct SpokenAnswerTests {
    let labels = ["Use Postgres", "Use SQLite", "Keep both"]

    @Test(arguments: [
        ("2", 1), ("two", 1), ("Option 3.", 2), ("the second one", 1), ("First", 0), ("number one", 0), ("3rd", 2),
        ("Use SQLite.", 1), ("sqlite", 1), ("I'd keep both of them", 2), ("Let's use Postgres", 0),
    ])
    func anOptionIsHeardByNumberOrLabel(spoken: String, index: Int) {
        #expect(matchSpokenOption(spoken, labels: labels) == index)
    }

    @Test(arguments: ["use", "four", "option 7", "the first or the second", "something else entirely", ""])
    func anUnclearAnswerMatchesNothing(spoken: String) {
        #expect(matchSpokenOption(spoken, labels: labels) == nil)
    }

    @Test func numberWordsMatchLabelsWithDigits() {
        #expect(matchSpokenOption("two workers", labels: ["4 workers", "2 workers"]) == 1)
    }

    @Test func yesAndNo() {
        #expect(isSpokenYes("Yes."))
        #expect(isSpokenYes("yeah, send it"))
        #expect(!isSpokenYes("no"))
        #expect(!isSpokenYes("yes no"))
        #expect(isSpokenNo("Nope, the other one"))
        #expect(!isSpokenNo("not now? sure"))
        #expect(!isSpokenYes("keep both"))
    }
}

@Suite struct VoiceModeMachineTests {
    let start = ContinuousClock.now

    func at(_ seconds: Double) -> ContinuousClock.Instant { start + .milliseconds(Int(seconds * 1000)) }

    /// The tag of `message`'s first request, or of its later `attempt`.
    func tag(_ message: Int, attempt: Int? = nil) -> VoiceModeMachine.SendTag {
        VoiceModeMachine.SendTag(message: message, attempt: attempt ?? message)
    }

    @Test func aPauseSendsWhatWasHeardAndListensAgain() {
        var machine = VoiceModeMachine(pause: .milliseconds(1500))
        #expect(machine.handle(.heard("Run the", at: at(0))) == [])
        #expect(machine.handle(.heard("Run the tests", at: at(0.5))) == [])
        #expect(machine.handle(.tick(at: at(1.9))) == [])
        #expect(machine.handle(.tick(at: at(2.0))) == [.restartListening, .send("Run the tests", tag(1))])
        #expect(machine.phase == .sending)
        #expect(machine.transcript == "")
        #expect(machine.handle(.sent(tag(1))) == [])
        #expect(machine.phase == .listening)
    }

    @Test func tapToSendWaitsForTheTap() {
        var machine = VoiceModeMachine(pause: nil)
        _ = machine.handle(.heard("Run the tests", at: at(0)))
        #expect(machine.handle(.tick(at: at(60))) == [])
        #expect(machine.waitsForTap)
        #expect(machine.handle(.sendTapped) == [.restartListening, .send("Run the tests", tag(1))])
    }

    /// Voice mode sleeps until this instead of ticking ten times a second.
    @Test func theNextTickIsThePauseOrTheSendTimeout() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        #expect(machine.nextTick(after: at(0)) == nil)
        _ = machine.handle(.heard("Run it", at: at(0.5)))
        #expect(machine.nextTick(after: at(0.5)) == at(1.5))
        _ = machine.handle(.tick(at: at(1.5)))
        #expect(machine.phase == .sending)
        #expect(machine.nextTick(after: at(1.6)) == at(1.6))
        _ = machine.handle(.tick(at: at(1.6)))
        #expect(machine.nextTick(after: at(2)) == at(1.6) + VoiceModeMachine.sendTimeout)
        _ = machine.handle(.sent(tag(1)))
        _ = machine.handle(.turnEnded(answer: ["Done."], question: nil))
        #expect(machine.phase == .speaking)
        #expect(machine.nextTick(after: at(3)) == nil)
    }

    @Test func speechWhileSendingWaitsForTheSendToSettle() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        _ = machine.handle(.heard("First", at: at(0)))
        _ = machine.handle(.tick(at: at(1)))
        _ = machine.handle(.heard("Second", at: at(1.2)))
        #expect(machine.handle(.tick(at: at(2.5))) == [])
        _ = machine.handle(.sent(tag(1)))
        #expect(machine.handle(.tick(at: at(2.6))) == [.restartListening, .send("Second", tag(2))])
    }

    @Test func speechWhileTheAgentWorksIsStillSent() {
        // The composer queues it as "send after turn".
        var machine = VoiceModeMachine(pause: .seconds(1), isAgentBusy: true)
        _ = machine.handle(.heard("Then update the docs", at: at(0)))
        #expect(machine.handle(.tick(at: at(1))) == [.restartListening, .send("Then update the docs", tag(1))])
    }

    @Test func theAgentStartingPlaysTheEarconOnce() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        #expect(machine.handle(.agentBusyChanged(true)) == [.playEarcon])
        #expect(machine.handle(.agentBusyChanged(true)) == [])
        #expect(machine.handle(.agentBusyChanged(false)) == [])
    }

    @Test func theAnswerIsReadThenListeningResumes() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        #expect(machine.handle(.turnEnded(answer: ["Done.", "Ran 3 steps."], question: nil)) == [.speak(["Done.", "Ran 3 steps."])])
        #expect(machine.phase == .speaking)
        _ = machine.handle(.speechFinished)
        #expect(machine.phase == .listening)
    }

    @Test func speakingOverTheAnswerStopsIt() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        _ = machine.handle(.turnEnded(answer: ["A long answer."], question: nil))
        #expect(machine.handle(.heard("", at: at(0))) == [])
        #expect(machine.phase == .speaking)
        #expect(machine.handle(.heard("Wait", at: at(0.2))) == [.stopSpeaking])
        #expect(machine.phase == .listening)
        #expect(machine.handle(.tick(at: at(1.2))) == [.restartListening, .send("Wait", tag(1))])
    }

    @Test func stopSpeakingAndMute() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        _ = machine.handle(.turnEnded(answer: ["Answer."], question: nil))
        #expect(machine.handle(.stopSpeakingTapped) == [.stopSpeaking])
        _ = machine.handle(.heard("half a", at: at(0)))
        #expect(machine.handle(.muteToggled) == [.stopListening])
        #expect(machine.transcript == "")
        #expect(machine.handle(.heard("ignored", at: at(0.5))) == [])
        #expect(machine.handle(.tick(at: at(5))) == [])
        #expect(machine.handle(.muteToggled) == [.restartListening])
    }

    @Test func aFailedSendCanBeRetried() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        _ = machine.handle(.heard("Run it", at: at(0)))
        _ = machine.handle(.tick(at: at(1)))
        _ = machine.handle(.sendFailed(tag(1)))
        #expect(machine.sendFailed)
        #expect(machine.canRetry)
        #expect(machine.phase == .listening)
        #expect(machine.handle(.retryTapped) == [.send("Run it", tag(1, attempt: 2))])
        #expect(!machine.sendFailed)
        _ = machine.handle(.sent(tag(1, attempt: 2)))
        #expect(!machine.canRetry)
        #expect(machine.handle(.retryTapped) == [])
    }

    @Test func aSendThatNeverAnswersTimesOutIntoARetry() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        _ = machine.handle(.heard("Run it", at: at(0)))
        _ = machine.handle(.tick(at: at(1)))
        #expect(machine.phase == .sending)
        _ = machine.handle(.tick(at: at(1.1)))
        _ = machine.handle(.tick(at: at(30)))
        #expect(machine.phase == .sending)
        _ = machine.handle(.tick(at: at(31.1)))
        #expect(machine.phase == .listening)
        #expect(machine.sendFailed)
        // It went through after all.
        _ = machine.handle(.sent(tag(1)))
        #expect(!machine.sendFailed)
    }

    @Test func aDeniedMicMutesWithANotice() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        #expect(machine.handle(.recordingFailed(.notAllowed)) == [.stopListening])
        #expect(machine.isMuted)
        #expect(machine.micFailure == .notAllowed)
        #expect(machine.handle(.muteToggled) == [.restartListening])
        #expect(machine.micFailure == nil)
    }

    @Test func aLateSuccessOfAnEarlierSendKeepsTheNewerFailure() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        _ = machine.handle(.heard("Run the tests", at: at(0)))
        _ = machine.handle(.tick(at: at(1)))
        _ = machine.handle(.tick(at: at(1.1)))
        _ = machine.handle(.tick(at: at(31.1)))
        #expect(machine.sendFailed)
        _ = machine.handle(.heard("Also run the linter", at: at(32)))
        _ = machine.handle(.tick(at: at(33)))
        // The composer refuses it while the first is in flight.
        _ = machine.handle(.sendFailed(tag(2)))
        _ = machine.handle(.sent(tag(1)))
        #expect(machine.sendFailed)
        #expect(machine.handle(.retryTapped) == [.send("Also run the linter", tag(2, attempt: 3))])
    }

    @Test func aTimedOutSendIsRetriedOnlyOnceItsRequestSettles() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        _ = machine.handle(.heard("Run it", at: at(0)))
        _ = machine.handle(.tick(at: at(1)))
        _ = machine.handle(.tick(at: at(1.1)))
        _ = machine.handle(.tick(at: at(31.1)))
        #expect(machine.sendFailed)
        // The composer would refuse it and say "send failed" again.
        #expect(!machine.canRetry)
        #expect(machine.handle(.retryTapped) == [])
        _ = machine.handle(.sendFailed(tag(1)))
        #expect(machine.handle(.retryTapped) == [.send("Run it", tag(1, attempt: 2))])
    }

    @Test func anEarlierSendsResultDoesNotSettleTheNewerSend() {
        for earlierSucceeds in [true, false] {
            var machine = VoiceModeMachine(pause: .seconds(1))
            _ = machine.handle(.heard("Run the tests", at: at(0)))
            _ = machine.handle(.tick(at: at(1)))
            _ = machine.handle(.turnEnded(answer: ["Working on it."], question: nil))
            _ = machine.handle(.speechFinished)
            _ = machine.handle(.heard("Also run the linter", at: at(2)))
            _ = machine.handle(.tick(at: at(3)))
            _ = machine.handle(earlierSucceeds ? .sent(tag(1)) : .sendFailed(tag(1)))
            #expect(machine.phase == .sending)
            #expect(!machine.sendFailed)
            _ = machine.handle(.sendFailed(tag(2)))
            #expect(machine.handle(.retryTapped) == [.send("Also run the linter", tag(2, attempt: 3))])
        }
    }

    @Test func aRetryDuringAReadingStopsIt() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        _ = machine.handle(.heard("Run it", at: at(0)))
        _ = machine.handle(.tick(at: at(1)))
        _ = machine.handle(.sendFailed(tag(1)))
        _ = machine.handle(.turnEnded(answer: ["Answer."], question: nil))
        #expect(machine.handle(.retryTapped) == [.stopSpeaking, .send("Run it", tag(1, attempt: 2))])
        #expect(machine.phase == .sending)
    }

    @Test func aMicFailureKeepsTheFailedSendsRetry() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        _ = machine.handle(.heard("Run it", at: at(0)))
        _ = machine.handle(.tick(at: at(1)))
        _ = machine.handle(.sendFailed(tag(1)))
        _ = machine.handle(.recordingFailed(.failed))
        #expect(machine.sendFailed)
        #expect(machine.micFailure == .failed)
        _ = machine.handle(.muteToggled)
        #expect(machine.micFailure == nil)
        #expect(machine.handle(.retryTapped) == [.send("Run it", tag(1, attempt: 2))])
    }

    @Test func whatWasHeardBeforeTheRecordingEndedSendsWithTheMicOff() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        _ = machine.handle(.heard("Run it", at: at(0)))
        #expect(machine.handle(.recordingEnded) == [])
        #expect(machine.handle(.tick(at: at(1))) == [.send("Run it", tag(1))])
        #expect(machine.isMuted)
    }

    @Test func stepsAreSpokenOnlyWhenOnAndQuiet() {
        var off = VoiceModeMachine(pause: .seconds(1))
        #expect(off.handle(.step("Running tests")) == [])
        var on = VoiceModeMachine(pause: .seconds(1), speaksSteps: true)
        _ = on.handle(.heard("I was say", at: at(0)))
        #expect(on.handle(.step("Running tests")) == [])
        _ = on.handle(.tick(at: at(1)))
        _ = on.handle(.sent(tag(1)))
        #expect(on.handle(.step("Running tests")) == [.speak(["Running tests"])])
    }

    // MARK: Questions

    let form = QuestionForm(
        toolID: "toolu_q",
        questions: [
            QuestionPrompt(header: "Store", question: "Which database?", options: [
                QuestionOption(label: "Postgres", description: ""), QuestionOption(label: "SQLite", description: ""),
            ]),
            QuestionPrompt(header: "Tests", question: "Add tests?", options: [
                QuestionOption(label: "Yes", description: ""), QuestionOption(label: "Later", description: ""),
            ]),
        ],
        status: .completed,
        isOpen: true,
        previousResponseText: nil
    )

    @Test func aQuestionIsReadWithNumberedOptionsAndAnsweredByVoice() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        let read = machine.handle(.turnEnded(answer: ["I need a choice."], question: form))
        #expect(read == [.speak(["I need a choice.", "Which database?", "Option 1: Postgres.", "Option 2: SQLite.", "Say a number or a name."])])
        _ = machine.handle(.speechFinished)

        _ = machine.handle(.heard("the second one", at: at(0)))
        #expect(machine.handle(.tick(at: at(1))) == [.restartListening, .speak(["You chose SQLite. Say yes to send it, or tap it."])])
        #expect(machine.question?.proposed == 1)
        _ = machine.handle(.speechFinished)

        _ = machine.handle(.heard("Yes.", at: at(2)))
        let next = machine.handle(.tick(at: at(3)))
        #expect(next == [.restartListening, .speak(["Add tests?", "Option 1: Yes.", "Option 2: Later.", "Say a number or a name."])])
        _ = machine.handle(.speechFinished)

        // An option labelled "Yes" is chosen by a tap.
        #expect(machine.handle(.optionTapped(0)) == [.submitAnswer("1. Store: SQLite\n2. Tests: Yes", tag(1))])
        #expect(machine.question == nil)
        #expect(machine.phase == .sending)
    }

    @Test func noTakesBackTheProposalAndNothingMatchedAsksAgain() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        _ = machine.handle(.turnEnded(answer: [], question: form))
        _ = machine.handle(.heard("Postgres", at: at(0)))
        _ = machine.handle(.tick(at: at(1)))
        _ = machine.handle(.heard("No", at: at(2)))
        #expect(machine.handle(.tick(at: at(3))) == [.restartListening, .speak(["Okay. Which option?"])])
        #expect(machine.question?.proposed == nil)
        _ = machine.handle(.heard("purple", at: at(4)))
        #expect(machine.handle(.tick(at: at(5))) == [.restartListening, .speak(["I did not catch an option. Say its number or name."])])
        _ = machine.handle(.heard("no, the second", at: at(6)))
        _ = machine.handle(.tick(at: at(7)))
        #expect(machine.question?.proposed == 1)
    }

    @Test func anAnsweredOrOlderCardIsNotRead() {
        var answered = form
        answered.previousResponseText = "Postgres"
        var machine = VoiceModeMachine(pause: .seconds(1))
        #expect(machine.handle(.turnEnded(answer: ["Done."], question: answered)) == [.speak(["Done."])])
        #expect(machine.question == nil)
    }

    @Test func aSecretQuestionBlocksTheNextSpokenMessage() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        _ = machine.handle(.turnEnded(answer: ["Which?"], question: nil, asksForSecret: true))
        _ = machine.handle(.speechFinished)
        _ = machine.handle(.heard("the secret", at: at(0)))
        #expect(machine.handle(.tick(at: at(1))) == [.restartListening, .speak([L10n.string("voice.question.secret")])])

        _ = machine.handle(.speechFinished)
        _ = machine.handle(.agentBusyChanged(true))
        _ = machine.handle(.turnEnded(answer: ["Done."], question: nil))
        _ = machine.handle(.speechFinished)
        _ = machine.handle(.heard("Run the tests", at: at(2)))
        #expect(machine.handle(.tick(at: at(3))) == [.restartListening, .send("Run the tests", tag(1))])
    }

    @Test func aTapOnTheCardEndsTheVoiceAnswer() {
        var machine = VoiceModeMachine(pause: .seconds(1))
        _ = machine.handle(.turnEnded(answer: [], question: form))
        #expect(machine.question != nil)
        _ = machine.handle(.agentBusyChanged(true))
        #expect(machine.question == nil)
    }
}
