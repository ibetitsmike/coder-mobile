package com.coder.agents.workspaces

import com.coder.agents.R
import java.io.File
import java.time.Instant
import javax.xml.parsers.DocumentBuilderFactory
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.w3c.dom.Element

class DeadlineChangeTest {
    private val strings = listOf("deadline", "workspace_notices").flatMap { file ->
        val found = DocumentBuilderFactory.newInstance().newDocumentBuilder()
            .parse(File("src/main/res/values/$file.xml")).getElementsByTagName("string")
        List(found.length) { (found.item(it) as Element).let { row -> row.getAttribute("name") to row.textContent } }
    }.toMap()
    private val format = NoticeFormat { id, args ->
        strings.getValue(R.string::class.java.fields.first { it.getInt(null) == id }.name).format(*args)
    }

    @Test fun `the text follows the contract`() {
        val contract = JSONObject(javaClass.getResourceAsStream("/contracts/deadline-change.json")!!.reader().readText())
        val now = Instant.parse(contract.getString("now"))
        val cases = contract.getJSONArray("cases")
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            assertEquals(case.getString("name"), case.opt("text") as? String, deadlineMessage(
                decodeDeadlineChange(case.getJSONObject("change")), contract.getString("template"),
                case.getBoolean("required_stop"), now, format))
        }
    }

    @Test fun `an older server has no reason and a moved stop time drops the old one`() {
        val build = JSONObject("""{"id":"b","workspace_id":"w","status":"running","transition":"start"}""")
        assertNull(decodeWorkspaceBuild(build, "w").deadlineChange)
        build.put("deadline_change", JSONObject("""{"reason":"activity","changed_at":"2025-07-15T14:28:00Z","changed_by":null,"sources":[]}"""))
        val row = Workspace("w", "dev", "u", "user", "t", "Linux", decodeWorkspaceBuild(build, "w"))
        assertEquals("activity", row.build.deadlineChange!!.reason)
        assertNull(row.withDeadline(Instant.EPOCH).build.deadlineChange)
    }
}
