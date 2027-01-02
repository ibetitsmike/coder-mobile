package com.coder.agents.ui

import androidx.compose.runtime.saveable.SaverScope
import com.coder.agents.automations.AutomationRef
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Every way in and out of a page of the right side. A line has the steps, and then what shows at first and after each Back,
 * as "place: page".
 */
class RightSideTest {
    private class Line(val steps: String, vararg val shows: String)

    private val wide = listOf(
        // Rows and places.
        Line("row A", "Agents: A", "Agents: start", "out"),
        Line("row A, place Projects", "Projects: A", "Projects: start", "Agents: start", "out"),
        Line("row A, row B", "Agents: B", "Agents: start"),
        Line("row A, row P", "Projects: P", "Projects: start", "Agents: start"),
        Line("row A, row W", "Workspaces: W", "Workspaces: start", "Agents: start"),
        Line("row A, row X", "Automations: X", "Automations: start", "Agents: start"),
        Line("row W, place Automations, place Agents", "Agents: W", "Agents: start", "out"),
        Line("row X, place Agents, row A", "Agents: A", "Agents: start"),
        // What a page opened returns to it.
        Line("row P, chat A", "Projects: A", "Projects: P", "Projects: start"),
        Line("row W, chat A", "Workspaces: A", "Workspaces: W", "Workspaces: start"),
        Line("row X, chat A", "Automations: A", "Automations: X", "Automations: start"),
        Line("row A, workspace W", "Agents: W", "Agents: A", "Agents: start"),
        Line("row A, automation X", "Agents: X", "Agents: A", "Agents: start"),
        Line("row A, project P", "Agents: P", "Agents: A", "Agents: start"),
        Line("row P, chat A, workspace W", "Projects: W", "Projects: A", "Projects: P", "Projects: start"),
        Line("row P, chat A, automation X", "Projects: X", "Projects: A", "Projects: P", "Projects: start"),
        Line("row W, chat A, automation X", "Workspaces: X", "Workspaces: A", "Workspaces: W", "Workspaces: start"),
        Line("row A, automation X, chat B", "Agents: B", "Agents: X", "Agents: A", "Agents: start"),
        // The project of a chat.
        Line("row A, place Workspaces, project P", "Workspaces: P", "Workspaces: A", "Workspaces: start"),
        Line("row P, chat A, project P", "Projects: P", "Projects: A", "Projects: P", "Projects: start"),
        Line("row W, chat A, project P", "Workspaces: P", "Workspaces: A", "Workspaces: W", "Workspaces: start"),
        Line("row X, chat A, project P", "Automations: P", "Automations: A", "Automations: X", "Automations: start"),
        Line("row A, project P, chat B", "Agents: B", "Agents: P", "Agents: A", "Agents: start"),
        Line("row A, project P, chat B, project P", "Agents: P", "Agents: B", "Agents: P", "Agents: A", "Agents: start"),
        Line("row A, project P, chat A, project P", "Agents: P", "Agents: A", "Agents: P", "Agents: start"),
        Line("row A, project P, chat B, workspace W", "Agents: W", "Agents: B", "Agents: P", "Agents: A", "Agents: start"),
        Line("row A, project P, chat B, automation X", "Agents: X", "Agents: B", "Agents: P", "Agents: A", "Agents: start"),
        Line("row A, project P, row B", "Agents: B", "Agents: start"),
        Line("row A, project P, row P", "Projects: P", "Projects: start"),
        // The chats of a second page replace the chat below it. Only an automation remembers its chat.
        Line("row A, workspace W, chat B", "Agents: B", "Agents: W", "Agents: start"),
        Line("row X, chat A, automation Y", "Automations: Y", "Automations: A", "Automations: start"),
        // Forms.
        Line("row A, new chat", "Agents: new chat", "Agents: A", "Agents: start"),
        Line("row W, new chat", "Workspaces: new chat", "Workspaces: W", "Workspaces: start"),
        Line("row X, new chat", "Automations: new chat", "Automations: X", "Automations: start"),
        Line("row P, new chat", "Projects: new chat", "Projects: P", "Projects: start"),
        Line("row A, workspace W, new chat", "Agents: new chat", "Agents: W", "Agents: A", "Agents: start"),
        Line("row A, automation X, new chat", "Agents: new chat", "Agents: X", "Agents: A", "Agents: start"),
        Line("row A, project P, new chat", "Agents: new chat", "Agents: P", "Agents: A", "Agents: start"),
        Line("row A, place Workspaces, new workspace", "Workspaces: new workspace", "Workspaces: A", "Workspaces: start"),
        Line("row A, place Automations, new automation", "Automations: new automation", "Automations: A", "Automations: start"),
        Line("row P, place Workspaces, new workspace", "Workspaces: new workspace", "Workspaces: P", "Workspaces: start"),
        Line("row X, place Workspaces, new workspace", "Workspaces: new workspace", "Workspaces: X", "Workspaces: start"),
        Line("row W, place Automations, new automation", "Automations: new automation", "Automations: W", "Automations: start"),
        Line("row W, new workspace", "Workspaces: new workspace", "Workspaces: W", "Workspaces: start"),
        Line("row X, new automation", "Automations: new automation", "Automations: X", "Automations: start"),
        Line("row W, chat A, new workspace", "Workspaces: new workspace", "Workspaces: A", "Workspaces: W", "Workspaces: start"),
        Line("row X, chat A, new automation", "Automations: new automation", "Automations: A", "Automations: X", "Automations: start"),
        Line("row A, workspace W, place Automations, new automation", "Automations: new automation", "Automations: W", "Automations: A",
            "Automations: start"),
        Line("row A, automation X, place Workspaces, new workspace", "Workspaces: new workspace", "Workspaces: X", "Workspaces: A",
            "Workspaces: start"),
        Line("row A, project P, place Workspaces, new workspace", "Workspaces: new workspace", "Workspaces: P", "Workspaces: A",
            "Workspaces: start"),
        Line("row W, chat A, project P, new workspace", "Workspaces: new workspace", "Workspaces: P", "Workspaces: A", "Workspaces: W",
            "Workspaces: start"),
        Line("row W, chat A, new workspace, place Automations, new automation", "Automations: new automation", "Automations: new workspace",
            "Automations: A", "Automations: W", "Automations: start"),
        Line("new chat, place Workspaces, new workspace", "Workspaces: new workspace", "Workspaces: new chat", "Workspaces: start"),
        // What a form made shows, and Back leads to what the form covered.
        Line("row A, place Workspaces, new workspace, created V", "Workspaces: V", "Workspaces: A", "Workspaces: start"),
        Line("row W, chat A, new workspace, created V", "Workspaces: V", "Workspaces: A", "Workspaces: start"),
        Line("row A, place Automations, new automation, saved Y", "Automations: Y", "Automations: A", "Automations: start"),
        Line("row X, chat A, new automation, saved Y", "Automations: Y", "Automations: A", "Automations: start"),
        // A row replaces a form and everything below it.
        Line("row A, place Workspaces, new workspace, row W", "Workspaces: W", "Workspaces: start"),
        Line("row W, chat A, new workspace, place Agents, row B", "Agents: B", "Agents: start"),
        // Settings covers both sides and leaves them as they were.
        Line("row A, settings", "none: settings", "Agents: A", "Agents: start"),
        Line("row X, settings", "none: settings", "Automations: X", "Automations: start"),
        Line("row W, settings", "none: settings", "Workspaces: W", "Workspaces: start"),
        Line("row A, place Projects, settings, place Workspaces", "Workspaces: A", "Workspaces: start"),
        Line("row A, workspace W, settings", "none: settings", "Agents: W", "Agents: A", "Agents: start"),
        Line("row A, automation X, settings", "none: settings", "Agents: X", "Agents: A", "Agents: start"),
        Line("row A, project P, settings", "none: settings", "Agents: P", "Agents: A", "Agents: start"),
        Line("row X, chat A, settings", "none: settings", "Automations: A", "Automations: X", "Automations: start"),
        Line("row A, place Workspaces, new workspace, settings", "none: settings", "Workspaces: new workspace", "Workspaces: A"),
        Line("row X, chat A, new automation, settings", "none: settings", "Automations: new automation", "Automations: A", "Automations: X"),
        Line("row A, settings, new chat", "Agents: new chat", "Agents: A", "Agents: start"),
        Line("row X, settings, new chat", "Automations: new chat", "Automations: X", "Automations: start"),
        Line("row W, place Automations, new automation, new chat", "Automations: new chat", "Automations: new automation", "Automations: W",
            "Automations: start"),
        Line("new chat, place Workspaces, new workspace, new chat", "Workspaces: new chat", "Workspaces: new workspace", "Workspaces: start"),
        // The phone shows what is open. Back from a chat leads to the list that was beside it.
        Line("row A, place Workspaces, fold", "Agents: A", "Workspaces: start", "Agents: start", "out"),
        Line("row A, place Automations, fold", "Agents: A", "Automations: start", "Agents: start"),
        Line("row A, project P, fold", "Projects: P", "Agents: A", "Agents: start", "out"),
        Line("row A, place Workspaces, project P, fold", "Projects: P", "Agents: A", "Workspaces: start"),
        Line("row W, new chat, fold", "Agents: new chat", "Workspaces: W", "Workspaces: start"),
        Line("row X, chat A, automation Y, fold", "Automations: Y", "Agents: A", "Automations: start"),
        Line("row X, settings, fold", "none: settings", "Automations: X", "Automations: start"),
        Line("row W, chat A, fold, unfold", "Workspaces: A", "Workspaces: W", "Workspaces: start"),
        Line("row A, project P, fold, unfold", "Projects: P", "Projects: A", "Projects: start"),
        Line("row A, place Workspaces, new workspace, fold, unfold", "Workspaces: new workspace", "Workspaces: A", "Workspaces: start"),
    )

