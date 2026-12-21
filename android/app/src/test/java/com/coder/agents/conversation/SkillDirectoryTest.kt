package com.coder.agents.conversation

import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import java.util.concurrent.ConcurrentLinkedQueue
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SkillDirectoryTest {
    private val origin = "https://coder.example.com".toHttpUrl()
    private val requests = ConcurrentLinkedQueue<String>()
    private val scope = SkillScope("org1", "proj1")
    private val orgPath = "/api/experimental/organizations/org1"
    private val personalPath = "/api/experimental/users/me/skills"
    private val preferencesPath = "$orgPath/members/me/skill-preferences"
    private val membershipPath = "/api/experimental/chats/projects"
    private val projectPath = "$orgPath/chats/projects/proj1/skills"
    private val organizationPath = "$orgPath/skills"

    @Volatile private var membership = """[{"id":"proj1","name":"Team","organization_id":"org1"}]"""
    @Volatile private var project = """[{"name":"review","enabled":true,"id":"r1","action":true}]"""
    @Volatile private var projectStatus = 200

    private fun directory(): SkillDirectory {
        val oauth = OAuth(OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val path = request.url.encodedPath
            requests.add(path)
            val body = when (path) {
                personalPath -> """[{"name":"deploy","enabled":true,"id":"p1"}]"""
                organizationPath -> """[{"name":"build","enabled":true,"id":"o1"}]"""
                preferencesPath -> """{"members_can_disable_skills":false}"""
                membershipPath -> membership
                projectPath -> project
                else -> error("Unexpected request $path")
            }
            Response.Builder().request(request).code(if (path == projectPath) projectStatus else 200)
                .protocol(Protocol.HTTP_1_1).message("").body(body.toResponseBody()).build()
        }.build())
        val account = Account(origin, "client", origin, origin, "user", "tester", Tokens("auth", "refresh"))
        return SkillDirectory(Session(account, oauth) {})
    }

    @Test fun `fresh results are reused and a project refresh re-reads only membership and project skills`() = runBlocking {
        val directory = directory()
        val first = directory.load(scope)
        assertEquals(listOf(personalPath, preferencesPath, organizationPath, membershipPath, projectPath).sorted(),
            requests.sorted())
        requests.clear()
        assertEquals(first, directory.load(scope))
        assertTrue(requests.isEmpty())

        project = """[{"name":"ship","enabled":true,"id":"r2","action":true,"display_name":"Ship it"},
            {"name":"deploy","enabled":true,"id":"r3","action":false}]"""
        val second = directory.load(scope, refreshProject = true)
        assertEquals(listOf(membershipPath, projectPath).sorted(), requests.sorted())
        assertTrue(second.failed.isEmpty())
        val menu = second.menu(null)
        assertNull(menu.exact("/review"))
        assertNull(menu.exact("/deploy"))
        assertEquals(SkillSource.Personal, menu.exact("/personal/deploy")?.skill?.source)
        assertEquals(SkillSource.Organization, menu.exact("/build")?.skill?.source)
        assertEquals(SkillSource.Project, menu.exact("/project/deploy")?.skill?.source)
        assertEquals(listOf("/ship"), menu.projectActions.map { it.alias })
        assertEquals(second, directory.load(scope))
        assertEquals(2, requests.size)
    }

    @Test fun `settings invalidation refreshes personal skills and member choices before the cache expires`() = runBlocking {
        val directory = directory()
        val organization = scope.copy(project = null)
        directory.load(organization)
        requests.clear()
        directory.load(organization)
        assertTrue(requests.isEmpty())
        directory.invalidate()
        directory.load(organization)
        assertEquals(listOf(personalPath, organizationPath, preferencesPath).sorted(), requests.sorted())
    }

    @Test fun `lost project access erases cached actions without marking the source failed`() = runBlocking {
        val directory = directory()
        for (status in listOf(403, 404, 200)) {
            projectStatus = 200
            val before = directory.load(scope, refreshProject = true)
            assertEquals("/review", before.menu(null).projectActions.single().alias)
            projectStatus = status
            if (status == 200) membership = "[]"
            val result = directory.load(scope, refreshProject = true)
            assertTrue(result.failed.isEmpty())
            assertNull(result.menu(null).exact("/review"))
            assertTrue(result.menu(null).commands.isNotEmpty())
        }
    }

    @Test fun `transient project failure hides built ins and the next normal load retries`() = runBlocking {
        val directory = directory()
        directory.load(scope)
        projectStatus = 503
        val failed = directory.load(scope, refreshProject = true)
        assertEquals(setOf(SkillSource.Project), failed.failed)
        val menu = failed.menu(null)
        assertTrue(menu.commands.isEmpty())
        assertTrue(menu.projectActions.isEmpty())
        assertNull(menu.exact("/deploy"))
        assertEquals("deploy", menu.exact("/personal/deploy")?.skill?.name)

        projectStatus = 200
        val retried = directory.load(scope)
        assertEquals(3, requests.count { it == projectPath })
        assertTrue(retried.failed.isEmpty())
        assertEquals("/review", retried.menu(null).projectActions.single().alias)
    }
}
