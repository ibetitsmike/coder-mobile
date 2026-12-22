package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import java.math.RoundingMode
import java.text.NumberFormat
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.time.Duration.Companion.minutes
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.HttpUrl
import org.json.JSONObject

// AI spend and workspace quota. The requests, thresholds,
// formats and copy follow UsageKit on iOS, which ports the web's
// UsageIndicator.tsx and the user menu's AI spend (DECISIONS P1, P20, O4).

internal enum class UsageSeverity { Normal, Warning, Exceeded }

internal data class AIBudgetLimit(val spendLimitMicros: Long, val limitSource: String)

internal data class UserAISpend(
    val periodStart: Instant,
    val periodEnd: Instant,
    val effectiveBudget: AIBudgetLimit?,
    val currentSpendMicros: Long,
)

internal data class SpendOrganization(
    val id: String,
    val title: String,
    val effectiveBudget: AIBudgetLimit?,
    val currentSpendMicros: Long,
)

internal data class OrganizationsAISpend(
    val periodStart: Instant,
    val periodEnd: Instant,
    val organizationId: String?,
    val organizations: List<SpendOrganization>,
)

internal data class WorkspaceQuota(val creditsConsumed: Long, val budget: Long)

// site/src/utils/budget.ts as iOS ports it: warning from 85% of the budget,
// exceeded at or past it, and a zero budget is exceeded even unused, because
// the AI Gateway blocks requests once spend reaches the limit.
internal fun usageSeverity(used: Double, budget: Double): UsageSeverity = when {
    !used.isFinite() || !budget.isFinite() || budget < 0 -> UsageSeverity.Normal
    used >= budget -> UsageSeverity.Exceeded
    used / budget >= 0.85 -> UsageSeverity.Warning
    else -> UsageSeverity.Normal
}

internal fun usageProgressPercentage(used: Double, budget: Double): Double = when {
    !used.isFinite() || !budget.isFinite() || budget < 0 -> 0.0
    budget == 0.0 -> 100.0
    else -> (used / budget * 100).coerceIn(0.0, 100.0)
}

// AI spend and its limit in micros. A null limit is unlimited; a negative
// spend or limit cannot be shown (viewedSpend.ts toViewedSpend).
internal data class ViewedSpend(val currentSpend: Long, val spendLimit: Long?) {
    val severity: UsageSeverity
        get() = spendLimit?.let { usageSeverity(currentSpend.toDouble(), it.toDouble()) } ?: UsageSeverity.Normal
    val isExceeded: Boolean get() = severity == UsageSeverity.Exceeded
}

internal fun viewedSpend(currentSpendMicros: Long, budget: AIBudgetLimit?): ViewedSpend? {
    val limit = budget?.spendLimitMicros
    if (currentSpendMicros < 0 || (limit ?: 0L) < 0) return null
    return ViewedSpend(currentSpendMicros, limit)
}

// The spend the usage ring and Settings > Usage show, and the period it
// covers. Users in more than one organization see the selected organization,
// else the organization_id entry, else the first; everyone else sees the
// site-wide spend (viewedSpend.ts getUserMenuSpend).
internal data class UsageMenuSpend(
    val organizationSelection: OrganizationSelection?,
    val spend: ViewedSpend?,
    val periodStart: Instant,
    val periodEnd: Instant,
) {
    internal data class OrganizationSelection(val organizations: List<SpendOrganization>, val shown: SpendOrganization)
}

internal fun usageMenuSpend(
    siteWide: UserAISpend?,
    byOrganization: OrganizationsAISpend?,
    selectedOrganizationId: String?,
): UsageMenuSpend? {
    val byOrg = byOrganization
    if (byOrg != null && byOrg.organizations.size > 1) {
        fun find(id: String?) = byOrg.organizations.firstOrNull { it.id == id }
        val shown = find(selectedOrganizationId) ?: find(byOrg.organizationId) ?: byOrg.organizations.first()
        return UsageMenuSpend(
            UsageMenuSpend.OrganizationSelection(byOrg.organizations, shown),
            viewedSpend(shown.currentSpendMicros, shown.effectiveBudget),
            byOrg.periodStart, byOrg.periodEnd,
        )
    }
    val site = siteWide ?: return null
    return UsageMenuSpend(null, viewedSpend(site.currentSpendMicros, site.effectiveBudget), site.periodStart, site.periodEnd)
}