    @Test fun `each Back shows what was there before`() = check(wide) { it }

    @Test fun `a rotation after any step changes nothing`() = check(wide) { steps -> steps.flatMap { listOf(it, "rotate") } }

    @Test fun `another place and back changes nothing`() = check(wide.filter { "fold" !in it.steps && "settings" !in it.steps }) { steps ->
        steps.flatMap { step -> if (step.startsWith("row ") || step.startsWith("place ")) listOf(step, "visit Projects") else listOf(step) }
    }

    @Test fun `a fold and an unfold keep the page and what is below it`() {
        for (line in wide.filter { "fold" !in it.steps && "settings" !in it.steps }) {
            val window = Window().apply { run(line.steps.split(", ")); run(listOf("fold", "unfold")) }
            val pages = line.shows.map { it.substringAfter(": ") }.takeWhile { it != "start" }
            assertEquals(line.steps, pages, window.backs(pages.size).map { it.substringAfter(": ") })
        }
    }

    private fun check(lines: List<Line>, change: (List<String>) -> List<String>) {
        val wrong = lines.mapNotNull { line ->
            val steps = change(line.steps.split(", "))
            val shown = try {
                Window().apply { run(steps) }.backs(line.shows.size)
            } catch (e: IllegalStateException) {
                listOf(e.message)
            }
            if (shown == line.shows.toList()) null else "$steps\n  expected ${line.shows.toList()}\n  shown    $shown"
        }
        assertEquals("", wrong.joinToString("\n"))
    }

