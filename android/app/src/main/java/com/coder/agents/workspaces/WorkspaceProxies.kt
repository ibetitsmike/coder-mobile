package com.coder.agents.workspaces

import com.coder.agents.auth.Session
import com.coder.agents.auth.coderHttp
import com.coder.agents.auth.optionalRequest
import com.coder.agents.auth.send
import java.util.concurrent.TimeUnit
import kotlin.random.Random
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Request
import okio.ByteString.Companion.toByteString
import org.json.JSONException
import org.json.JSONObject

private val regionsLifetime = 15.seconds
private val latencyLifetime = 30.seconds
private const val choiceKey = "user-selected-proxy"

// The deployment itself ("primary") or one of its workspace proxies.
internal data class Region(
    val id: String,
    val name: String,
    val label: String,
    val icon: String?,
    val healthy: Boolean,
    val pathAppUrl: String?,
    val wildcard: String?,
) {
    val primary get() = name == "primary"

    // Null for the primary, which the app reaches at the address the user entered.
    val proxyUrl: HttpUrl? get() = if (primary) null else pathAppUrl?.toHttpUrlOrNull()
}

internal fun decodeRegions(data: JSONObject): List<Region> {
    val rows = data.getJSONArray("regions")
    return List(rows.length()) { rows.optJSONObject(it) }.mapNotNull { row ->
        val id = row?.string("id") ?: return@mapNotNull null
        val name = row.string("name") ?: return@mapNotNull null
        Region(id, name, row.string("display_name") ?: name, row.string("icon_url"),
            row.optBoolean("healthy"), row.string("path_app_url"), row.string("wildcard_hostname"))
    }
}

// `auto` marks the app's own pick.
internal data class ProxyChoice(val id: String, val auto: Boolean)

// Latencies are in milliseconds. A check that failed has none.
internal data class ProxyState(
    val regions: List<Region> = emptyList(),
    val loaded: Boolean = false,
    val latencies: Map<String, Double> = emptyMap(),
    val refreshing: Boolean = false,
    val refreshed: Boolean = false,
    val choice: ProxyChoice? = null,
) {
    // getPreferredProxy (ProxyContext.tsx): the choice stays saved while its
    // region is unhealthy, so it applies again later.
    val region get() = regions.firstOrNull { it.id == choice?.id && it.healthy } ?: regions.firstOrNull { it.primary }
    val offersChoice get() = regions.size > 1
    val autoSelected get() = choice?.auto == true && region?.id == choice.id
    val unhealthyChoice get() = regions.firstOrNull { it.id == choice?.id && !it.healthy }

    // sortProxiesByLatency (proxyUtils.tsx).
    val sorted get() = regions.sortedBy { latencies[it.id] ?: Double.POSITIVE_INFINITY }
}

internal enum class LatencyLevel { Good, Warning, Critical, Unknown }

// getLatencyLevel (site/src/utils/latency.ts).
internal fun latencyLevel(milliseconds: Double?) = when {
    milliseconds == null || milliseconds <= 0 -> LatencyLevel.Unknown
    milliseconds < 150 -> LatencyLevel.Good
    milliseconds < 300 -> LatencyLevel.Warning
    else -> LatencyLevel.Critical
}

