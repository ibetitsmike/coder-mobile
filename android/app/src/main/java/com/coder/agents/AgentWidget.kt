package com.coder.agents

import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.ColorFilter
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.action.clickable
import androidx.glance.appwidget.AndroidRemoteViews
import androidx.glance.appwidget.CircularProgressIndicator
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.appWidgetBackground
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.color.ColorProvider
import androidx.glance.layout.*
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextAlign
import androidx.glance.text.TextStyle
import com.coder.agents.chats.AttentionItem
import com.coder.agents.chats.AttentionSnapshot
import com.coder.agents.chats.ChatStatus
import com.coder.agents.ui.theme.CoderDarkPalette
import com.coder.agents.ui.theme.CoderLightPalette
import com.coder.agents.ui.theme.largeTextScale

class AgentWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = AgentWidget()
}

internal class AgentWidget : GlanceAppWidget() {
    override val sizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        Launcher.bind(context)
        provideContent {
            val snapshot by Launcher.updates.collectAsState()
            AgentCard(snapshot)
        }
    }
}

private val surface = ColorProvider(CoderLightPalette.surfacePrimary, CoderDarkPalette.surfaceSecondary)
private val foreground = ColorProvider(CoderLightPalette.contentPrimary, CoderDarkPalette.contentPrimary)
private val muted = ColorProvider(CoderLightPalette.contentSecondary, CoderDarkPalette.contentSecondary)
private val inverse = ColorProvider(CoderLightPalette.surfaceInvert, CoderDarkPalette.surfaceInvert)
private val onInverse = ColorProvider(CoderLightPalette.contentInvert, CoderDarkPalette.contentInvert)
private val badge = ColorProvider(CoderLightPalette.badgeOrangeSurface, CoderDarkPalette.badgeOrangeSurface)
private val warning = ColorProvider(CoderLightPalette.contentWarning, CoderDarkPalette.contentWarning)
private val destructive = ColorProvider(CoderLightPalette.contentDestructive, CoderDarkPalette.contentDestructive)
private val caption = TextStyle(color = muted, fontSize = 12.sp)

internal data class WidgetBudget(val padding: Float, val slots: Int, val compact: Boolean)

internal fun widgetBudget(height: Float, scale: Float): WidgetBudget {
    // Reserve the header and up to three timestamp lines. If a row won't fit,
    // move the host beside New Chat and leave both actions at least 48 dp.
    val available = height - maxOf(24f, 22f * scale) - 48f * scale
    if (available < 48f) return WidgetBudget(((height - 96f) / 2).coerceIn(0f, 8f), 1, true)
    val slots = ((available - 16f) / 48f).toInt().coerceIn(1, 3)
    val padding = minOf(if (height >= 240f) 16f else 8f, (available - slots * 48f) / 2)
    return WidgetBudget(padding, slots, false)
}

