package com.coder.agents.git

import com.coder.agents.conversation.ComposerDraft
import com.coder.agents.conversation.FileReference
import com.coder.agents.conversation.LineComment

internal data class GitPanel(
    val selected: GitView? = null,
    val path: String? = null,
    val target: String? = null,
    val comment: LineComment? = null,
    // The panel opens on the overview tab; git flows pass false.
    val overview: Boolean = true,
) {
    fun back(): GitPanel? = when {
        comment != null -> copy(comment = null)
        path != null -> copy(path = null, target = null)
        else -> null
    }
}

internal fun WorkingTree.findFile(target: String): GitPanel? {
    val relative = target.removePrefix("./")
    return repositories.values.mapNotNull { repo ->
        val path = relative.removePrefix(repo.root.trimEnd('/') + "/")
        repo.files.firstOrNull { it.path == path || it.oldPath == path }?.let {
            GitPanel(GitView.Working(repo.root), it.path, overview = false)
        }
    }.singleOrNull()
}

internal val DiffLine.number get() = newNumber ?: oldNumber

internal fun DiffFile.reference(from: Int, to: Int): FileReference? {
    val start = lines.getOrNull(from) ?: return null
    val end = lines.getOrNull(to) ?: return null
    val last = end.number ?: return null
    val deleted = end.kind == '-'
    val first = if ((start.kind == '-') == deleted) start.number ?: return null else last
    val range = minOf(first, last)..maxOf(first, last)
    val content = lines.subList(minOf(from, to), maxOf(from, to) + 1).filter { line ->
        val number = if (deleted) line.oldNumber else line.newNumber
        number != null && number in range
    }.joinToString("\n") { it.text }
    return FileReference(path, range.first, range.last, content)
}

internal fun DiffFile.markedLines(comments: List<LineComment>): Set<Int> {
    val refs = comments.map { it.reference }.filter { it.path == path }
    if (refs.isEmpty()) return emptySet()
    val contents = refs.map { it.content.lines() }
    return lines.indices.filterTo(mutableSetOf()) { index ->
        val line = lines[index]
        val number = line.number ?: return@filterTo false
        refs.indices.any { i ->
            val ref = refs[i]
            number in ref.first..ref.last && contents[i].getOrNull(number - ref.first) == line.text
        }
    }
}

internal fun ComposerDraft.addComment(comment: LineComment) = copy(comments = comments + comment.copy(position = text.length))

internal fun ComposerDraft.appendCommit(prompt: String) = copy(text = if (text.isEmpty()) prompt else "$text\n\n$prompt")
