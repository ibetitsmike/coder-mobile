package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope

// Creating a workspace from one place of the app: the template list, then the
// form. It is no part of a screen, so a rotation keeps what was typed.
internal class WorkspaceCreator(
    val templates: WorkspaceTemplates,
    private val creation: WorkspaceCreation,
    private val scope: CoroutineScope,
    private val refresh: () -> Unit,
) {
    var shown by mutableStateOf(false)
        private set
    var organization by mutableStateOf<String?>(null)
        private set
    var form by mutableStateOf<CreateWorkspaceForm?>(null)
        private set

    fun show(organization: String? = null) {
        this.organization = organization
        shown = true
    }

    fun choose(template: CreatableTemplate) {
        form?.close()
        val next = CreateWorkspaceForm(template, creation, scope, refresh)
        form = next
        next.load()
    }

    fun back() {
        val current = form
        if (current?.submitting == true) return
        if (current == null) close()
        else {
            current.close()
            form = null
        }
    }

    fun close() {
        form?.close()
        form = null
        shown = false
    }
}
