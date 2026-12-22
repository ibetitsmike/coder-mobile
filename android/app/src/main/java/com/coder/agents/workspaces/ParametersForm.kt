package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.optionalRequest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

// The parameters form of one workspace (WorkspaceParametersPage.tsx, DECISIONS
// P33 to P36). Values can be secrets: they live in this object and the submit
// only, never in saved state or a log.
internal class ParametersForm(
    val row: Workspace,
    // The web's ?templateVersionId=: a form on another version is an update.
    private val requested: String?,
    private val builds: WorkspaceBuilds,
    private val scope: CoroutineScope,
) {
    var loaded by mutableStateOf(false)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    // Without it the parameters are read-only.
    var canUpdate by mutableStateOf(false)
        private set
    var version = row.build.version
        private set
    // Set only for a version other than the latest build's.
    var versionName by mutableStateOf<String?>(null)
        private set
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
    var submitting by mutableStateOf<WorkspaceAction?>(null)
        private set
    var submitFailure by mutableStateOf<Exception?>(null)
        private set
    // The failed submit had already stopped the workspace.
    var leftStopped by mutableStateOf(false)
        private set
    private var initial = emptyMap<String, String>()
    // Values the user or the build set, which an evaluation leaves alone.
    private var kept = emptySet<String>()
    private var loading: Job? = null
    private var evaluation: Job? = null

    val edited get() = values != initial || drafts.values.any { it.isNotBlank() }

    // An immutable parameter has a diagnostic, which the user cannot fix
    // (WorkspaceParametersPageView.tsx:151-197).
    val blocked get() = parameters.any { !it.mutable && it.diagnostics.isNotEmpty() }

    // WorkspaceParametersPageView.tsx:296-311: every value evaluated, no error
    // and every validation passed.
    val canSubmit get() = submitting == null && valid
    private val valid get() = canUpdate && parameters.isNotEmpty() && diagnostics.none { it.error } &&
        parameters.all { parameter ->
            val value = value(parameter.name)
            value == parameter.value && parameter.passes(value) && parameter.diagnostics.none { it.error }
        }

    fun value(name: String) = values[name].orEmpty()

    fun load() {
        loading?.cancel()
        failure = null
        loading = scope.launch {
            try {
                coroutineScope {
                    val access = builds.access(row)
                    val target = target(access)
                    val name = async {
                        if (target == row.build.version) null else optionalRequest { builds.versionName(target) }
                    }
                    val built = builds.parameters(row.build.id)
                    val answer = builds.evaluate(row, target, built)
                    canUpdate = access.update
                    version = target
                    versionName = name.await()
                    start(answer, built)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failure = e
            }
        }
    }

    // resolveTemplateVersionId (WorkspaceParametersPage.tsx:31-52). The web's
    // updateWorkspaceVersion permission is the same check as orphaning.
    private fun target(access: WorkspaceAccess): String = checkNotNull(
        if (row.requiresActiveVersion && !access.orphan) row.activeVersion else requested ?: row.build.version)

    // getInitialParameterValues (DynamicParameter.tsx:665-692).
    private fun start(answer: ParametersAnswer, built: Map<String, String>) {
        values = answer.parameters.associate { parameter ->
            parameter.name to (built[parameter.name]?.takeIf { !parameter.ephemeral && parameter.accepts(it) } ?: parameter.value)
        }
        initial = values
        kept = built.keys
        parameters = answer.parameters
        diagnostics = answer.diagnostics
        loaded = true
    }

    // Typed fields wait 500 ms before they are evaluated, the others do not
    // (WorkspaceParametersPageView.tsx:78-127). A newer edit cancels the older
    // evaluation, so a late answer never replaces it.
    fun set(name: String, value: String) {
        val parameter = parameters.firstOrNull { it.name == name } ?: return
        if (!canUpdate || submitting != null || !parameter.editable || value == value(name)) return
        kept = kept + name
        values = values + (name to value)
        evaluation?.cancel()
        evaluation = scope.launch {
            try {
                if (parameter.typed) delay(500)
                apply(builds.evaluate(row, checkNotNull(version), values))
                evaluationFailure = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                evaluationFailure = e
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

    // The values to build with: only mutable parameters are sent
    // (WorkspaceParametersPage.tsx:237-266). A tag still being typed counts, so
    // its evaluation ends before anything stops; null when that finds a problem.
    suspend fun submit(action: WorkspaceAction): Map<String, String>? {
        drafts.keys.toList().forEach(::commitDraft)
        submitting = action
        submitFailure = null
        leftStopped = false
        evaluation?.join()
        if (!valid) {
            submitting = null
            return null
        }
        return parameters.filter { it.mutable }.associate { it.name to value(it.name) }
    }

    fun failed(error: Exception, stopped: Boolean) {
        submitting = null
        submitFailure = error
        leftStopped = stopped
    }

    fun close() {
        loading?.cancel()
        // A submit still waits for it.
        if (submitting == null) evaluation?.cancel()
    }

    val expired get() = failure is SessionExpired || evaluationFailure is SessionExpired
}