// The workspace quota section shows only while credits are consumed, and a
// failed or negative count leaves the detail without one (UsageIndicator.tsx
// getWorkspaceCount).
internal fun quotaSection(quota: WorkspaceQuota?, count: Int?): Pair<WorkspaceQuota, Int?>? {
    if (quota == null || quota.budget < 0 || quota.creditsConsumed <= 0) return null
    return quota to count?.takeIf { it >= 0 }
}

internal fun decodeAIBudget(row: JSONObject): AIBudgetLimit? = row.optJSONObject("effective_budget")?.let {
    AIBudgetLimit(it.getLong("spend_limit_micros"), it.optString("limit_source"))
}

internal fun decodeAISpend(body: String): UserAISpend = JSONObject(body).let { row ->
    UserAISpend(row.instant("period_start"), row.instant("period_end"), decodeAIBudget(row), row.getLong("current_spend_micros"))
}

internal fun decodeOrganizationsAISpend(body: String): OrganizationsAISpend {
    val row = JSONObject(body)
    val rows = row.getJSONArray("organizations")
    val organizations = List(rows.length()) { index ->
        val entry = rows.getJSONObject(index)
        val org = entry.getJSONObject("organization")
        SpendOrganization(
            org.getString("id"),
            org.optString("display_name").ifBlank { org.getString("name") },
            decodeAIBudget(entry),
            entry.getLong("current_spend_micros"),
        )
    }
    return OrganizationsAISpend(row.instant("period_start"), row.instant("period_end"),
        row.optString("organization_id"), organizations)
}

private fun JSONObject.instant(name: String) = Instant.parse(getString(name))

internal fun decodeWorkspaceQuota(body: String) = JSONObject(body).let { WorkspaceQuota(it.getLong("credits_consumed"), it.getLong("budget")) }

internal fun decodeWorkspaceCount(body: String): Int = JSONObject(body).getInt("count")

// A refresh failure; a null message reads as the unknown error string, as iOS
// formats it.
internal data class UsageError(val message: String?)

internal fun usageError(exception: Throwable): UsageError =
    UsageError((exception as? HttpFailure)?.apiMessage)

// USD formats (site/src/utils/currency.ts): a budget drops the cents unless
// the amount has them, and a sub-cent cost keeps four decimals.
internal fun formatBudgetUSD(micros: Long): String = usd(0, 2).format(micros / 1_000_000.0)

internal fun formatCostMicros(micros: Long): String {
    val dollars = Math.abs(micros) / 1_000_000.0
    val rounded4 = Math.round(dollars * 10_000.0) / 10_000.0
    val sign = if (micros < 0) "-" else ""
    if (rounded4 > 0 && rounded4 < 0.01) {
        return sign + "$" + String.format(Locale.US, "%.4f", dollars)
    }
    return sign + usd(2, 2).format(dollars)
}

private fun usd(minimum: Int, maximum: Int): NumberFormat = NumberFormat.getCurrencyInstance(Locale.US).apply {
    minimumFractionDigits = minimum
    maximumFractionDigits = maximum
    roundingMode = RoundingMode.HALF_UP
}

// humanDurationShort (site/src/utils/time.ts:97-105): hours, minutes and
// seconds, the two largest non-zero units, rounded, e.g. "45s", "1m 5s",
// "2h 7m".
internal fun humanDurationShort(seconds: Long): String {
    var counts = doubleArrayOf(3600.0, 60.0, 1.0)
    var remaining = seconds.coerceAtLeast(0).toDouble()
    for (index in counts.indices) {
        if (counts[index] > 1) {
            val count = kotlin.math.floor(remaining / counts[index])
            remaining -= count * counts[index]
            counts[index] = count
        } else {
            counts[index] = remaining
        }
    }
    val firstOccupied = counts.indexOfFirst { it != 0.0 }.takeIf { it >= 0 } ?: 0
    for (index in counts.size - 1 downTo 1) {
        counts[index] = kotlin.math.round(counts[index])
        if (counts[index] % 60.0 == 0.0 || index - firstOccupied > 1) {
            counts[index - 1] += counts[index] / 60.0
            counts[index] = 0.0
        }
    }
    counts[0] = kotlin.math.round(counts[0])
    val names = listOf("h", "m", "s")
    val pieces = counts.zip(names).filter { it.first != 0.0 }.take(2).map { "%d%s".format(it.first.toInt(), it.second) }
    return pieces.ifEmpty { listOf("0s") }.joinToString(" ")
}

