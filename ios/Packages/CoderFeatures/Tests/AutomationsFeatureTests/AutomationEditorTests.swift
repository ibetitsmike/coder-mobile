import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import AutomationsFeature

private let editorOrganizationID = "0a000000-0000-4000-8000-000000000001"
private let editorOwnerID = "0b000000-0000-4000-8000-000000000001"
private let editorAutomationID = "0f000000-0000-4000-8000-000000000001"
private let editorModelID = "0d000000-0000-4000-8000-000000000001"

private func editorError(
    _ status: Int, message: String? = nil, detail: String? = nil,
    validations: [ValidationError]? = nil
) -> APIError {
    .http(
        status: status,
        response: message.map { APIErrorResponse(message: $0, detail: detail, validations: validations) },
        body: nil
    )
}

private func editorAutomation(
    name: String = "Automation", prompt: String = "Prompt", enabled: Bool = true,
    modelID: String? = editorModelID, id: String = editorAutomationID
) throws -> Automation {
    try WireJSON.decoder.decode(Automation.self, from: JSONSerialization.data(withJSONObject: [
        "id": id, "organization_id": editorOrganizationID, "owner_id": editorOwnerID,
        "name": name, "prompt": prompt, "kind": "schedule", "enabled": enabled,
        "target_mode": "new_chat", "new_chat_model_config_id": modelID.map { $0 as Any } ?? NSNull(),
        "project_id": NSNull(), "schedule_cron": "0 9 * * 1-5", "schedule_time_zone": "UTC",
    ]))
}

private func editorRun() throws -> AutomationRun {
    try WireJSON.decoder.decode(AutomationRun.self, from: JSONSerialization.data(withJSONObject: [
        "outcome": "accepted", "reason": "", "chat_id": "0c000000-0000-4000-8000-000000000001",
        "at": "2026-01-02T00:00:00Z",
    ]))
}

private func validEditorForm() -> AutomationForm {
    var form = AutomationForm.new(organizationID: editorOrganizationID, timeZone: "UTC")
    form.name = "Name"
    form.prompt = "Prompt"
    form.modelID = editorModelID
    return form
}

