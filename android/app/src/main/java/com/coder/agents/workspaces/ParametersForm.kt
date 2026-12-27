package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.optionalRequest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

// The parameters form of one workspace (WorkspaceParametersPage.tsx, DECISIONS
// P33 to P36).
internal class ParametersForm(
    val row: Workspace,
    // The web's ?templateVersionId=: a form on another version is an update.
    private val requested: String?,
    private val builds: WorkspaceBuilds,
    scope: CoroutineScope,
) : ParameterValues(scope, creates = false) {
    var loaded by mutableStateOf(false)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    override var canUpdate by mutableStateOf(false)
        private set
    var version = row.build.version
        private set
    // Set only for a version other than the latest build's.
    var versionName by mutableStateOf<String?>(null)
        private set
    var submitting by mutableStateOf<WorkspaceAction?>(null)
        private set
    var submitFailure by mutableStateOf<Exception?>(null)
        private set
    // The failed submit had already stopped the workspace.
    var leftStopped by mutableStateOf(false)
        private set
    private var initial = emptyMap<String, String>()
    private var loading: Job? = null

    val edited get() = values != initial || drafts.values.any { it.isNotBlank() }

    // An immutable parameter has a diagnostic, which the user cannot fix
    // (WorkspaceParametersPageView.tsx:151-197).
    val blocked get() = parameters.any { !it.mutable && it.diagnostics.isNotEmpty() }
    val canSubmit get() = submitting == null && valid
    private val valid get() = canUpdate && parameters.isNotEmpty() && complete
    override val editing get() = canUpdate && submitting == null

    override suspend fun evaluate(inputs: Map<String, String>): ParametersAnswer = builds.evaluate(row, checkNotNull(version), inputs)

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
                    initial = values
                    loaded = true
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

    // The values to build with: only mutable parameters are sent
    // (WorkspaceParametersPage.tsx:237-266). A tag still being typed counts, so
    // its evaluation ends before anything stops; null when that finds a problem.
    suspend fun submit(action: WorkspaceAction): Map<String, String>? {
        commitDrafts()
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
}
