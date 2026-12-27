package com.coder.agents.automations

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
import com.coder.agents.wire.Organization
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.HttpUrl
import okhttp3.Request

private data class RefreshKey(val filter: AutomationFilter, val organization: String?, val revision: Long)
private class RefreshFlight {
    val done = CompletableDeferred<Unit>()
}

private data class OrganizationResult(
    val organization: Organization,
    val rows: List<Automation>?,
    val failure: Exception?,
    val missing: Boolean = false,
)

private data class AccessResult(
    val values: Map<String, AutomationAccess>,
    val failure: Exception?,
)

internal class AutomationFeed(
    private val origin: HttpUrl,
    viewer: String,
    private val send: suspend (Request) -> String,
    organizations: suspend () -> List<Organization>,
) {
    private val organizationsSource = organizations
    var organizations by mutableStateOf<List<Organization>>(emptyList())
        private set
    var rows by mutableStateOf<List<Automation>>(emptyList())
        private set
    var failures by mutableStateOf<Map<String, Exception>>(emptyMap())
        private set
    var loaded by mutableStateOf(false)
        private set
    var unavailable by mutableStateOf(false)
        private set
    var access by mutableStateOf<Map<String, AutomationAccess>>(emptyMap())
        private set
    var accessFailure by mutableStateOf<Exception?>(null)
        private set

    private val filterState = mutableStateOf(AutomationFilter())
    var filter: AutomationFilter
        get() = filterState.value
        private set(value) {
            filterState.value = value
        }

    private val organizationState = mutableStateOf<String?>(null)
    var organization: String?
        get() = organizationState.value
        set(value) {
            if (organizationState.value == value) return
            organizationState.value = value
            invalidateList()
            publishRows()
        }

    private val organizationsLock = Mutex()
    private var organizationsCache: List<Organization>? = null
    private var rowsByOrganization: Map<String, List<Automation>> = emptyMap()
    private var answered: Set<String> = emptySet()
    private var missing: Set<String> = emptySet()
    private var revision = 0L
    private val flights = mutableMapOf<RefreshKey, RefreshFlight>()

    private fun pair(automation: Automation) = "${automation.ownerId}:${automation.organizationId}"

    private fun currentKey() = RefreshKey(filter, organization, revision)

    private fun isCurrent(key: RefreshKey) = revision == key.revision && filter == key.filter && organization == key.organization

    private fun invalidateList() {
        revision++
        answered = emptySet()
        missing = emptySet()
        loaded = false
        unavailable = false
    }

    private fun publishRows() {
        rows = organizations.filter { organization == null || it.id == organization }
            .flatMap { rowsByOrganization[it.id].orEmpty() }
    }

    private suspend fun organizationsOnce(): List<Organization> = organizationsLock.withLock {
        organizationsCache ?: organizationsSource().also { organizationsCache = it }
    }

    private suspend fun readOrganization(organization: Organization, filter: AutomationFilter): OrganizationResult = try {
        val request = AutomationRequests(origin, organization.id).list(filter)
        OrganizationResult(organization, decodeAutomations(send(request)), null)
    } catch (e: CancellationException) {
        throw e
    } catch (e: HttpFailure) {
        if (e.status == 404) OrganizationResult(organization, emptyList(), null, missing = true)
        else OrganizationResult(organization, null, e)
    } catch (e: Exception) {
        OrganizationResult(organization, null, e)
    }

    private suspend fun requestAccess(automations: List<Automation>): AccessResult = try {
        val request = automationPermissions(origin, automations)
        AccessResult(decodeAutomationPermissions(send(request), automations), null)
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        AccessResult(emptyMap(), e)
    }

    private suspend fun runRefresh(key: RefreshKey, onlyOrganization: String?) {
        val candidate = RefreshFlight()
        val existing = synchronized(flights) {
            flights[key] ?: candidate.also { flights[key] = it }
        }
        if (existing !== candidate) {
            existing.done.await()
            return
        }
        try {
            load(key, onlyOrganization)
        } finally {
            synchronized(flights) {
                if (flights[key] === candidate) flights.remove(key)
            }
            candidate.done.complete(Unit)
        }
    }

    private suspend fun load(key: RefreshKey, onlyOrganization: String?) {
        val allOrganizations = organizationsOnce()
        if (!isCurrent(key)) return
        val shown = allOrganizations.filter { key.organization == null || it.id == key.organization }
        val targets = onlyOrganization?.let { id -> shown.filter { it.id == id } } ?: shown
        val results = coroutineScope {
            targets.map { organization -> async { readOrganization(organization, key.filter) } }.awaitAll()
        }
        if (!isCurrent(key)) return

        val nextRowsByOrganization = rowsByOrganization.toMutableMap()
        val nextFailures = failures.toMutableMap()
        val nextAnswered = answered.toMutableSet()
        val nextMissing = missing.toMutableSet()
        for (result in results) {
            val id = result.organization.id
            nextAnswered += id
            val failure = result.failure
            if (failure != null) {
                nextFailures[id] = failure
                nextMissing -= id
            } else {
                nextFailures -= id
                if (result.missing) nextMissing += id else nextMissing -= id
                nextRowsByOrganization[id] = result.rows.orEmpty()
            }
        }
        val nextRows = shown.flatMap { nextRowsByOrganization[it.id].orEmpty() }
        val unknown = nextRows.filter { pair(it) !in access }.distinctBy { it.ownerId to it.organizationId }
        val accessResult = if (unknown.isEmpty()) null else requestAccess(unknown)
        val nextAccess = access.toMutableMap()
        var nextAccessFailure = accessFailure
        if (accessResult != null) {
            val keys = unknown.map(::pair).toSet()
            if (accessResult.failure == null) {
                nextAccess.putAll(accessResult.values)
                nextAccessFailure = null
            } else {
                keys.forEach(nextAccess::remove)
                nextAccessFailure = accessResult.failure
            }
        }

        // A filter or organization change makes every answer from the old list stale.
        if (!isCurrent(key)) return
        organizations = allOrganizations
        rowsByOrganization = nextRowsByOrganization
        failures = nextFailures
        answered = nextAnswered
        missing = nextMissing
        rows = nextRows
        loaded = shown.all { it.id in nextAnswered }
        unavailable = shown.isNotEmpty() && shown.all { it.id in nextMissing }
        access = nextAccess
        accessFailure = nextAccessFailure
    }

    suspend fun refresh() = runRefresh(currentKey(), null)

    suspend fun retry(organization: String) = runRefresh(currentKey(), organization)

    suspend fun retryAccess() {
        val key = currentKey()
        val unknown = rows.filter { pair(it) !in access }.distinctBy { it.ownerId to it.organizationId }
        if (unknown.isEmpty()) return
        val result = requestAccess(unknown)
        if (!isCurrent(key)) return
        val keys = unknown.map(::pair).toSet()
        if (result.failure == null) {
            access = access + result.values
            accessFailure = null
        } else {
            access = access - keys
            accessFailure = result.failure
        }
    }

    suspend fun setFilter(filter: AutomationFilter) {
        if (this.filter == filter) {
            refresh()
            return
        }
        this.filter = filter
        invalidateList()
        // Keep the old rows until the first answer for the new filter arrives.
        refresh()
    }

    suspend fun setOrganization(organization: String?) {
        this.organization = organization
        refresh()
    }

    suspend fun poll() {
        while (true) {
            refresh()
            delay(30_000L)
        }
    }
}
