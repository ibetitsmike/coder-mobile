package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.optionalRequest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

internal enum class SignInWait { Waiting, Abandoned }

internal sealed interface Blocker {
    object Check : Blocker
    object NoName : Blocker
    object BadName : Blocker
    data class SignIn(val id: String, val name: String) : Blocker
    object Form : Blocker
    data class Missing(val name: String, val title: String) : Blocker
    data class Invalid(val name: String, val title: String) : Blocker
}

internal fun blockerText(blocker: Blocker, format: NoticeFormat): String = when (blocker) {
    Blocker.Check, Blocker.Form -> format.text(R.string.create_blocker_check)
    Blocker.NoName -> format.text(R.string.create_blocker_no_name)
    Blocker.BadName -> format.text(R.string.create_blocker_bad_name)
    is Blocker.SignIn -> format.text(R.string.create_blocker_sign_in, blocker.name)
    is Blocker.Missing -> format.text(R.string.create_blocker_missing, blocker.title)
    is Blocker.Invalid -> format.text(R.string.create_blocker_invalid, blocker.title)
}

internal class CreateWorkspaceForm(
    template: CreatableTemplate,
    private val creation: WorkspaceCreation,
    scope: CoroutineScope,
    private val refresh: () -> Unit,
) : ParameterValues(scope, creates = true) {
    var template by mutableStateOf(template)
        private set
    var loaded by mutableStateOf(false)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    var presets by mutableStateOf<List<WorkspacePreset>>(emptyList())
        private set
    var presetId by mutableStateOf<String?>(null)
        private set
    var showsPreset by mutableStateOf(false)
    var signIns by mutableStateOf<List<TemplateSignIn>>(emptyList())
        private set
    private val waitState = mutableStateMapOf<String, SignInWait>()
    val waits: Map<String, SignInWait> get() = waitState
    private val nameState = mutableStateOf("")
    var name: String
        get() = nameState.value
        set(value) {
            nameState.value = value
            submitFailure = null
        }
    var suggestion by mutableStateOf(suggestedName())
        private set
    var submitting by mutableStateOf(false)
        private set
    var submitFailure by mutableStateOf<Exception?>(null)
        private set
    var created by mutableStateOf<Workspace?>(null)
        private set
    private var loading: Job? = null
    private val signInJobs = mutableMapOf<String, Job>()

    override val canUpdate = true
    override val editing get() = loaded && !submitting && created == null
    override suspend fun evaluate(inputs: Map<String, String>): ParametersAnswer =
        creation.evaluate(template.activeVersion, inputs)

    val rows get() = parameters.filter { parameter ->
        !fixed(parameter.name) || showsPreset || parameter.missing || parameter.problems.isNotEmpty() ||
            valueProblem(parameter)
    }
    val dashboard get() = creation.dashboard(template)
    val canSubmit get() = editing && !evaluating && evaluationFailure == null && name.isNotEmpty() &&
        nameProblem(name) == null && signIns.all { it.done || it.optional } && complete

    private fun valueProblem(parameter: FormParameter): Boolean {
        val value = value(parameter.name)
        return value != parameter.value || !parameter.passes(value)
    }

    val blocker: Blocker?
        get() {
            if (canSubmit || !editing || evaluating) return null
            if (evaluationFailure != null) return Blocker.Check
            if (name.isEmpty()) return Blocker.NoName
            if (nameProblem(name) != null) return Blocker.BadName
            val signIn = signIns.firstOrNull { !it.done && !it.optional }
            if (signIn != null) return Blocker.SignIn(signIn.id, signIn.name)
            if (diagnostics.any { it.error }) return Blocker.Form
            val missing = rows.firstOrNull { row ->
                row.diagnostics.any { it.error && it.code == "required" }
            }
            if (missing != null) return Blocker.Missing(missing.name, missing.title)
            val invalid = rows.firstOrNull { row ->
                row.diagnostics.any { it.error && it.code != "required" } || valueProblem(row)
            }
            if (invalid != null) return Blocker.Invalid(invalid.name, invalid.title)
            return null
        }

    fun load() {
        loading?.cancel()
        failure = null
        loading = scope.launch {
            try {
                val fresh = creation.template(template.id)
                coroutineScope {
                    val presets = async { creation.presets(fresh.activeVersion) }
                    val signIns = async { creation.signIns(fresh.activeVersion) }
                    val answer = async { creation.evaluate(fresh.activeVersion, emptyMap()) }
                    val loadedPresets = presets.await()
                    val loadedSignIns = signIns.await()
                    val loadedAnswer = answer.await()
                    template = fresh
                    this@CreateWorkspaceForm.presets = loadedPresets
                    this@CreateWorkspaceForm.signIns = loadedSignIns
                    start(loadedAnswer)
                    loaded = true
                }
                // Do not turn the default preset's first evaluation into a slow wait.
                slowTimerEnabled = false
                try {
                    choosePreset(this@CreateWorkspaceForm.presets.firstOrNull { it.default }?.id)
                } finally {
                    slowTimerEnabled = true
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failure = e
            }
        }
    }

    fun choosePreset(id: String?) {
        if (!editing) return
        val selected = presets.firstOrNull { it.id == id }
        presetId = selected?.id
        applyPreset(selected?.values.orEmpty())
    }

    fun useSuggestion() {
        if (!editing) return
        name = suggestion
        suggestion = suggestedName()
    }

    fun submit(): Job? {
        if (!canSubmit) return null
        commitDrafts()
        submitting = true
        submitFailure = null
        return scope.launch {
            try {
                evaluation?.join()
                if (!complete || evaluationFailure != null) return@launch
                created = creation.create(template.activeVersion, name, values, presetId)
                refresh()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                submitFailure = e
                if (e !is HttpFailure) refresh()
            } finally {
                submitting = false
            }
        }
    }

    fun close() {
        loading?.cancel()
        signInJobs.values.forEach { it.cancel() }
        if (!submitting) evaluation?.cancel()
    }

    fun awaitSignIn(id: String) {
        signInJobs[id]?.cancel()
        waitState[id] = SignInWait.Waiting
        signInJobs[id] = scope.launch {
            repeat(60) {
                delay(1_000)
                refreshSignIns()
                if (waitState[id] != SignInWait.Waiting) return@launch
            }
            if (waitState[id] == SignInWait.Waiting) waitState[id] = SignInWait.Abandoned
        }
    }

    suspend fun refreshSignIns() {
        if (!loaded) return
        if (signIns.all { it.done || it.optional } && waitState.values.none { it == SignInWait.Waiting }) return
        val fresh = optionalRequest { creation.signIns(template.activeVersion) } ?: return
        signIns = fresh
        for (signIn in fresh) if (signIn.done) waitState.remove(signIn.id)
    }
}
