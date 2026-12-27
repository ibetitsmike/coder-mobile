package com.coder.agents.files

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import okio.ByteString
import okio.ByteString.Companion.toByteString

internal sealed interface Content {
    data object None : Content
    data object Counting : Content
    data class Counted(val value: Int, val more: Boolean) : Content
    data class Failed(val error: Exception) : Content
}

internal data class DeleteQuestion(
    val folder: ByteString,
    val name: ByteString,
    val kind: FileKind,
    val link: Boolean,
) {
    val all: Boolean get() = kind == FileKind.Folder && !link
    var content by mutableStateOf<Content>(Content.None)
}

internal data class NewFolder(val folder: ByteString) {
    var error by mutableStateOf<Exception?>(null)
    var running by mutableStateOf(false)
}

internal class FileEditing(
    private val changes: FileChanges,
    private val scope: CoroutineScope,
    private val changed: () -> Unit,
) {
    var question by mutableStateOf<DeleteQuestion?>(null)
        private set
    var newFolder by mutableStateOf<NewFolder?>(null)
        private set
    var notice by mutableStateOf<Exception?>(null)
        private set
    var noticeQuestion: DeleteQuestion? = null
        private set
    var deleting by mutableStateOf(false)
        private set

    private var countJob: Job? = null
    private var deleteJob: Job? = null
    private var folderJob: Job? = null
    private var closeRequested = false

    fun ask(folder: ByteString, entry: FileEntry) {
        if (deleting) return
        clearNotice()
        countJob?.cancel()
        countJob = null
        val location = fileEntryLocation(folder, entry)
        val asked = DeleteQuestion(location.first, location.second, entry.kind, entry.link)
        question = asked
        if (asked.all) {
            asked.content = Content.Counting
            count(asked)
        }
    }

    private fun count(asked: DeleteQuestion) {
        countJob = scope.launch {
            try {
                val result = changes.count(asked.folder, asked.name, 1_000)
                if (question === asked && asked.content is Content.Counting) {
                    asked.content = Content.Counted(result.value, result.more)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (question === asked) asked.content = Content.Failed(e)
            }
            closeIfIdle()
        }
    }

    fun delete() {
        clearNotice()
        val asked = question ?: return
        if (deleting || asked.content !is Content.None && asked.content !is Content.Counted) return
        deleting = true
        deleteJob = scope.launch {
            var refresh = false
            try {
                changes.delete(asked.folder, asked.name, asked.all)
                if (question === asked) question = null
                refresh = true
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (question === asked) question = null
                notice = e
                noticeQuestion = asked
                refresh = e is ChangeUnknown || e is FileFailure && e.end !in untouched
            }
            deleting = false
            deleteJob = null
            closeIfIdle()
            if (refresh) changed()
        }
        // The page never cancels this job. Closing only defers the change session.
    }

    fun dismiss() {
        if (deleting) return
        countJob?.cancel()
        countJob = null
        question = null
        clearNotice()
        closeIfIdle()
    }

    fun askFolder(folder: ByteString) {
        if (newFolder?.running == true) return
        clearNotice()
        newFolder = NewFolder(folder)
    }

    fun dismissFolder() {
        if (newFolder?.running == true) return
        newFolder = null
    }

    fun createFolder(text: String) {
        val state = newFolder ?: return
        if (state.running) return
        clearNotice()
        val name = fileName(text)
        if (name == null) {
            state.error = FileFailure(FileEnd.Name, "")
            return
        }
        state.error = null
        state.running = true
        folderJob = scope.launch {
            var refresh = false
            try {
                changes.newFolder(state.folder, name)
                if (newFolder === state) newFolder = null
                refresh = true
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (newFolder === state) state.error = e
                refresh = e.refreshesFiles()
            }
            state.running = false
            folderJob = null
            closeIfIdle()
            if (refresh) changed()
        }
    }

    fun dismissNotice() {
        clearNotice()
    }

    fun attach() {
        closeRequested = false
        val asked = question
        if (asked?.content is Content.Counting && countJob?.isActive != true) count(asked)
    }

    fun close() {
        closeRequested = true
        countJob?.cancel()
        countJob = null
        // The folder can fill up before the page returns, so attach() counts again.
        question?.let { if (it.all && !deleting) it.content = Content.Counting }
        closeIfIdle()
    }

    private fun closeIfIdle() {
        if (!closeRequested || deleteJob?.isActive == true || folderJob?.isActive == true) return
        changes.close()
        closeRequested = false
    }

    private fun clearNotice() {
        notice = null
        noticeQuestion = null
    }
}

internal fun fileEntryLocation(folder: ByteString, entry: FileEntry): Pair<ByteString, ByteString> {
    val bytes = entry.name.toByteArray()
    val slash = bytes.indexOfLast { it == '/'.code.toByte() }
    if (slash < 0) return folder to entry.name
    val parent = bytes.copyOfRange(0, slash)
    val actualFolder = if (parent.isEmpty()) folder else folder.child(parent.toByteString())
    return actualFolder to bytes.copyOfRange(slash + 1, bytes.size).toByteString()
}

/** The script answers these before it deletes anything. A folder can also fail halfway. */
private val untouched = setOf(FileEnd.Home, FileEnd.Mount, FileEnd.Name, FileEnd.Denied)

private fun Exception.refreshesFiles(): Boolean = when (this) {
    is ChangeUnknown -> true
    is FileFailure -> end == FileEnd.Gone || end == FileEnd.Moved
    else -> false
}
