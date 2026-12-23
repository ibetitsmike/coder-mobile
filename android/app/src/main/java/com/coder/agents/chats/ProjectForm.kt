package com.coder.agents.chats

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
import com.coder.agents.conversation.Organization
import kotlinx.coroutines.CancellationException

internal interface ProjectFormSource {
    suspend fun createProject(organization: String, name: String, description: String, icon: String): ChatProject
    suspend fun updateProject(project: ChatProject, name: String, description: String, icon: String): ChatProject
}

// The create and edit project form (ChatProjectDialog.tsx, docs/06
// section 7.4). The limits mirror the server; lengths count code points of
// the trimmed value (formUtils.ts:97-98).
internal class ProjectForm(
    private val source: ProjectFormSource,
    // Null: create. Otherwise the project the form edits.
    val edit: ChatProject?,
    organizations: List<Organization>,
) {
    enum class Field { Name, Description, Icon, Organization }

    // A field's error: the Yup schema's, the server's validation, or the
    // length counter's (getFormHelpers, formUtils.ts).
    sealed class Problem {
        data object Required : Problem()
        data class TooLong(val max: Int) : Problem()
        // The selected organization is not one the form offers.
        data object Unavailable : Problem()
        data class Api(val message: String) : Problem()
    }

    companion object {
        const val nameMax = 64
        const val descriptionMax = 1024
        const val iconMax = 256
        // The counter shows within this many characters of the limit.
        const val counterMargin = 30

        fun countCharacters(value: String): Int {
            val trimmed = value.trim()
            return trimmed.codePointCount(0, trimmed.length)
        }
    }

    val isCreate = edit == null
    val organizations: List<Organization> = if (isCreate) organizations else emptyList()

    private val initial = Value(
        edit?.name ?: "", edit?.description ?: "", edit?.icon ?: "",
        edit?.organization ?: (organizations.firstOrNull { it.default } ?: organizations.firstOrNull())?.id.orEmpty(),
    )

    var name by mutableStateOf(initial.name)
    var description by mutableStateOf(initial.description)
    var icon by mutableStateOf(initial.icon)
    var organizationID by mutableStateOf(initial.organizationID)

    private var touched by mutableStateOf(emptySet<Field>())
    var saving by mutableStateOf(false)
        private set
    var error by mutableStateOf<Exception?>(null)
        private set

    fun touch(field: Field) {
        touched = touched + field
    }

    // The icon picker's choice replaces the field (ChatProjectDialog.tsx:286-292)
    // and clears the field's server error.
    fun pickIcon(value: String) {
        icon = value
        cleared = cleared + Field.Icon
    }

    private var cleared by mutableStateOf(emptySet<Field>())

    private fun value(field: Field) = when (field) {
        Field.Name -> name
        Field.Description -> description
        Field.Icon -> icon
        Field.Organization -> organizationID
    }

    private fun maxOf(field: Field) = when (field) {
        Field.Name -> nameMax
        Field.Description -> descriptionMax
        Field.Icon -> iconMax
        Field.Organization -> null
    }

    // The Yup schema's errors, whether or not the field was touched.
    private val validationErrors: Map<Field, Problem>
        get() {
            val errors = mutableMapOf<Field, Problem>()
            if (name.trim().isEmpty()) errors[Field.Name] = Problem.Required
            else if (countCharacters(name) > nameMax) errors[Field.Name] = Problem.TooLong(nameMax)
            if (countCharacters(description) > descriptionMax) errors[Field.Description] = Problem.TooLong(descriptionMax)
            if (countCharacters(icon) > iconMax) errors[Field.Icon] = Problem.TooLong(iconMax)
            if (isCreate) {
                if (organizationID.isEmpty()) errors[Field.Organization] = Problem.Required
                else if (selectedOrganization == null) errors[Field.Organization] = Problem.Unavailable
            }
            return errors
        }

    // The server's field errors, when the save failed validation
    // (HttpFailure.fields). A picked icon clears the icon's error.
    private val apiFieldErrors: Map<Field, Problem>
        get() {
            val failure = error as? HttpFailure ?: return emptyMap()
            val mapped = mapOf(
                "name" to Field.Name, "description" to Field.Description,
                "icon" to Field.Icon, "organization_id" to Field.Organization,
            )
            return buildMap {
                for ((name, detail) in failure.fields) {
                    val field = mapped[name] ?: continue
                    if (field !in cleared) put(field, Problem.Api(detail))
                }
            }
        }

    // A touched field's server or schema error, or a length error as soon
    // as the value is too long.
    fun problem(field: Field): Problem? {
        if (field in touched) apiFieldErrors[field]?.let { return it }
        val max = maxOf(field)
        if (max != null && countCharacters(value(field)) > max) return Problem.TooLong(max)
        if (field in touched) return validationErrors[field]
        return null
    }

    // "This cannot be longer than {max} characters. ({n}/{max})" within 30
    // characters of the limit. Null for the organization field.
    fun counter(field: Field): Pair<Int, Int>? {
        val max = maxOf(field) ?: return null
        val length = countCharacters(value(field))
        return if (length > max - counterMargin) length to max else null
    }

    val selectedOrganization: Organization?
        get() = organizations.firstOrNull { it.id == organizationID }

    // The organization field's helper text: none available, or the saved
    // one vanished (ChatProjectDialog.tsx:259-266).
    sealed class OrganizationHelp {
        data object NoneAvailable : OrganizationHelp()
        data object Vanished : OrganizationHelp()
    }

    val organizationHelp: OrganizationHelp?
        get() = when {
            organizations.isEmpty() -> OrganizationHelp.NoneAvailable
            organizationID.isNotEmpty() && selectedOrganization == null -> OrganizationHelp.Vanished
            else -> null
        }

    private val trimmed
        get() = Value(name.trim(), description.trim(), icon.trim(), organizationID)

    // isDirty: anything typed, compared to the initial values.
    private val isDirty: Boolean
        get() = name != initial.name || description != initial.description ||
            icon != initial.icon || organizationID != initial.organizationID

    // isUnchangedEdit: equal after trimming.
    private val isUnchangedEdit: Boolean
        get() = !isCreate && trimmed.name == initial.name.trim() &&
            trimmed.description == initial.description.trim() && trimmed.icon == initial.icon.trim()

    val canSave: Boolean
        get() = validationErrors.isEmpty() && !isUnchangedEdit && !saving &&
            (!isCreate || (isDirty && selectedOrganization != null))

    // The alert for an error that is not a field validation
    // (ChatProjectDialog.tsx:293-295): null while the errors attach to
    // fields. The message is the server's, and the sheet falls back to its
    // generic text when it is missing.
    val alert: Pair<String?, String?>?
        get() {
            val failure = error ?: return null
            val http = failure as? HttpFailure ?: return null to null
            if (http.fields.isNotEmpty()) return null
            val detail = http.detail?.takeIf { http.apiMessage != null }
            return (http.apiMessage ?: http.detail) to detail
        }

    // Saves the trimmed values. Returns the created or updated project;
    // the caller invalidates the project lists either way.
    suspend fun submit(): ChatProject? {
        touched = setOf(Field.Name, Field.Description, Field.Icon, Field.Organization)
        if (!canSave) return null
        saving = true
        error = null
        cleared = emptySet()
        try {
            return if (isCreate) {
                source.createProject(organizationID, trimmed.name, trimmed.description, trimmed.icon)
            } else {
                source.updateProject(requireNotNull(edit), trimmed.name, trimmed.description, trimmed.icon)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = e
            return null
        } finally {
            saving = false
        }
    }

    // Restores the values a saver kept; the state survives rotation.
    fun restore(name: String, description: String, icon: String, organizationID: String, touched: Set<Field>) {
        this.name = name
        this.description = description
        this.icon = icon
        this.organizationID = organizationID
        this.touched = touched
    }

    val savedState: List<Any?>
        get() = listOf(name, description, icon, organizationID, touched.map { it.name })

    private class Value(val name: String, val description: String, val icon: String, val organizationID: String)
}
