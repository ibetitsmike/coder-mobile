package com.coder.agents.alerts

import androidx.annotation.StringRes
import com.coder.agents.R

internal data class NotificationChoices(
    val needsYou: Boolean = true,
    val failures: Boolean = true,
    val working: Boolean = true,
    val finishes: Boolean = false,
    val lock: Boolean = false,
)

internal enum class NotificationKind(
    val key: String,
    @param:StringRes val title: Int,
    @param:StringRes val subtitle: Int,
    val enabled: (NotificationChoices) -> Boolean,
    val change: NotificationChoices.(Boolean) -> NotificationChoices,
) {
    NeedsYou("needs_you", R.string.notify_needs_you, R.string.notify_needs_you_sub, NotificationChoices::needsYou, { copy(needsYou = it) }),
    Failures("failures", R.string.notify_failures, R.string.notify_failures_sub, NotificationChoices::failures, { copy(failures = it) }),
    Working("working", R.string.notify_working, R.string.notify_working_sub, NotificationChoices::working, { copy(working = it) }),
    Finishes("finishes", R.string.notify_finishes, R.string.notify_finishes_sub, NotificationChoices::finishes, { copy(finishes = it) }),
}
