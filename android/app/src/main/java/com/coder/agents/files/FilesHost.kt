package com.coder.agents.files

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.terminal.idleDetach
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.HttpUrl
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
    val supported: Boolean,
    private val files: WorkspaceFiles,
    private val policy: suspend (FileHost) -> TransferBlock?,
    private val scope: CoroutineScope,
    val fileTransfers: FileTransfers,
    val changes: FileChanges,
    val otherWorkspaceName: String? = null,
    val origin: HttpUrl? = null,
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
    val canStartSearch: Boolean
        get() = query.trim().isNotEmpty() && !searching && searched != query.trim()
    var opened by mutableStateOf<FileEntry?>(null)
        private set
    var openedPath by mutableStateOf<ByteString?>(null)
        private set

    private val visited = mutableListOf<ByteString>()
    private var fileHost: FileHost? = null
    private var listJob: Job? = null
    private var searchJob: Job? = null
    private var policyJob: Job? = null
    private var detaching: Job? = null
    private var retryLoad: (() -> Unit)? = null
    private var screens = 0
    private var detached = false
    private var outdated = false
    private var closed = false
    private val stopListening = fileTransfers.listen(workspaceId, agentId, ::refresh)

    val editing = FileEditing(changes, scope, { if (!closed) refresh() })

    suspend fun read(path: ByteString, limit: Int): ByteArray = files.read(path, limit)

    fun newSession(): WorkspaceFiles = files.newSession()

    fun openFile(path: ByteString, entry: FileEntry) {
        if (transfers == null) requestPolicy()
        openedPath = path
        opened = entry
    }

    fun closeFile() {
        opened = null
        openedPath = null
    }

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
        if (closed) return
        if (detached) {
            // An upload can end in the background, where the list must not open a session.
            outdated = true
            return
        }
        requestPolicy()
        if (searched != null) {
            search()
            return
        }
        val current = listing
        if (current == null) {
            start()
        } else {
            load(current.folder, retry = { refresh() }) { listing = it }
        }
    }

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
        searchJob = scope.launch {
            try {
                val value = files.find(folder, text)
                results = value
                searchFailure = null
                searching = false
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                searchFailure = e
                searching = false
            }
        }
    }

    fun cancelSearch() {
        stopSearch(clearQuery = true)
    }

    private fun stopSearch(clearQuery: Boolean) {
        searchJob?.cancel()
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
        listJob = scope.launch {
            try {
                val host = fileHost ?: files.host()
                if (fileHost == null) {
                    fileHost = host
                    requestPolicy()
                }
                val value = files.list(folder ?: host.folder)
                onSuccess(value)
                loading = false
                retryLoad = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failure = e
                loading = false
            }
        }
    }

    private fun cancelList() {
        listJob?.cancel()
        loading = false
        retryLoad = null
    }

    private fun requestPolicy() {
        if (transfers != null || policyJob?.isActive == true) return
        val host = fileHost ?: return
        policyJob = scope.launch {
            try {
                val reason = policy(host)
                transfers = reason?.let { Transfers.Blocked(it) } ?: Transfers.Allowed
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
            }
        }
    }

    private fun cancelJobs() {
        listJob?.cancel()
        searchJob?.cancel()
        policyJob?.cancel()
        loading = false
        searching = false
        retryLoad = null
    }

    // The windows that show it. One can attach before the other lets go.
    fun attach() {
        editing.attach()
        screens++
        detaching?.cancel()
        detaching = null
        detached = false
        if (outdated) {
            outdated = false
            refresh()
        }
    }

    fun detach() {
        if (--screens > 0) return
        if (detaching != null) return
        detaching = scope.launch {
            delay(idleDetach)
            detaching = null
            detached = true
            cancelJobs()
            stopSearch(clearQuery = false)
            files.close()
            editing.close()
        }
    }

    fun close() {
        closed = true
        stopListening()
        fileTransfers.cancelShare(this)
        detaching?.cancel()
        detaching = null
        cancelJobs()
        files.close()
        editing.close()
    }
}
