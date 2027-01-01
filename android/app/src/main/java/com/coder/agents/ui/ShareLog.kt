package com.coder.agents.ui

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.coder.agents.R
import com.coder.agents.logShareDirectory
import com.coder.agents.newShareFile
import com.coder.agents.ui.theme.CoderTheme
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Writes the only file in [root], which other apps can read once they get its address. */
internal suspend fun Context.shareableFile(root: File, name: String, bytes: ByteArray): Uri = withContext(Dispatchers.IO) {
    root.deleteRecursively()
    val file = newShareFile(root, name.replace('/', '-')).apply {
        parentFile?.mkdirs()
        writeBytes(bytes)
    }
    FileProvider.getUriForFile(this@shareableFile, "$packageName.camera", file)
}

// A file, because a long log does not fit in an intent. Only the last one in [root] stays.
internal suspend fun Context.shareFile(root: File, name: String, media: String, bytes: ByteArray, title: String) {
    val uri = shareableFile(root, name, bytes)
    val send = Intent(Intent.ACTION_SEND).setType(media).putExtra(Intent.EXTRA_STREAM, uri)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    send.clipData = ClipData.newRawUri(name, uri)
    startActivity(Intent.createChooser(send, title))
}

@Composable
internal fun ShareLogButton(name: String, enabled: Boolean = true, load: suspend () -> String) {
    val context = LocalContext.current
    val origin = LocalImageOrigin.current
    val scope = rememberCoroutineScope()
    val share = stringResource(R.string.agent_logs_share)
    var sharing by remember { mutableStateOf(false) }
    IconButton(enabled = enabled && !sharing, onClick = {
        sharing = true
        scope.launch {
            try {
                context.shareFile(logShareDirectory(context, origin), name, "text/plain", load().encodeToByteArray(), share)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                Toast.makeText(context, R.string.agent_logs_share_failed, Toast.LENGTH_SHORT).show()
            } finally {
                sharing = false
            }
        }
    }) {
        Icon(painterResource(R.drawable.ic_action_share), share, Modifier.size(20.dp),
            tint = CoderTheme.colors.contentSecondary)
    }
}
