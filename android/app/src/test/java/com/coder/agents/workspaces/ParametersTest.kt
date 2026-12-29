package com.coder.agents.workspaces

import com.coder.agents.auth.HttpFailure
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ParametersTest {
    private val dispatcher = StandardTestDispatcher()
    private val requests = mutableListOf<Pair<String, String>>()
    private var workspace = JSONObject("""{"id":"w","name":"dev","owner_id":"u","owner_name":"user","template_id":"t",
        "template_name":"Linux","template_active_version_id":"v2","outdated":true,"latest_build":{"id":"b","transition":"stop",
        "status":"stopped","job":{"status":"succeeded"},"template_version_id":"v1","workspace_id":"w"}}""")
    private var access = """{"update":true,"start":true,"stop":true}"""
    private var built = """[{"name":"cpu","value":"4"},{"name":"region","value":"gone"},{"name":"cache","value":"true"}]"""
    private var evaluate: suspend (JSONObject) -> String = ::echo
    private var start: suspend () -> String = { "{}" }
    private var stopped = "succeeded"

    private fun parameter(name: String, value: String, form: String = "input", type: String = "string", extra: String = "") =
        """{"name":"$name","type":"$type","form_type":"$form","mutable":true,"value":{"value":${JSONObject.quote(value)},"valid":true}$extra}"""

    // Answers each input as the server does: the value given, else the default.
    @Suppress("RedundantSuspendModifier")
    private suspend fun echo(inputs: JSONObject): String {
        fun value(name: String, default: String) = inputs.optString(name, default)
        return """{"id":0,"parameters":[
            ${parameter("region", value("region", "us"), "dropdown", extra = ""","order":2,"options":[{"name":"US","value":{"value":"us","valid":true}}]""")},
            ${parameter("cpu", value("cpu", "2"), type = "number", extra = ""","order":1,"validations":[{"validation_min":1,"validation_max":8}]""")},
            ${parameter("cache", "false", "switch", "bool", ""","order":3,"ephemeral":true""")},
            ${parameter("memory", if (value("cpu", "2") == "8") "32" else "16", extra = ""","order":4""")},
            ${parameter("tags", value("tags", "[]"), "tag-select", "list(string)", ""","order":5""")},
            {"name":"image","type":"string","form_type":"input","mutable":false,"value":{"value":"base","valid":true},"order":6}]}"""
    }

    private val builds = WorkspaceBuilds("https://coder.example.com".toHttpUrl(), dispatcher) { request ->
        val path = request.url.encodedPath.removePrefix("/api/v2/")
        val body = request.body?.let { body -> Buffer().also(body::writeTo).readUtf8() }.orEmpty()
        requests.add(path to body)
        when (path) {
            "authcheck" -> access
            "workspaces/w" -> workspace.toString()
            "workspacebuilds/b/parameters" -> built
            "templateversions/v2" -> """{"id":"v2","name":"v12"}"""
            "templateversions/v1/dynamic-parameters/evaluate", "templateversions/v2/dynamic-parameters/evaluate" ->
                evaluate(JSONObject(body).getJSONObject("inputs"))
            "workspaces/w/builds" -> if (JSONObject(body).getString("transition") == "stop") {
                workspace.getJSONObject("latest_build").put("id", "s").put("transition", "stop").put("status", "stopped")
                    .put("job", JSONObject().put("status", stopped))
                """{"id":"s","workspace_id":"w","transition":"stop"}"""
            } else start()
            else -> error(path)
        }
    }

    private fun CoroutineScope.controller() = WorkspaceController("u", builds, this) { WorkspaceFeed { WorkspacePage(emptyList(), 0) } }

    private suspend fun until(check: () -> Boolean) = withTimeout(5_000) { while (!check()) delay(5) }

    private suspend fun WorkspaceController.opened(version: String? = null): ParametersForm {
        openParameters(decodeWorkspace(workspace), version)
        val form = form!!
        until { form.loaded || form.failure != null }
        return form
    }

    private fun evaluations() = requests.filter { it.first.endsWith("/evaluate") }.map { JSONObject(it.second).getJSONObject("inputs") }

    @Test fun `parameters decode with their control bounds and server order`() {
        val answer = decodeParametersAnswer(JSONObject("""{"diagnostics":[{"severity":"warning","summary":"Heads up","detail":""}],"parameters":[
            {"name":"b","form_type":"slider","type":"number","order":2,"mutable":true,"value":{"value":"","valid":false},
             "validations":[{"validation_min":null,"validation_regex":null},{"validation_min":2,"validation_max":9}]},
            {"name":"a","display_name":"First","form_type":"input","type":"string","order":1,"mutable":true,"required":true,
             "styling":{"mask_input":true,"disabled":true,"placeholder":"type"},"value":{"value":" x ","valid":true},
             "diagnostics":[{"severity":"error","summary":"Missing","detail":"d","extra":{"code":"required"}}]},
            {"name":"c","form_type":"hologram","type":"string","order":3,"value":{"value":"v","valid":true}}]}"""))
        assertEquals(listOf(ParameterDiagnostic(false, "Heads up", "")), answer.diagnostics)
        val (first, slider, unknown) = answer.parameters
        assertEquals(FormParameter("a", "First", ParameterControl.Text, value = " x ", placeholder = "type", masked = true, disabled = true,
            required = true, order = 1, diagnostics = listOf(ParameterDiagnostic(true, "Missing", "d", "required"))), first)
        assertTrue(first.missing && first.problems.isEmpty() && !first.editable)
        assertEquals(listOf(ParameterControl.Slider, 2, 9, ""), listOf(slider.control, slider.min, slider.max, slider.value))
        assertEquals(ParameterControl.ReadOnly, unknown.control)
        assertFalse(unknown.mutable)
    }

    @Test fun `each form type keeps the web's value format`() {
        assertEquals("""["a/b","c \"d\""]""", stringListValue(listOf("a/b", "c \"d\"")))
        assertEquals(listOf("a/b"), stringList("""["a/b"]"""))
        assertNull(stringList("plain"))
        assertNull(stringList("[1]"))
        val options = listOf(ParameterOption("VS Code", "", "vscode"), ParameterOption("Zed", "", "zed"))
        val many = FormParameter("ides", "IDEs", ParameterControl.MultiSelect, "list(string)", options = options)
        assertEquals("Zed, vim", many.display("""["zed","vim"]"""))
        assertTrue(many.accepts("""["vim","zed"]"""))
        assertFalse(many.accepts("""["vim"]"""))
        val number = FormParameter("n", "n", ParameterControl.Number, "number", min = 1, max = 8)
        assertEquals(listOf(true, false, false, true), listOf("8", "9", "", "abc").map(number::passes))
    }

    @Test fun `the form starts from the build's values where they still apply`() = runTest(dispatcher) {
        val form = controller().opened("v2")
        assertEquals("v12", form.versionName)
        assertEquals(listOf("cpu", "region", "cache", "memory", "tags", "image"), form.parameters.map { it.name })
        // An unknown option and a one-time value start from the evaluation.
        assertEquals(mapOf("cpu" to "4", "region" to "gone", "cache" to "false", "memory" to "16", "tags" to "[]", "image" to "base"), form.values)
        assertEquals("templateversions/v2/dynamic-parameters/evaluate", requests.last { "evaluate" in it.first }.first)
        assertFalse(form.edited)
        assertTrue(form.canSubmit)
    }

    @Test fun `a user held to the active version edits it whatever was asked for`() = runTest(dispatcher) {
        workspace.put("template_require_active_version", true)
        assertEquals("v2", controller().opened("v1").version)
        access = """{"update":true,"start":true,"stop":true,"deleteFailedWorkspace":true}"""
        assertEquals("v1", controller().opened("v1").version)
    }

    @Test fun `without update permission nothing changes`() = runTest(dispatcher) {
        access = "{}"
        val controller = controller()
        val form = controller.opened()
        form.set("cpu", "8")
        assertEquals("4", form.value("cpu"))
        assertNull(controller.submitParameters(form, restart = false))
    }

    @Test fun `only the newest edit is evaluated and dependent values follow`() = runTest(dispatcher) {
        val form = controller().opened()
        val before = evaluations().size
        form.set("cpu", "6")
        form.set("cpu", "8")
        assertFalse(form.canSubmit)
        until { form.canSubmit }
        assertEquals(listOf("8"), evaluations().drop(before).map { it.getString("cpu") })
        assertEquals("32", form.value("memory"))
        assertTrue(form.edited)
    }

    @Test fun `a late answer never replaces a newer edit`() = runTest(dispatcher) {
        val form = controller().opened()
        val gate = CompletableDeferred<Unit>()
        evaluate = { inputs -> if (inputs.getString("tags") == """["one"]""") gate.await(); echo(inputs) }
        val before = evaluations().size
        form.draft("tags", "one,")
        until { evaluations().size == before + 1 }
        form.draft("tags", "two,")
        until { form.canSubmit }
        gate.complete(Unit)
        delay(50)
        assertEquals("""["one","two"]""", form.value("tags"))
        assertEquals("""["one","two"]""", form.parameters.first { it.name == "tags" }.value)
    }

    @Test fun `a failed evaluation holds the submit until the next edit succeeds`() = runTest(dispatcher) {
        val form = controller().opened()
        evaluate = { throw IOException() }
        form.toggle("tags", "a")
        until { form.evaluationFailure != null }
        assertFalse(form.canSubmit)
        evaluate = ::echo
        form.toggle("tags", "b")
        until { form.canSubmit }
        assertNull(form.evaluationFailure)
    }

    @Test fun `errors and failed validations hold the submit and an immutable one blocks it`() = runTest(dispatcher) {
        val form = controller().opened()
        form.set("cpu", "9")
        until { form.parameters.first { it.name == "cpu" }.value == "9" }
        assertFalse(form.canSubmit)
        evaluate = { """{"parameters":[{"name":"image","form_type":"input","mutable":false,"value":{"value":"base","valid":true},
            "diagnostics":[{"severity":"error","summary":"No"}]}]}""" }
        val blocked = controller().opened()
        assertTrue(blocked.blocked)
        assertFalse(blocked.canSubmit)
    }

    @Test fun `a string diagnostic error cannot be submitted`() = runTest(dispatcher) {
        evaluate = { inputs ->
            val answer = JSONObject(echo(inputs))
            val memory = answer.getJSONArray("parameters").getJSONObject(3)
            memory.put("diagnostics", org.json.JSONArray().put(
                JSONObject().put("severity", "error").put("summary", "Bad pattern")))
            answer.toString()
        }
        val controller = controller()
        val form = controller.opened()
        assertEquals("Bad pattern", form.parameters.first { it.name == "memory" }.problems.single().summary)
        assertFalse(form.canSubmit)
        assertNull(controller.submitParameters(form, restart = false))
    }

    @Test fun `tags split at commas without blanks or repeats`() = runTest(dispatcher) {
        val form = controller().opened()
        form.draft("tags", "a, a,,b,c")
        assertEquals(listOf("a", "b"), form.list("tags"))
        assertEquals("c", form.drafts["tags"])
        form.commitDraft("tags")
        assertEquals(listOf("a", "b", "c"), form.list("tags"))
        form.toggle("tags", "b")
        assertEquals("""["a","c"]""", form.value("tags"))
    }

    @Test fun `a start sends the mutable values and closes the form`() = runTest(dispatcher) {
        val controller = controller()
        val form = controller.opened("v2")
        form.draft("tags", "typing")
        controller.submitParameters(form, restart = false)!!.join()
        assertNull(controller.form)
        val body = JSONObject(requests.last { it.first == "workspaces/w/builds" }.second)
        assertEquals("start", body.getString("transition"))
        assertEquals("v2", body.getString("template_version_id"))
        assertEquals("dashboard", body.getString("reason"))
        assertEquals(mapOf("cpu" to "4", "region" to "gone", "cache" to "false", "memory" to "16", "tags" to """["typing"]"""),
            decodeBuildParameters(body.getJSONArray("rich_parameter_values").toString()))
    }

    private fun transitions() = requests.filter { it.first == "workspaces/w/builds" }.map { JSONObject(it.second).getString("transition") }

    @Test fun `a restart stops first and a canceled stop starts nothing`() = runTest(dispatcher) {
        workspace.getJSONObject("latest_build").put("transition", "start").put("status", "running")
        stopped = "canceled"
        val controller = controller()
        controller.submitParameters(controller.opened(), restart = true)!!.join()
        assertEquals(listOf("stop"), transitions())
        assertNull(controller.form)
    }

    @Test fun `a tag still being typed is evaluated before anything stops`() = runTest(dispatcher) {
        workspace.getJSONObject("latest_build").put("transition", "start").put("status", "running")
        val controller = controller()
        val form = controller.opened()
        form.draft("tags", "bad")
        evaluate = { inputs -> echo(inputs).replaceFirst(""""form_type":"tag-select"""",
            """"form_type":"tag-select","diagnostics":[{"severity":"error","summary":"No"}]""") }
        controller.submitParameters(form, restart = true)!!.join()
        assertTrue(transitions().isEmpty())
        assertSame(form, controller.form)
        assertNull(form.submitting)
        assertEquals(listOf("No"), form.parameters.first { it.name == "tags" }.problems.map { it.summary })
    }

    @Test fun `a refused start stays on the form and says the workspace is stopped`() = runTest(dispatcher) {
        workspace.getJSONObject("latest_build").put("transition", "start").put("status", "running")
        start = { throw HttpFailure(400, "Unable to validate parameters") }
        val controller = controller()
        val form = controller.opened()
        controller.submitParameters(form, restart = true)!!.join()
        assertEquals(listOf("stop", "start"), transitions())
        assertSame(form, controller.form)
        assertTrue(form.leftStopped)
        assertNull(form.submitting)
        assertEquals("Unable to validate parameters", (form.submitFailure as HttpFailure).apiMessage)
        assertNull(controller.failure)
    }

    @Test fun `closing the form lets the build finish and reports its failure`() = runTest(dispatcher) {
        val gate = CompletableDeferred<Unit>()
        start = { gate.await(); throw HttpFailure(500) }
        val controller = controller()
        val job = controller.submitParameters(controller.opened(), restart = false)!!
        until { transitions().isNotEmpty() }
        controller.closeParameters()
        gate.complete(Unit)
        job.join()
        assertEquals(500, (controller.failure!!.error as HttpFailure).status)
    }

    @Test fun `cancelling the controller closes the form`() = runTest(dispatcher) {
        val controller = controller()
        controller.opened()
        controller.cancel()
        assertNull(controller.form)
    }
}
