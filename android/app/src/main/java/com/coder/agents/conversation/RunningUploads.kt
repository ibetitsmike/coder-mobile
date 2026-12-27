package com.coder.agents.conversation

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.getAndUpdate
import kotlinx.coroutines.flow.update

/** A file transfer whose bytes can be counted without exposing its name. */
internal class RunningUpload(
    val source: LocalFile? = null,
    var size: Long?,
    val download: Boolean = false,
    sent: Long = 0,
    internal val token: Any = Any(),
) {
    private var localSent = sent

    var sent: Long
        get() = source?.sent ?: localSent
        set(value) { localSent = value }

    constructor(sent: Long, size: Long?, download: Boolean) : this(null, size, download, sent)

    internal fun snapshot() = RunningUpload(source, size, download, sent, token)
}

internal enum class TransferKind { Uploads, Downloads, Both }

internal val List<RunningUpload>.kind: TransferKind
    get() = when {
        isEmpty() || none { it.download } -> TransferKind.Uploads
        all { it.download } -> TransferKind.Downloads
        else -> TransferKind.Both
    }

/** The files that transfer now, in every chat and window, for the job that keeps the app running meanwhile. */
internal object RunningUploads {
    private val running = MutableStateFlow(emptyList<RunningUpload>())
    val files: StateFlow<List<RunningUpload>> get() = running

    /** Called as the first file begins. */
    @Volatile var onBegin: () -> Unit = {}

    /** A new chat tracks its files until it exists, so each of them can already be listed. */
    suspend fun <T> track(files: List<DraftFile>, block: suspend () -> T): T {
        val added = files.mapNotNull { file ->
            file.source?.let { RunningUpload(it, file.info?.size?.takeIf { size -> file.workspace && size > 0 }) }
        }.filter { file -> running.value.none { it.source === file.source } }
        return trackAdded(added, block)
    }

    /** Downloads use the same job and notification as uploads, but have their own byte counter. */
    suspend fun <T> track(file: RunningUpload, block: suspend () -> T): T {
        if (running.value.any { it.token === file.token }) return block()
        return trackAdded(listOf(file), block)
    }

    private suspend fun <T> trackAdded(added: List<RunningUpload>, block: suspend () -> T): T {
        if (added.isEmpty()) return block()
        val tokens = added.map { it.token }
        if (running.getAndUpdate { it + added }.isEmpty()) onBegin()
        try {
            return block()
        } finally {
            running.update { rows -> rows.filterNot { row -> tokens.any { it === row.token } } }
        }
    }

    /** Publish a new snapshot so the job observes progress without retaining a file name. */
    fun update(file: RunningUpload) {
        running.update { rows ->
            rows.map { row -> if (row.token === file.token) file.snapshot() else row }
        }
    }
}

internal fun List<RunningUpload>.percent(): Int? {
    val counted = filter { it.size != null }
    if (counted.isEmpty()) return null
    val total = counted.sumOf { it.size ?: 0 }
    if (total <= 0) return null
    return (counted.sumOf { it.sent } * 100 / total).toInt().coerceIn(0, 100)
}
