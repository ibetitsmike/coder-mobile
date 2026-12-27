package com.coder.agents

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.annotation.RequiresApi
import androidx.core.app.NotificationCompat
import com.coder.agents.conversation.RunningUpload
import com.coder.agents.conversation.RunningUploads
import com.coder.agents.conversation.TransferKind
import com.coder.agents.conversation.kind
import com.coder.agents.conversation.percent
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

private const val channel = "uploads"
private const val notificationId = 4
private const val jobId = 1

/**
 * Keeps the app running while files transfer, and shows how far they are. Uploads stay where
 * they began, in a chat or the New chat form; downloads use the account's transfer scope.
 */
// Its jobs have a namespace, so their IDs cannot meet WorkManager's.
@SuppressLint("SpecifyJobSchedulerIdRange")
@RequiresApi(34)
class UploadJob : JobService() {
    private val scope = MainScope()
    private var watch: Job? = null

    override fun onStartJob(params: JobParameters): Boolean {
        // The system repeats a job whose process ended, and its uploads ended too.
        if (ends()) return false
        watch = scope.launch {
            // Most files are done before anyone needs to know. The system allows ten seconds.
            withTimeoutOrNull(3.seconds) { RunningUploads.files.first { it.isEmpty() } }
            while (!ends()) {
                setNotification(params, notificationId, notification(RunningUploads.files.value), JOB_END_NOTIFICATION_POLICY_REMOVE)
                withTimeoutOrNull(1.seconds) { RunningUploads.files.first { it.isEmpty() } }
            }
            jobFinished(params, false)
        }
        return true
    }

    /** A file that begins later needs a new job, so one that began meanwhile counts here. */
    private fun ends(): Boolean {
        if (RunningUploads.files.value.isNotEmpty()) return false
        live = false
        if (RunningUploads.files.value.isEmpty()) return true
        live = true
        return false
    }

    override fun onStopJob(params: JobParameters): Boolean {
        // This also comes late for a job that has ended, when the next one is scheduled already.
        if (watch?.isActive == true) live = false
        watch?.cancel()
        return RunningUploads.files.value.isNotEmpty()
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    // It shows on the lock screen, so it names no file.
    private fun notification(files: List<RunningUpload>): Notification {
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(channel, getString(R.string.upload_channel), NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val kind = files.kind
        val title = when (kind) {
            TransferKind.Uploads -> resources.getQuantityString(R.plurals.upload_running, files.size, files.size)
            TransferKind.Downloads -> resources.getQuantityString(R.plurals.download_running, files.size, files.size)
            TransferKind.Both -> resources.getQuantityString(R.plurals.transfer_running, files.size, files.size)
        }
        val percent = files.percent()
        return NotificationCompat.Builder(this, channel).setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(percent?.let {
                getString(if (kind == TransferKind.Uploads) R.string.attach_workspace_percent else R.string.transfer_percent, it)
            })
            .setProgress(100, percent ?: 0, percent == null)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS).setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true).setOngoing(true).setContentIntent(open).build()
    }
}

/** A job is scheduled or runs, and still looks for files. */
@Volatile private var live = false

/**
 * Works only while the app is on screen. Android 13 has no such job. A live job is not replaced:
 * after quick replacements the system once waited for the notification of a job without files,
 * and reported that the app does not respond.
 */
internal fun scheduleUploadJob(context: Context) {
    if (Build.VERSION.SDK_INT < 34) return
    val jobs = context.getSystemService(JobScheduler::class.java).forNamespace(channel)
    if (live && jobs.getPendingJob(jobId) != null) return
    live = true
    jobs.schedule(JobInfo.Builder(jobId, ComponentName(context, UploadJob::class.java)).setUserInitiated(true)
        .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).build())
}
