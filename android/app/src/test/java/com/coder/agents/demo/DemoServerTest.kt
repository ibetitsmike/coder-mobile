package com.coder.agents.demo

import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ProjectPins
import com.coder.agents.chats.decodeProjects
import com.coder.agents.chats.pinnedIDs
import com.coder.agents.chats.projectsUrl
import com.coder.agents.alerts.InboxRequests
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.chats.ChatAcl
import com.coder.agents.chats.ChatEdit
import com.coder.agents.chats.ChatQuery
import com.coder.agents.chats.DeploymentChats
import com.coder.agents.chats.ShareOption
import com.coder.agents.chats.change
import com.coder.agents.chats.changeAcl
import com.coder.agents.chats.chatAcl
import com.coder.agents.chats.shareDirectory
import com.coder.agents.conversation.*
import com.coder.agents.conversation.UsageFeed
import com.coder.agents.conversation.quotaSection
import com.coder.agents.workspaces.BuildRequests
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.EphemeralParameters
import com.coder.agents.workspaces.NoticeKind
import com.coder.agents.workspaces.ParametersRequired
import com.coder.agents.workspaces.WorkspaceAction
import com.coder.agents.workspaces.loadNotices
import com.coder.agents.workspaces.WorkspaceBuilds
import com.coder.agents.workspaces.expectedTimings
import com.coder.agents.workspaces.WorkspaceNotices
import com.coder.agents.workspaces.WorkspaceRequests
import com.coder.agents.workspaces.canOrphan
import com.coder.agents.workspaces.decodeWorkspacePage
import com.coder.agents.wire.jsonBody
import java.time.Instant
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class DemoServerTest {
    private val origin = DemoServer.origin

    private suspend fun demo(now: () -> Instant = Instant::now, test: suspend (Session) -> Unit) {
        val server = DemoServer(now) { name ->
            requireNotNull(javaClass.getResourceAsStream("/demo/$name.json")).bufferedReader().use { it.readText() }
        }
        try { test(server.session()) } finally { server.close() }
    }

    private fun createWorkspace(name: String, version: String, values: Map<String, String> = emptyMap()): Request {
        val parameters = JSONArray()
        for ((key, value) in values) parameters.put(JSONObject().put("name", key).put("value", value))
        return Request.Builder().url(origin.resolve("/api/v2/users/me/workspaces")!!)
            .post(JSONObject().put("name", name).put("template_version_id", version)
                .put("rich_parameter_values", parameters).jsonBody()).build()
    }

    @Test fun `demo project pins follow the client optimistic order`() = runBlocking {
        demo { session ->
            val pins = ProjectPins(session)
            pins.load()
            val projects = decodeProjects(session.get(projectsUrl(session.account.origin))).associateBy { it.name }
            val storefront = "866d1d14-3758-55d9-a655-71edda26d9d1"
            val mobile = "f128273b-8938-5be4-bff5-8de3855b0d66"
            val design = "0b5c7a2e-6f1d-5a3c-8e9b-4d2f6a7c1e05"
            assertEquals(listOf(storefront, mobile), pins.summaries.orEmpty().pinnedIDs())
            val own = pins.summaries.orEmpty().first { it.projectId == storefront }
            assertEquals(2, own.ownChatCount)
            assertEquals(1, own.ownUnreadCount)
            pins.pin(projects.getValue("Design system"))
            assertEquals(listOf(storefront, mobile, design), pins.summaries.orEmpty().pinnedIDs())
            pins.unpin(projects.getValue("Mobile app"))
            assertEquals(listOf(storefront, design), pins.summaries.orEmpty().pinnedIDs())
            pins.reorder(listOf(design, storefront))
            assertEquals(listOf(design, storefront), pins.summaries.orEmpty().pinnedIDs())
        }
    }

    @Test fun `stream and history agree after a turn, compaction and clear`() = runBlocking {
        demo { session ->
            withTimeout(10_000) {
                val source = DeploymentChats(session, { _, _ -> })
                val chat = source.page(ChatQuery(), 0).rows.first { it.workspaceId != null }
                val requests = ConversationRequests(origin, chat.id)
                val feed = ConversationFeed(session, chat.id)
                val job = launch { feed.run() }
                val initial = feed.view.first { it.composer.connected }.history!!.messages
                session.request(requests.send(TurnInput("Explain the change"), emptyList()))
                val reply = feed.view.first {
                    it.history?.status == ChatStatus.Waiting && it.history.messages.size > initial.size + 1
                }.history!!.messages
                assertEquals(initial, reply.take(initial.size))
                assertEquals("assistant", reply.last().role)
                session.request(requests.command(ChatCommand.Compact))
                val compacted = feed.view.first { it.history?.messages?.latestUsage(null)?.estimated == true }
                val estimate = compacted.history!!.messages.latestUsage(null)
                assertTrue(estimate.used!! in 1 until reply.latestUsage(null).used!!)
                val fresh = ConversationState.seed(chat.id, requests.page(fetch = session::get))
                assertEquals(compacted.history.messages, fresh.messages)
                session.request(requests.send(TurnInput("Continue"), emptyList()))
                feed.view.first { it.history!!.messages.size > fresh.messages.size + 1 && it.history.status == ChatStatus.Waiting }
                session.request(requests.command(ChatCommand.Clear))
                val cleared = feed.view.first { it.history!!.messages.latestUsage(null).used == null && it.history.messages.last().role == "tool" }
                assertEquals(reply, cleared.history!!.messages.take(reply.size))
                assertEquals(cleared.history.messages, ConversationState.seed(chat.id, requests.page(fetch = session::get)).messages)
                job.cancelAndJoin()
            }
        }
    }

    @Test fun `workspace stop and restart agree with history and preserve prior logs`() = runBlocking {
        demo { session ->
            val api = WorkspaceRequests(origin)
            val builds = WorkspaceBuilds(origin, send = session::request)
            suspend fun rows() = decodeWorkspacePage(session.get(api.page("owner:me", 0))).rows
            val running = rows().first { it.build.status == BuildStatus.Running }
            val before = builds.logs(running.build)
            assertTrue(before.isNotEmpty())
            builds.run(running, WorkspaceAction.Restart) {}
            val current = rows().first { it.id == running.id }
            assertEquals(BuildStatus.Running, current.build.status)
            assertNotEquals(running.build.id, current.build.id)
            val history = builds.history(current.id, 0)
            assertEquals(current.build, history.first().build)
            assertEquals(BuildStatus.Stopped, history[1].build.status)
            assertEquals(before, builds.logs(running.build))
        }
    }

    @Test fun `every demo build opens with its details and every start has a timeline`() = runBlocking {
        demo { session ->
            val builds = WorkspaceBuilds(origin, send = session::request)
            suspend fun rows() = decodeWorkspacePage(session.get(WorkspaceRequests(origin).page("owner:me", 0))).rows
            builds.run(rows().first { it.build.status == BuildStatus.Running }, WorkspaceAction.Restart) {}
            for (row in rows()) for (entry in builds.history(row.id, 0)) {
                assertNotNull(entry.build.completed)
                assertTrue(builds.values(row, entry.build).isNotEmpty())
                builds.logs(entry.build)
                val timeline = builds.timings(entry.build.id)
                val start = entry.build.transition == "start" && entry.build.jobStatus == BuildStatus.Succeeded
                assertEquals(start, timeline.drawable)
                if (start) assertFalse(entry.agents.expectedTimings(latest = false).missing(timeline))
            }
        }
    }

    @Test fun `a favorite workspace moves to the front of the demo list and back`() = runBlocking {
        demo { session ->
            withTimeout(10_000) {
                val builds = WorkspaceBuilds(origin, send = session::request)
                suspend fun rows() = decodeWorkspacePage(session.get(WorkspaceRequests(origin).page("owner:me", 0))).rows
                val before = rows()
                builds.setFavorite(before.last(), true)
                assertEquals(before.last().id, rows().first().id)
                assertTrue(rows().first().favorite)
                builds.setFavorite(before.last(), false)
                assertEquals(before.map { it.id }, rows().map { it.id })
            }
        }
    }

    @Test fun `a deleted demo workspace shows its running build and then leaves the list in place`() = runBlocking {
        var clock = Instant.now()
        demo(now = { clock }) { session ->
            withTimeout(10_000) {
                val builds = WorkspaceBuilds(origin, send = session::request)
                suspend fun rows() = decodeWorkspacePage(session.get(WorkspaceRequests(origin).page("owner:me", 0))).rows
                val before = rows()
                val failed = before.first { it.build.status == BuildStatus.Failed }
                assertTrue(failed.canOrphan(builds.access(failed)))
                val build = builds.delete(failed, true)
                assertEquals(BuildStatus.Deleting, build.status)
                assertEquals(build, rows().first { it.id == failed.id }.build)
                // The demo removes a deleted workspace four server seconds later; step the clock.
                while (rows().any { it.id == failed.id }) {
                    clock = clock.plusSeconds(1)
                    delay(10)
                }
                assertEquals(before.map { it.id } - failed.id, rows().map { it.id })
            }
        }
    }

    @Test fun `the demo offers no workspace sharing`() = runBlocking {
        demo { session ->
            val builds = WorkspaceBuilds(origin, send = session::request)
            val row = decodeWorkspacePage(session.get(WorkspaceRequests(origin).page("owner:me", 0))).rows.first()
            val access = builds.access(row)
            assertTrue(access.read && access.update)
            assertFalse(access.share)
            assertFalse(builds.sharingAllowed(row.organizationId!!))
            assertNull(builds.sharing(row, access))
        }
    }

    @Test fun `the demo's parameters ask block and refuse like the server`() = runBlocking {
        demo { session ->
            val builds = WorkspaceBuilds(origin, send = session::request)
            suspend fun row(name: String) =
                decodeWorkspacePage(session.get(WorkspaceRequests(origin).page("owner:me", 0))).rows.first { it.name == name }
            suspend fun evaluate(name: String) = row(name).let { builds.evaluate(it, it.activeVersion!!, builds.parameters(it.build.id)) }
            assertTrue(evaluate("storefront-api").parameters.none { it.diagnostics.isNotEmpty() })
            assertEquals(listOf("region", "workers", "project"),
                evaluate("docs-site").parameters.filter { it.diagnostics.isNotEmpty() }.map { it.name })
            assertTrue(evaluate("data-pipeline").parameters.any { !it.mutable && it.diagnostics.isNotEmpty() })
            val refused = try { builds.run(row("data-pipeline"), WorkspaceAction.Update) {}; null } catch (e: ParametersRequired) { e }
            assertTrue(refused!!.update)
            assertEquals(setOf("project", "flavor"), refused.refusal.fields.keys)
            val asked = try { builds.run(row("mobile-app"), WorkspaceAction.Restart) {}; null } catch (e: EphemeralParameters) { e }
            assertEquals(listOf("Clear build cache"), asked!!.parameters.map { it.title })
        }
    }

    @Test fun `demo workspaces show every kind of notice`() = runBlocking {
        demo { session ->
            val rows = decodeWorkspacePage(session.get(WorkspaceRequests(origin).page("owner:me", 0))).rows
            val shown = mutableMapOf<String, List<NoticeKind>>()
            for (row in rows) {
                val data = loadNotices(session, BuildRequests(origin), row)
                shown[row.name] = WorkspaceNotices.notices(row, data, available = emptyList(), now = Instant.now(),
                    format = { _, _ -> "" }).map { it.kind }
            }
            assertEquals(listOf(NoticeKind.AutostartDisabled, NoticeKind.Dormant), shown["docs-site"])
            assertTrue(NoticeKind.Agents in shown.getValue("mobile-app"))
            assertTrue(NoticeKind.Deprecated in shown.getValue("storefront-api"))
        }
    }

    @Test fun `the demo shows both spend and quota`() = runBlocking {
        demo { session ->
            val usage = UsageFeed(session)
            usage.load()
            assertNotNull(usage.menuSpend?.spend?.spendLimit)
            assertEquals(5, quotaSection(usage.quota, usage.workspaceCount)?.second)
        }
    }

    @Test fun `pin moves renumber the demo pins and keep their order after a reload`() = runBlocking {
        demo { session ->
            withTimeout(10_000) {
                val source = DeploymentChats(session, { _, _ -> })
                val rows = source.page(ChatQuery(), 0).rows
                val first = rows[0]
                val second = rows[1]
                suspend fun change(chat: String, edit: ChatEdit) =
                    session.request(ConversationRequests(origin, chat).change(edit))
                change(first.id, ChatEdit.Pin(true))
                change(second.id, ChatEdit.Pin(true))
                suspend fun pins() = source.page(ChatQuery(), 0).rows
                    .filter { (it.pinOrder ?: 0) > 0 }.sortedBy { it.pinOrder }
                assertEquals(listOf(first.id, second.id), pins().map { it.id })
                // Move the first pin below the second, then reload the list.
                change(first.id, ChatEdit.Reorder(2))
                assertEquals(listOf(second.id, first.id), pins().map { it.id })
                assertEquals(listOf(1, 2), pins().map { it.pinOrder })
                // Move back up and unpin.
                change(second.id, ChatEdit.Reorder(2))
                assertEquals(listOf(first.id, second.id), pins().map { it.id })
                change(first.id, ChatEdit.Pin(false))
                assertEquals(listOf(second.id), pins().map { it.id })
            }
        }
    }

    @Test fun `an extend moves the demo deadline and a body without one is refused`() = runBlocking {
        demo { session ->
            withTimeout(10_000) {
                val builds = WorkspaceBuilds(origin, send = session::request)
                suspend fun rows() = decodeWorkspacePage(session.get(WorkspaceRequests(origin).page("owner:me", 0))).rows
                val row = rows().first { it.build.status == BuildStatus.Running && it.build.deadline != null }
                val next = requireNotNull(row.build.deadline).plusSeconds(3600)
                builds.extend(row.id, next)
                val after = rows().first { it.id == row.id }
                assertEquals(next, after.build.deadline)
                // The server also moves the build's updated_at, so the 24 hour cap follows.
                assertTrue(requireNotNull(after.build.updated) > requireNotNull(row.build.updated))
                val empty = Request.Builder().url(origin.resolve("/api/v2/workspaces/${row.id}/extend")!!)
                    .put("{}".toRequestBody("application/json".toMediaType())).build()
                val refused = runCatching { session.request(empty) }.exceptionOrNull()
                assertEquals(404, (refused as HttpFailure).status)
            }
        }
    }

    @Test fun `new autostop hours move the demo deadline at the next start and turning it off clears it`() = runBlocking {
        demo { session ->
            withTimeout(10_000) {
                val builds = WorkspaceBuilds(origin, send = session::request)
                suspend fun rows() = decodeWorkspacePage(session.get(WorkspaceRequests(origin).page("owner:me", 0))).rows
                val row = rows().first { it.build.status == BuildStatus.Running && it.build.deadline != null }
                suspend fun current() = rows().first { it.id == row.id }
                assertTrue(builds.templateSchedule(row).autostart)
                builds.setAutostart(row.id, "CRON_TZ=UTC 30 09 * * 1-5")
                builds.setAutostop(row.id, 7_200_000)
                assertEquals("CRON_TZ=UTC 30 09 * * 1-5", current().autostartSchedule)
                assertEquals(row.build.deadline, current().build.deadline)
                builds.run(current(), WorkspaceAction.Restart) {}
                val restarted = current()
                assertEquals(restarted.build.created!!.plusSeconds(7_200), restarted.build.deadline)
                builds.setAutostop(row.id, null)
                assertNull(current().ttl)
                assertNull(current().build.deadline)
            }
        }
    }

    @Test fun `a chat created in the demo can be shared and unshared`() = runBlocking {
        demo { session ->
            val body = """{"content":[{"type":"text","text":"hello"}]}""".toRequestBody("application/json".toMediaType())
            val id = JSONObject(session.request(Request.Builder().url(origin.resolve("/api/v2/chats")!!).post(body).build())).getString("id")
            assertEquals(ChatAcl(), session.chatAcl(id))
            val member = session.shareDirectory(decodeProjects(session.get(projectsUrl(origin))).first().organization!!).members.last()
            session.changeAcl(id, ShareOption.User(member), read = true)
            assertEquals(listOf(member.id), session.chatAcl(id).users.map { it.id })
            session.changeAcl(id, ShareOption.User(member), read = false)
            assertEquals(ChatAcl(), session.chatAcl(id))
        }
    }

    @Test fun `inbox and preferences reset between demos and unhandled requests never escape`() = runBlocking {
        val inbox = InboxRequests(origin)
        val settings = PersonalSettingsRequests(origin)
        demo { session ->
            val page = inbox.page(session.get(inbox.list()))
            val row = page.items.first { it.unread }
            val read = inbox.update(session.request(inbox.mark(row.id)))
            assertFalse(read.item.unread)
            assertEquals(page.unread - 1, read.unread)
            session.request(inbox.markAll())
            assertEquals(0, inbox.page(session.get(inbox.list())).unread)
            session.request(settings.prompt("Test only"))
            assertEquals("Test only", parseUserPrompt(JSONObject(session.get(settings.userPrompt))))
            val unknown = runCatching { session.get(origin.resolve("/unsupported")!!) }.exceptionOrNull()
            assertEquals(404, (unknown as HttpFailure).status)
            val external = runCatching { session.get("https://example.com/".toHttpUrl()) }.exceptionOrNull()
            assertTrue(external is IllegalArgumentException)
        }
        demo { session ->
            assertTrue(inbox.page(session.get(inbox.list())).unread > 0)
            assertTrue(parseUserPrompt(JSONObject(session.get(settings.userPrompt))).isEmpty())
        }
    }

    @Test fun `demo personal model overrides put validates and persists`() = runBlocking {
        demo { session ->
            val org = "49e04d68-4a28-51fd-a09d-3f2bee09c587"
            val fast = "69544dba-808b-5b5e-81fe-f39c76697281"
            val requests = ModelOverridesRequests(origin)
            suspend fun row(context: String) = parsePersonalOverrides(
                session.get(requests.overrides(org)))[context]!!
            // The fixture starts on the default modes; a model save lands
            // with its effort.
            assertEquals(PersonalOverride("chat_default", "", null, false), row("root"))
            session.request(requests.update(org, "root",
                OverrideValues("model", fast, "high")))
            assertEquals(PersonalOverride("model", fast, "high", true), row("root"))
            // A default mode clears the model and the effort.
            session.request(requests.update(org, "general",
                OverrideValues("deployment_default", "", "")))
            assertEquals(PersonalOverride("deployment_default", "", null, true), row("general"))
            // The server's validations reject the same bodies it would refuse.
            assertThrows(HttpFailure::class.java) {
                runBlocking {
                    session.request(requests.update(org, "root",
                        OverrideValues("deployment_default", "", "")))
                }
            }
            assertThrows(HttpFailure::class.java) {
                runBlocking {
                    session.request(requests.update(org, "root",
                        OverrideValues("model", fast, "ultra")))
                }
            }
            assertThrows(HttpFailure::class.java) {
                runBlocking {
                    session.request(requests.update(org, "root",
                        OverrideValues("model", "69544dba-808b-5b5e-81fe-f39c76697200", "")))
                }
            }
            assertEquals("model", row("root").mode)
        }
    }

    @Test fun `earlier attachments come from the messages before the oldest loaded one`() = runBlocking {
        demo { session ->
            withTimeout(10_000) {
                val requests = ConversationRequests(origin, "3065dcac-e866-5873-882d-8d2f71d476f0")
                val earlier = EarlierAttachments { session.get(requests.attachments(it)) }
                earlier.load(41034)
                assertEquals(listOf("pipeline-notes.txt"), earlier.files?.map { it.file.name })
                earlier.load(41033)
                assertEquals(emptyList<ChatAttachment>(), earlier.files)
            }
        }
    }

    @Test fun `the demo creates a workspace from a template`() = runBlocking {
        demo { session ->
            val api = WorkspaceRequests(origin)
            val builds = WorkspaceBuilds(origin, send = session::request)
            suspend fun rows() = decodeWorkspacePage(session.get(api.page("owner:me", 0))).rows
            val before = rows()
            val source = before.first { it.name == "storefront-api" }
            val created = JSONObject(session.request(createWorkspace("my-api", source.activeVersion!!,
                mapOf("cpu" to "8", "memory" to "16"))))
            assertEquals("my-api", created.getString("name"))
            assertEquals("docker-go-v2", created.getString("template_name"))
            assertEquals("Go on Docker v2", created.getString("template_display_name"))
            val template = JSONObject(session.get(origin.resolve("/api/v2/templates/${created.getString("template_id")}")!!))
            assertFalse(template.getBoolean("deprecated"))
            assertNotEquals(source.id, created.getString("id"))
            val build = created.getJSONObject("latest_build")
            assertEquals("running", build.getString("status"))
            assertEquals(1, build.getInt("build_number"))
            val agents = build.getJSONArray("resources").getJSONObject(0).getJSONArray("agents")
            assertTrue(agents.length() > 0)
            val oldIds = source.agents.map { it.id }
            assertTrue(List(agents.length()) { agents.getJSONObject(it).getString("id") }.none { it in oldIds })
            assertEquals(before.size + 1, rows().size)
            val values = builds.parameters(build.getString("id"))
            assertEquals("8", values["cpu"])
            assertEquals("16", values["memory"])
            assertTrue(builds.logs(build.getString("id")).isNotEmpty())
            assertEquals(source, rows().first { it.id == source.id })
        }
    }

    @Test fun `the copy is the sample as it began`() = runBlocking {
        demo { session ->
            val api = WorkspaceRequests(origin)
            suspend fun rows() = decodeWorkspacePage(session.get(api.page("owner:me", 0))).rows
            val source = rows().first { it.name == "storefront-api" }
            session.request(BuildRequests(origin).stop(source))
            val created = JSONObject(session.request(createWorkspace("my-copy", source.activeVersion!!)))
            val agents = created.getJSONObject("latest_build").getJSONArray("resources").getJSONObject(0)
                .getJSONArray("agents")
            assertTrue(agents.length() > 0)
            assertNotEquals(source.agents.single().id, agents.getJSONObject(0).getString("id"))
        }
    }

    @Test fun `a taken name and wrong values create nothing`() = runBlocking {
        demo { session ->
            val api = WorkspaceRequests(origin)
            suspend fun rows() = decodeWorkspacePage(session.get(api.page("owner:me", 0))).rows
            val before = rows()
            val version = before.first { it.name == "storefront-api" }.activeVersion!!
            val taken = runCatching { session.request(createWorkspace("STOREFRONT-API", version)) }.exceptionOrNull()
            assertEquals(409, (taken as HttpFailure).status)
            assertEquals("Workspace \"STOREFRONT-API\" already exists.", taken.apiMessage)
            assertEquals("This value is already in use and should be unique.", taken.fields["name"])
            val wrong = runCatching {
                session.request(createWorkspace("wrong-values", version, mapOf("cpu" to "99")))
            }.exceptionOrNull()
            assertEquals(400, (wrong as HttpFailure).status)
            assertEquals(before.map { it.id }, rows().map { it.id })
        }
    }

    @Test fun `only docker-go has presets`() = runBlocking {
        demo { session ->
            val go = "f9c3f99b-ce38-563e-bc0c-2d57bea36daa"
            val node = "cc86e8c5-ecc0-5243-8824-4e975a9456ce"
            suspend fun presets(version: String) = JSONArray(session.get(
                origin.resolve("/api/v2/templateversions/$version/presets")!!))
            val rows = presets(go)
            assertEquals(2, rows.length())
            assertEquals(1, List(rows.length()) { rows.getJSONObject(it) }.count { it.getBoolean("Default") })
            assertEquals("de300000-0000-4000-8000-000000000001", rows.getJSONObject(0).getString("ID"))
            assertEquals("4", rows.getJSONObject(0).getJSONArray("Parameters").getJSONObject(0).getString("Value"))
            assertEquals(0, presets(node).length())
            for (version in listOf(go, node)) {
                val auth = JSONArray(session.get(origin.resolve("/api/v2/templateversions/$version/external-auth")!!))
                assertEquals(0, auth.length())
            }
            val unknown = runCatching { session.get(origin.resolve(
                "/api/v2/templateversions/00000000-0000-0000-0000-000000000000/presets")!!) }.exceptionOrNull()
            assertEquals(404, (unknown as HttpFailure).status)
        }
    }
}
