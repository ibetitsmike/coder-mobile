import Foundation
import Testing
@testable import CoderAPI
@testable import CoderModels

@Suite("Chat project request builders")
struct ProjectsRequestTests {
    let organizationID = "5a3c1f9e-0000-4000-8000-000000000001"
    let projectID = "9b8a7968-0000-4000-8000-000000000001"
    let templateID = "aa11bb22-0000-4000-8000-000000000001"
    let base = "https://coder.example.com"

    var projectsPath: String {
        "/api/experimental/organizations/\(organizationID)/chats/projects"
    }

    var projectPath: String {
        "\(projectsPath)/\(projectID)"
    }

    @Test("createChatProject sends the full request body")
    func create() {
        expectGolden(
            API.createChatProject(
                organizationID: organizationID,
                request: CreateChatProjectRequest(
                    name: "iOS work",
                    description: "Chats for the iOS app",
                    icon: "/emojis/1f4bb.png",
                    limitTemplates: true,
                    templateIDs: [templateID],
                    defaultTemplate: ChatProjectDefaultTemplate(
                        templateID: templateID,
                        presetID: "cc33dd44-0000-4000-8000-000000000001",
                        parameters: ["region": "us-east-1"]
                    )
                )
            ),
            method: "POST",
            url: "\(base)\(projectsPath)",
            body: """
            {"name":"iOS work","description":"Chats for the iOS app","icon":"/emojis/1f4bb.png",
             "limit_templates":true,"template_ids":["\(templateID)"],
             "default_template":{"template_id":"\(templateID)",
              "preset_id":"cc33dd44-0000-4000-8000-000000000001","parameters":{"region":"us-east-1"}}}
            """
        )
    }

    @Test("createChatProject omits nil optional fields")
    func createMinimal() {
        expectGolden(
            API.createChatProject(
                organizationID: organizationID,
                request: CreateChatProjectRequest(name: "empty", description: "")
            ),
            method: "POST",
            url: "\(base)\(projectsPath)",
            body: #"{"name":"empty","description":""}"#
        )
    }

    @Test("updateChatProject sends only the changed fields")
    func update() {
        expectGolden(
            API.updateChatProject(
                organizationID: organizationID,
                projectID: projectID,
                request: UpdateChatProjectRequest(description: "Renamed project")
            ),
            method: "PATCH",
            url: "\(base)\(projectPath)",
            body: #"{"description":"Renamed project"}"#
        )
    }

    @Test("updateChatProject replaces the default template as a whole")
    func updateDefaultTemplate() {
        expectGolden(
            API.updateChatProject(
                organizationID: organizationID,
                projectID: projectID,
                request: UpdateChatProjectRequest(
                    name: "iOS work",
                    defaultTemplate: ChatProjectDefaultTemplate(templateID: templateID, presetID: "p-1")
                )
            ),
            method: "PATCH",
            url: "\(base)\(projectPath)",
            body: """
            {"name":"iOS work",
             "default_template":{"template_id":"\(templateID)","preset_id":"p-1"}}
            """
        )
    }

    @Test("deleteChatProject sends no body")
    func delete() {
        expectGolden(
            API.deleteChatProject(organizationID: organizationID, projectID: projectID),
            method: "DELETE",
            url: "\(base)\(projectPath)"
        )
    }

    @Test("getChatProjectInstructions reads the instructions")
    func getInstructions() {
        expectGolden(
            API.getChatProjectInstructions(organizationID: organizationID, projectID: projectID),
            method: "GET",
            url: "\(base)\(projectPath)/instructions"
        )
    }

    @Test("updateChatProjectInstructions puts the new text")
    func updateInstructions() {
        expectGolden(
            API.updateChatProjectInstructions(
                organizationID: organizationID,
                projectID: projectID,
                request: UpdateChatProjectInstructionsRequest(instructions: "Always run gofmt.")
            ),
            method: "PUT",
            url: "\(base)\(projectPath)/instructions",
            body: #"{"instructions":"Always run gofmt."}"#
        )
    }

    @Test("deleteChatProjectInstructions clears them with no body")
    func deleteInstructions() {
        expectGolden(
            API.deleteChatProjectInstructions(organizationID: organizationID, projectID: projectID),
            method: "DELETE",
            url: "\(base)\(projectPath)/instructions"
        )
    }

