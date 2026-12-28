package com.coder.agents.automations

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
import com.coder.agents.wire.Organization
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONException
import org.json.JSONObject

private class Pass {
    val lock = Mutex()
    var done = 0
}

private data class OrganizationResult(
    val filter: AutomationFilter,
    val rows: List<Automation>?,
    val failure: Exception?,
    val missing: Boolean = false,
)

private data class LocalChange(val version: Long, val automation: Automation?)

private val organizationOrder = Comparator<Organization> { left, right ->
    if (left.default != right.default) right.default.compareTo(left.default)
    else String.CASE_INSENSITIVE_ORDER.compare(left.name, right.name)
}

internal class AutomationFeed(
    internal val origin: HttpUrl,
    private val send: suspend (Request) -> String,
    organizations: suspend () -> List<Organization>,
) {
    sealed interface Found {
        data class Row(val automation: Automation) : Found
        data object Deleted : Found
        data object Unavailable : Found
    }

    private val organizationsSource = organizations
    var organizations by mutableStateOf<List<Organization>>(emptyList())
        private set
    var organizationsFailure by mutableStateOf<Exception?>(null)
        private set
    var access by mutableStateOf<Map<String, AutomationAccess>>(emptyMap())
        private set
    var accessFailure by mutableStateOf<Exception?>(null)
        private set

    private var organizationsLoaded by mutableStateOf(false)
    private var results by mutableStateOf<Map<String, OrganizationResult>>(emptyMap())

    private var pass = Pass()
    private val revisions = mutableMapOf<String, Long>()
    private val localChanges = mutableMapOf<AutomationRef, LocalChange>()
    private val filterState = mutableStateOf(AutomationFilter())
    var filter: AutomationFilter
        get() = filterState.value
        set(value) {
            if (filterState.value == value) return
            filterState.value = value
            pass = Pass()
        }

    private val organizationState = mutableStateOf<String?>(null)
    var organization: String?
        get() = organizationState.value
        set(value) {
            if (organizationState.value == value) return
            organizationState.value = value
            pass = Pass()
        }

    private val shownOrganizations: List<Organization>
        get() = organizations.filter { organization == null || it.id == organization }

    private fun hasResultsFor(filter: AutomationFilter) = results.values.any { it.filter == filter }

    val rows: List<Automation>
        get() {
            val current = hasResultsFor(filter)
            return shownOrganizations.flatMap { organization ->
                val result = results[organization.id] ?: return@flatMap emptyList()
                if (current && result.filter != filter) emptyList() else result.rows.orEmpty()
            }
        }

    val failures: Map<String, Exception>
        get() {
            val current = hasResultsFor(filter)
            return buildMap {
                for (organization in shownOrganizations) {
                    val result = results[organization.id] ?: continue
                    val failure = result.failure ?: continue
                    if (!current || result.filter == filter) put(organization.id, failure)
                }
            }
        }

    val loaded: Boolean
        get() = organizationsLoaded && organizationsFailure == null && shownOrganizations.all {
            results[it.id]?.filter == filter
        }

    val unavailable: Boolean
        get() {
            val shown = shownOrganizations
            return shown.isNotEmpty() && shown.all {
                results[it.id]?.let { result -> result.filter == filter && result.missing } == true
            }
        }

    private fun pair(automation: Automation) = "${automation.ownerId}:${automation.organizationId}"

    private fun ref(automation: Automation) = AutomationRef(automation.organizationId, automation.id)

    private fun revision(organization: String): Long = revisions[organization] ?: 0L

    private fun changed(ref: AutomationRef, automation: Automation?) {
        val version = revision(ref.organization) + 1
        revisions[ref.organization] = version
        localChanges[ref] = LocalChange(version, automation)
    }

    private fun fits(automation: Automation, filter: AutomationFilter): Boolean =
        filter.enabled == null || automation.enabled == filter.enabled

    fun replace(automation: Automation) {
        val ref = ref(automation)
        changed(ref, automation)
        results = results.mapValues { (organization, result) ->
            if (organization != ref.organization) result else result.copy(rows = result.rows?.mapNotNull { row ->
                if (row.organizationId != ref.organization || row.id != ref.id) row
                else if (fits(automation, result.filter)) automation else null
            })
        }
    }

    fun remove(ref: AutomationRef) {
        changed(ref, null)
        results = results.mapValues { (organization, result) ->
            if (organization != ref.organization) result else result.copy(rows = result.rows?.filterNot { row ->
                row.organizationId == ref.organization && row.id == ref.id
            })
        }
    }

    private fun mergeRows(
        organization: String,
        result: OrganizationResult,
        previous: OrganizationResult?,
        snapshot: Long,
    ): List<Automation> {
        val rows = result.rows ?: return emptyList()
        val changes = localChanges.filter { (ref, change) ->
            ref.organization == organization && change.version > snapshot
        }
        if (changes.isEmpty()) return rows
        val previousRows = previous?.rows.orEmpty()
        val merged = rows.mapNotNull { row ->
            val change = changes[AutomationRef(row.organizationId, row.id)] ?: return@mapNotNull row
            val replacement = change.automation
            if (replacement != null && fits(replacement, result.filter)) replacement else null
        }.toMutableList()
        for ((ref, change) in changes) {
            val replacement = change.automation ?: continue
            if (!fits(replacement, result.filter) || merged.any { ref(it) == ref }) continue
            val oldIndex = previousRows.indexOfFirst { ref(it) == ref }
            if (oldIndex >= 0) merged.add(oldIndex.coerceAtMost(merged.size), replacement)
        }
        return merged
    }

    private suspend fun organizationsFor(mine: Pass): List<Organization>? {
        val previous = organizations
        val all = try {
            organizationsSource().sortedWith(organizationOrder)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (pass !== mine) return null
            if (previous.isEmpty()) {
                organizationsFailure = e
                return null
            }
            previous
        }
        if (pass !== mine) return null
        organizations = all
        organizationsFailure = null
        organizationsLoaded = true
        return all
    }

    private suspend fun readOrganization(
        organization: Organization,
        filter: AutomationFilter,
    ): OrganizationResult = try {
        val request = AutomationRequests(origin, organization.id).list(filter)
        OrganizationResult(filter, decodeAutomations(send(request)), null)
    } catch (e: CancellationException) {
        throw e
    } catch (e: HttpFailure) {
        if (e.status == 404) OrganizationResult(filter, emptyList(), null, missing = true)
        else OrganizationResult(filter, null, e)
    } catch (e: Exception) {
        OrganizationResult(filter, null, e)
    }

    private suspend fun loadAccess(mine: Pass, currentRows: List<Automation>) {
        if (pass !== mine) return
        val unknown = currentRows.filter { pair(it) !in access }
            .distinctBy { it.ownerId to it.organizationId }
        if (unknown.isEmpty()) {
            accessFailure = null
            return
        }
        try {
            val request = automationPermissions(origin, unknown)
            val values = decodeAutomationPermissions(send(request), unknown)
            if (pass !== mine) return
            access = access + values
            accessFailure = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (pass !== mine) return
            val keys = unknown.map(::pair).toSet()
            access = access - keys
            accessFailure = e
        }
    }

    private fun publishResult(
        mine: Pass,
        organizationId: String,
        result: OrganizationResult,
        snapshot: Long? = null,
    ) {
        if (pass !== mine) return
        val previous = results[organizationId]
        val current = hasResultsFor(result.filter)
        val retained = if (result.failure != null && previous?.filter == result.filter) {
            result.copy(rows = previous.rows, missing = false)
        } else result
        val merged = if (snapshot != null && result.failure == null) {
            retained.copy(rows = mergeRows(organizationId, retained, previous, snapshot))
        } else retained
        results = if (current) {
            results + (organizationId to merged)
        } else {
            mapOf(organizationId to merged)
        }
    }

    private suspend fun loadOrganization(mine: Pass, organization: Organization, filter: AutomationFilter) {
        var snapshot = revision(organization.id)
        while (pass === mine) {
            val result = readOrganization(organization, filter)
            publishResult(mine, organization.id, result, snapshot)
            val current = revision(organization.id)
            if (current == snapshot) return
            snapshot = current
        }
    }

    private suspend fun load(mine: Pass, onlyOrganization: String? = null) {
        val filter = this.filter
        val selected = this.organization
        val all = organizationsFor(mine) ?: return
        if (pass !== mine) return
        val shown = all.filter { selected == null || it.id == selected }
        val targets = onlyOrganization?.let { id -> shown.filter { it.id == id } } ?: shown
        coroutineScope {
            targets.map { organization ->
                async { loadOrganization(mine, organization, filter) }
            }.awaitAll()
        }
        if (pass !== mine) return
        val currentRows = shown.flatMap { organization ->
            results[organization.id]?.takeIf { it.filter == filter }?.rows.orEmpty()
        }
        loadAccess(mine, currentRows)
    }

    suspend fun refresh() {
        val mine = pass
        val done = mine.done
        mine.lock.withLock {
            if (mine.done != done || pass !== mine) return
            load(mine)
            mine.done++
        }
    }

    suspend fun retry(organization: String) {
        val mine = pass
        val done = mine.done
        mine.lock.withLock {
            if (mine.done != done || pass !== mine) return
            load(mine, organization)
        }
    }

    suspend fun retryAccess() {
        val mine = pass
        val done = mine.done
        mine.lock.withLock {
            if (mine.done != done || pass !== mine) return
            loadAccess(mine, rows)
        }
    }

    suspend fun find(organization: String, id: String): Found {
        val requests = AutomationRequests(origin, organization)
        try {
            val automation = decodeAutomation(JSONObject(send(requests.get(id))))
                ?: throw JSONException("Invalid automation")
            return Found.Row(automation)
        } catch (e: HttpFailure) {
            if (e.status != 404) throw e
        }
        val listed = try {
            decodeAutomations(send(requests.list()))
        } catch (e: HttpFailure) {
            if (e.status == 404) return Found.Unavailable
            throw e
        }
        return listed.firstOrNull { it.id == id }?.let(Found::Row) ?: Found.Deleted
    }

    suspend fun poll() {
        while (true) {
            refresh()
            delay(30_000L)
        }
    }
}
