package com.coder.agents.workspaces

import java.util.regex.PatternSyntaxException
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

// The control a parameter's form_type maps to (DynamicParameter.tsx:246-470).
internal enum class ParameterControl {
    Text, Number, TextArea, Dropdown, Radio, Switch, Checkbox, Slider, MultiSelect, Tags,

    // The parameter's diagnostics take its place.
    Error,

    // A form type the app does not know.
    ReadOnly,
}

internal data class ParameterOption(val name: String, val description: String, val value: String)

internal data class ParameterDiagnostic(val error: Boolean, val summary: String, val detail: String, val code: String = "")

// One parameter of a template version, as the server evaluated it.
internal data class FormParameter(
    val name: String,
    val title: String,
    val control: ParameterControl,
    val type: String = "string",
    val description: String = "",
    val value: String = "",
    val options: List<ParameterOption> = emptyList(),
    val placeholder: String = "",
    val label: String = "",
    val masked: Boolean = false,
    val mutable: Boolean = true,
    val disabled: Boolean = false,
    val required: Boolean = false,
    val ephemeral: Boolean = false,
    val order: Long = 0,
    val min: Int? = null,
    val max: Int? = null,
    val regex: String? = null,
    val diagnostics: List<ParameterDiagnostic> = emptyList(),
) {
    val editable get() = mutable && !disabled

    // The server's "required" diagnostic shows as a badge, the others as text.
    val missing get() = diagnostics.any { it.code == "required" }
    val problems get() = diagnostics.filter { it.code != "required" }
    val typed get() = control == ParameterControl.Text || control == ParameterControl.Number || control == ParameterControl.TextArea
    private val list get() = control == ParameterControl.MultiSelect || control == ParameterControl.Tags

    // The value as shown: an option's name in place of its value.
    fun display(value: String): String = (if (list) stringList(value) ?: listOf(value) else listOf(value))
        .map(::optionName).filter { it.isNotEmpty() }.joinToString(", ")

    fun optionName(value: String) = options.firstOrNull { it.value == value }?.name ?: value

    // isValidParameterOption (DynamicParameter.tsx:698-733).
    fun accepts(value: String): Boolean {
        val valid = options.map { it.value }
        if (control == ParameterControl.MultiSelect) return stringList(value).orEmpty().any { it in valid }
        return valid.isEmpty() || value in valid
    }

    // useValidationSchemaForDynamicParameters (DynamicParameter.tsx:735-864).
    // It only holds the submit back: the evaluation reports the same failure as
    // a diagnostic. Like JavaScript's Number, blank is 0 and other text passes.
    fun passes(value: String): Boolean = when (type) {
        "number" -> {
            val number = if (value.isBlank()) 0.0 else value.trim().toDoubleOrNull() ?: Double.NaN
            !(min != null && number < min) && !(max != null && number > max)
        }
        "string" -> regex == null || value.isEmpty() || try {
            Regex(regex).containsMatchIn(value)
        } catch (_: PatternSyntaxException) {
            true
        }
        else -> true
    }
}

internal data class ParametersAnswer(
    val parameters: List<FormParameter> = emptyList(),
    val diagnostics: List<ParameterDiagnostic> = emptyList(),
)

internal fun decodeParametersAnswer(data: JSONObject) = ParametersAnswer(
    parameters = data.optJSONArray("parameters").rows(::decodeParameter).sortedBy { it.order },
    diagnostics = data.optJSONArray("diagnostics").rows(::decodeDiagnostic),
)

private fun decodeParameter(row: JSONObject): FormParameter {
    val name = row.getString("name")
    val type = row.string("type") ?: "string"
    val styling = row.optJSONObject("styling") ?: JSONObject()
    val validations = row.optJSONArray("validations").rows { it }
    return FormParameter(
        name = name,
        title = row.string("display_name") ?: name,
        control = when (row.string("form_type")) {
            "input" -> if (type == "number") ParameterControl.Number else ParameterControl.Text
            "textarea" -> ParameterControl.TextArea
            "dropdown" -> ParameterControl.Dropdown
            "radio" -> ParameterControl.Radio
            "switch" -> ParameterControl.Switch
            "checkbox" -> ParameterControl.Checkbox
            "slider" -> ParameterControl.Slider
            "multi-select" -> ParameterControl.MultiSelect
            "tag-select" -> ParameterControl.Tags
            "error" -> ParameterControl.Error
            else -> ParameterControl.ReadOnly
        },
        type = type,
        description = row.string("description").orEmpty(),
        value = row.hclString("value"),
        options = row.optJSONArray("options").rows {
            ParameterOption(it.string("name").orEmpty(), it.string("description").orEmpty(), it.hclString("value"))
        },
        placeholder = styling.string("placeholder").orEmpty(),
        label = styling.string("label").orEmpty(),
        masked = styling.optBoolean("mask_input"),
        mutable = row.optBoolean("mutable"),
        disabled = styling.optBoolean("disabled"),
        required = row.optBoolean("required"),
        ephemeral = row.optBoolean("ephemeral"),
        order = row.optLong("order"),
        min = validations.firstNotNullOfOrNull { (it.opt("validation_min") as? Number)?.toInt() },
        max = validations.firstNotNullOfOrNull { (it.opt("validation_max") as? Number)?.toInt() },
        regex = validations.firstNotNullOfOrNull { it.string("validation_regex") },
        diagnostics = row.optJSONArray("diagnostics").rows(::decodeDiagnostic),
    )
}

private fun decodeDiagnostic(row: JSONObject) = ParameterDiagnostic(row.string("severity") == "error",
    row.string("summary").orEmpty(), row.string("detail").orEmpty(), row.optJSONObject("extra")?.string("code").orEmpty())

// NullHCLString: a value that is not valid counts as empty.
private fun JSONObject.hclString(key: String): String {
    val data = optJSONObject(key)?.takeIf { it.optBoolean("valid") } ?: return ""
    return data.opt("value") as? String ?: ""
}

private fun <T> JSONArray?.rows(decode: (JSONObject) -> T): List<T> =
    if (this == null) emptyList() else List(length()) { decode(getJSONObject(it)) }

internal fun decodeBuildParameters(body: String): Map<String, String> =
    JSONArray(body).rows { it.getString("name") to it.getString("value") }.toMap()

// parseStringArrayValue (DynamicParameter.tsx:585-603): null when the value is
// no JSON array of strings.
internal fun stringList(value: String): List<String>? = try {
    val rows = JSONArray(value)
    List(rows.length()) { rows.get(it) as? String ?: return null }
} catch (_: JSONException) {
    null
}

// JSON.stringify leaves slashes as they are, which Android's JSONArray does not.
internal fun stringListValue(values: List<String>) = JSONArray(values).toString().replace("\\/", "/")
