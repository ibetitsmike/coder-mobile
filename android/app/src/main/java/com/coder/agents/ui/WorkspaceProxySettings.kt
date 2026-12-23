package com.coder.agents.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.chats.emojiFromIconPath
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.ui.theme.largeTextScale
import com.coder.agents.workspaces.LatencyLevel
import com.coder.agents.workspaces.ProxyState
import com.coder.agents.workspaces.Region
import com.coder.agents.workspaces.WorkspaceProxies
import com.coder.agents.workspaces.latencyLevel
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

// The Settings row's value: the region in use, "(auto)" while the app's pick
// stands, or the unhealthy region that the primary stands in for.
@Composable
internal fun proxySummary(state: ProxyState): String? {
    val region = state.region ?: return null
    val unhealthy = state.unhealthyChoice
    val name = when {
        unhealthy != null -> stringResource(R.string.proxy_fallback, region.label, unhealthy.label)
        state.autoSelected -> stringResource(R.string.proxy_auto, region.label)
        else -> region.label
    }
    val latency = state.latencies[region.id] ?: return name
    return stringResource(R.string.proxy_value, name, stringResource(R.string.proxy_latency, latency.roundToInt()))
}

// The web's region menu (modules/dashboard/Navbar/ProxyMenu.tsx:117-215).
@Composable
internal fun WorkspaceProxySettings(proxies: WorkspaceProxies, onBack: () -> Unit) {
    val state by proxies.state.collectAsState()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val scope = rememberCoroutineScope()
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    LaunchedEffect(proxies, lifecycle) {
        lifecycle.repeatOnStart {
            proxies.refetchIfStale()
            proxies.refreshLatencies()
        }
    }
    SettingsPage(R.string.proxy_title, onBack) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(stringResource(R.string.proxy_heading), Modifier.semantics { heading() }, style = type.listTitle)
            Caption(stringResource(R.string.proxy_help))
        }
        SettingsGroup {
            Column(Modifier.selectableGroup()) {
                state.sorted.forEach { region -> RegionRow(region, state) { proxies.select(region) } }
            }
        }
        state.region?.takeIf { state.autoSelected }?.let { Caption(stringResource(R.string.proxy_auto_footer, it.label)) }
        if (state.regions.any { !it.healthy }) Caption(stringResource(R.string.proxy_unhealthy_footer))
        SettingsGroup {
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(!state.refreshing, role = Role.Button) {
                scope.launch { proxies.refreshLatencies(force = true) }
            }, verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.proxy_refresh), Modifier.weight(1f), style = type.listTitle)
                if (state.refreshing) CoderSpinner(label = null)
            }
        }
        if (state.refreshing || state.refreshed) {
            Text(stringResource(if (state.refreshing) R.string.proxy_refreshing else R.string.proxy_refreshed),
                Modifier.semantics { liveRegion = LiveRegionMode.Polite }, style = type.caption, color = colors.contentSecondary)
        }
    }
}

@Composable
private fun RegionRow(region: Region, state: ProxyState, onSelect: () -> Unit) {
    val colors = CoderTheme.colors
    val used = state.region?.id == region.id
    val largeText = LocalDensity.current.fontScale > largeTextScale
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .selectable(used, enabled = region.healthy, role = Role.RadioButton, onClick = onSelect).padding(vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        RegionIcon(region.icon)
        Column(Modifier.weight(1f)) {
            Text(region.label, style = CoderTheme.type.listTitle,
                color = if (region.healthy) colors.contentPrimary else colors.contentSecondary)
            if (largeText) RegionStatus(region, state)
        }
        if (!largeText) RegionStatus(region, state)
        // Every row keeps the space, so the latencies line up.
        Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp).alpha(if (used) 1f else 0f), tint = colors.contentPrimary)
    }
}

// An emoji path draws locally, as in IconTile.
@Composable
private fun RegionIcon(source: String?) {
    val emoji = remember(source) { source?.let(::emojiFromIconPath) }
    val icon = if (emoji == null) LocalProjectIcons.current?.image(source) else null
    Box(Modifier.size(24.dp).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
        if (emoji != null) Text(emoji, fontSize = with(LocalDensity.current) { 18.dp.toSp() }, maxLines = 1)
        else if (icon != null) Image(icon, null, Modifier.fillMaxSize())
        else Icon(painterResource(R.drawable.ic_receipt_globe), null, Modifier.fillMaxSize(), tint = CoderTheme.colors.contentSecondary)
    }
}

@Composable
private fun RegionStatus(region: Region, state: ProxyState) {
    val colors = CoderTheme.colors
    val style = CoderTheme.type.bodySmall
    if (!region.healthy) return Text(stringResource(R.string.proxy_unhealthy), style = style, color = colors.contentDestructive)
    if (state.refreshing) return CoderSpinner(16.dp, colors.contentSecondary, label = null)
    val latency = state.latencies[region.id]
    Text(if (latency == null) stringResource(R.string.proxy_latency_unavailable)
        else stringResource(R.string.proxy_latency, latency.roundToInt()), style = style,
        color = when (latencyLevel(latency)) {
            LatencyLevel.Good -> colors.contentSuccess
            LatencyLevel.Warning -> colors.contentWarning
            LatencyLevel.Critical -> colors.contentDestructive
            LatencyLevel.Unknown -> colors.contentSecondary
        })
}
