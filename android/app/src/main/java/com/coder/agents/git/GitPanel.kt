package com.coder.agents.git

import com.coder.agents.conversation.ComposerDraft
import com.coder.agents.conversation.FileReference
import com.coder.agents.conversation.LineComment
import com.coder.agents.conversation.PanelTab

internal data class GitPanel(
    val selected: GitView? = null,
    val path: String? = null,
    val target: String? = null,
    val comment: LineComment? = null,
    // The other tabs cover the Git tab.
    val tab: PanelTab = PanelTab.Git,
) {
    fun back(): GitPanel? = when {
        comment != null -> copy(comment = null)
        path != null -> GitPanel(selected)
        else -> null
    }
}

/** The file after [path], and the first one after the last. */
internal fun List<DiffFile>.next(path: String): String? =
    if (size < 2) null else get((indexOfFirst { it.path == path } + 1) % size).path

internal fun WorkingTree.findFile(target: String): GitPanel? {
    val relative = target.removePrefix("./")
    return repositories.values.mapNotNull { repo ->
        val path = relative.removePrefix(repo.root.trimEnd('/') + "/")
        repo.files.firstOrNull { it.path == path || it.oldPath == path }?.let {
            GitPanel(GitView.Working(repo.root), it.path)
        }
    }.singleOrNull()
}

internal val DiffLine.number get() = newNumber ?: oldNumber

/** [old] is the side a comment was made on, where the view shows both. Without it, a deleted line at the end means the old one. */
internal fun DiffFile.reference(from: Int, to: Int, old: Boolean? = null): FileReference? {
    val start = lines.getOrNull(from) ?: return null
    val end = lines.getOrNull(to) ?: return null
    val before = old ?: (end.kind == '-')
    fun DiffLine.shown() = if (before) oldNumber else newNumber
    val last = end.shown() ?: return null
    val first = if (old != null || (start.kind == '-') == before) start.shown() ?: return null else last
    val range = minOf(first, last)..maxOf(first, last)
    val content = lines.subList(minOf(from, to), maxOf(from, to) + 1).filter { line ->
        line.shown().let { it != null && it in range }
    }.joinToString("\n") { it.text }
    return FileReference(path, range.first, range.last, content)
}

// A reference does not say which side it is from, so the side with more of its text gets the marks.
internal fun DiffFile.markedLines(comments: List<LineComment>): Set<Int> = buildSet {
    for (reference in comments.map { it.reference }.filter { it.path == path }) {
        val content = reference.content.lines()
        fun side(shown: (DiffLine) -> Int?) = lines.indices.filter { index ->
            val number = shown(lines[index])
            number != null && number in reference.first..reference.last && content.getOrNull(number - reference.first) == lines[index].text
        }
        val new = side(DiffLine::newNumber)
        val old = side(DiffLine::oldNumber)
        addAll(if (old.size > new.size) old else new)
    }
}

internal fun ComposerDraft.addComment(comment: LineComment) = copy(comments = comments + comment.copy(position = text.length))

internal fun ComposerDraft.appendCommit(prompt: String) = copy(text = if (text.isEmpty()) prompt else "$text\n\n$prompt")
