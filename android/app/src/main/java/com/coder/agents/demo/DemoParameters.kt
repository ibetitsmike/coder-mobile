package com.coder.agents.demo

import com.coder.agents.auth.HttpFailure
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

// The demo templates' parameters. docker-node's v12 needs values that v11 lacks,
// so docs-site's update asks for them and data-pipeline's is blocked.
internal class DemoParameters(fixture: (String) -> String) {
    private val data = JSONObject(fixture("parameters"))
    private val versions = data.getJSONObject("versions")
    // The latest build's values, by workspace name.
    private val builds = data.getJSONObject("builds")

    fun values(workspace: String): JSONArray {
        val values = builds.optJSONObject(workspace) ?: JSONObject()
        return JSONArray(values.keys().asSequence().map { JSONObject().put("name", it).put("value", values.get(it)) }.toList())
    }

    fun forget(workspace: String) { builds.remove(workspace) }

    fun evaluate(version: String, inputs: JSONObject): JSONArray {
        val parameters = JSONArray(versions.optJSONArray(version)?.toString() ?: "[]")
        for (parameter in parameters.rows()) {
            val value = if (inputs.has(parameter.getString("name"))) inputs.getString(parameter.getString("name"))
                else parameter.getString("default")
            val problem = problem(parameter, value)
            parameter.put("value", JSONObject().put("value", value).put("valid", value.isNotEmpty()))
                .put("diagnostics", if (problem == null) JSONArray() else JSONArray().put(problem))
        }
        return parameters
    }

    // What a start builds with: the last build's values without one-time ones,
    // then the request's, except for immutable parameters that have a value.
    fun start(workspace: String, version: String, requested: JSONArray) {
        val inputs = resolve(workspace, version, requested)
        val parameters = evaluate(version, inputs).rows()
        val problems = problems(parameters)
        if (problems.isNotEmpty()) throw HttpFailure(400, "Unable to validate parameters", validations = problems.size, fields = problems)
        builds.put(workspace, JSONObject(parameters.associate { it.getString("name") to it.getJSONObject("value").getString("value") }))
    }

    fun mismatch(workspace: String, version: String) =
        problems(evaluate(version, resolve(workspace, version, JSONArray())).rows()).isNotEmpty()

    private fun resolve(workspace: String, version: String, requested: JSONArray): JSONObject {
        val inputs = JSONObject(builds.optJSONObject(workspace)?.toString() ?: "{}")
        val parameters = versions.optJSONArray(version)?.rows().orEmpty()
        parameters.filter { it.getBoolean("ephemeral") }.forEach { inputs.remove(it.getString("name")) }
        val fixed = parameters.filter { !it.getBoolean("mutable") }.map { it.getString("name") }.filter(inputs::has)
        for (value in requested.rows()) if (value.getString("name") !in fixed) inputs.put(value.getString("name"), value.getString("value"))
        return inputs
    }

    private fun problems(parameters: List<JSONObject>): Map<String, String> = parameters.mapNotNull { parameter ->
        parameter.getJSONArray("diagnostics").rows().firstOrNull()?.let {
            parameter.getString("name") to "${it.getString("summary")}; ${it.getString("detail")}"
        }
    }.toMap()

    private fun problem(parameter: JSONObject, value: String): JSONObject? {
        fun error(summary: String, detail: String) =
            JSONObject().put("severity", "error").put("summary", summary).put("detail", detail)
        val type = parameter.getString("type")
        val options = parameter.getJSONArray("options").rows().map { it.getJSONObject("value").getString("value") }
        if (parameter.getBoolean("required") && value.isEmpty()) {
            return error("Required parameter not provided", "parameter value is null").put("extra", JSONObject().put("code", "required"))
        }
        if (type == "number") {
            val number = value.toIntOrNull()
                ?: return error("Parameter value is not of type \"number\"", "value \"$value\" is not a number")
            val range = parameter.getJSONArray("validations").getJSONObject(0)
            val summary = "Invalid parameter value according to 'validation' block"
            if (number < range.getInt("validation_min")) return error(summary, "value $number is less than the minimum ${range.getInt("validation_min")}")
            if (number > range.getInt("validation_max")) return error(summary, "value $number is more than the maximum ${range.getInt("validation_max")}")
        }
        val chosen = if (type != "list(string)") listOf(value) else try {
            JSONArray(value).let { rows -> List(rows.length(), rows::getString) }
        } catch (_: JSONException) {
            return error("Parameter value is not of type \"list(string)\"", "value \"$value\" is not a list of strings")
        }
        val unknown = chosen.firstOrNull { options.isNotEmpty() && it !in options } ?: return null
        return error("Value must be a valid option", "the value \"$unknown\" must be defined as one of options")
    }
}
