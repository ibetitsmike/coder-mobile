package com.coder.agents.chats

import com.coder.agents.conversation.Organization
import okhttp3.HttpUrl.Companion.toHttpUrl

// A ChatSource that refuses every call, so one test implements only the
// members its model touches. A call the test did not plan fails loudly.
internal open class FakeChatSource : ChatSource {
    override val userId = "me"
    override val origin = "https://coder.example.com".toHttpUrl()
    override val writes = ChatWrites { _, _ -> }
    override suspend fun propose(id: String): String = error("not called")
    override suspend fun workspaceName(chat: ChatSummary): String? = error("not called")
    override suspend fun page(query: ChatQuery, offset: Int): ChatPage = error("not called")
    override suspend fun projects(): List<ChatProject> = error("not called")
    override suspend fun organizations(): List<Organization> = error("not called")
    override suspend fun createProject(organization: String, name: String, description: String, icon: String): ChatProject =
        error("not called")
    override suspend fun updateProject(project: ChatProject, name: String, description: String, icon: String): ChatProject =
        error("not called")
    override suspend fun deleteProject(project: ChatProject): Unit = error("not called")
    override suspend fun projectSkills(project: ChatProject): List<ProjectSkill> = error("not called")
    override suspend fun projectSkill(project: ChatProject, name: String): ProjectSkillDetail = error("not called")
    override suspend fun saveProjectSkill(project: ChatProject, name: String?, edit: ProjectSkillEdit): Unit =
        error("not called")
    override suspend fun deleteProjectSkill(project: ChatProject, name: String): Unit = error("not called")
    override suspend fun showsCost(): Boolean = error("not called")
    override suspend fun chatCost(root: String): ChatCost? = error("not called")
    override suspend fun chatAcl(chatId: String): ChatAcl = error("not called")
    override suspend fun changeAcl(chatId: String, target: ShareOption, read: Boolean): Unit = error("not called")
    override suspend fun shareDirectory(organization: String): ShareDirectory = error("not called")
    override suspend fun projectInstructions(project: ChatProject): String = error("not called")
    override suspend fun saveProjectInstructions(project: ChatProject, instructions: String): String = error("not called")
    override suspend fun deleteProjectInstructions(project: ChatProject): Unit = error("not called")
    override suspend fun projectAccess(project: ChatProject): List<ProjectAccessEntry> = error("not called")
    override suspend fun changeProjectAccess(project: ChatProject, id: String, group: Boolean, role: String): Unit =
        error("not called")
    override suspend fun shareAllowed(chat: ChatSummary): Boolean = error("not called")
    override suspend fun watch(onOpen: () -> Unit, onUpdate: (ChatWatch) -> Unit): Unit = error("not called")
}
