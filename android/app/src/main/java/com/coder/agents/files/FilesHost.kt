package com.coder.agents.files

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.terminal.idleDetach
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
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
    private var policyJob: Job? = null
    private var detaching: Job? = null
    private var retryLoad: (() -> Unit)? = null
    private var screens = 0

    fun start() {
        requestPolicy()
        if (listing != null || loading) return
        load(null, retry = { start() }) { listing = it }
    }

    fun open(folder: ByteString) {
        load(folder, retry = { open(folder) }) { value ->
            val previous = listing
            if (previous != null && previous.folder != value.folder) visited += previous.folder
            listing = value
            cancelSearch()
        }
    }

    fun up() {
        val parent = listing?.folder?.parent() ?: return
        open(parent)
    }

    fun refresh() {
        requestPolicy()
        val current = listing
        if (current == null) {
            start()
        } else {
            load(current.folder, retry = { refresh() }) { listing = it }
        }
    }

    /** Repeats the last folder operation that failed. */
    fun retry() {
        retryLoad?.invoke() ?: refresh()
    }

    fun back(): Boolean {
        if (searching || results != null || searched != null) {
            cancelSearch()
            return true
        }
        if (loading && listing != null) {
            cancelList()
            return true
        }
        val previous = visited.lastOrNull() ?: return false
        load(previous, retry = { back() }) { value ->
            listing = value
            cancelSearch()
            if (visited.isNotEmpty()) visited.removeAt(visited.lastIndex)
        }
        return true
    }

    fun search() {
        val text = query.trim()
        if (text.isEmpty()) {
            cancelSearch()
            return
        }
        val folder = listing?.folder ?: return
        searchJob?.cancel()
        results = null
        searched = text
        searchFailure = null
        searching = true
        val job = scope.launch(start = CoroutineStart.LAZY) {
            val current = coroutineContext[Job]!!
            try {
                val value = files.find(folder, text)
                if (searchJob !== current || !current.isActive) return@launch
                results = value
                searchFailure = null
                searching = false
                searchJob = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (searchJob === current && current.isActive) {
                    searchFailure = e
                    searching = false
                    searchJob = null
                }
            }
        }
        searchJob = job
        job.start()
    }

    fun cancelSearch() {
        stopSearch(clearQuery = true)
    }

    private fun stopSearch(clearQuery: Boolean) {
        searchJob?.cancel()
        searchJob = null
        results = null
        searched = null
        searchFailure = null
        searching = false
        if (clearQuery) query = ""
    }

    private fun load(folder: ByteString?, retry: () -> Unit, onSuccess: (Listing) -> Unit) {
        listJob?.cancel()
        loading = true
        failure = null
        retryLoad = retry
        val job = scope.launch(start = CoroutineStart.LAZY) {
            val current = coroutineContext[Job]!!
            try {
                val host = fileHost ?: files.host()
                if (listJob !== current || !current.isActive) return@launch
                if (fileHost == null) fileHost = host
                val value = files.list(folder ?: host.folder)
                if (listJob !== current || !current.isActive) return@launch
                onSuccess(value)
                if (listJob === current && current.isActive) {
                    loading = false
                    retryLoad = null
                    listJob = null
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (listJob === current && current.isActive) {
                    failure = e
                    loading = false
                    listJob = null
                }
            }
        }
        listJob = job
        job.start()
    }

    private fun cancelList() {
        listJob?.cancel()
        listJob = null
        loading = false
        retryLoad = null
    }

    private fun requestPolicy() {
        if (transfers != null || policyJob != null) return
        val job = scope.launch(start = CoroutineStart.LAZY) {
            val current = coroutineContext[Job]!!
            try {
                val host = fileHost ?: files.host()
                if (policyJob !== current || !current.isActive) return@launch
                if (fileHost == null) fileHost = host
                val reason = policy(host)
                if (policyJob !== current || !current.isActive) return@launch
                transfers = reason?.let { Transfers.Blocked(it) } ?: Transfers.Allowed
                policyJob = null
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                if (policyJob === current && current.isActive) policyJob = null
            }
        }
        policyJob = job
        job.start()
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
            listJob?.cancel()
            searchJob?.cancel()
            policyJob?.cancel()
            listJob = null
            searchJob = null
            policyJob = null
            loading = false
            retryLoad = null
            stopSearch(clearQuery = false)
            files.close()
        }
    }

    fun close() {
        detaching?.cancel()
        detaching = null
        listJob?.cancel()
        searchJob?.cancel()
        policyJob?.cancel()
        listJob = null
        searchJob = null
        policyJob = null
        loading = false
        searching = false
        retryLoad = null
        files.close()
    }
}
