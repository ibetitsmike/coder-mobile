package com.coder.agents.files

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.terminal.idleDetach
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okio.ByteString

internal sealed interface Transfers {
    data object Allowed : Transfers
    data class Blocked(val reason: TransferBlock) : Transfers
}

// The browser state lives outside the screen so a rotation keeps the visit.
internal class FilesHost(
    val workspaceId: String,
    val agentId: String,
    val title: String,
    private val files: WorkspaceFiles,
    private val policy: suspend (FileHost) -> TransferBlock?,
    private val scope: CoroutineScope,
) {
    var listing by mutableStateOf<Listing?>(null)
        private set
    var loading by mutableStateOf(false)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    var results by mutableStateOf<Listing?>(null)
        private set
    var searched by mutableStateOf<String?>(null)
        private set
    var searching by mutableStateOf(false)
        private set
    var searchFailure by mutableStateOf<Exception?>(null)
        private set
    var transfers by mutableStateOf<Transfers?>(null)
        private set
    var query by mutableStateOf("")

    private val visited = mutableListOf<ByteString>()
    private var fileHost: FileHost? = null
    private var listJob: Job? = null
    private var searchJob: Job? = null
    private var detaching: Job? = null
    private var listGeneration = 0L
    private var searchGeneration = 0L
    private var screens = 0

    fun start() {
        if (listing != null || loading) return
        load(
            null, initial = true, push = false, clearSearch = false, fromBack = false, checkPolicy = true,
        )
    }

    fun open(folder: ByteString) {
        load(folder, initial = false, push = true, clearSearch = true, fromBack = false)
    }

    fun up() {
        val parent = listing?.folder?.parent() ?: return
        open(parent)
    }

    fun refresh() {
        val current = listing
        if (current == null) {
            start()
        } else {
            load(
                current.folder, initial = false, push = false, clearSearch = false, fromBack = false, checkPolicy = true,
            )
        }
    }

    fun back(): Boolean {
        if (searching || results != null || searched != null) {
            cancelSearch()
            return true
        }
        val previous = visited.lastOrNull() ?: return false
        load(previous, initial = false, push = false, clearSearch = true, fromBack = true)
        return true
    }

    fun search() {
        val text = query.trim()
        if (text.isEmpty()) {
            cancelSearch()
            return
        }
        val folder = listing?.folder ?: return
        val generation = ++searchGeneration
        searchJob?.cancel()
        results = null
        searched = text
        searchFailure = null
        searching = true
        searchJob = scope.launch {
            try {
                val result = attempt { files.find(folder, text) }
                if (generation != searchGeneration) return@launch
                results = result.getOrThrow()
                searchFailure = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (generation == searchGeneration) searchFailure = e
            } finally {
                if (generation == searchGeneration) {
                    searching = false
                    searchJob = null
                }
            }
        }
    }

    fun cancelSearch() {
        searchGeneration++
        searchJob?.cancel()
        searchJob = null
        results = null
        searched = null
        searchFailure = null
        searching = false
        query = ""
    }

    private fun load(
        folder: ByteString?,
        initial: Boolean,
        push: Boolean,
        clearSearch: Boolean,
        fromBack: Boolean,
        checkPolicy: Boolean = false,
    ) {
        val generation = ++listGeneration
        listJob?.cancel()
        loading = true
        failure = null
        listJob = scope.launch {
            try {
                val host = if (initial) files.host() else fileHost
                val target = if (initial) host!!.folder else folder!!
                if (generation != listGeneration) return@launch
                if (initial) fileHost = host
                coroutineScope {
                    val loaded = async { attempt { files.list(target) } }
                    val policyRequest = if (checkPolicy && host != null && transfers == null) {
                        async { attempt { policy(host) } }
                    } else {
                        null
                    }
                    val result = loaded.await()
                    if (generation != listGeneration) return@coroutineScope
                    if (result.isFailure) {
                        policyRequest?.cancel()
                        loading = false
                        throw result.exceptionOrNull()!!
                    }
                    val value = result.getOrThrow()
                    val previous = listing
                    if (push && previous != null && previous.folder != value.folder) visited += previous.folder
                    listing = value
                    loading = false
                    failure = null
                    if (clearSearch) cancelSearch()
                    if (fromBack && visited.isNotEmpty()) visited.removeAt(visited.lastIndex)
                    val policyResult = policyRequest?.await()
                    if (generation == listGeneration && policyResult?.isSuccess == true) {
                        transfers = policyResult.getOrThrow()?.let { Transfers.Blocked(it) } ?: Transfers.Allowed
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (generation == listGeneration) {
                    failure = e
                    loading = false
                }
            } finally {
                if (generation == listGeneration) {
                    loading = false
                    listJob = null
                }
            }
        }
    }

    private suspend fun <T> attempt(block: suspend () -> T): Result<T> = try {
        Result.success(block())
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        Result.failure(e)
    }

    // The windows that show it. One can attach before the other lets go.
    fun attach() {
        screens++
        detaching?.cancel()
        detaching = null
    }

    fun detach() {
        if (--screens > 0) return
        if (detaching != null) return
        detaching = scope.launch {
            delay(idleDetach)
            detaching = null
            files.close()
        }
    }

    fun close() {
        listGeneration++
        searchGeneration++
        listJob?.cancel()
        listJob = null
        searchJob?.cancel()
        searchJob = null
        detaching?.cancel()
        detaching = null
        loading = false
        searching = false
        files.close()
    }
}
