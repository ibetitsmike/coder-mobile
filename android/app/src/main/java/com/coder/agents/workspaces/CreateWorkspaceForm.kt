package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.optionalRequest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

internal enum class SignInWait { Waiting, Abandoned }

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
        !fixed(parameter.name) || showsPreset || parameter.missing || parameter.problems.isNotEmpty()
    }
    val dashboard get() = creation.dashboard(template)
    val canSubmit get() = editing && name.isNotEmpty() && nameProblem(name) == null &&
        signIns.all { it.done || it.optional } && complete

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
                choosePreset(this@CreateWorkspaceForm.presets.firstOrNull { it.default }?.id)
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
                if (!complete) return@launch
                created = creation.create(template.activeVersion, name, values, presetId)
                refresh()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                submitFailure = e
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
            try {
                repeat(60) {
                    delay(1_000)
                    if (waitState[id] != SignInWait.Waiting) return@launch
                    refreshSignIns()
                    if (waitState[id] != SignInWait.Waiting) return@launch
                }
                if (waitState[id] == SignInWait.Waiting) waitState[id] = SignInWait.Abandoned
            } catch (e: CancellationException) {
                throw e
            }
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
