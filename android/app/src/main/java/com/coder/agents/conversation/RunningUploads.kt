package com.coder.agents.conversation

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.getAndUpdate
import kotlinx.coroutines.flow.update

/** `size` is null for a file whose upload does not count its bytes. */
internal class RunningUpload(val source: LocalFile, val size: Long?)

/** The files that upload now, in every chat and window, for the job that keeps the app running meanwhile. */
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
        if (added.isEmpty()) return block()
        if (running.getAndUpdate { it + added }.isEmpty()) onBegin()
        try {
            return block()
        } finally {
            running.update { it - added.toSet() }
        }
    }
}

internal fun List<RunningUpload>.percent(): Int? {
    val counted = filter { it.size != null }
    if (counted.isEmpty()) return null
    val total = counted.sumOf { it.size ?: 0 }
    return (counted.sumOf { it.source.sent } * 100 / total).toInt().coerceIn(0, 100)
}
