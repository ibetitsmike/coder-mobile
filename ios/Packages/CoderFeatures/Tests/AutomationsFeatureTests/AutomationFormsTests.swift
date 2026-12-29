import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import AutomationsFeature

private let formsOrgA = "0a000000-0000-4000-8000-000000000001"
private let formsOrgB = "0a000000-0000-4000-8000-000000000002"
private let formsOwner = "0b000000-0000-4000-8000-000000000001"
private let formsOtherOwner = "0b000000-0000-4000-8000-000000000002"
private let formsAutomationID = "0f000000-0000-4000-8000-000000000001"
private let formsAutomationID2 = "0f000000-0000-4000-8000-000000000002"
private let formsModelID = "0d000000-0000-4000-8000-000000000001"
private let formsDate = "2026-01-01T00:00:00Z"

private func formsDecode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
    try WireJSON.decoder.decode(type, from: JSONSerialization.data(withJSONObject: object))
}

private func formsError(_ status: Int) -> APIError {
    .http(status: status, response: nil, body: nil)
}

private func formsAutomation(
    id: String = formsAutomationID,
    organizationID: String = formsOrgA,
    ownerID: String = formsOwner,
    name: String = "Name",
    prompt: String = "Prompt",
    kind: String = "schedule",
    enabled: Bool = true,
    modelID: String? = formsModelID
) throws -> Automation {
    try formsDecode(Automation.self, [
        "id": id, "organization_id": organizationID, "owner_id": ownerID,
        "name": name, "prompt": prompt, "kind": kind, "enabled": enabled,
        "target_mode": "new_chat", "new_chat_model_config_id": modelID.map { $0 as Any } ?? NSNull(),
        "project_id": NSNull(), "schedule_cron": "0 9 * * 1-5", "schedule_time_zone": "UTC",
    ])
}

private func formsOrganization(_ id: String, isDefault: Bool = false) throws -> Organization {
    try formsDecode(Organization.self, [
        "id": id, "name": id, "display_name": "", "icon": "", "description": "",
        "created_at": formsDate, "updated_at": formsDate, "is_default": isDefault,
        "default_org_member_roles": [String](),
    ])
}

private func formsForm(organizationID: String = formsOrgA) -> AutomationForm {
    var form = AutomationForm.new(organizationID: organizationID, timeZone: "UTC")
    form.name = "Name"
    form.prompt = "Prompt"
    form.modelID = formsModelID
    return form
}

@MainActor
private func fillForm(_ editor: AutomationEditor) {
    editor.form.name = "Name"
    editor.form.prompt = "Prompt"
    editor.form.modelID = formsModelID
}

private actor FormsServiceFake {
    private var organizationsAnswer: Result<[Organization], APIError> = .success([])
    private var canCreateAnswer: Result<Set<String>, APIError> = .success([])
    private var createAnswers: [Result<Automation, APIError>] = []
    private var holdsCreate = false
    private var heldCreate: [CheckedContinuation<Automation, APIError>] = []
    private(set) var createCalls = 0

    func service() -> AutomationsService {
        AutomationsService(
            organizations: { try await self.organizations() },
            list: { _, _ in [] },
            authorize: { _ in [:] },
            automation: { _ in throw URLError(.badServerResponse) },
            setEnabled: { _, _ in throw URLError(.badServerResponse) },
            run: { _ in throw URLError(.badServerResponse) },
            delete: { _ in throw URLError(.badServerResponse) },
            create: { id, body in try await self.create(id, body) },
            edit: { _, _ in throw URLError(.badServerResponse) },
            modelName: { _, _ in throw URLError(.badServerResponse) },
            projectName: { _ in throw URLError(.badServerResponse) },
            canCreate: { try await self.canCreate($0) },
            models: { _ in [] },
            projects: { [] },
            chats: { _, _ in [] }
        )
    }

    func setOrganizations(_ result: Result<[Organization], APIError>) { organizationsAnswer = result }
    func setCanCreate(_ result: Result<Set<String>, APIError>) { canCreateAnswer = result }
    func setCreateAnswers(_ answers: [Result<Automation, APIError>]) { createAnswers = answers }
    func holdCreate() { holdsCreate = true }

    private func next(_ answers: inout [Result<Automation, APIError>]) -> Result<Automation, APIError> {
        if answers.count > 1 { return answers.removeFirst() }
        return answers.first ?? .failure(formsError(500))
    }

    func organizations() async throws -> [Organization] { try organizationsAnswer.get() }
    func canCreate(_: [String]) async throws -> Set<String> { try canCreateAnswer.get() }

    func create(_: String, _: [String: JSONValue]) async throws -> Automation {
        createCalls += 1
        if holdsCreate {
            holdsCreate = false
            return try await withCheckedThrowingContinuation { continuation in
                heldCreate.append(continuation)
            }
        }
        return try next(&createAnswers).get()
    }

    func releaseCreate(_ result: Result<Automation, APIError>) {
        guard !heldCreate.isEmpty else { return }
        let continuation = heldCreate.removeFirst()
        switch result {
        case .success(let row): continuation.resume(returning: row)
        case .failure(let error): continuation.resume(throwing: error)
        }
    }
}

