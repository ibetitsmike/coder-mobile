package com.coder.agents.workspaces

import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ParameterValuesTest {
    private class TestParameterValues(
        scope: CoroutineScope,
        creates: Boolean = true,
        var answer: suspend (Map<String, String>) -> ParametersAnswer,
    ) : ParameterValues(scope, creates) {
        override val canUpdate = true
        override val editing = true
        val asked = mutableListOf<Map<String, String>>()

        fun open(answer: ParametersAnswer) {
            start(answer)
        }

        override suspend fun evaluate(inputs: Map<String, String>): ParametersAnswer {
            asked += inputs
            return answer(inputs)
        }
    }

    private fun dropdown(name: String, value: String, vararg options: String) = FormParameter(
        name = name,
        title = name,
        control = ParameterControl.Dropdown,
        value = value,
        options = options.map { ParameterOption(it, "", it) },
    )

    private fun switch(name: String, value: String, mutable: Boolean = true) = FormParameter(
        name = name,
        title = name,
        control = ParameterControl.Switch,
        value = value,
        mutable = mutable,
    )

    private fun echo(parameters: List<FormParameter>): suspend (Map<String, String>) -> ParametersAnswer = { inputs ->
        ParametersAnswer(parameters.map { it.copy(value = inputs[it.name] ?: it.value) })
    }

    @Test fun `a preset replaces the evaluation of the preset before it`() = runTest {
        val size = dropdown("size", "small", "small", "large")
        val deferred = CompletableDeferred<Unit>()
        val form = TestParameterValues(this, answer = { inputs ->
            if (inputs["size"] == "large") deferred.await()
            ParametersAnswer(parameters = listOf(size.copy(value = inputs["size"] ?: size.value)))
        })
        form.open(ParametersAnswer(parameters = listOf(size)))

        form.applyPreset(mapOf("size" to "large"))
        runCurrent()
        form.applyPreset(mapOf("size" to "small"))
        deferred.complete(Unit)
        advanceUntilIdle()

        assertEquals("small", form.value("size"))
        assertEquals("small", form.parameters.single().value)
        assertEquals(listOf(mapOf("size" to "large"), mapOf("size" to "small")), form.asked)
    }

    @Test fun `going back to the last good values clears a failure`() = runTest {
        val size = dropdown("size", "small", "small", "large")
        val form = TestParameterValues(this, answer = { inputs ->
            if (inputs["size"] == "large") throw IOException()
            ParametersAnswer(parameters = listOf(size.copy(value = inputs["size"] ?: size.value)))
        })
        form.open(ParametersAnswer(parameters = listOf(size)))

        form.applyPreset(mapOf("size" to "large"))
        advanceUntilIdle()
        assertTrue(form.evaluationFailure is IOException)
        form.applyPreset(mapOf("size" to "small"))
        advanceUntilIdle()

        assertNull(form.evaluationFailure)
    }

    @Test fun `only the values that were set are evaluated`() = runTest {
        val region = dropdown("region", "us", "us", "eu")
        val size = dropdown("size", "small", "small", "large")
        val form = TestParameterValues(this, answer = echo(listOf(region, size)))
        form.open(ParametersAnswer(parameters = listOf(region, size)))

        form.set("region", "eu")
        advanceUntilIdle()

        assertEquals(listOf(mapOf("region" to "eu")), form.asked)
        assertEquals(mapOf("region" to "eu", "size" to "small"), form.values)
    }

    @Test fun `a preset sets its values and locks them until none is chosen`() = runTest {
        val size = dropdown("size", "small", "small", "large")
        val form = TestParameterValues(this, answer = echo(listOf(size)))
        form.open(ParametersAnswer(parameters = listOf(size)))

        form.applyPreset(mapOf("size" to "large"))
        advanceUntilIdle()
        assertEquals(listOf(mapOf("size" to "large")), form.asked)
        assertTrue(form.fixed("size"))

        form.set("size", "small")
        advanceUntilIdle()
        assertEquals(listOf(mapOf("size" to "large")), form.asked)
        assertEquals("large", form.value("size"))

        form.applyPreset(emptyMap())
        advanceUntilIdle()
        assertFalse(form.fixed("size"))
        assertEquals(1, form.asked.size)
        assertEquals("large", form.value("size"))

        form.set("size", "small")
        advanceUntilIdle()
        assertEquals(listOf(mapOf("size" to "large"), mapOf("size" to "small")), form.asked)
        assertEquals("small", form.value("size"))
    }

    @Test fun `a preset sets a parameter that a later answer adds`() = runTest {
        val size = dropdown("size", "small", "small", "large")
        val gpu = dropdown("gpu", "no", "no", "yes")
        val form = TestParameterValues(this, answer = { inputs ->
            val parameters = mutableListOf(size.copy(value = inputs["size"] ?: size.value))
            if (inputs["size"] == "large") {
                parameters += gpu.copy(value = inputs["gpu"] ?: gpu.value)
            }
            ParametersAnswer(parameters)
        })
        form.open(ParametersAnswer(parameters = listOf(size)))

        form.applyPreset(mapOf("gpu" to "yes", "size" to "large"))
        advanceUntilIdle()

        assertEquals(listOf(
            mapOf("size" to "large"),
            mapOf("size" to "large", "gpu" to "yes"),
        ), form.asked)
        assertEquals("yes", form.value("gpu"))
    }

    @Test fun `a preset value that the server refuses is asked once`() = runTest {
        val size = dropdown("size", "small", "small", "large")
        val form = TestParameterValues(this, answer = {
            ParametersAnswer(parameters = listOf(size.copy(value = "small")))
        })
        form.open(ParametersAnswer(parameters = listOf(size)))

        form.applyPreset(mapOf("size" to "large"))
        advanceUntilIdle()

        assertEquals(listOf(mapOf("size" to "large")), form.asked)
        assertEquals(1, form.asked.size)
    }

    @Test fun `the same preset is asked again after a failed evaluation`() = runTest {
        val size = dropdown("size", "small", "small", "large")
        var evaluations = 0
        val form = TestParameterValues(this, answer = { inputs ->
            if (evaluations++ == 0) throw IOException()
            ParametersAnswer(parameters = listOf(size.copy(value = inputs["size"] ?: size.value)))
        })
        form.open(ParametersAnswer(parameters = listOf(size)))

        form.applyPreset(mapOf("size" to "large"))
        advanceUntilIdle()
        assertTrue(form.evaluationFailure is IOException)
        form.applyPreset(mapOf("size" to "large"))
        advanceUntilIdle()

        assertEquals(2, form.asked.size)
        assertNull(form.evaluationFailure)
    }

    @Test fun `an immutable parameter takes a value only in a new workspace`() = runTest {
        val immutable = switch("gpu", "false", mutable = false)
        val creating = TestParameterValues(this, creates = true, answer = echo(listOf(immutable)))
        creating.open(ParametersAnswer(parameters = listOf(immutable)))
        creating.set("gpu", "true")
        advanceUntilIdle()
        assertEquals("true", creating.value("gpu"))
        assertEquals(listOf(mapOf("gpu" to "true")), creating.asked)

        val existing = TestParameterValues(this, creates = false, answer = echo(listOf(immutable)))
        existing.open(ParametersAnswer(parameters = listOf(immutable)))
        existing.set("gpu", "true")
        advanceUntilIdle()
        assertEquals("false", existing.value("gpu"))
        assertTrue(existing.asked.isEmpty())
    }
}
