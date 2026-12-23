package com.coder.agents.workspaces

/**
 * The status of a workspace build or of its provisioner job. The two share their names, except that a job that worked
 * is [Succeeded] and a build that worked is [Running], [Stopped] or [Deleted]. [Unknown] keeps the text of a status
 * this version does not know.
 */
internal sealed class BuildStatus(val wire: String) {
    data object Pending : BuildStatus("pending")
    data object Starting : BuildStatus("starting")
    data object Running : BuildStatus("running")
    data object Stopping : BuildStatus("stopping")
    data object Stopped : BuildStatus("stopped")
    data object Failed : BuildStatus("failed")
    data object Canceling : BuildStatus("canceling")
    data object Canceled : BuildStatus("canceled")
    data object Deleting : BuildStatus("deleting")
    data object Deleted : BuildStatus("deleted")
    data object Succeeded : BuildStatus("succeeded")
    data class Unknown(val text: String) : BuildStatus(text)

    /** A workspace with this status is about to change to another one. */
    val changing get() = when (this) {
        Pending, Starting, Stopping, Canceling, Deleting -> true
        Running, Stopped, Failed, Canceled, Deleted, Succeeded, is Unknown -> false
    }

    /** A workspace with this status does not run and can be started again. */
    val halted get() = this == Stopped || this == Failed || this == Canceled

    companion object {
        fun of(wire: String) = when (wire) {
            "pending" -> Pending
            "starting" -> Starting
            "running" -> Running
            "stopping" -> Stopping
            "stopped" -> Stopped
            "failed" -> Failed
            "canceling" -> Canceling
            "canceled" -> Canceled
            "deleting" -> Deleting
            "deleted" -> Deleted
            "succeeded" -> Succeeded
            else -> Unknown(wire)
        }
    }
}
