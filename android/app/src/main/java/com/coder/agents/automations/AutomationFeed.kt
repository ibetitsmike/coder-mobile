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
    val organization: Organization,
    val rows: List<Automation>?,
    val failure: Exception?,
    val missing: Boolean = false,
)

private data class AccessResult(
    val values: Map<String, AutomationAccess>,
    val failure: Exception?,
)

private val organizationOrder = Comparator<Organization> { left, right ->
    if (left.default != right.default) right.default.compareTo(left.default)
    else String.CASE_INSENSITIVE_ORDER.compare(left.name, right.name)
}

internal class AutomationFeed(
    private val origin: HttpUrl,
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
        private set
    private var results by mutableStateOf<Map<String, OrganizationResult>>(emptyMap())
        private set

    private var pass = Pass()

    var filter: AutomationFilter = AutomationFilter()
        set(value) {
            if (field == value) return
            field = value
            pass = Pass()
        }

    var organization: String? = null
        set(value) {
            if (field == value) return
            field = value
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
                for ((id, result) in results) {
                    val failure = result.failure ?: continue
                    if (!current || result.filter == filter) put(id, failure)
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
            previous.sortedWith(organizationOrder)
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
        OrganizationResult(filter, organization, decodeAutomations(send(request)), null)
    } catch (e: CancellationException) {
        throw e
    } catch (e: HttpFailure) {
        if (e.status == 404) OrganizationResult(filter, organization, emptyList(), null, missing = true)
        else OrganizationResult(filter, organization, null, e)
    } catch (e: Exception) {
        OrganizationResult(filter, organization, null, e)
    }

    private suspend fun requestAccess(automations: List<Automation>): AccessResult = try {
        val request = automationPermissions(origin, automations)
        AccessResult(decodeAutomationPermissions(send(request), automations), null)
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        AccessResult(emptyMap(), e)
    }

    private fun applyAccess(mine: Pass, unknown: List<Automation>, result: AccessResult) {
        if (pass !== mine) return
        val keys = unknown.map(::pair).toSet()
        if (result.failure == null) {
            access = access + result.values
            accessFailure = null
        } else {
            access = access - keys
            accessFailure = result.failure
        }
    }

    private fun publishResult(mine: Pass, result: OrganizationResult) {
        if (pass !== mine) return
        val previous = results[result.organization.id]
        val current = results.values.any { it.filter == result.filter }
        val retained = if (result.failure != null && previous?.filter == result.filter) {
            result.copy(rows = previous.rows, missing = false)
        } else result
        results = if (current) {
            results + (result.organization.id to retained)
        } else {
            mapOf(result.organization.id to retained)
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
                async {
                    val result = readOrganization(organization, filter)
                    publishResult(mine, result)
                }
            }.awaitAll()
        }
        if (pass !== mine) return
        val currentRows = shown.flatMap { organization ->
            results[organization.id]?.takeIf { it.filter == filter }?.rows.orEmpty()
        }
        val unknown = currentRows.filter { pair(it) !in access }
            .distinctBy { it.ownerId to it.organizationId }
        if (unknown.isEmpty()) return
        val result = requestAccess(unknown)
        applyAccess(mine, unknown, result)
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
            val unknown = rows.filter { pair(it) !in access }
                .distinctBy { it.ownerId to it.organizationId }
            if (unknown.isEmpty()) return
            val result = requestAccess(unknown)
            applyAccess(mine, unknown, result)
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
