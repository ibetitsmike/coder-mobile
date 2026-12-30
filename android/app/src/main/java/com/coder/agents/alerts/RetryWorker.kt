package com.coder.agents.alerts

import android.content.Context
import android.content.Intent
import androidx.core.content.edit
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.await
import androidx.work.workDataOf
import com.coder.agents.Launcher
import com.coder.agents.R
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.preferences
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.PendingStartClaim
import com.coder.agents.workspaces.PendingStarts
import com.coder.agents.workspaces.WorkspaceAction
import com.coder.agents.workspaces.WorkspaceBuilds
import com.coder.agents.workspaces.actions
import com.coder.agents.workspaces.pendingStartClaims
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeout

internal suspend fun enqueueRetry(context: Context, intent: Intent, key: String) {
    val account = intent.getStringExtra(alertAccountExtra)
    val workspace = intent.getStringExtra(alertWorkspaceExtra)
    val build = intent.getStringExtra(alertBuildExtra)
    val tag = intent.getStringExtra(alertTagExtra)
    if (key.isEmpty() || account == null || workspace == null || build == null || tag == null) return
    val request = OneTimeWorkRequestBuilder<RetryWorker>()
        .setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
        .setInputData(workDataOf(
            alertAccountExtra to account,
            alertWorkspaceExtra to workspace,
            alertBuildExtra to build,
            alertTagExtra to tag,
        ))
        .build()
    val stored = try {
        val operation = WorkManager.getInstance(context).enqueueUniqueWork(key, ExistingWorkPolicy.KEEP, request)
        withTimeout(8_000) { operation.await() }
        true
    } catch (_: TimeoutCancellationException) {
        false
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        false
    }
    if (!stored) AlertNotifications(context, "").updateActive(tag, R.string.notify_retry_failed)
}

internal suspend fun retryBuild(builds: WorkspaceBuilds, workspace: String, build: String): ActionResult {
    return try {
        val pending = builds.interrupted().firstOrNull {
            it.workspace == workspace && it.action == WorkspaceAction.Retry
        }
        if (pending != null && builds.resume(pending, found = {}, refresh = {})) {
            ActionResult.Sent
        } else {
            val row = builds.workspace(workspace)
            if (row.build.id != build || row.build.status != BuildStatus.Failed ||
                WorkspaceAction.Retry !in row.actions(builds.access(row))
            ) {
                ActionResult.Outdated
            } else {
                builds.run(row, WorkspaceAction.Retry) {}
                ActionResult.Sent
            }
        }
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        ActionResult.Failed
    }
}

internal suspend fun retryBuildClaimed(
    builds: WorkspaceBuilds,
    userId: String,
    workspace: String,
    build: String,
): ActionResult? {
    val claim = PendingStartClaim(userId, workspace)
    var waited = false
    while (!pendingStartClaims.add(claim)) {
        waited = true
        delay(1_000)
    }
    return try {
        if (waited && builds.interrupted().none {
                it.workspace == workspace && it.action == WorkspaceAction.Retry
            }) {
            return null
        }
        retryBuild(builds, workspace, build)
    } finally {
        pendingStartClaims.remove(claim)
    }
}

class RetryWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val tag = inputData.getString(alertTagExtra) ?: return Result.success()
        AlertNotifications(applicationContext, "").updateActive(tag, R.string.notify_retrying)
        val result = try {
            val accountKey = inputData.getString(alertAccountExtra)
            val workspace = inputData.getString(alertWorkspaceExtra)
            val build = inputData.getString(alertBuildExtra)
            if (accountKey == null || workspace == null || build == null) {
                ActionResult.Failed
            } else when (val detached = detachedSession(applicationContext, accountKey)) {
                DetachedSession.Missing -> null
                DetachedSession.Locked -> ActionResult.Failed
                is DetachedSession.Ready -> {
                    val prefs = applicationContext.preferences(detached.account)
                    val starts = PendingStarts(detached.account.id, { prefs.getString(it, null) }) { key, value ->
                        prefs.edit { putString(key, value) }
                    }
                    val builds = WorkspaceBuilds(detached.account.origin, starts = starts, send = detached::request)
                    retryBuildClaimed(builds, detached.account.id, workspace, build)
                }
            }
        } catch (_: SessionExpired) {
            if (AlertReceiver.active == null) Launcher.accountEnded(applicationContext)
            ActionResult.Failed
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            ActionResult.Failed
        }
        showDetachedResult(applicationContext, tag, "retry", result)
        return Result.success()
    }
}