    /** What AgentsHome and the screens do with the state, without their pages. */
    private class Window {
        var selection = ChatSelection().apply { fit(true) }
        var workspace: String? = null
        var creating = false
        var form = false

        fun run(steps: List<String>) = steps.forEach { step ->
            val (action, name) = (step.substringBeforeLast(' ') to step.substringAfterLast(' '))
            when {
                step == "new chat" -> selection.create()
                step == "new workspace" -> { selection.openForm(HomeSection.Workspaces); creating = true }
                step == "new automation" -> { selection.openForm(HomeSection.Settings); form = true }
                step == "settings" -> selection.openSettingsFromPanel()
                step == "fold" -> selection.fit(false)
                step == "unfold" -> selection.fit(true)
                step == "rotate" -> {
                    val width = selection.wide
                    val saved = with(ChatSelection.saver) { SaverScope { true }.save(selection) }
                    selection = ChatSelection.saver.restore(saved!!)!!.apply { fit(width) }
                }
                action == "place" -> place(tabs.getValue(name))
                action == "visit" -> {
                    val before = selection.place!!
                    place(tabs.getValue(name))
                    settle()
                    place(before)
                }
                action == "row" -> row(name)
                action == "chat" -> selection.open(id(name), ofProject = selection.section == HomeSection.Agents && selection.projectPage != null)
                action == "project" -> selection.openProjectOfChat(id(name))
                action == "automation" -> selection.openAutomation(AutomationRef(id("O"), id(name)))
                action == "workspace" -> {
                    selection.workspaceId = id(name)
                    selection.section = HomeSection.Workspaces
                    settle()
                    workspace = id(name)
                    selection.workspaceId = null
                }
                action == "created" -> { creating = false; workspace = id(name); selection.formMade() }
                action == "saved" -> { form = false; selection.automation = AutomationRef(id("O"), id(name)); selection.formMade() }
                else -> error(step)
            }
            settle()
        }