    @Test("getChatProjectACL reads the sharing state")
    func getACL() {
        expectGolden(
            API.getChatProjectACL(organizationID: organizationID, projectID: projectID),
            method: "GET",
            url: "\(base)\(projectPath)/acl"
        )
    }

    @Test("updateChatProjectACL grants a user role and a group role")
    func updateACL() {
        expectGolden(
            API.updateChatProjectACL(
                organizationID: organizationID,
                projectID: projectID,
                request: UpdateChatProjectACL(
                    userRoles: ["1f2e3d4c-0000-4000-8000-000000000001": .use],
                    groupRoles: ["7c6b5a49-0000-4000-8000-000000000001": .admin]
                )
            ),
            method: "PATCH",
            url: "\(base)\(projectPath)/acl",
            body: """
            {"user_roles":{"1f2e3d4c-0000-4000-8000-000000000001":"use"},
             "group_roles":{"7c6b5a49-0000-4000-8000-000000000001":"admin"}}
            """
        )
    }

    @Test("updateChatProjectACL removes a principal with the empty role and omits nil maps")
    func updateACLRemove() {
        expectGolden(
            API.updateChatProjectACL(
                organizationID: organizationID,
                projectID: projectID,
                request: UpdateChatProjectACL(userRoles: ["1f2e3d4c-0000-4000-8000-000000000001": .none])
            ),
            method: "PATCH",
            url: "\(base)\(projectPath)/acl",
            body: #"{"user_roles":{"1f2e3d4c-0000-4000-8000-000000000001":""}}"#
        )
    }

    @Test("getChatProjectSkills lists the project skills")
    func listSkills() {
        expectGolden(
            API.getChatProjectSkills(organizationID: organizationID, projectID: projectID),
            method: "GET",
            url: "\(base)\(projectPath)/skills"
        )
    }

    @Test("getChatProjectSkill percent-encodes the skill name")
    func getSkill() {
        expectGolden(
            API.getChatProjectSkill(organizationID: organizationID, projectID: projectID, name: "a b"),
            method: "GET",
            url: "\(base)\(projectPath)/skills/a%20b"
        )
    }

    @Test("createChatProjectSkill posts the skill content")
    func createSkill() {
        expectGolden(
            API.createChatProjectSkill(
                organizationID: organizationID,
                projectID: projectID,
                request: CreateSkillRequest(content: "---\nname: deploy\n---\nRun deploy.", displayName: "Deploy")
            ),
            method: "POST",
            url: "\(base)\(projectPath)/skills",
            body: """
            {"content":"---\\nname: deploy\\n---\\nRun deploy.","display_name":"Deploy"}
            """
        )
    }

    @Test("updateChatProjectSkill patches the named skill")
    func updateSkill() {
        expectGolden(
            API.updateChatProjectSkill(
                organizationID: organizationID,
                projectID: projectID,
                name: "deploy",
                request: UpdateSkillRequest(content: "Updated.", enabled: true)
            ),
            method: "PATCH",
            url: "\(base)\(projectPath)/skills/deploy",
            body: #"{"content":"Updated.","enabled":true}"#
        )
    }

    @Test("deleteChatProjectSkill percent-encodes the skill name and sends no body")
    func deleteSkill() {
        expectGolden(
            API.deleteChatProjectSkill(organizationID: organizationID, projectID: projectID, name: "a b"),
            method: "DELETE",
            url: "\(base)\(projectPath)/skills/a%20b"
        )
    }

    @Test("getChatProjectSummaries reads every summary")
    func summaries() {
        expectGolden(
            API.getChatProjectSummaries(),
            method: "GET",
            url: "\(base)/api/experimental/chats/projects/summaries"
        )
    }

    @Test("pinChatProject and unpinChatProject send no body")
    func pinAndUnpin() {
        expectGolden(
            API.pinChatProject(organizationID: organizationID, projectID: projectID),
            method: "PUT",
            url: "\(base)\(projectPath)/pin"
        )
        expectGolden(
            API.unpinChatProject(organizationID: organizationID, projectID: projectID),
            method: "DELETE",
            url: "\(base)\(projectPath)/pin"
        )
    }

    @Test("reorderChatProjectPins puts the project IDs in order")
    func reorderPins() {
        expectGolden(
            API.reorderChatProjectPins(ReorderChatProjectPinsRequest(projectIDs: [projectID, "p2"])),
            method: "PUT",
            url: "\(base)/api/experimental/chats/projects/pins/order",
            body: #"{"project_ids":["\#(projectID)","p2"]}"#
        )
    }
}