// Intl.NumberFormat("en-US") for credit counts.
internal fun formatUsageNumber(value: Long): String = NumberFormat.getNumberInstance(Locale.US).format(value)

private val periodDay = DateTimeFormatter.ofPattern("MMMM d", Locale.US)
private val periodDayYear = DateTimeFormatter.ofPattern("MMMM d, yyyy", Locale.US)

internal fun formatSpendPeriodEnd(end: Instant): String = periodDayYear.format(end.atZone(ZoneOffset.UTC))

internal fun formatSpendPeriodLabel(start: Instant, end: Instant): String =
    periodDay.format(start.atZone(ZoneOffset.UTC)) + " - " + formatSpendPeriodEnd(end)

// Behind the usage ring, the Settings row and Settings > Usage. Each account
// session has its own feed.
internal class UsageFeed(private val session: Session) {
    // The organization every place shows, held for the session (DECISIONS P20).
    var selectedOrganizationId by mutableStateOf<String?>(null)

    var siteSpend by mutableStateOf<UserAISpend?>(null)
        private set
    var orgSpend by mutableStateOf<OrganizationsAISpend?>(null)
        private set
    var quota by mutableStateOf<WorkspaceQuota?>(null)
        private set
    var workspaceCount by mutableStateOf<Int?>(null)
        private set
    private var siteError by mutableStateOf<UsageError?>(null)
    private var orgError by mutableStateOf<UsageError?>(null)

    val menuSpend: UsageMenuSpend?
        get() = usageMenuSpend(siteSpend, orgSpend, selectedOrganizationId)

    val hasUsage: Boolean
        get() = menuSpend != null || quotaSection(quota, workspaceCount) != null

    // The error of the request that picks the shown spend (UserDropdown.tsx).
    val spendError: UsageError?
        get() = menuSpend?.let { if (it.organizationSelection != null) orgError else siteError }

    private val origin = session.account.origin
    private val polling = Mutex()
    private var loaded: TimeMark? = null

    // Only one observer polls. When it leaves, the next takes over without
    // loading again before the minute is up.
    suspend fun observe() = polling.withLock {
        while (true) {
            loaded?.let { delay(1.minutes - it.elapsedNow()) }
            load()
            loaded = TimeSource.Monotonic.markNow()
        }
    }

    suspend fun load() {
        loadSpend()
        loadQuota()
    }

    // A failed refresh keeps the last spend beside the error.
    private suspend fun loadSpend() {
        val visible = fetch("/api/v2/entitlements") { featureVisible(it, "aibridge") }.getOrElse {
            siteError = usageError(it)
            orgError = siteError
            return
        }
        if (!visible) {
            siteSpend = null
            orgSpend = null
            return
        }
        fetch("/api/v2/users/me/ai/spend", ::decodeAISpend)
            .onSuccess { siteSpend = it; siteError = null }.onFailure { siteError = usageError(it) }
        fetch("/api/v2/users/me/ai/spend/organizations", ::decodeOrganizationsAISpend)
            .onSuccess { orgSpend = it; orgError = null }.onFailure { orgError = usageError(it) }
    }

    // The default organization's quota (UsageIndicator.tsx:61-74). The web and
    // iOS hide it after a failed refresh, unlike the spend.
    private suspend fun loadQuota() {
        val name = fetch("/api/v2/organizations", ::decodeOrganizations).getOrNull()?.firstOrNull { it.default }?.slug
        val fresh = name?.let {
            val url = origin.resolve("/api/v2/organizations")!!.newBuilder().addPathSegment(it)
                .addPathSegment("members").addPathSegment(session.account.username).addPathSegment("workspace-quota").build()
            fetch(url, ::decodeWorkspaceQuota).getOrNull()
        }
        val count = if (quotaSection(fresh, null) == null) null else {
            val url = origin.resolve("/api/v2/workspaces")!!.newBuilder()
                .addQueryParameter("q", "owner:me organization:$name").addQueryParameter("limit", "0").build()
            fetch(url, ::decodeWorkspaceCount).getOrNull()
        }
        quota = fresh
        workspaceCount = count
    }

    private suspend fun <T> fetch(path: String, decode: (String) -> T) = fetch(origin.resolve(path)!!, decode)

    private suspend fun <T> fetch(url: HttpUrl, decode: (String) -> T): Result<T> = try {
        Result.success(decode(session.get(url)))
    } catch (e: CancellationException) {
        throw e
    } catch (e: SessionExpired) {
        throw e
    } catch (e: Exception) {
        Result.failure(e)
    }
}
