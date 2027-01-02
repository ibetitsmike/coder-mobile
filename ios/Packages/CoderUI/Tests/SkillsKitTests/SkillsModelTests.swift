import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Testing
@testable import SkillsKit

/// Records the requests a scope receives.
actor SkillsRecorder {
    var creates: [CreateSkillRequest] = []
    var updates: [(String, UpdateSkillRequest)] = []
    var removes: [String] = []
    var listCalls = 0

    func create(_ request: CreateSkillRequest) { creates.append(request) }
    func update(_ name: String, _ request: UpdateSkillRequest) { updates.append((name, request)) }
    func remove(_ name: String) { removes.append(name) }
    func listed() { listCalls += 1 }
}

func metadata(_ name: String, enabled: Bool = true, action: Bool = false, modelInvocable: Bool = true) -> SkillMetadata {
    let time = Timestamp(rfc3339: "2026-11-20T10:00:00Z")!
    return SkillMetadata(
        id: "id-\(name)", name: name, description: "About \(name)", enabled: enabled, displayName: "",
        action: action, modelInvocable: modelInvocable, createdAt: time, updatedAt: time
    )
}

func scope(
    _ recorder: SkillsRecorder,
    skills: [SkillMetadata] = [metadata("deploy")],
    content: String = "---\nname: deploy\ndescription: \"About deploy\"\n---\nShip it.\n",
    updateError: (any Error)? = nil
) -> SkillsScope {
    SkillsScope(
        list: { await recorder.listed(); return skills },
        detail: { name in Skill(metadata: metadata(name), content: content) },
        create: { request in
            await recorder.create(request)
            return Skill(metadata: metadata("new"), content: request.content)
        },
        update: { name, request in
            await recorder.update(name, request)
            if let updateError { throw updateError }
            return Skill(metadata: metadata(name, enabled: request.enabled ?? true), content: request.content ?? content)
        },
        remove: { name in await recorder.remove(name) }
    )
}

@MainActor
@Suite("Skill list and editor")
struct SkillsModelTests {
    @Test("Personal create sends the generated SKILL.md and automatic use, on by default")
    func personalCreate() async throws {
        let recorder = SkillsRecorder()
        let list = SkillsListModel(kind: .personal, scope: scope(recorder), canEdit: true)
        await list.load()
        let editor = try #require(list.makeCreateEditor())
        editor.values.name = " review-pr "
        editor.values.description = "Reviews"
        editor.values.body = "Read the diff.\n"
        #expect(editor.canSubmit)
        #expect(await editor.submit())
        let creates = await recorder.creates
        #expect(creates == [CreateSkillRequest(content: "---\nname: review-pr\ndescription: \"Reviews\"\n---\nRead the diff.\n", modelInvocable: true)])
        #expect(list.toast?.text == "Personal skill created.")
    }