private struct FormsWaitTimeout: Error {}

@MainActor
private func makeForms(
    _ fake: FormsServiceFake
) async -> (AutomationForms, AutomationFeed, AutomationActs) {
    let feed = AutomationFeed(service: await fake.service())
    let acts = AutomationActs(feed: feed)
    return (AutomationForms(feed: feed, acts: acts, userID: formsOwner), feed, acts)
}

@MainActor
private func waitForForms(_ condition: @escaping () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while true {
        if await condition() { return }
        guard ContinuousClock.now < deadline else { throw FormsWaitTimeout() }
        await Task.yield()
    }
}

@MainActor
@Suite("Automation forms")
struct AutomationFormsTests {
    @Test func canCreateAndFailure() async throws {
        let fake = FormsServiceFake()
        await fake.setOrganizations(.success([
            try formsOrganization(formsOrgA), try formsOrganization(formsOrgB, isDefault: true),
        ]))
        let (forms, _, _) = await makeForms(fake)
        await fake.setCanCreate(.success([formsOrgA]))
        await forms.loadCanCreate()
        #expect(forms.canCreate)
        await fake.setCanCreate(.success([]))
        await forms.loadCanCreate()
        #expect(!forms.canCreate)
        await fake.setCanCreate(.success([formsOrgA]))
        await forms.loadCanCreate()
        await fake.setCanCreate(.failure(formsError(500)))
        await forms.loadCanCreate()
        #expect(forms.canCreate)
    }

    @Test func createOrganizationAndExistingEditor() async throws {
        let fake = FormsServiceFake()
        await fake.setOrganizations(.success([
            try formsOrganization(formsOrgA), try formsOrganization(formsOrgB, isDefault: true),
        ]))
        let (forms, feed, _) = await makeForms(fake)
        await feed.refresh()
        feed.organizationID = formsOrgA
        forms.create(timeZone: "UTC")
        let first = try #require(forms.editor)
        let choices = try #require(forms.choices)
        #expect(first.form.organizationID == formsOrgA)
        forms.create(timeZone: "UTC")
        forms.edit(try formsAutomation())
        #expect(forms.editor === first && forms.choices === choices)
        forms.close()
        feed.organizationID = nil
        forms.create(timeZone: "UTC")
        #expect(forms.editor?.form.organizationID == formsOrgB)
        forms.close()
        let row = try formsAutomation()
        forms.edit(row)
        let editing = try #require(forms.editor)
        forms.create(timeZone: "UTC")
        forms.edit(try formsAutomation(id: formsAutomationID2))
        #expect(forms.editor === editing && forms.automation == row)
    }

