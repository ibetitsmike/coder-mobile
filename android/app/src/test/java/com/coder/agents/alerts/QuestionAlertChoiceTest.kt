package com.coder.agents.alerts

import com.coder.agents.chats.ChatStatus
import com.coder.agents.conversation.PendingQuestion
import com.coder.agents.conversation.ToolQuestion
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class QuestionAlertChoiceTest {
    private val question = PendingQuestion("q", listOf(ToolQuestion("", "Question", emptyList())), async = true)

    private fun read(id: String = "q", plan: Boolean = false) = Pending(
        if (id.isEmpty()) null else question.copy(id = id), plan,
    )

    private fun decide(
        status: ChatStatus,
        pendingRead: Pending? = read(),
        failed: Boolean = false,
        finishes: Boolean = false,
        alertShown: Boolean = true,
        marked: Boolean = false,
    ) = asyncQuestionAlertDecision(status, question, pendingRead, failed, finishes, alertShown, marked)

    @Test fun `running and interrupting keep the question until it is gone or unreadable`() {
        for (status in listOf(ChatStatus.Running, ChatStatus.Interrupting)) {
            assertEquals(QuestionAlertAction.Keep, decide(status).action)
            assertEquals(QuestionAlertAction.Keep, decide(status, failed = true).action)
            val replaced = decide(status, pendingRead = read("new"))
            assertEquals(QuestionAlertAction.Replace, replaced.action)
            assertNull(replaced.pending)
        }
    }

    @Test fun `waiting and paused choose a replacement or keep an open question`() {
        for (status in listOf(ChatStatus.Waiting, ChatStatus.Paused)) {
            assertEquals(QuestionAlertAction.Keep, decide(status, failed = true).action)

            val newQuestion = decide(status, pendingRead = read("new"))
            assertEquals(QuestionAlertAction.Replace, newQuestion.action)
            assertEquals("new", newQuestion.pending?.question?.id)

            val plan = decide(status, pendingRead = read(id = "", plan = true))
            assertEquals(QuestionAlertAction.Replace, plan.action)
            assertTrue(plan.pending?.plan == true)

            assertEquals(QuestionAlertAction.Replace, decide(status, finishes = true).action)
            assertEquals(QuestionAlertAction.Keep, decide(status).action)
            assertEquals(QuestionAlertAction.Remove, decide(status, pendingRead = read(id = "")).action)
            assertEquals(QuestionAlertAction.Replace,
                decide(status, pendingRead = read(id = ""), finishes = true).action)
        }
    }

    @Test fun `a gone alert is not restored`() {
        for (status in listOf(ChatStatus.Running, ChatStatus.Interrupting)) {
            assertEquals(QuestionAlertAction.Replace, decide(status, alertShown = false).action)
            assertEquals(QuestionAlertAction.Replace, decide(status, failed = true, alertShown = false).action)
            val replaced = decide(status, pendingRead = read("new"), alertShown = false)
            assertEquals(QuestionAlertAction.Replace, replaced.action)
            assertNull(replaced.pending)
        }
        for (status in listOf(ChatStatus.Waiting, ChatStatus.Paused)) {
            assertEquals(QuestionAlertAction.Remove, decide(status, alertShown = false).action)
            assertEquals(QuestionAlertAction.Remove, decide(status, failed = true, alertShown = false).action)
            assertEquals(QuestionAlertAction.Remove,
                decide(status, pendingRead = read(id = ""), alertShown = false).action)

            val newQuestion = decide(status, pendingRead = read("new"), alertShown = false)
            assertEquals(QuestionAlertAction.Replace, newQuestion.action)
            assertEquals("new", newQuestion.pending?.question?.id)

            val plan = decide(status, pendingRead = read(id = "", plan = true), alertShown = false)
            assertEquals(QuestionAlertAction.Replace, plan.action)
            assertTrue(plan.pending?.plan == true)

            assertEquals(QuestionAlertAction.Replace,
                decide(status, finishes = true, alertShown = false).action)
        }
    }

    @Test fun `other statuses use the ordinary replacement path`() {
        for (status in listOf(ChatStatus.Error, ChatStatus.RequiresAction, ChatStatus.Unknown("future"))) {
            assertEquals(QuestionAlertAction.Replace, decide(status, failed = true).action)
        }
    }

    @Test fun `a marked question stays at turn end only while it remains shown`() {
        for (status in listOf(ChatStatus.Waiting, ChatStatus.Paused)) {
            assertEquals(QuestionAlertAction.Keep, decide(status, finishes = true, marked = true).action)
            assertEquals(QuestionAlertAction.Replace,
                decide(status, finishes = true, marked = true, pendingRead = read(id = "")).action)
            assertEquals(QuestionAlertAction.Replace,
                decide(status, finishes = true, marked = true, pendingRead = read("new")).action)
            assertEquals(QuestionAlertAction.Replace,
                decide(status, finishes = true, marked = true, alertShown = false).action)
            assertEquals(QuestionAlertAction.Replace, decide(status, finishes = true).action)
            assertEquals(QuestionAlertAction.Remove,
                decide(status, marked = true, pendingRead = read(id = "")).action)
        }
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test fun `a repeated read makes only one attempt`() = runTest {
        var reads = 0
        val found = waitingQuestion({ false }, retry = false) {
            reads++
            Pending(null, false)
        }
        assertNull(found)
        assertEquals(1, reads)
    }

    @Test fun `waiting question returns, retries, or stops after at most two reads`() = runTest {
        var reads = 0
        val found = waitingQuestion({ false }) {
            reads++
            read()
        }
        assertEquals("q", found?.id)
        assertEquals(1, reads)

        reads = 0
        val later = waitingQuestion({ false }) {
            reads++
            if (reads == 1) Pending(null, false) else read()
        }
        assertEquals("q", later?.id)
        assertEquals(2, reads)

        reads = 0
        val announced = waitingQuestion({ true }) {
            reads++
            read()
        }
        assertNull(announced)
        assertEquals(1, reads)

        reads = 0
        val plan = waitingQuestion({ false }) {
            reads++
            read(plan = true)
        }
        assertNull(plan)
        assertEquals(2, reads)

        reads = 0
        val blocking = waitingQuestion({ false }) {
            reads++
            Pending(question.copy(async = false), false)
        }
        assertNull(blocking)
        assertEquals(2, reads)

        reads = 0
        val recovered = waitingQuestion({ false }) {
            reads++
            if (reads == 1) error("read failed")
            read()
        }
        assertEquals("q", recovered?.id)
        assertEquals(2, reads)

        reads = 0
        val none = waitingQuestion({ false }) {
            reads++
            null
        }
        assertNull(none)
        assertEquals(2, reads)
    }
}