    @Test("Personal edit sends automatic use, and the SKILL.md only when the name, description or body changed")
    func personalEdit() async throws {
        let recorder = SkillsRecorder()
        let list = SkillsListModel(kind: .personal, scope: scope(recorder), canEdit: true)
        await list.load()
        let editor = list.makeEditor(for: list.skills[0])
        await editor.load()
        #expect(editor.values.modelInvocable == true)
        editor.values.modelInvocable = false
        #expect(await editor.submit())
        let second = list.makeEditor(for: list.skills[0])
        await second.load()
        second.values.body = "Ship it carefully."
        #expect(await second.submit())
        let updates = await recorder.updates.map(\.1)
        #expect(updates == [
            UpdateSkillRequest(modelInvocable: false),
            UpdateSkillRequest(content: "---\nname: deploy\ndescription: \"About deploy\"\n---\nShip it carefully.\n", modelInvocable: true),
        ])
    }

    @Test("Create rejects a taken name, a bad pattern and an empty body")
    func validation() async throws {
        let list = SkillsListModel(kind: .personal, scope: scope(SkillsRecorder()), canEdit: true)
        await list.load()
        let editor = try #require(list.makeCreateEditor())
        editor.values.name = "Deploy"
        #expect(editor.errors[.name] == "Use kebab-case with lowercase letters, numbers, and single hyphens, up to 256 bytes.")
        editor.values.name = "deploy"
        #expect(editor.errors[.name] == "A skill with this name already exists.")
        #expect(editor.errors[.body] == "Body is required.")
        #expect(!editor.canSubmit)
        #expect(editor.error(for: .name) == nil)
        editor.touch(.name)
        #expect(editor.error(for: .name) == "A skill with this name already exists.")
    }

    @Test("Project settings-only edit omits content and sends the display name only with the action on")
    func projectEdit() async throws {
        let recorder = SkillsRecorder()
        let list = SkillsListModel(kind: .project, scope: scope(recorder), canEdit: true)
        await list.load()
        let editor = list.makeEditor(for: list.skills[0])
        await editor.load()
        #expect(editor.opened?.body == "Ship it.")
        #expect(!editor.canSubmit)
        editor.values.modelInvocable = false
        #expect(await editor.submit())
        var updates = await recorder.updates
        #expect(updates.count == 1)
        #expect(updates[0].0 == "deploy")
        #expect(updates[0].1 == UpdateSkillRequest(content: nil, action: false, modelInvocable: false, displayName: nil))

        let second = list.makeEditor(for: list.skills[0])
        await second.load()
        second.values.action = true
        second.values.displayName = " Deploy now "
        second.values.body = "Ship it carefully."
        #expect(await second.submit())
        updates = await recorder.updates
        #expect(updates[1].1.content == "---\nname: deploy\ndescription: \"About deploy\"\n---\nShip it carefully.\n")
        #expect(updates[1].1.displayName == "Deploy now")
        #expect(updates[1].1.action == true)
        #expect(list.toast?.text == "Project skill saved.")
    }

    @Test("Readers get view mode and cannot submit")
    func readOnly() async {
        let list = SkillsListModel(kind: .project, scope: scope(SkillsRecorder()), canEdit: false)
        await list.load()
        let editor = list.makeEditor(for: list.skills[0])
        #expect(editor.mode == .view("deploy"))
        #expect(editor.title == "View skill")
        #expect(list.makeCreateEditor() == nil)
    }

    @Test("Import fills fields on create; edit keeps the name")
    func importMarkdown() async throws {
        let list = SkillsListModel(kind: .project, scope: scope(SkillsRecorder()), canEdit: true)
        await list.load()
        let editor = try #require(list.makeCreateEditor())
        editor.importText = "---\nname: lint\ndisable-model-invocation: true\n---\nRun lint."
        editor.importMarkdown()
        #expect(editor.values.name == "lint")
        #expect(editor.values.modelInvocable == false)
        #expect(editor.importStatus?.detail == "Updated name, description, body, and automatic use.")
        #expect(editor.importText.isEmpty)

        editor.importText = "no frontmatter"
        editor.importMarkdown()
        #expect(editor.importStatus == .init(isError: true, title: "Could not parse SKILL.md", detail: "Missing opening frontmatter delimiter."))

        let edit = list.makeEditor(for: list.skills[0])
        await edit.load()
        #expect(!edit.isUnsaved)
        edit.importText = "---\nname: other\ndescription: New\n---\nNew body"
        #expect(!edit.isDirty && edit.isUnsaved)
        edit.importMarkdown()
        #expect(edit.values.name == "deploy")
        #expect(edit.values.description == "New")
        #expect(edit.importStatus?.detail == "Updated description and body fields. Kept the existing name.")
        #expect(edit.values.modelInvocable == true)
        edit.importText = "---\nname: other\ndescription: New\ndisable-model-invocation: true\n---\nNew body"
        edit.importMarkdown()
        #expect(edit.values.modelInvocable == false)
        #expect(edit.importStatus?.detail == "Updated description, body, and automatic use. Kept the existing name.")
        edit.importText = "---\nname: other\ndescription: New\ndisable-model-invocation: false\n---\nNew body"
        edit.importMarkdown()
        #expect(edit.values.modelInvocable == true)
        edit.importFile(Data(count: 64 * 1024 + 1))
        #expect(edit.importStatus?.title == "File is too large")
        #expect(edit.importStatus?.detail == "Choose a file that is 64.0 KiB or smaller.")
    }

    @Test("An editor that closed with input opens with it again, also in a list that is built again")
    func keptEditor() async throws {
        let drafts = FormDrafts()
        func list(_ owner: String) async -> SkillsListModel {
            let list = SkillsListModel(kind: .project, scope: scope(SkillsRecorder()), canEdit: true, drafts: drafts, owner: owner)
            await list.load()
            return list
        }
        try #require(await list("p-1").makeCreateEditor()).importText = "pasted"
        let again = await list("p-1")
        let editor = try #require(again.makeCreateEditor())
        #expect(editor.importText == "pasted")
        #expect(editor.list === again)
        #expect(try #require(await list("p-2").makeCreateEditor()).importText.isEmpty)
        #expect(!again.makeEditor(for: again.skills[0]).keepsDraft)
        editor.discard()
        #expect(try #require(again.makeCreateEditor()).importText.isEmpty)
    }

    @Test("An edited skill keeps its input only for itself and only while it may be edited")
    func keptEdit() async throws {
        let drafts = FormDrafts()
        func list(_ id: String, canEdit: Bool = true) async -> SkillsListModel {
            var skill = metadata("deploy")
            skill.id = id
            let list = SkillsListModel(
                kind: .project, scope: scope(SkillsRecorder(), skills: [skill]), canEdit: canEdit, drafts: drafts, owner: "p-1"
            )
            await list.load()
            return list
        }
        func open(_ list: SkillsListModel) async -> SkillEditorModel {
            let editor = list.makeEditor(for: list.skills[0])
            await editor.load()
            return editor
        }
        await open(list("first")).values.description = "Typed"
        #expect(await open(list("first")).values.description == "Typed")
        let readOnly = await open(list("first", canEdit: false))
        #expect(readOnly.isReadOnly && readOnly.values.description != "Typed")
        // Deleted, and created again with the same name.
        #expect(await open(list("second")).values.description != "Typed")
        #expect(await open(list("first")).values.description == "Typed")
    }

    @Test("The drafts go with their session, also after a skill was open")
    func draftsAreReleased() async {
        weak var released: FormDrafts?
        do {
            let drafts = FormDrafts()
            released = drafts
            let list = SkillsListModel(kind: .personal, scope: scope(SkillsRecorder()), canEdit: true, drafts: drafts)
            await list.load()
            _ = list.makeEditor(for: list.skills[0])
        }
        #expect(released == nil)
    }

    @Test("A personal create import turns automatic use back on before applying the file")
    func personalImportResets() async throws {
        let list = SkillsListModel(kind: .personal, scope: scope(SkillsRecorder()), canEdit: true)
        await list.load()
        let editor = try #require(list.makeCreateEditor())
        editor.importText = "---\nname: lint\ndisable-model-invocation: true\n---\nRun lint."
        editor.importMarkdown()
        #expect(editor.values.modelInvocable == false)
        editor.importText = "---\nname: lint\n---\nRun lint."
        editor.importMarkdown()
        #expect(editor.values.modelInvocable == true)
        #expect(editor.importStatus?.detail == "Updated name, description, body, and automatic use.")
    }

    @Test("A failed switch write shows the web's toast and the server message wins")
    func toggleFailure() async {
        let error = APIError.http(status: 500, response: APIErrorResponse(message: "", detail: "boom"), body: nil)
        let list = SkillsListModel(kind: .personal, scope: scope(SkillsRecorder(), updateError: error), canEdit: true)
        await list.load()
        await list.setEnabled(list.skills[0], false)
        #expect(list.toast?.text == "Failed to update deploy.")
        #expect(list.toast?.description == "boom")
        #expect(list.pendingEnabled.isEmpty)
    }

    @Test("Save errors map by status")
    func saveErrors() async throws {
        let conflict = APIError.http(status: 409, response: nil, body: nil)
        let list = SkillsListModel(kind: .personal, scope: scope(SkillsRecorder(), updateError: conflict), canEdit: true)
        await list.load()
        let editor = list.makeEditor(for: list.skills[0])
        await editor.load()
        editor.values.body = "Other"
        #expect(await editor.submit() == false)
        #expect(editor.submitError?.message == "A skill with that name already exists.")
    }

    @Test("Delete removes the skill and toasts")
    func delete() async {
        let recorder = SkillsRecorder()
        let list = SkillsListModel(kind: .personal, scope: scope(recorder), canEdit: true)
        await list.load()
        #expect(await list.delete(list.skills[0]))
        #expect(await recorder.removes == ["deploy"])
        #expect(list.toast?.text == "Personal skill deleted.")
    }

    @Test("The size meter formats KiB like the web")
    func meter() throws {
        #expect(SkillEditorModel.formatKiB(65536) == "64.0 KiB")
        #expect(SkillEditorModel.formatKiB(1536) == "1.5 KiB")
    }
}