// The region that app links, forwarded ports and terminals go through
// (site/src/contexts/ProxyContext.tsx), chosen per account.
internal class WorkspaceProxies(
    private val session: Session,
    private val read: (String) -> String? = { null },
    private val save: (String, String?) -> Unit = { _, _ -> },
    private val clock: TimeSource = TimeSource.Monotonic,
    private val probe: suspend (Region) -> Double? = ::measureLatency,
) {
    private val current = MutableStateFlow(ProxyState(choice = savedChoice()))
    val state: StateFlow<ProxyState> = current
    private val loading = Mutex()
    private var loadedAt: TimeMark? = null
    private val checking = Mutex()
    private val checkedAt = mutableMapOf<String, TimeMark>()

    // The region in use once it is known. Collecting it updates the regions.
    val region: Flow<Region?> = channelFlow {
        launch { refetchIfStale() }
        state.filter { it.loaded }.map { it.region }.distinctUntilChanged().collect(::send)
    }

    // A failed request keeps the last regions.
    suspend fun refetchIfStale() = loading.withLock {
        if (loadedAt?.let { it.elapsedNow() < regionsLifetime } != true) {
            val regions = optionalRequest {
                decodeRegions(JSONObject(session.get(session.account.origin.resolve("/api/v2/regions")!!)))
            }
            loadedAt = clock.markNow()
            current.update { it.copy(regions = regions ?: it.regions, loaded = true) }
        }
        if (state.value.choice == null && state.value.offersChoice) {
            refreshLatencies()
            pickFastest()
        }
    }

    // The results land together, so the list keeps its order while it waits.
    suspend fun refreshLatencies(force: Boolean = false) = checking.withLock {
        val due = state.value.regions.filter { region ->
            region.healthy && (force || checkedAt[region.id]?.let { it.elapsedNow() < latencyLifetime } != true)
        }
        if (due.isEmpty()) return@withLock
        current.update { it.copy(refreshing = true) }
        try {
            val results = coroutineScope { due.map { region -> async { region.id to probe(region) } }.awaitAll() }
            current.update { state ->
                val latencies = state.latencies.toMutableMap()
                for ((id, latency) in results) {
                    if (latency == null) {
                        latencies.remove(id)
                        checkedAt.remove(id)
                    } else {
                        latencies[id] = latency
                        checkedAt[id] = clock.markNow()
                    }
                }
                state.copy(latencies = latencies, refreshed = true)
            }
        } finally {
            current.update { it.copy(refreshing = false) }
        }
    }

    fun select(region: Region) {
        if (region.healthy) choose(ProxyChoice(region.id, auto = false))
    }

    // Once, with nothing saved (ProxyContext.tsx:148-167).
    private fun pickFastest() {
        val now = state.value
        if (now.choice != null) return
        val pick = now.regions.filter { it.healthy && it.id in now.latencies }.minByOrNull { now.latencies.getValue(it.id) }
            ?: now.regions.firstOrNull { it.primary } ?: return
        choose(ProxyChoice(pick.id, auto = true))
    }

    private fun choose(choice: ProxyChoice) {
        current.update { it.copy(choice = choice) }
        save(choiceKey, JSONObject().put("id", choice.id).put("auto", choice.auto).toString())
    }

    private fun savedChoice(): ProxyChoice? = try {
        read(choiceKey)?.let(::JSONObject)?.let { row -> row.string("id")?.let { ProxyChoice(it, row.optBoolean("auto")) } }
    } catch (_: JSONException) {
        null
    }
}

private val latencyHttp = coderHttp.newBuilder().callTimeout(5, TimeUnit.SECONDS).build()

// useProxyLatency.ts: from the start of the request to the first byte of the
// answer. The proxy is another host, so the request carries no session token.
internal suspend fun measureLatency(region: Region): Double? {
    val request = latencyRequest(region) ?: return null
    var started = 0L
    var answered = 0L
    val timer = object : EventListener() {
        override fun requestHeadersStart(call: Call) { started = System.nanoTime() }
        override fun responseHeadersStart(call: Call) { answered = System.nanoTime() }
    }
    optionalRequest { latencyHttp.newBuilder().eventListener(timer).build().send(request) } ?: return null
    return (answered - started) / 1e6
}

internal fun latencyRequest(region: Region): Request? {
    val url = region.pathAppUrl?.toHttpUrlOrNull()?.resolve("/latency-check") ?: return null
    return Request.Builder()
        .url(url.newBuilder().addQueryParameter("cache_bust", Random.nextBytes(6).toByteString().base64()).build())
        .header("X-LATENCY-CHECK", "true").build()
}
