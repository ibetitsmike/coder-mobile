package com.coder.agents.chats

import androidx.compose.runtime.mutableStateMapOf
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** [window] is the one that asked for it, and reports a failure. */
internal class ChatWrite(val edit: ChatEdit, val window: Any?) {
    val result = CompletableDeferred<Exception?>()

    /** The workspace delete waits, because no provisioner can run it. */
    var stalled = false
}

internal class ChatWrites(private val send: suspend ChatWrite.(String, ChatEdit) -> Unit) {
    private val inFlight = mutableStateMapOf<String, ChatWrite>()
    val pending: Map<String, ChatWrite> get() = inFlight
    private val marks = mutableStateMapOf<String, ReadMark>()
    /** What the user read or marked here, for chats that no list shows. */
    val readMarks: Map<String, ReadMark> get() = marks

    fun marked(id: String, read: Boolean) {
        marks[id] = ReadMark(read, System.currentTimeMillis())
    }

    // A pin position is only right for the order the server has, so no pin may
    // move while another write is still changing that order.
    val movingPins: Boolean
        get() = inFlight.values.any {
            it.edit is ChatEdit.Reorder || it.edit is ChatEdit.Pin || it.edit is ChatEdit.Archive || it.edit is ChatEdit.ArchiveAndDelete
        }

    fun submit(scope: CoroutineScope, id: String, edit: ChatEdit, window: Any? = null) {
        if (id in inFlight) return
        val write = ChatWrite(edit, window)
        inFlight[id] = write
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            withContext(NonCancellable) {
                try {
                    write.send(id, edit)
                    if (edit is ChatEdit.Read) marked(id, edit.read)
                    write.result.complete(null)
                } catch (e: Exception) {
                    write.result.complete(e)
                }
            }
        }
    }

    fun consume(id: String, write: ChatWrite) = inFlight.remove(id, write)
}
