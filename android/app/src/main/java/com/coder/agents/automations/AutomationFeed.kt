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
    private var versions by mutableStateOf<Map<AutomationRef, Automation?>>(emptyMap())

    private var pass = Pass()
    private var revisions by mutableStateOf<Map<String, Long>>(emptyMap())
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

    internal fun pair(automation: Automation) = pair(automation.ownerId, automation.organizationId)
    internal fun pair(owner: String, organization: String) = "$owner:$organization"

    internal fun forgetAccess(pair: String) {
        access = access - pair
    }

    private fun ref(automation: Automation) = AutomationRef(automation.organizationId, automation.id)

    internal fun revision(organization: String): Long = revisions[organization] ?: 0L
    internal fun version(ref: AutomationRef): Automation? = versions[ref]
    internal fun removed(ref: AutomationRef): Boolean = versions.containsKey(ref) && versions[ref] == null

    internal fun show(automation: Automation) {
        versions = versions + (ref(automation) to automation)
    }

    private fun changed(ref: AutomationRef) {
        revisions = revisions + (ref.organization to (revision(ref.organization) + 1))
    }

    private fun fits(automation: Automation, filter: AutomationFilter): Boolean =
        filter.matches(automation)

    fun replace(automation: Automation) {
        val ref = ref(automation)
        show(automation)
        changed(ref)
        results = results.mapValues { (organization, result) ->
            if (organization != ref.organization) result else result.copy(rows = result.rows?.mapNotNull { row ->
                if (row.organizationId != ref.organization || row.id != ref.id) row
                else if (fits(automation, result.filter)) automation else null
            })
        }
    }

    fun remove(ref: AutomationRef) {
        versions = versions + (ref to null)
        changed(ref)
        results = results.mapValues { (organization, result) ->
            if (organization != ref.organization) result else result.copy(rows = result.rows?.filterNot { row ->
                row.organizationId == ref.organization && row.id == ref.id
            })
        }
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
        val rows = decodeAutomations(send(request)).filter { filter.matches(it) }
        OrganizationResult(filter, rows, null)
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

    private fun publishResult(mine: Pass, organizationId: String, result: OrganizationResult) {
        if (pass !== mine) return
        val previous = results[organizationId]
        val current = hasResultsFor(result.filter)
        val retained = if (result.failure != null && previous?.filter == result.filter) {
            result.copy(rows = previous.rows, missing = false)
        } else result
        results = if (current) {
            results + (organizationId to retained)
        } else {
            mapOf(organizationId to retained)
        }
        val rows = retained.rows.orEmpty()
        if (rows.isNotEmpty()) versions = versions + rows.associate { ref(it) to it }
    }

    private suspend fun loadOrganization(mine: Pass, organization: Organization, filter: AutomationFilter) {
        while (pass === mine) {
            val snapshot = revision(organization.id)
            val result = readOrganization(organization, filter)
            if (pass !== mine || revision(organization.id) != snapshot) continue
            publishResult(mine, organization.id, result)
            return
        }
    }

    private suspend fun load(
        mine: Pass,
        onlyOrganization: String? = null,
        forceOrganization: Boolean = false,
    ) {
        val filter = this.filter
        val selected = this.organization
        val all = organizationsFor(mine) ?: return
        if (pass !== mine) return
        val shown = all.filter { selected == null || it.id == selected }
        val targets = when {
            forceOrganization -> all.filter { it.id == onlyOrganization }
            onlyOrganization != null -> shown.filter { it.id == onlyOrganization }
            else -> shown
        }
        coroutineScope {
            targets.map { organization ->
                async { loadOrganization(mine, organization, filter) }
            }.awaitAll()
        }
        if (pass !== mine) return
        val accessRows = if (forceOrganization) targets else shown
        val currentRows = accessRows.flatMap { organization ->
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

    suspend fun reload(organization: String) {
        while (true) {
            val mine = pass
            revisions = revisions + (organization to (revision(organization) + 1))
            val reloaded = mine.lock.withLock {
                if (pass !== mine) {
                    false
                } else {
                    load(mine, organization, forceOrganization = true)
                    pass === mine
                }
            }
            if (reloaded) return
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

    suspend fun checkAccess(automation: Automation) {
        if (pair(automation) in access) return
        val unknown = listOf(automation)
        try {
            val request = automationPermissions(origin, unknown)
            val values = decodeAutomationPermissions(send(request), unknown)
            access = access + values
            accessFailure = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            access = access - pair(automation)
            accessFailure = e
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
