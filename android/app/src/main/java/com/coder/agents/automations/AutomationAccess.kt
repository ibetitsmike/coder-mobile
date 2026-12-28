package com.coder.agents.automations

internal data class AutomationAccess(val run: Boolean, val update: Boolean, val delete: Boolean)

internal enum class RunBlock { Unknown, NotOwner, Event, Paused }

internal data class AutomationActions(
    val run: RunBlock?,
    val toggle: Boolean,
    val edit: Boolean,
    val delete: Boolean,
)

internal fun actions(automation: Automation, access: AutomationAccess?, viewer: String): AutomationActions {
    if (access == null) return AutomationActions(RunBlock.Unknown, false, false, false)
    val owner = automation.ownerId == viewer
    val run = when {
        !owner || !access.run -> RunBlock.NotOwner
        automation.kind != AutomationKind.Schedule -> RunBlock.Event
        !automation.enabled -> RunBlock.Paused
        else -> null
    }
    return AutomationActions(
        run = run,
        toggle = access.update && (automation.enabled || automation.kind != AutomationKind.Unknown),
        edit = owner && access.update && automation.kind != AutomationKind.Unknown,
        delete = access.delete,
    )
}