private actor EditorServiceFake {
    private var createAnswers: [Result<Automation, APIError>] = []
    private var editAnswers: [Result<Automation, APIError>] = []
    private var detailAnswer: Result<Automation, APIError> = .failure(editorError(500))
    private var listAnswer: Result<[Automation], APIError> = .success([])
    private(set) var createCalls = 0
    private(set) var editCalls = 0
    private(set) var findCalls = 0
    private(set) var createOrganizationIDs: [String] = []
    private(set) var createBodies: [[String: JSONValue]] = []
    private(set) var editBodies: [[String: JSONValue]] = []
    private var runAnswer: Result<AutomationRun, APIError> = .failure(editorError(500))
    private var holdsEdits = false
    private var holdsRuns = false
    private var heldEdits: [AutomationRef: [CheckedContinuation<Automation, APIError>]] = [:]
    private var heldRuns: [AutomationRef: [CheckedContinuation<AutomationRun, APIError>]] = [:]
    private(set) var runCalls = 0

    func service() -> AutomationsService {
        AutomationsService(
            organizations: { [] },
            list: { id, _ in try await self.list(id) },
            authorize: { _ in [:] },
            automation: { _ in try await self.automation() },
            setEnabled: { _, _ in throw URLError(.badServerResponse) },
            run: { ref in try await self.run(ref) },
            delete: { _ in throw URLError(.badServerResponse) },
            create: { id, body in try await self.create(id, body) },
            edit: { ref, body in try await self.edit(ref, body) },
            modelName: { _, _ in throw URLError(.badServerResponse) },
            projectName: { _ in throw URLError(.badServerResponse) },
            canCreate: { _ in [] },
            models: { _ in [] },
            projects: { [] },
            chats: { _, _ in [] }
        )
    }

    func setCreateAnswers(_ answers: [Result<Automation, APIError>]) { createAnswers = answers }
    func setEditAnswers(_ answers: [Result<Automation, APIError>]) { editAnswers = answers }
    func setRunAnswer(_ answer: Result<AutomationRun, APIError>) { runAnswer = answer }
    func setDetailAnswer(_ answer: Result<Automation, APIError>) { detailAnswer = answer }
    func setListAnswer(_ answer: Result<[Automation], APIError>) { listAnswer = answer }
    func holdEdits() { holdsEdits = true }
    func holdRuns() { holdsRuns = true }

    var heldEditCount: Int {
        heldEdits.values.reduce(0) { $0 + $1.count }
    }

    var heldRunCount: Int {
        heldRuns.values.reduce(0) { $0 + $1.count }
    }

    private func next(_ answers: inout [Result<Automation, APIError>]) -> Result<Automation, APIError> {
        if answers.count > 1 { return answers.removeFirst() }
        return answers.first ?? .failure(editorError(500))
    }

    func create(_ organizationID: String, _ body: [String: JSONValue]) async throws -> Automation {
        createCalls += 1
        createOrganizationIDs.append(organizationID)
        createBodies.append(body)
        return try next(&createAnswers).get()
    }

    func edit(_ ref: AutomationRef, _ body: [String: JSONValue]) async throws -> Automation {
        editCalls += 1
        editBodies.append(body)
        if holdsEdits {
            return try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Automation, APIError>) in
                heldEdits[ref, default: []].append(continuation)
            }
        }
        return try next(&editAnswers).get()
    }

    func run(_ ref: AutomationRef) async throws -> AutomationRun {
        runCalls += 1
        if holdsRuns {
            return try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<AutomationRun, APIError>) in
                heldRuns[ref, default: []].append(continuation)
            }
        }
        return try runAnswer.get()
    }

    func releaseEdit(_ ref: AutomationRef, _ result: Result<Automation, APIError>) {
        guard var continuations = heldEdits[ref], !continuations.isEmpty else { return }
        let continuation = continuations.removeFirst()
        if continuations.isEmpty {
            heldEdits[ref] = nil
        } else {
            heldEdits[ref] = continuations
        }
        switch result {
        case .success(let row):
            continuation.resume(returning: row)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    func releaseRun(_ ref: AutomationRef, _ result: Result<AutomationRun, APIError>) {
        guard var continuations = heldRuns[ref], !continuations.isEmpty else { return }
        let continuation = continuations.removeFirst()
        if continuations.isEmpty {
            heldRuns[ref] = nil
        } else {
            heldRuns[ref] = continuations
        }
        switch result {
        case .success(let run):
            continuation.resume(returning: run)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    func automation() async throws -> Automation {
        findCalls += 1
        return try detailAnswer.get()
    }

    func list(_: String) async throws -> [Automation] { try listAnswer.get() }
}

private func setEditorFind(_ fake: EditorServiceFake, _ found: AutomationFound?) async {
    switch found {
    case .row(let row)?:
        await fake.setDetailAnswer(.success(row))
    case .deleted?:
        await fake.setDetailAnswer(.failure(editorError(404)))
        await fake.setListAnswer(.success([]))
    case .unavailable?:
        await fake.setDetailAnswer(.failure(editorError(404)))
        await fake.setListAnswer(.failure(editorError(404)))
    case nil:
        await fake.setDetailAnswer(.failure(editorError(500)))
    }
}

@MainActor
private func makeEditor(
    _ fake: EditorServiceFake, creating form: AutomationForm
) async -> (AutomationEditor, AutomationFeed) {
    let feed = AutomationFeed(service: await fake.service())
    let initial = AutomationForm.new(organizationID: form.organizationID, timeZone: form.timeZone)
    let editor = AutomationEditor(feed: feed, creating: initial)
    editor.form = form
    return (editor, feed)
}

@MainActor
private func makeEditor(
    _ fake: EditorServiceFake, editing row: Automation
) async -> (AutomationEditor, AutomationFeed) {
    let feed = AutomationFeed(service: await fake.service())
    return (AutomationEditor(feed: feed, editing: row), feed)
}

private struct EditorWaitTimeout: Error {}

@MainActor
private func waitForEditorCondition(_ condition: @escaping () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while true {
        if await condition() { return }
        guard ContinuousClock.now < deadline else { throw EditorWaitTimeout() }
        await Task.yield()
    }
}

@MainActor
private func waitForEditorSave(_ editor: AutomationEditor) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while editor.isSaving {
        guard ContinuousClock.now < deadline else { throw EditorWaitTimeout() }
        await Task.yield()
    }
}

private enum EditorRecovery { case saved, notYet, gone, unavailable, lost }

@MainActor
@Suite("Automation editor")
struct AutomationEditorTests {
    @Test("Create sends once and clears a saved draft") func create() async throws {
        let answer = try editorAutomation(name: "Name")
        let fake = EditorServiceFake()
        await fake.setCreateAnswers([.success(answer)])
        let (editor, _) = await makeEditor(fake, creating: validEditorForm())
        editor.save()
        editor.save()
        try await waitForEditorSave(editor)
        #expect(await fake.createCalls == 1)
        #expect(await fake.createOrganizationIDs == [editorOrganizationID])
        #expect(await fake.createBodies == [validEditorForm().createBody()])
        #expect(!editor.isUnsure)
        #expect(editor.draft == nil)
        #expect(editor.result == .saved(answer, missing: [], isPaused: false))
    }

    @Test("A lost create stays unsure until a later success") func lostCreate() async throws {
        let answer = try editorAutomation(name: "Name")
        let fake = EditorServiceFake()
        await fake.setCreateAnswers([
            .failure(editorError(500)), .failure(editorError(400, message: "Bad", detail: "No")),
            .success(answer),
        ])
        let (editor, _) = await makeEditor(fake, creating: validEditorForm())
        editor.save()
        try await waitForEditorSave(editor)
        #expect(editor.result == .mayExist)
        #expect(editor.isUnsure)
        #expect(editor.form == validEditorForm())
        #expect(await fake.createCalls == 1)
        editor.save()
        try await waitForEditorSave(editor)
        #expect(editor.result == .notSaved(message: "Bad", detail: "No"))
        #expect(editor.isUnsure)
        editor.save()
        try await waitForEditorSave(editor)
        #expect(!editor.isUnsure)
        #expect(editor.draft == nil)
        #expect(await fake.createCalls == 3)
    }

    @Test("A first create refusal clears uncertainty") func refusedCreate() async throws {
        let fake = EditorServiceFake()
        await fake.setCreateAnswers([.failure(editorError(409, message: "Conflict", detail: "Changed"))])
        let (editor, _) = await makeEditor(fake, creating: validEditorForm())
        editor.save()
        try await waitForEditorSave(editor)
        #expect(!editor.isUnsure)
        #expect(editor.result == .notSaved(message: "Conflict", detail: "Changed"))
    }

    @Test("Validations map fields and changes clear their errors") func validations() async throws {
        let fake = EditorServiceFake()
        await fake.setCreateAnswers([.failure(editorError(
            400, message: "Bad", validations: [
                ValidationError(field: "name", detail: "bad name"),
                ValidationError(field: "other", detail: "other detail"),
            ]
        ))])
        let (editor, _) = await makeEditor(fake, creating: validEditorForm())
        editor.save()
        try await waitForEditorSave(editor)
        #expect(editor.fieldErrors == [.name: "bad name"])
        #expect(editor.result == .notSaved(message: "Bad", detail: "other detail"))
        editor.form.name = "Newer"
        #expect(editor.fieldErrors.isEmpty)

        let onlyFake = EditorServiceFake()
        await onlyFake.setCreateAnswers([.failure(editorError(
            400, message: "Bad", validations: [ValidationError(field: "name", detail: "bad name")]
        ))])
        let (only, _) = await makeEditor(onlyFake, creating: validEditorForm())
        only.save()
        try await waitForEditorSave(only)
        #expect(only.result == nil)
        #expect(only.fieldErrors == [.name: "bad name"])
    }

    @Test("Old servers reject edits without dropping changes") func oldServerValidations() async throws {
        let original = try editorAutomation(name: "Old")
        let editFake = EditorServiceFake()
        await editFake.setEditAnswers([.failure(editorError(
            400, message: "Bad", validations: [
                ValidationError(field: "enabled", detail: "Validation failed for tag required"),
            ]
        ))])
        let (editor, _) = await makeEditor(editFake, editing: original)
        editor.form.name = "New"
        editor.save()
        try await waitForEditorSave(editor)
        let message = "This server can't change automations yet. You can delete this one and create it again."
        #expect(editor.result == .notSaved(message: message, detail: nil))
        #expect(await editFake.editBodies == [["name": .string("New")]])

        let nameFake = EditorServiceFake()
        await nameFake.setEditAnswers([.failure(editorError(
            400, message: "Bad", validations: [
                ValidationError(field: "name", detail: "Validation failed for tag required"),
            ]
        ))])
        let (named, _) = await makeEditor(nameFake, editing: original)
        named.form.name = "New"
        named.save()
        try await waitForEditorSave(named)
        #expect(named.result == nil)
        #expect(named.fieldErrors == [.name: "Validation failed for tag required"])

        let createFake = EditorServiceFake()
        await createFake.setCreateAnswers([.failure(editorError(
            400, message: "Bad", validations: [
                ValidationError(field: "enabled", detail: "Validation failed for tag required"),
            ]
        ))])
        let (creating, _) = await makeEditor(createFake, creating: validEditorForm())
        creating.save()
        try await waitForEditorSave(creating)
        #expect(creating.result == .notSaved(message: "Bad", detail: "Validation failed for tag required"))
        #expect(creating.fieldErrors.isEmpty)
    }

    @Test("Edit sends only the changed name and reports a pause") func editName() async throws {
        let original = try editorAutomation(name: "Old")
        let answer = try editorAutomation(name: "New", enabled: false)
        let fake = EditorServiceFake()
        await fake.setEditAnswers([.success(answer)])
        let (editor, _) = await makeEditor(fake, editing: original)
        editor.form.name = "  New  "
        editor.save()
        try await waitForEditorSave(editor)
        #expect(await fake.editBodies == [["name": .string("New")]])
        #expect(editor.result == .saved(answer, missing: [], isPaused: true))
    }

    @Test("A lost edit uses each find answer") func lostEdit() async throws {
        let original = try editorAutomation(name: "Old")
        let savedRow = try editorAutomation(name: "New")
        let cases: [(EditorRecovery, AutomationFound?)] = [
            (.saved, .row(savedRow)), (.notYet, .row(original)), (.gone, .deleted),
            (.unavailable, .unavailable), (.lost, nil),
        ]
        for (recovery, found) in cases {
            let fake = EditorServiceFake()
            await fake.setEditAnswers([.failure(editorError(500))])
            await setEditorFind(fake, found)
            let (editor, feed) = await makeEditor(fake, editing: original)
            editor.form.name = "New"
            editor.save()
            try await waitForEditorSave(editor)
            switch recovery {
            case .saved:
                #expect(editor.result == .saved(savedRow, missing: [], isPaused: false))
                #expect(editor.draft == nil)
            case .notYet:
                #expect(editor.result == .notYet)
                #expect(editor.form.name == "New")
            case .gone:
                #expect(editor.result == .gone)
                #expect(feed.changes[original.ref] == .removed)
            case .unavailable:
                #expect(editor.result == .unavailable)
            case .lost:
                #expect(editor.result == .lost)
            }
        }
    }

    @Test("Not yet adopts an unsent server value") func notYetReconciles() async throws {
        let original = try editorAutomation(name: "Old", prompt: "Original")
        let found = try editorAutomation(name: "Old", prompt: "Changed elsewhere")
        let answer = try editorAutomation(name: "New", prompt: "Changed elsewhere")
        let fake = EditorServiceFake()
        await fake.setEditAnswers([.failure(editorError(500)), .success(answer)])
        await setEditorFind(fake, .row(found))
        let (editor, _) = await makeEditor(fake, editing: original)
        editor.form.name = "New"
        editor.save()
        try await waitForEditorSave(editor)
        #expect(editor.result == .notYet)
        #expect(editor.form.prompt == "Changed elsewhere")
        editor.save()
        try await waitForEditorSave(editor)
        #expect(await fake.editBodies.last == ["name": .string("New")])
        #expect(editor.result == .saved(answer, missing: [], isPaused: false))
    }

    @Test("Edit not found and conflict are distinguished") func rejectedEdit() async throws {
        let original = try editorAutomation(name: "Old")
        let goneFake = EditorServiceFake()
        await goneFake.setEditAnswers([.failure(editorError(404))])
        await setEditorFind(goneFake, .deleted)
        let (gone, _) = await makeEditor(goneFake, editing: original)
        gone.form.name = "New"
        gone.save()
        try await waitForEditorSave(gone)
        #expect(gone.result == .gone)

        let conflictFake = EditorServiceFake()
        await conflictFake.setEditAnswers([.failure(editorError(409, message: "Conflict", detail: "Changed"))])
        await setEditorFind(conflictFake, .row(original))
        let (conflict, _) = await makeEditor(conflictFake, editing: original)
        conflict.form.name = "New"
        conflict.save()
        try await waitForEditorSave(conflict)
        #expect(conflict.result == .notSaved(message: "Conflict", detail: "Changed"))
        #expect(await conflictFake.findCalls == 1)
    }

    @Test("A forbidden edit forgets access") func forbiddenEdit() async throws {
        let original = try editorAutomation(name: "Old")
        let fake = EditorServiceFake()
        await fake.setEditAnswers([.failure(editorError(403, message: "Forbidden"))])
        await setEditorFind(fake, .row(original))
        let (editor, feed) = await makeEditor(fake, editing: original)
        await feed.checkAccess(of: original)
        #expect(feed.access(for: original) != nil)
        editor.form.name = "New"
        editor.save()
        try await waitForEditorSave(editor)
        #expect(feed.access(for: original) == nil)
    }

    @Test("A draft round trip restores an unsure create") func draftRoundTrip() async throws {
        let fake = EditorServiceFake()
        await fake.setCreateAnswers([.failure(editorError(500))])
        let (editor, feed) = await makeEditor(fake, creating: validEditorForm())
        editor.save()
        try await waitForEditorSave(editor)
        let draft = try #require(editor.draft)
        let decoded = try JSONDecoder().decode(
            AutomationDraft.self, from: JSONEncoder().encode(draft)
        )
        let restored = AutomationEditor(feed: feed, draft: decoded)
        #expect(restored.form == editor.form)
        #expect(restored.starting == editor.starting)
        #expect(restored.isUnsure)
        #expect(restored.result == .mayExist)
    }

    @Test("An edit without a model can change its name") func editWithoutModel() async throws {
        let original = try editorAutomation(name: "Old", modelID: nil)
        let answer = try editorAutomation(name: "New", modelID: nil)
        let fake = EditorServiceFake()
        await fake.setEditAnswers([.success(answer)])
        let (editor, _) = await makeEditor(fake, editing: original)
        editor.form.name = "New"
        #expect(editor.problems.isEmpty)
        editor.save()
        try await waitForEditorSave(editor)
        #expect(await fake.editBodies == [["name": .string("New")]])
        #expect(editor.result == .saved(answer, missing: [], isPaused: false))
    }

    @Test("An edit blocks other actions and editors until it finishes") func editBlocksActionsAndEditors() async throws {
        let original = try editorAutomation(name: "Old")
        let answer = try editorAutomation(name: "New")
        let run = try editorRun()
        let fake = EditorServiceFake()
        await fake.setRunAnswer(.success(run))
        await fake.holdEdits()
        let (editor, feed) = await makeEditor(fake, editing: original)
        let acts = AutomationActs(feed: feed)
        editor.form.name = "New"
        editor.save()
        try await waitForEditorCondition { await fake.heldEditCount == 1 }

        acts.start(original, .run)
        #expect(await fake.runCalls == 0)

        let second = AutomationEditor(feed: feed, editing: original)
        second.form.name = "Other"
        second.save()
        #expect(second.result == .notSaved(message: "Another action is running", detail: nil))
        #expect(await fake.editCalls == 1)

        await fake.releaseEdit(original.ref, .success(answer))
        try await waitForEditorSave(editor)
        #expect(feed.busy.isEmpty)

        acts.start(original, .run)
        try await waitForEditorCondition {
            await fake.runCalls == 1 && feed.busy.isEmpty && acts.running[original.ref] == nil
        }
        #expect(await fake.runCalls == 1)
    }

    @Test("A running action blocks an edit") func actionBlocksEdit() async throws {
        let original = try editorAutomation(name: "Old")
        let run = try editorRun()
        let fake = EditorServiceFake()
        await fake.setRunAnswer(.success(run))
        await fake.holdRuns()
        let feed = AutomationFeed(service: await fake.service())
        let acts = AutomationActs(feed: feed)
        let editor = AutomationEditor(feed: feed, editing: original)
        editor.form.name = "New"

        acts.start(original, .run)
        try await waitForEditorCondition { await fake.heldRunCount == 1 }
        editor.save()

        #expect(editor.result == .notSaved(message: "Another action is running", detail: nil))
        #expect(await fake.editCalls == 0)

        await fake.releaseRun(original.ref, .success(run))
        try await waitForEditorCondition {
            feed.busy.isEmpty && acts.running[original.ref] == nil
        }
    }

    @Test("An action for another automation is not blocked") func otherAutomationActionIsNotBlocked() async throws {
        let original = try editorAutomation(name: "Old")
        let other = try editorAutomation(name: "Other", id: "0f000000-0000-4000-8000-000000000002")
        let run = try editorRun()
        let fake = EditorServiceFake()
        await fake.setRunAnswer(.success(run))
        await fake.holdRuns()
        let feed = AutomationFeed(service: await fake.service())
        let acts = AutomationActs(feed: feed)

        acts.start(original, .run)
        acts.start(other, .run)
        try await waitForEditorCondition { await fake.heldRunCount == 2 }

        #expect(await fake.runCalls == 2)
        #expect(feed.busy.contains(original.ref) && feed.busy.contains(other.ref))

        await fake.releaseRun(original.ref, .success(run))
        await fake.releaseRun(other.ref, .success(run))
        try await waitForEditorCondition {
            feed.busy.isEmpty && acts.running[original.ref] == nil && acts.running[other.ref] == nil
        }
    }

    @Test("Automatic organization choice does not change a new form") func pickOrganization() async {
        let fake = EditorServiceFake()
        let (editor, _) = await makeEditor(
            fake, creating: AutomationForm.new(organizationID: "", timeZone: "UTC")
        )
        editor.pickOrganization("a")
        #expect(!editor.isChanged)
        editor.form.name = "Name"
        #expect(editor.isChanged)
        editor.pickOrganization("b")
        #expect(editor.form.name == "Name")
    }
}