    @Test func closeReportsSavedFields() async throws {
        let missingAnswer = try formsAutomation(name: "Server")
        let answer = try formsAutomation()
        let fake = FormsServiceFake()
        await fake.setCreateAnswers([.success(missingAnswer), .success(answer)])
        let (forms, feed, acts) = await makeForms(fake)
        feed.organizationID = formsOrgA
        forms.create(timeZone: "UTC")
        let editor = try #require(forms.editor)
        fillForm(editor)
        editor.save()
        try await waitForForms { !editor.isSaving }
        forms.close()
        #expect(acts.reports[missingAnswer.ref]?.name == "Server")
        #expect(acts.reports[missingAnswer.ref]?.result ==
            .savedWithout(missing: [.name], isPaused: false))
        forms.create(timeZone: "UTC")
        let second = try #require(forms.editor)
        fillForm(second)
        second.save()
        try await waitForForms { !second.isSaving }
        forms.close()
        #expect(acts.reports[answer.ref] == nil)
        #expect(forms.editor == nil && forms.choices == nil && forms.automation == nil)
    }

    @Test func draftLifecycleAndCloseWhileSaving() async throws {
        let answer = try formsAutomation()
        let fake = FormsServiceFake()
        await fake.setCreateAnswers([.success(answer)])
        await fake.holdCreate()
        let (forms, feed, _) = await makeForms(fake)
        feed.organizationID = formsOrgA
        forms.create(timeZone: "UTC")
        let editor = try #require(forms.editor)
        let choices = try #require(forms.choices)
        #expect(forms.draftText == nil)
        fillForm(editor)
        editor.save()
        try await waitForForms { await fake.createCalls == 1 }
        #expect(forms.draftText != nil)
        forms.close()
        #expect(forms.editor === editor && forms.choices === choices)
        await fake.releaseCreate(.failure(formsError(500)))
        try await waitForForms { !editor.isSaving }
        #expect(editor.result == .mayExist && forms.draftText != nil)
        editor.save()
        try await waitForForms { !editor.isSaving }
        #expect(forms.draftText == nil)
        forms.close()
        forms.edit(answer)
        #expect(forms.draftText == nil)
    }

    @Test func restoreDraft() async throws {
        let fake = FormsServiceFake()
        await fake.setCreateAnswers([.failure(formsError(500))])
        let (forms, feed, _) = await makeForms(fake)
        feed.organizationID = formsOrgA
        forms.create(timeZone: "UTC")
        let editor = try #require(forms.editor)
        fillForm(editor)
        let original = editor.form
        editor.save()
        try await waitForForms { !editor.isSaving }
        let text = try #require(forms.draftText)
        forms.close()
        forms.restore(text)
        let restored = try #require(forms.editor)
        #expect(restored.form == original && restored.isUnsure && restored.result == .mayExist)
        #expect(forms.choices != nil && forms.automation == nil)
        forms.close()
        forms.restore("rubbish")
        #expect(forms.editor == nil)
        let draft = AutomationDraft(form: formsForm(), starting: formsForm(), edited: nil, isUnsure: false)
        let data = try JSONEncoder().encode(draft)
        forms.restore(String(decoding: data, as: UTF8.self))
        #expect(forms.editor == nil)
    }

    @Test func editReasons() throws {
        let row = try formsAutomation()
        let other = try formsAutomation(ownerID: formsOtherOwner)
        let unknown = try formsAutomation(kind: "webhook")
        let all = AutomationAccess(run: true, update: true, delete: true)
        let none = AutomationAccess(run: false, update: false, delete: false)
        let cases: [(
            Automation, AutomationAccess?, Bool, Bool, AutomationAct?, String?
        )] = [
            (row, nil, true, true, .run, "You are offline"),
            (row, nil, true, false, .pause, "Another action is running"),
            (row, nil, false, false, nil, "Checking your permissions"),
            (row, nil, true, false, nil, "Could not check your permissions"),
            (row, all, false, false, nil, nil),
            (other, all, false, false, nil, "Only the owner can edit it"),
            (unknown, all, false, false, nil,
             "This version of the app does not know this kind of automation."),
            (row, none, false, false, nil, "You do not have permission"),
            (unknown, none, false, false, nil, "You do not have permission"),
        ]
        for (automation, access, failed, offline, running, expected) in cases {
            #expect(AutomationActionRow.editReason(
                for: automation, access: access, accessFailed: failed, userID: formsOwner,
                isOffline: offline, isBusy: running != nil
            ) == expected)
        }
        #expect(L10n.string("act.edit") == "Edit")
    }

    @Test func savedReportTextAndTone() {
        let texts = AutomationTexts(locale: Locale(identifier: "en_US"), deviceTimeZone: .current)
        let missing = AutomationReport(
            name: "Morning", result: .savedWithout(missing: [.name, .prompt], isPaused: false)
        )
        #expect(texts.report(missing, of: nil, now: Date(), showsName: false) ==
            "Not saved: Name, Prompt.")
        #expect(texts.report(missing, of: nil, now: Date(), showsName: true) ==
            "Morning: Not saved: Name, Prompt.")
        let paused = AutomationReport(
            name: "Morning", result: .savedWithout(missing: [], isPaused: true)
        )
        #expect(texts.report(paused, of: nil, now: Date(), showsName: true) == "Morning is paused now.")
        let both = AutomationReport(
            name: "Morning", result: .savedWithout(missing: [.name], isPaused: true)
        )
        #expect(texts.report(both, of: nil, now: Date(), showsName: true) ==
            "Not saved: Name. Morning is paused now.")
        #expect(texts.tone(missing.result) == .warning)
    }
}
