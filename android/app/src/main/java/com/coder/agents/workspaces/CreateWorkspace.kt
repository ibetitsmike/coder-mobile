package com.coder.agents.workspaces

import com.coder.agents.auth.forSlowAnswer
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.validResourceId
import kotlin.random.Random
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject

internal data class CreatableTemplate(
    val id: String,
    val name: String,
    val title: String,
    val description: String,
    val icon: String?,
    val organization: String,
    val organizationName: String,
    val activeVersion: String,
    val developers: Int,
    val deprecated: Boolean,
    val classic: Boolean,
)

internal fun decodeTemplate(row: JSONObject): CreatableTemplate = CreatableTemplate(
    id = row.getString("id"), name = row.getString("name"),
    title = row.string("display_name") ?: row.getString("name"),
    description = row.string("description").orEmpty(), icon = row.string("icon"),
    organization = row.getString("organization_id"), organizationName = row.getString("organization_name"),
    activeVersion = row.getString("active_version_id"), developers = row.optInt("active_user_count"),
    deprecated = row.optBoolean("deprecated"), classic = row.optBoolean("use_classic_parameter_flow"),
)

internal data class WorkspacePreset(
    val id: String,
    val name: String,
    val description: String,
    val default: Boolean,
    val values: Map<String, String>,
)

internal fun decodePreset(row: JSONObject): WorkspacePreset = WorkspacePreset(
    id = row.getString("ID"), name = row.getString("Name"), description = row.string("Description").orEmpty(),
    default = row.optBoolean("Default"),
    values = row.optJSONArray("Parameters")?.let { rows ->
        List(rows.length()) { index ->
            rows.getJSONObject(index).let { it.getString("Name") to it.getString("Value") }
        }
    }?.toMap().orEmpty(),
)

internal data class TemplateSignIn(
    val id: String,
    val name: String,
    val icon: String?,
    val url: String,
    val done: Boolean,
    val optional: Boolean,
)

internal fun decodeSignIn(row: JSONObject): TemplateSignIn {
    val id = row.getString("id")
    return TemplateSignIn(id, row.string("display_name") ?: id, row.string("display_icon"),
        row.getString("authenticate_url"), row.optBoolean("authenticated"), row.optBoolean("optional"))
}

internal class WorkspaceCreation(
    private val origin: HttpUrl,
    private val userId: String,
    private val decoding: CoroutineDispatcher = Dispatchers.Default,
    private val send: suspend (Request) -> String,
) {
    private suspend fun get(url: HttpUrl) = send(Request.Builder().url(url).build())
    private suspend fun post(url: HttpUrl, data: JSONObject) = send(Request.Builder().url(url).post(data.jsonBody()).build())

    private fun api(resource: String, id: String): HttpUrl.Builder {
        require(validResourceId(id))
        return origin.resolve("/api/v2/$resource")!!.newBuilder().addPathSegment(id)
    }

    private fun versionUrl(version: String, vararg segments: String): HttpUrl =
        api("templateversions", version).addPathSegments(segments.joinToString("/")).build()

    suspend fun template(id: String): CreatableTemplate = withContext(decoding) {
        decodeTemplate(JSONObject(get(api("templates", id).build())))
    }

    suspend fun presets(version: String): List<WorkspacePreset> = withContext(decoding) {
        val body = get(versionUrl(version, "presets"))
        val rows = if (body.trim() == "null") JSONArray() else JSONArray(body)
        List(rows.length()) { decodePreset(rows.getJSONObject(it)) }
    }

    suspend fun signIns(version: String): List<TemplateSignIn> = withContext(decoding) {
        val url = versionUrl(version, "external-auth").newBuilder().addQueryParameter("user_id", userId).build()
        val rows = JSONArray(get(url))
        List(rows.length()) { decodeSignIn(rows.getJSONObject(it)) }
    }

    suspend fun evaluate(version: String, inputs: Map<String, String>): ParametersAnswer = withContext(decoding) {
        val data = JSONObject().put("id", 1).put("owner_id", userId).put("inputs", JSONObject(inputs))
        decodeParametersAnswer(JSONObject(post(versionUrl(version, "dynamic-parameters/evaluate"), data)))
    }

    suspend fun create(version: String, name: String, values: Map<String, String>, preset: String?): Workspace = withContext(decoding) {
        val rich = JSONArray()
        for ((parameter, value) in values) rich.put(JSONObject().put("name", parameter).put("value", value))
        val data = JSONObject().put("template_version_id", version).put("name", name).put("rich_parameter_values", rich)
        if (preset != null) data.put("template_version_preset_id", preset)
        val url = api("users", userId).addPathSegment("workspaces").build()
        val request = Request.Builder().url(url).post(data.jsonBody()).forSlowAnswer().build()
        decodeWorkspace(JSONObject(send(request)))
    }

    fun dashboard(template: CreatableTemplate): HttpUrl {
        require(validResourceId(template.organizationName) && validResourceId(template.name))
        return origin.newBuilder().encodedPath("/").query(null).fragment(null)
            .addPathSegment("templates").addPathSegment(template.organizationName)
            .addPathSegment(template.name).addPathSegment("workspace").build()
    }
}

internal enum class NameProblem { Characters, TooLong }

internal fun nameProblem(name: String): NameProblem? = when {
    name.isEmpty() -> null
    !Regex("[a-zA-Z0-9]+(-[a-zA-Z0-9]+)*").matches(name) -> NameProblem.Characters
    name.length > 32 -> NameProblem.TooLong
    else -> null
}

private val nameColors = "amber aqua azure beige black blue bronze brown coral cyan emerald gold gray green indigo ivory jade lavender lime magenta maroon olive orange peach pink plum purple red rose salmon scarlet silver teal turquoise violet white yellow".split(' ')
private val nameAnimals = "alpaca badger bat bear beaver bison bobcat camel cat cheetah cobra crane crow deer dolphin eagle falcon ferret finch fox gecko goose hare hawk hedgehog heron ibex jaguar koala lemur leopard lion llama lynx marmot mole moose otter owl panda parrot penguin puffin rabbit raccoon raven seal shark sparrow swan tiger toucan turtle walrus whale wolf wombat zebra".split(' ')

internal fun suggestedName(random: Random = Random): String {
    val color = nameColors.random(random)
    val animal = nameAnimals.random(random)
    return "$color-$animal-${random.nextInt(100)}"
}
