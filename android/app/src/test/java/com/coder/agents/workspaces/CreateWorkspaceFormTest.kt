package com.coder.agents.workspaces

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SlowAnswer
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class CreateWorkspaceFormTest {
    private val dispatcher = StandardTestDispatcher()
    private val contract = JSONObject(javaClass.getResourceAsStream("/contracts/create-workspace.json")!!.reader().readText())
    private fun cases(key: String): List<JSONObject> {
        val rows = contract.getJSONArray(key)
        return List(rows.length()) { rows.getJSONObject(it) }
    }

    private fun templateJson(version: String) = JSONObject("""{
        "id":"t","name":"linux","display_name":"Linux","description":"Linux workspace",
        "icon":"/icon.svg","organization_id":"o","organization_name":"org",
        "active_version_id":"$version","active_user_count":4,"deprecated":false,
        "use_classic_parameter_flow":false}""")
    private var listed = templateJson("v1")
    private var fetched = listed
    private val workspace = JSONObject("""{"id":"w","name":"dev","owner_id":"u","owner_name":"user",
        "template_id":"t","template_name":"Linux","latest_build":{"id":"b","workspace_id":"w",
        "status":"stopped","transition":"start","template_version_id":"v1","job":{"status":"succeeded"}}}""")
    private var parameterNames = listOf("region", "size")
    private var parameterDefaults = mapOf("region" to "us", "size" to "small")
    private var presets = "[]"
    private var signIns = "[]"
    private var signInAnswers = mutableListOf<String>()
    private var evaluate: suspend (JSONObject) -> String = { inputs -> echo(inputs) }
    private var createFailure: Exception? = null
    private var createGate: CompletableDeferred<Unit>? = null
    private val requests = mutableListOf<Pair<String, String>>()
    private var createRequest: Request? = null
    private var refreshes = 0

    private fun echo(inputs: JSONObject): String {
        val rows = JSONArray()
        for (name in parameterNames) {
            val value = inputs.optString(name, parameterDefaults[name].orEmpty())
            rows.put(JSONObject()
                .put("name", name).put("display_name", name)
                .put("form_type", if (name == "tags") "tag-select" else "dropdown")
                .put("type", if (name == "tags") "list(string)" else "string")
                .put("mutable", true)
                .put("value", JSONObject().put("value", value).put("valid", true)))
        }
        return JSONObject().put("parameters", rows).toString()
    }

    private val creation = WorkspaceCreation("https://coder.example.com".toHttpUrl(), "u", dispatcher) { request ->
        val path = request.url.encodedPath
        val body = request.body?.let { Buffer().also { request.body!!.writeTo(it) }.readUtf8() }.orEmpty()
        requests.add(path to body)
        when (path) {
            "/api/v2/templates/t" -> fetched.toString()
            "/api/v2/templateversions/v1/presets", "/api/v2/templateversions/v2/presets" -> presets
            "/api/v2/templateversions/v1/external-auth", "/api/v2/templateversions/v2/external-auth" ->
                if (signInAnswers.isEmpty()) signIns else signInAnswers.removeAt(0)
            "/api/v2/templateversions/v1/dynamic-parameters/evaluate",
            "/api/v2/templateversions/v2/dynamic-parameters/evaluate" -> evaluate(JSONObject(body).getJSONObject("inputs"))
            "/api/v2/users/u/workspaces" -> {
                createRequest = request
                createGate?.await()
                createFailure?.let { throw it }
                workspace.toString()
            }
            else -> error(path)
        }
    }

    private fun TestScope.openForm(): CreateWorkspaceForm {
        val form = CreateWorkspaceForm(decodeTemplate(listed), creation, this) { refreshes++ }
        form.load()
        advanceUntilIdle()
        assertNull(form.failure)
        return form
    }

    private fun signInRow(id: String, done: Boolean, optional: Boolean = false) = JSONObject()
        .put("id", id).put("display_name", id).put("authenticate_url", "https://example.com/auth/$id")
        .put("authenticated", done).put("optional", optional)

    private fun signIns(vararg rows: JSONObject): String {
        val array = JSONArray()
        rows.forEach { array.put(it) }
        return array.toString()
    }

    private fun jsonMap(row: JSONObject): Map<String, String> =
        row.keys().asSequence().associateWith { row.getString(it) }

    private fun strings(rows: JSONArray): List<String> = List(rows.length()) { rows.getString(it) }

    private fun richValues(body: JSONObject): Map<String, String> {
        val result = linkedMapOf<String, String>()
        val rows = body.getJSONArray("rich_parameter_values")
        for (index in 0 until rows.length()) {
            val row = rows.getJSONObject(index)
            result[row.getString("name")] = row.getString("value")
        }
        return result
    }

    private fun lastCreate() = JSONObject(requests.last { it.first == "/api/v2/users/u/workspaces" }.second)

    @Test fun `names follow the shared cases`() {
        for (case in cases("names")) {
            val expected = when {
                case.isNull("error") -> null
                case.getString("error") == "tooLong" -> NameProblem.TooLong
                else -> NameProblem.Characters
            }
            assertEquals(case.getString("name"), expected, nameProblem(case.getString("name")))
        }
        assertNull(nameProblem(""))
    }

    @Test fun `forms follow the shared cases`() = runTest(dispatcher) {
        for (case in cases("forms")) {
            val defaults = case.getJSONObject("parameters")
            parameterNames = defaults.keys().asSequence().toList().sorted()
            parameterDefaults = parameterNames.associateWith { defaults.getString(it) }
            presets = case.getJSONArray("presets").toString()
            signIns = "[]"
            signInAnswers.clear()
            evaluate = { inputs -> echo(inputs) }
            createFailure = null
            createGate = null
            requests.clear()
            refreshes = 0
            val form = openForm()
            var lastPreset: String? = null
            val steps = case.getJSONArray("steps")
            for (index in 0 until steps.length()) {
                val step = steps.getJSONObject(index)
                when (step.getString("event")) {
                    "edit" -> form.set(step.getString("parameter"), step.getString("value"))
                    "preset" -> form.choosePreset(if (step.isNull("id")) null else step.getString("id"))
                    else -> Unit
                }
                advanceUntilIdle()
                assertEquals(case.getString("name"), jsonMap(step.getJSONObject("evaluates")), form.inputs)
                assertEquals(case.getString("name"), strings(step.getJSONArray("shows")), form.rows.map { it.name })
                val expectedPreset = if (step.isNull("preset")) null else step.getString("preset")
                assertEquals(case.getString("name"), expectedPreset, form.presetId)
                lastPreset = expectedPreset
            }
            form.name = "blue-fox-7"
            val job = form.submit()
            assertNotNull(job)
            advanceUntilIdle()
            job!!.join()
            val body = lastCreate()
            assertSame(SlowAnswer, createRequest?.tag(SlowAnswer::class.java))
            assertEquals(case.getString("name"), jsonMap(case.getJSONObject("creates")), richValues(body))
            if (lastPreset == null) assertFalse(body.has("template_version_preset_id"))
            else assertEquals(lastPreset, body.getString("template_version_preset_id"))
        }
    }

    @Test fun `the form uses the version that is active now`() = runTest(dispatcher) {
        listed = templateJson("v1")
        fetched = templateJson("v2")
        presets = "[]"
        signIns = "[]"
        val form = openForm()
        assertEquals("v2", form.template.activeVersion)
        form.set("region", "eu")
        advanceUntilIdle()
        form.name = "dev"
        val job = form.submit()
        assertNotNull(job)
        advanceUntilIdle()
        job!!.join()
        assertTrue(requests.filter { "templateversions" in it.first }.all { "/v2/" in it.first })
        assertTrue(requests.none { "/v1/" in it.first })
        assertEquals("v2", lastCreate().getString("template_version_id"))
    }

    @Test fun `a required sign-in holds the submit until it is done`() = runTest(dispatcher) {
        val initial = signIns(signInRow("github", false), signInRow("gitlab", false, optional = true))
        signInAnswers = mutableListOf(initial, initial,
            signIns(signInRow("github", true), signInRow("gitlab", false, optional = true)))
        val form = openForm()
        form.name = "dev"
        assertFalse(form.canSubmit)
        form.awaitSignIn("github")
        advanceTimeBy(1_000)
        runCurrent()
        assertEquals(SignInWait.Waiting, form.waits["github"])
        assertFalse(form.canSubmit)
        advanceTimeBy(1_000)
        runCurrent()
        assertTrue(form.canSubmit)
        assertTrue(form.waits.isEmpty())
    }

    @Test fun `an unanswered sign-in is given up after a minute`() = runTest(dispatcher) {
        signIns = signIns(signInRow("github", false))
        val form = openForm()
        form.name = "dev"
        val before = requests.count { it.first.endsWith("/external-auth") }
        form.awaitSignIn("github")
        advanceTimeBy(60_000)
        advanceUntilIdle()
        assertEquals(SignInWait.Abandoned, form.waits["github"])
        assertEquals(60, requests.count { it.first.endsWith("/external-auth") } - before)
    }

    @Test fun `a tag still being typed is evaluated before the request`() = runTest(dispatcher) {
        parameterNames = listOf("tags")
        parameterDefaults = mapOf("tags" to "[]")
        presets = "[]"
        signIns = "[]"
        val form = openForm()
        form.name = "dev"
        form.draft("tags", "a")
        val job = form.submit()
        assertNotNull(job)
        advanceUntilIdle()
        job!!.join()
        val evaluation = requests.indexOfLast { it.first.endsWith("/evaluate") }
        val create = requests.indexOfLast { it.first == "/api/v2/users/u/workspaces" }
        assertTrue(evaluation < create)
        assertEquals("""["a"]""", JSONObject(requests[evaluation].second).getJSONObject("inputs").getString("tags"))
        assertEquals(mapOf("tags" to """["a"]"""), richValues(lastCreate()))

        requests.clear()
        evaluate = { inputs ->
            val answer = JSONObject(echo(inputs))
            if (inputs.optString("tags") == """["a"]""") {
                answer.getJSONArray("parameters").getJSONObject(0).put("diagnostics", JSONArray().put(JSONObject()
                    .put("severity", "error").put("summary", "Bad tags").put("detail", "Try another tag")))
            }
            answer.toString()
        }
        val failed = openForm()
        failed.name = "dev"
        failed.draft("tags", "a")
        val failedJob = failed.submit()
        assertNotNull(failedJob)
        advanceUntilIdle()
        failedJob!!.join()
        assertFalse(failed.submitting)
        assertNull(failed.created)
        assertTrue(requests.none { it.first == "/api/v2/users/u/workspaces" })
    }

    @Test fun `a lost answer refreshes the list and a refusal does not`() = runTest(dispatcher) {
        // Avoid coroutine recovery copying this exception across withContext.
        val lost = object : IOException() {}
        createFailure = lost
        val form = openForm()
        form.name = "dev"
        val job = form.submit()
        assertNotNull(job)
        advanceUntilIdle()
        job!!.join()
        assertSame(lost, form.submitFailure)
        assertEquals(1, refreshes)

        createFailure = HttpFailure(409)
        form.name = "taken"
        val refused = form.submit()
        assertNotNull(refused)
        advanceUntilIdle()
        refused!!.join()
        assertTrue(form.submitFailure is HttpFailure)
        assertEquals(1, refreshes)
    }

    @Test fun `a refused name shows and clears with the next edit`() = runTest(dispatcher) {
        createFailure = HttpFailure(409, "taken")
        val form = openForm()
        form.name = "taken"
        val job = form.submit()
        assertNotNull(job)
        advanceUntilIdle()
        job!!.join()
        assertTrue(form.submitFailure is HttpFailure)
        assertEquals(409, (form.submitFailure as HttpFailure).status)
        assertEquals("taken", (form.submitFailure as HttpFailure).apiMessage)
        assertNull(form.created)
        form.name = "b"
        assertNull(form.submitFailure)
    }

    @Test fun `closing the form lets the request finish`() = runTest(dispatcher) {
        val gate = CompletableDeferred<Unit>()
        createGate = gate
        val form = openForm()
        form.name = "dev"
        val job = form.submit()
        assertNotNull(job)
        advanceUntilIdle()
        assertTrue(requests.any { it.first == "/api/v2/users/u/workspaces" })
        form.close()
        gate.complete(Unit)
        advanceUntilIdle()
        job!!.join()
        assertNotNull(form.created)
        assertEquals(1, refreshes)
        assertFalse(form.submitting)
    }
}
