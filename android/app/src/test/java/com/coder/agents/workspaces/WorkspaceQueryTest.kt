package com.coder.agents.workspaces

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkspaceQueryTest {
    @Test fun `default scope is the signed in user's own workspaces`() {
        assertEquals("owner:me", WorkspaceQuery().value)
    }

    @Test fun `shared workspaces use the user token`() {
        assertEquals("user:me", WorkspaceQuery(shared = true).value)
        assertEquals("user:me outdated:true", WorkspaceQuery(shared = true, outdated = true).value)
    }

    @Test fun `no owner token means everyone`() {
        assertEquals("", WorkspaceQuery(owner = null).value)
        assertEquals("status:running", WorkspaceQuery(owner = null, status = "running").value)
    }

    @Test fun `each active filter writes its token once and off filters write nothing`() {
        assertEquals("owner:me status:stopped template:docker-go organization:acme outdated:true dormant:true",
            WorkspaceQuery(status = "stopped", template = "docker-go", organization = "acme",
                outdated = true, dormant = true).value)
        assertEquals("owner:me", WorkspaceQuery(status = null, outdated = false, dormant = false).value)
    }

    @Test fun `values with a space or a colon are quoted`() {
        assertEquals("owner:me template:\"Coder dev\"", WorkspaceQuery(template = "Coder dev").value)
        assertEquals("owner:me organization:\"a:b\"", WorkspaceQuery(organization = "a:b").value)
        assertEquals("owner:me template:docker-go", WorkspaceQuery(template = "docker-go").value)
    }

    @Test fun `search text stays verbatim and unquoted`() {
        assertEquals("""owner:me my:odd search""", WorkspaceQuery(search = " my:odd search ").value)
    }

    @Test fun `search text survives spaces and colons verbatim`() {
        assertEquals("""owner:me dev:alpha beta""", WorkspaceQuery(search = "dev:alpha beta").value)
    }

    @Test fun `outdated and dormant switch each other off`() {
        assertTrue(WorkspaceQuery().withOutdated(true).outdated)
        assertFalse(WorkspaceQuery(dormant = true).withOutdated(true).dormant)
        assertTrue(WorkspaceQuery().withDormant(true).dormant)
        assertFalse(WorkspaceQuery(outdated = true).withDormant(true).outdated)
        assertTrue(WorkspaceQuery(dormant = true).withOutdated(false).dormant)
        assertTrue(WorkspaceQuery(outdated = true).withDormant(false).outdated)
    }

    @Test fun `without status keeps the rest of the query`() {
        assertEquals("owner:me outdated:true", WorkspaceQuery(status = "running", outdated = true).withoutStatus().value)
        assertEquals("owner:me", WorkspaceQuery().withoutStatus().value)
    }
}