        private fun place(tab: HomeTab) {
            if (selection.wide) {
                selection.switchTo(tab)
                selection.settle(page())
            } else {
                selection.show(tab)
                if (tab == HomeTab.Workspaces) workspace = null
            }
        }

        private fun row(name: String) {
            val tab = when (name) {
                "A", "B" -> HomeTab.Chats
                "P" -> HomeTab.Projects
                "W" -> HomeTab.Workspaces
                else -> HomeTab.Automate
            }
            workspace = null
            selection.take(tab)
            when (tab) {
                HomeTab.Chats -> selection.open(id(name))
                HomeTab.Projects -> selection.openProject(id(name))
                HomeTab.Workspaces -> { creating = false; workspace = id(name) }
                HomeTab.Automate -> selection.automation = AutomationRef(id("O"), id(name))
            }
        }

        private fun page() = when (selection.section) {
            HomeSection.Agents -> false
            HomeSection.Workspaces -> creating || workspace != null && !selection.formOpen
            HomeSection.Settings -> form && !selection.formHidden
        }

        private fun settle() {
            repeat(5) { if (!selection.isSettled(page())) selection.settle(page()) }
            check(selection.isSettled(page())) { "never settles" }
            if (selection.wide && selection.section == HomeSection.Agents && !selection.returnsToWorkspaces) workspace = null
        }

        private fun shown(): String = when (selection.section) {
            HomeSection.Agents -> when {
                selection.creating -> "new chat"
                selection.chatId != null -> name(selection.chatId)
                selection.projectPage != null -> name(selection.projectPage)
                else -> "start"
            }
            HomeSection.Workspaces -> if (creating) "new workspace" else workspace?.let(::name) ?: "start"
            HomeSection.Settings -> when {
                !selection.automations -> "settings"
                form && !selection.formHidden -> "new automation"
                else -> selection.automation?.let { name(it.id) } ?: "start"
            }
        }

        private fun back(): Boolean {
            when (shown()) {
                "new chat" -> selection.stopCreating()
                "new workspace" -> creating = false
                "new automation" -> form = false
                "settings" -> selection.backFromSettings()
                "start" -> when (selection.tab) {
                    HomeTab.Chats -> return false
                    HomeTab.Workspaces -> selection.backFromSettings()
                    else -> place(HomeTab.Chats)
                }
                else -> when (selection.section) {
                    HomeSection.Workspaces -> workspace = null
                    HomeSection.Settings -> selection.backFromAutomation()
                    HomeSection.Agents -> if (selection.chatId != null) selection.close() else selection.closeProject()
                }
            }
            settle()
            return true
        }

        fun backs(count: Int): List<String> {
            fun line() = "${tabs.entries.firstOrNull { it.value == selection.place }?.key ?: "none"}: ${shown()}"
            return List(count) { index -> if (index == 0 || back()) line() else "out" }
        }
    }

    private companion object {
        val tabs = mapOf("Agents" to HomeTab.Chats, "Projects" to HomeTab.Projects, "Automations" to HomeTab.Automate,
            "Workspaces" to HomeTab.Workspaces)

        fun id(name: String) = "${name.single().code.toString(16).padStart(8, '0')}-1111-4111-8111-111111111111"
        fun name(id: String?) = requireNotNull(id).substringBefore('-').toInt(16).toChar().toString()
    }
}
