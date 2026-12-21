package com.coder.agents.git

import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.DiffRef
import java.net.URI
import java.net.URISyntaxException

internal sealed interface GitView {
    data class Working(val root: String) : GitView
    data class Remote(val ref: DiffRef) : GitView
}

internal class GitViews(chat: ChatSummary, val working: WorkingTree) {
    private val primary = chat.primary?.ref
    val remotes = chat.diffs.filter { it.ref == primary || it.ref.origin.isNotEmpty() || it.ref.branch.isNotEmpty() }
        .associateBy { it.ref }

    fun resolve(selection: GitView?): GitView? {
        when (selection) {
            is GitView.Working -> if (selection.root in working.repositories) return selection
            is GitView.Remote -> if (selection.ref in remotes) return selection
            null -> Unit
        }
        val remote = primary?.takeIf { it in remotes } ?: remotes.keys.firstOrNull()
        return remote?.let(GitView::Remote) ?: working.repositories.keys.firstOrNull()?.let(GitView::Working)
    }

    fun local(view: GitView?) = (view as? GitView.Working)?.let { working.repositories[it.root] }

    fun remote(view: GitView?) = (view as? GitView.Remote)?.let { remotes[it.ref] }

    fun tracked(repo: LocalRepository): ChatDiff? = remotes.values.firstOrNull { row ->
        row.ref.origin == repo.origin && repo.branch.isNotEmpty() && (row.ref.branch.ifBlank { row.headBranch }) == repo.branch
    }
}

internal fun repoLabel(origin: String): String? {
    val path = if ("://" in origin) {
        try {
            URI(origin).path ?: return null
        } catch (_: URISyntaxException) {
            return null
        }
    } else origin.substringAfter(':').substringBefore('?').substringBefore('#')
    return path.split('/').filter(String::isNotEmpty).joinToString("/").removeSuffix(".git").takeIf { it.isNotBlank() }
}