@Composable
private fun AgentCard(snapshot: AttentionSnapshot?) {
    val context = LocalContext.current
    val size = LocalSize.current
    val scale = context.resources.configuration.fontScale.coerceAtLeast(1f)
    val budget = widgetBudget(size.height.value, scale)
    // Glance Text supports only end truncation. Keep the domain suffix visible.
    val host = snapshot?.let {
        RemoteViews(context.packageName, R.layout.widget_host).apply {
            setTextViewText(R.id.widget_host, it.host)
            setColorInt(R.id.widget_host, "setTextColor",
                CoderLightPalette.contentSecondary.toArgb(), CoderDarkPalette.contentSecondary.toArgb())
        }
    }
    val now = System.currentTimeMillis()
    fun minutes(time: Long) = (now - time).coerceAtLeast(0) / 60_000
    val updated = snapshot?.takeUnless { budget.compact }?.let { context.getString(R.string.widget_updated, minutes(it.updated)) }
    val stackTime = scale >= 1.6f && size.width < 300.dp
    val timeStyle = caption.copy(textAlign = TextAlign.End)
    Column(GlanceModifier.fillMaxSize().appWidgetBackground().background(surface)
        .cornerRadius(android.R.dimen.system_app_widget_background_radius)
        .padding(horizontal = 16.dp, vertical = budget.padding.dp)) {
        if (!budget.compact) {
            Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Image(ImageProvider(R.drawable.launcher_mark), null, GlanceModifier.size(24.dp).background(inverse).cornerRadius(12.dp),
                    colorFilter = ColorFilter.tint(onInverse))
                Spacer(GlanceModifier.width(10.dp))
                Text(context.getString(R.string.toolbar_title), style = TextStyle(foreground, 16.sp, FontWeight.Bold), maxLines = 1)
                if (host != null) AndroidRemoteViews(host, GlanceModifier.defaultWeight().padding(start = 8.dp))
            }
        }
        Column(GlanceModifier.fillMaxWidth().defaultWeight(), verticalAlignment = Alignment.CenterVertically) {
            if (snapshot?.items.isNullOrEmpty()) {
                Text(context.getString(R.string.widget_empty), style = TextStyle(muted, 15.sp), maxLines = 1)
            } else for (row in snapshot.items.take(budget.slots)) {
                AgentRow(row, minutes(row.updated), GlanceModifier.fillMaxWidth().defaultWeight())
            }
        }
        Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            val create = Intent(context, MainActivity::class.java).setAction(Shortcut.NewChat.action)
            Box(GlanceModifier.height(48.dp).clickable(actionStartActivity(create)), contentAlignment = Alignment.Center) {
                Row(GlanceModifier.background(inverse).cornerRadius(8.dp)
                    .padding(horizontal = 12.dp, vertical = if (scale > largeTextScale) 6.dp else 8.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Image(ImageProvider(R.drawable.ic_queue_edit), null, GlanceModifier.size(16.dp), colorFilter = ColorFilter.tint(onInverse))
                    Spacer(GlanceModifier.width(8.dp))
                    Text(context.getString(R.string.widget_create), style = TextStyle(onInverse, 14.sp, FontWeight.Medium), maxLines = 1)
                }
            }
            if (budget.compact) {
                if (host != null) AndroidRemoteViews(host, GlanceModifier.defaultWeight().padding(start = 8.dp))
            } else if (updated != null && !stackTime) {
                Text(updated, GlanceModifier.defaultWeight().padding(start = 8.dp), style = timeStyle, maxLines = 3)
            }
        }
        if (updated != null && stackTime) {
            Text(updated, GlanceModifier.fillMaxWidth(), style = timeStyle, maxLines = 1)
        }
    }
}

@Composable
private fun AgentRow(row: AttentionItem, minutes: Long, modifier: GlanceModifier) {
    val context = LocalContext.current
    val status = when (row.status) {
        ChatStatus.RequiresAction -> context.getString(R.string.widget_needs_you)
        ChatStatus.Error -> context.getString(R.string.error)
        else -> context.getString(R.string.widget_elapsed, minutes)
    }
    val description = if (row.status.working) {
        "${row.title}, ${context.getString(R.string.working)}, $status"
    } else "${row.title}, $status"
    Row(modifier.clickable(actionStartActivity(context.chatIntent(row.route))).semantics { contentDescription = description },
        verticalAlignment = Alignment.CenterVertically) {
        val icon = GlanceModifier.size(20.dp)
        when (row.status) {
            ChatStatus.RequiresAction -> Image(ImageProvider(R.drawable.ic_agents), null, icon, colorFilter = ColorFilter.tint(foreground))
            ChatStatus.Error -> Image(ImageProvider(R.drawable.ic_error), null, icon, colorFilter = ColorFilter.tint(destructive))
            else -> CircularProgressIndicator(icon, foreground)
        }
        Text(row.title, GlanceModifier.defaultWeight().padding(horizontal = 12.dp),
            style = TextStyle(foreground, 15.sp, FontWeight.Medium), maxLines = 1)
        when (row.status) {
            ChatStatus.RequiresAction -> Text(status,
                GlanceModifier.background(badge).cornerRadius(6.dp).padding(horizontal = 6.dp, vertical = 2.dp),
                style = caption.copy(color = warning, fontWeight = FontWeight.Medium), maxLines = 1)
            ChatStatus.Error -> Text(status, style = caption.copy(color = destructive), maxLines = 1)
            else -> Text(status, style = caption, maxLines = 1)
        }
    }
}
