package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

// The values of a template version's parameters and their evaluation. The
// parameters form and the create form share it (DECISIONS P33, P36, P81).
// Values can be secrets: they live in this object and the submit only, never
// in saved state or a log.
internal abstract class ParameterValues(
    protected val scope: CoroutineScope,
    // A new workspace: an immutable parameter takes a value too, and only the
    // values the user or a preset set are evaluated, so the template still
    // derives the others from them (CreateWorkspacePageView.tsx:275-318).
    private val creates: Boolean,
) {
    // Without it the parameters are read-only.
    abstract val canUpdate: Boolean
    // Whether the fields take input now.
    protected abstract val editing: Boolean
    protected abstract suspend fun evaluate(inputs: Map<String, String>): ParametersAnswer

    var parameters by mutableStateOf<List<FormParameter>>(emptyList())
        private set
    var diagnostics by mutableStateOf<List<ParameterDiagnostic>>(emptyList())
        private set
    var values by mutableStateOf<Map<String, String>>(emptyMap())
        private set
    // Text typed into a tag field that is not a tag yet.
    val drafts = mutableStateMapOf<String, String>()
    var evaluationFailure by mutableStateOf<Exception?>(null)
        private set
    // A request includes its debounce wait and any follow-up preset evaluation.
    var evaluating by mutableStateOf(false)
        private set
    var slow by mutableStateOf(false)
        private set
    // Values the user or the build set, which an evaluation leaves alone.
    private var kept = emptySet<String>()
    private var preset by mutableStateOf<Map<String, String>>(emptyMap())
    protected var evaluation: Job? = null
        private set
    private var slowTimer: Job? = null
    private var requestId = 0L
    // The initial template and default preset are still the form's first load.
    protected var slowTimerEnabled = true

    // What an evaluation is asked with.
    val inputs get() = if (creates) values.filterKeys { it in kept } else values

    // Every value evaluated, no error and every validation passed
    // (WorkspaceParametersPageView.tsx:296-311).
    protected val complete: Boolean
        get() = diagnostics.none { it.error } &&
            parameters.all { parameter ->
                val value = value(parameter.name)
                value == parameter.value && parameter.passes(value) && parameter.diagnostics.none { it.error }
            }

    fun value(name: String) = values[name].orEmpty()

    // The chosen preset sets the value, and nothing else can.
    fun fixed(name: String) = name in preset
    fun editable(parameter: FormParameter) = (parameter.mutable || creates) && !parameter.disabled && !fixed(parameter.name)

    // getInitialParameterValues (DynamicParameter.tsx:665-692).
    protected fun start(answer: ParametersAnswer, built: Map<String, String> = emptyMap()) {
        values = answer.parameters.associate { parameter ->
            parameter.name to (built[parameter.name]?.takeIf { !parameter.ephemeral && parameter.accepts(it) } ?: parameter.value)
        }
        kept = built.keys
        parameters = answer.parameters
        diagnostics = answer.diagnostics
    }

    // Typed fields wait 500 ms before they are evaluated, the others do not
    // (WorkspaceParametersPageView.tsx:78-127). A newer edit cancels the older
    // evaluation, so a late answer never replaces it.
    fun set(name: String, value: String) {
        val parameter = parameters.firstOrNull { it.name == name } ?: return
        if (!editing || !editable(parameter) || value == value(name)) return
        kept = kept + name
        values = values + (name to value)
        request(wait = parameter.typed)
    }

    // A preset's values stay set, also in the parameters a later answer adds.
    // Without one the values stay as they are and take input again
    // (CreateWorkspacePageView.tsx:333-405).
    fun applyPreset(values: Map<String, String>) {
        preset = values
        takePreset()
        // A running evaluation has older values, and a failed one left its message.
        if (evaluation?.isActive == true || evaluationFailure != null || parameters.any { value(it.name) != it.value }) request(wait = false)
    }

    // Whether a value changed.
    private fun takePreset(): Boolean {
        val before = values
        for (parameter in parameters) {
            val value = preset[parameter.name] ?: continue
            drafts.remove(parameter.name)
            kept = kept + parameter.name
            values = values + (parameter.name to value)
        }
        return values != before
    }

    private fun request(wait: Boolean) {
        val id = ++requestId
        evaluation?.cancel()
        slowTimer?.cancel()
        evaluating = true
        slow = false
        slowTimer = if (slowTimerEnabled) scope.launch {
            delay(1_000)
            if (id == requestId) slow = true
        } else null
        evaluation = scope.launch {
            try {
                if (wait) delay(500)
                do {
                    apply(evaluate(inputs))
                } while (takePreset())
                if (id == requestId) evaluationFailure = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (id == requestId) evaluationFailure = e
            }
        }.also { job ->
            job.invokeOnCompletion {
                if (id == requestId) {
                    evaluating = false
                    slow = false
                    slowTimer?.cancel()
                    slowTimer = null
                }
            }
        }
    }

    // useSyncFormParameters.ts: a value the user or the build set stays, any
    // other takes the answer's.
    private fun apply(answer: ParametersAnswer) {
        values = answer.parameters.associate { it.name to (values[it.name].takeIf { _ -> it.name in kept } ?: it.value) }
        parameters = answer.parameters
        diagnostics = answer.diagnostics
    }

    fun list(name: String) = stringList(value(name)).orEmpty()

    fun toggle(name: String, value: String) {
        val current = list(name)
        set(name, stringListValue(if (value in current) current - value else current + value))
    }

    // Each part before a comma becomes a tag. Unlike the web, an empty or
    // repeated tag is not added (DECISIONS P36).
    fun draft(name: String, text: String) {
        val parts = text.split(',')
        addTags(name, parts.dropLast(1))
        drafts[name] = parts.last()
    }

    fun commitDraft(name: String) {
        addTags(name, listOf(drafts.remove(name) ?: return))
    }

    private fun addTags(name: String, tags: List<String>) {
        val added = tags.map { it.trim() }.filter { it.isNotEmpty() }
        if (added.isNotEmpty()) set(name, stringListValue((list(name) + added).distinct()))
    }

    protected fun commitDrafts() {
        drafts.keys.toList().forEach(::commitDraft)
    }
}
