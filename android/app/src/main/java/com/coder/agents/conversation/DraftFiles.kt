package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.auth.deploymentUnreachable
import java.io.IOException
import java.io.InputStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okio.buffer
import okio.source
import org.json.JSONException

internal interface LocalFile {
    fun describe(): FileInfo
    fun open(): InputStream
    fun resize(budget: Int): ByteArray? = null

    /** How many bytes of a workspace upload have left the device. */
    var sent: Long
        get() = 0
        set(_) {}
}

internal data class FileInfo(val name: String, val media: String, val size: Long? = null)

internal sealed interface UploadIssue {
    data object NoWorkspace : UploadIssue
    data object Disconnected : UploadIssue
    data object RefusedSize : UploadIssue
    data class TooLarge(val bytes: Long, val budget: Int? = null, val provider: String? = null) : UploadIssue
    data class Failed(val message: String? = null, val detail: String? = null) : UploadIssue
}

internal data class DraftFile(
    val source: LocalFile?,
    val info: FileInfo? = null,
    val result: UploadedFile? = null,
    val issue: UploadIssue? = null,
    val deferred: Boolean = false,
) {
    init { require(source != null || result != null) }

    val staged get() = deferred && !workspace
    /** Belongs to no organization or workspace yet. */
    val unplaced get() = staged || source != null && issue == UploadIssue.NoWorkspace
    val uploading get() = !deferred && issue == null && result == null
    /** On its way into the workspace. New chat's files stay deferred while it creates the chat. */
    val moving get() = workspace && issue == null && result == null && (uploading || (source?.sent ?: 0) > 0)
    val workspace get() = result is UploadedFile.Workspace || (result == null && info?.media?.routesToWorkspace == true)
}

// For a draft no screen shows.
internal fun ComposerDraft.withoutUploadedBytes() = copy(files = files.map { if (it.result != null) it.copy(source = null) else it })

internal fun ComposerDraft.parked() = interruptedUploads().withoutUploadedBytes().copy(sharedTextRemoved = false)

internal fun ComposerDraft.interruptedUploads() = copy(files = files.map {
    if (it.uploading) it.copy(issue = UploadIssue.Failed()) else it
})

internal fun ComposerDraft.replace(file: DraftFile, next: DraftFile?) = copy(files = files.mapNotNull {
    if (it.sameFile(file)) next else it
})

// Uploads replace a draft's files, and a saved draft restores equal copies of them, so identity is not enough.
internal fun DraftFile.sameFile(other: DraftFile) = if (other.source == null) this == other else source === other.source

internal fun LocalFile.readBounded(limit: Int = chatFileLimit): ByteArray? = open().source().buffer().use {
    if (it.request(limit + 1L)) null else it.readByteArray()
}

private val chatSlot = Semaphore(1)
private val workspaceSlots = Semaphore(3)

internal suspend fun Session.upload(
    file: DraftFile,
    organization: String,
    provider: String?,
    workspace: String?,
    requests: ConversationRequests?,
    describe: (DraftFile) -> Unit = {},
): DraftFile {
    val source = file.source ?: return file
    var current = file
    source.sent = 0
    return try {
        val info = withContext(Dispatchers.IO) { source.describe() }
        if (info.media.routesToWorkspace) info.media.toMediaType()
        current = file.copy(info = info)
        describe(current)
        when {
            !info.media.routesToWorkspace -> RunningUploads.track(listOf(current)) {
                chatSlot.withPermit { withContext(Dispatchers.IO) { uploadChat(current, info, organization, provider) } }
            }
            workspace == null -> current.copy(issue = UploadIssue.NoWorkspace)
            requests == null -> current.copy(deferred = true)
            else -> RunningUploads.track(listOf(current)) {
                workspaceSlots.withPermit {
                    val upload = requests.uploadWorkspace(info, source)
                    current.copy(result = UploadedFile.decode(request(upload), workspace))
                }
            }
        }
    } catch (e: HttpFailure) {
        // The server itself takes any size, so this comes from a proxy in front of it.
        current.copy(issue = if (e.status == 413 && e.apiMessage == null) UploadIssue.RefusedSize else UploadIssue.Failed(e.apiMessage, e.detail))
    } catch (e: IOException) {
        current.copy(issue = if (e.deploymentUnreachable) UploadIssue.Disconnected else UploadIssue.Failed())
    } catch (_: JSONException) {
        current.copy(issue = UploadIssue.Failed())
    } catch (_: SecurityException) {
        current.copy(issue = UploadIssue.Failed())
    } catch (_: IllegalArgumentException) {
        current.copy(issue = UploadIssue.Failed())
    }
}

private suspend fun Session.uploadChat(file: DraftFile, info: FileInfo, organization: String, provider: String?): DraftFile {
    val source = requireNotNull(file.source)
    val budget = if (info.media.rasterImage) imageBudget(provider) else chatFileLimit
    val original = if ((info.size ?: 0L) > budget) null else source.readBounded()
    val bytes = original?.takeIf { it.size <= budget } ?: when (info.media) {
        "image/png", "image/jpeg", "image/webp" -> source.resize(budget)
        else -> null
    }
    if (bytes == null) {
        val size = original?.size?.toLong() ?: info.size ?: (chatFileLimit + 1L)
        val issue = if (size > chatFileLimit) UploadIssue.TooLarge(size) else UploadIssue.TooLarge(size, budget, provider)
        return file.copy(issue = issue)
    }
    val sent = if (bytes === original) info else FileInfo(info.name.substringBeforeLast('.') + ".webp", "image/webp", bytes.size.toLong())
    val response = request(account.origin.uploadFile(organization, sent.name, sent.media, bytes))
    return file.copy(info = sent, result = UploadedFile.decode(response))
}
