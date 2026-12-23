package com.coder.agents.conversation

import com.coder.agents.wire.optional
import com.coder.agents.wire.validResourceId
import org.json.JSONArray
import org.json.JSONObject

internal fun JSONArray.editableDraft(history: Boolean = false): ComposerDraft? {
    val text = StringBuilder()
    val skills = mutableListOf<SkillInvocation>()
    val comments = mutableListOf<LineComment>()
    val files = mutableListOf<DraftFile>()
    for (index in 0 until length()) {
        val part = optJSONObject(index) ?: return null
        when (part.optional("type")) {
            "text" -> text.append(part.opt("text") as? String ?: return null)
            "skill-invocation" -> {
                val source = SkillSource.entries.find { it.prefix == part.optional("skill_source") } ?: return null
                val name = part.nonempty("skill_name") ?: return null
                val alias = "/${source.prefix}/$name"
                skills.add(SkillInvocation(text.length, alias, source, name))
                text.append(alias)
            }
            "file-reference" -> comments.add(LineComment(FileReference.decode(part) ?: return null, position = text.length))
            "context-file", "skill", "hook-context" -> if (!history) return null
            "file" -> {
                if (history && part.optional("media_type") !in attachmentTypes) continue
                val id = part.nonempty("file_id")?.takeIf(::validResourceId) ?: return null
                val info = FileInfo(part.attachmentName() ?: "file", part.optional("media_type") ?: unknownMedia)
                files.add(DraftFile(null, info, UploadedFile.Chat(id)))
            }
            "workspace-file-reference" -> {
                val name = part.nonempty("workspace_file_name") ?: return null
                val path = part.nonempty("workspace_file_path") ?: return null
                val size = part.optLong("workspace_file_size", -1).takeIf { it >= 0 } ?: return null
                val media = part.nonempty("workspace_file_media_type") ?: unknownMedia
                val id = part.nonempty("workspace_file_workspace_id")?.takeIf(::validResourceId) ?: return null
                files.add(DraftFile(null, FileInfo(name, media, size), UploadedFile.Workspace(path, name, size, media, id)))
            }
            else -> return null
        }
    }
    return ComposerDraft(text.toString(), skills = skills, files = files, comments = comments)
        .takeIf { !it.empty && skills.size <= maxSkills }
}

internal fun JSONObject.attachmentName() = nonempty("name")?.trim()

private fun JSONObject.nonempty(key: String) = (opt(key) as? String)?.takeIf { it.isNotBlank() }
