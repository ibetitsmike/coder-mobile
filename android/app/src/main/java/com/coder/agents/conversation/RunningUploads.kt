package com.coder.agents.conversation

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.getAndUpdate
import kotlinx.coroutines.flow.update

/** A file transfer whose bytes can be counted without exposing its name. */
internal interface RunningUpload {
    val sent: Long
    val size: Long?
    val download: Boolean
}

private class SourceRunningUpload(
    val source: LocalFile,
    override val size: Long?,
) : RunningUpload {
    override val sent: Long get() = source.sent
    override val download: Boolean = false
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
            file.source?.let { source ->
                SourceRunningUpload(source, file.info?.size?.takeIf { size -> file.workspace && size > 0 })
            }
        }.filter { upload ->
            running.value.none { row -> row is SourceRunningUpload && row.source === upload.source }
        }
        return trackAdded(added, block)
    }

    /** Downloads use the same job and notification as uploads, but have their own byte counter. */
    suspend fun <T> track(file: RunningUpload, block: suspend () -> T): T {
        if (running.value.any { it === file }) return block()
        return trackAdded(listOf(file), block)
    }

    private suspend fun <T> trackAdded(added: List<RunningUpload>, block: suspend () -> T): T {
        if (added.isEmpty()) return block()
        if (running.getAndUpdate { it + added }.isEmpty()) onBegin()
        try {
            return block()
        } finally {
            running.update { rows -> rows.filterNot { row -> added.any { it === row } } }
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
