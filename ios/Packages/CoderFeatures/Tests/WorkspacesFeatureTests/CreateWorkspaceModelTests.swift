import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import WorkspacesFeature

/// A template version whose evaluation answers with the inputs over its
/// defaults, and records what it was asked.
@MainActor
private final class CreateServer {
    var defaults: [(name: String, value: String)] = [("region", "us"), ("size", "small")]
    var immutable: Set<String> = []
    var diagnostics: [String: FriendlyDiagnostic] = [:]
    var formTypes: [String: String] = [:]
    var derivedValues: (@Sendable ([String: String]) -> [String: String]) = { _ in [:] }
    var evaluation: (@Sendable ([WorkspaceBuildParameter]) async throws -> DynamicParametersResponse)?
    var presets: [TemplateVersionPreset] = []
    var auth: [TemplateVersionExternalAuth] = []
    var createError: (any Error)?
    private(set) var evaluated: [[String: String]] = []
    private(set) var created: [(user: String, request: CreateWorkspaceRequest)] = []
    private(set) var authReads = 0
    let log = CallLog()
    let cache = QueryCache()

    let template = Template(
        id: "t", organizationID: "o", organizationName: "acme", name: "go", displayName: "Go", activeVersionID: "stale"
    )

    var service: WorkspacesService {
        var service = WorkspacesService(
            workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) },
            workspace: { _, _ in throw URLError(.badURL) }
        )
        service.template = { [template] _ in
            var template = template
            template.activeVersionID = "v2"
            return template
        }
        service.presets = { [self] _ in await presets }
        service.externalAuth = { [self] _, _ in await readAuth() }
        service.evaluateParameters = { [self] version, owner, values in
            #expect(version == "v2" && owner == "me")
            let hook = await evaluation
            if let hook {
                return try await hook(values)
            }
            return await evaluate(values)
        }
        service.createWorkspace = { [self] user, request in try await create(user, request) }
        return service
    }

    private func readAuth() -> [TemplateVersionExternalAuth] {
        authReads += 1
        return auth
    }

    private func evaluate(_ values: [WorkspaceBuildParameter]) -> DynamicParametersResponse {
        log.append("evaluate")
        let inputs = Dictionary(uniqueKeysWithValues: values.map { ($0.name, $0.value) })
        evaluated.append(inputs)
        let responseValues = derivedValues(inputs).merging(inputs) { _, later in later }
        return DynamicParametersResponse(id: 0, parameters: defaults.enumerated().map { index, parameter in
            PreviewParameter(
                name: parameter.name, displayName: "", description: "", ephemeral: false,
                value: NullHCLString(value: responseValues[parameter.name] ?? parameter.value, valid: true),
                mutable: !immutable.contains(parameter.name), order: index, formType: formTypes[parameter.name] ?? "dropdown",
                diagnostics: diagnostics[parameter.name].map { [$0] } ?? []
            )
        })
    }

    private func create(_ user: String, _ request: CreateWorkspaceRequest) throws -> Workspace {
        log.append("create")
        created.append((user, request))
        if let createError { throw createError }
        return try Fixture.workspace { $0.name = request.name }
    }

    func model(sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in }) -> CreateWorkspaceModel {
        CreateWorkspaceModel(
            template: template, userID: "me", deploymentURL: URL(string: "https://coder.example.com")!,
            service: service, cache: cache, sleep: sleep
        )
    }

    func loaded() async -> CreateWorkspaceModel {
        let model = model()
        model.load()
        await settle(model)
        return model
    }
}

@MainActor
private func settle(_ model: CreateWorkspaceModel) async {
    await until { model.phase == .loaded && !model.form.hasUnevaluatedValues }
}

@MainActor
struct CreateWorkspaceModelTests {
    nonisolated static func response(_ values: [(name: String, value: String)]) -> DynamicParametersResponse {
        DynamicParametersResponse(id: 0, parameters: values.enumerated().map { index, value in
            PreviewParameter(
                name: value.name, ephemeral: false, value: NullHCLString(value: value.value, valid: true),
                order: index, formType: "dropdown"
            )
        })
    }

    private static func shared(_ key: String) throws -> [[String: Any]] {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/create-workspace.json"))
        return try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?[key] as? [[String: Any]])
    }

    private func tagServer() -> CreateServer {
        let server = CreateServer()
        server.defaults = [("region", "us"), ("size", "small"), ("tags", "[]")]
        server.formTypes["tags"] = "tag-select"
        server.derivedValues = { inputs in
            inputs["tags"] == #"["ios"]"# ? ["region": "eu"] : [:]
        }
        return server
    }

    @Test("Names follow the shared cases")
    func names() async throws {
        let model = CreateServer().model()
        for item in try Self.shared("names") {
            let name = try #require(item["name"] as? String)
            model.name = name
            let error: String? = switch item["error"] as? String {
            case "characters": L10n.string("create.name.characters")
            case "tooLong": L10n.format("create.name.tooLong", 32)
            default: nil
            }
            #expect(model.nameError == error, "\(name)")
        }
    }

    @Test("Presets and evaluations follow the shared cases")
    func forms() async throws {
        for item in try Self.shared("forms") {
            let comment = Comment(rawValue: item["name"] as? String ?? "")
            let server = CreateServer()
            server.defaults = try #require(item["parameters"] as? [String: String]).sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
            server.presets = try JSONDecoder().decode(
                [TemplateVersionPreset].self, from: JSONSerialization.data(withJSONObject: #require(item["presets"]))
            )
            let model = server.model()
            for step in try #require(item["steps"] as? [[String: Any]]) {
                switch step["event"] as? String {
                case "load": model.load()
                case "edit": model.form.setValue(try #require(step["value"] as? String), for: try #require(step["parameter"] as? String))
                case "preset": model.selectPreset(step["id"] as? String)
                default: Issue.record("unknown step")
                }
                await settle(model)
                #expect(server.evaluated.last == step["evaluates"] as? [String: String], comment)
                #expect(model.rows.map(\.name) == step["shows"] as? [String], comment)
                #expect(model.selectedPresetID == step["preset"] as? String, comment)
            }
            model.name = "blue-fox-7"
            model.submit()
            await until { model.created != nil }
            let request = try #require(server.created.first?.request)
            #expect(Dictionary(uniqueKeysWithValues: request.richParameterValues.map { ($0.name, $0.value) }) == item["creates"] as? [String: String], comment)
            #expect(request.templateVersionPresetID == model.selectedPresetID, comment)
        }
    }

    @Test("A preset picked while another one is evaluated is evaluated too")
    func presetDuringEvaluation() async {
        let server = CreateServer()
        server.presets = [
            TemplateVersionPreset(id: "a", name: "A", parameters: [.init(name: "region", value: "eu")], isDefault: false),
            TemplateVersionPreset(id: "b", name: "B", parameters: [.init(name: "size", value: "small")], isDefault: false),
        ]
        server.derivedValues = { inputs in
            inputs["region"] == "eu" && inputs["size"] == nil ? ["size": "large"] : [:]
        }
        let model = await server.loaded()
        model.selectPreset("a")
        model.selectPreset("b")
        await until { !model.form.hasUnevaluatedValues }
        #expect(server.evaluated.contains(["region": "eu", "size": "small"]))
        #expect(model.form.value("size") == "small")
    }

    @Test("A slow evaluation says so until its answer arrives")
    func aSlowEvaluationSaysSo() async {
        let server = CreateServer()
        server.presets = [
            TemplateVersionPreset(id: "p", name: "P", parameters: [.init(name: "region", value: "eu")], isDefault: false)
        ]
        let sleepGate = SleepGate()
        let model = server.model(sleep: { await sleepGate.sleep($0) })
        model.load()
        await settle(model)
        let evaluator = EvaluateServer()
        server.evaluation = { values in await evaluator.evaluate(values) }
        model.selectPreset("p")
        await until { evaluator.isWaiting(1) }
        await until { sleepGate.pending == 1 }
        #expect(!model.form.isSlow)
        sleepGate.release()
        await until { model.form.isSlow }
        evaluator.respond(1, Self.response([("region", "eu"), ("size", "small")]))
        await until { !model.form.isSlow }
        #expect(!model.form.isSlow)
    }

    @Test("A fast evaluation never says it is slow")
    func aFastEvaluationSaysNothing() async {
        let server = CreateServer()
        server.presets = [
            TemplateVersionPreset(id: "p", name: "P", parameters: [.init(name: "region", value: "eu")], isDefault: false)
        ]
        let sleepGate = SleepGate()
        let model = server.model(sleep: { await sleepGate.sleep($0) })
        model.load()
        await settle(model)
        let evaluator = EvaluateServer()
        server.evaluation = { values in await evaluator.evaluate(values) }
        model.selectPreset("p")
        await until { evaluator.isWaiting(1) }
        await until { sleepGate.pending == 1 }
        #expect(!model.form.isSlow)
        evaluator.respond(1, Self.response([("region", "eu"), ("size", "small")]))
        await until { !model.form.hasUnevaluatedValues }
        #expect(!model.form.isSlow)
        sleepGate.release()
        await until { sleepGate.pending == 0 }
        await Task.yield()
        #expect(!model.form.isSlow)
    }

    @Test("A failed evaluation ends the slow wait")
    func aFailedEvaluationEndsTheWait() async {
        let server = CreateServer()
        server.presets = [
            TemplateVersionPreset(id: "p", name: "P", parameters: [.init(name: "region", value: "eu")], isDefault: false)
        ]
        let sleepGate = SleepGate()
        let requestGate = SleepGate()
        let model = server.model(sleep: { await sleepGate.sleep($0) })
        model.load()
        await settle(model)
        server.evaluation = { _ in
            await requestGate.sleep(.zero)
            throw URLError(.badServerResponse)
        }
        model.selectPreset("p")
        await until { sleepGate.pending == 1 }
        await until { requestGate.pending == 1 }
        sleepGate.release()
        await until { model.form.isSlow }
        requestGate.release()
        await until { model.form.evaluationError != nil }
        #expect(!model.form.isSlow)
    }

    @Test("A second evaluation keeps the original slow timer")
    func aSecondEvaluationKeepsTheTimer() async {
        let server = CreateServer()
        server.defaults = [("region", "us")]
        server.presets = [
            TemplateVersionPreset(id: "p", name: "P", parameters: [
                .init(name: "region", value: "eu"), .init(name: "size", value: "large"),
            ], isDefault: false)
        ]
        let sleepGate = SleepGate()
        let model = server.model(sleep: { await sleepGate.sleep($0) })
        model.load()
        await settle(model)
        let evaluator = EvaluateServer()
        server.evaluation = { values in await evaluator.evaluate(values) }
        model.selectPreset("p")
        await until { evaluator.isWaiting(1) }
        await until { sleepGate.pending == 1 }
        sleepGate.release()
        await until { model.form.isSlow }
        evaluator.respond(1, Self.response([("region", "eu"), ("size", "small")]))
        await until { evaluator.isWaiting(2) }
        #expect(model.form.isSlow)
        #expect(evaluator.requests.last == ["region": "eu", "size": "large"])
        evaluator.respond(2, Self.response([("region", "eu"), ("size", "large")]))
        await until { !model.form.isSlow }
        #expect(!model.form.isSlow)
        #expect(evaluator.requests.count == 2)
    }

    @Test("A create without an answer reads the list again")
    func createFailureInvalidatesWorkspaceList() async {
        let server = CreateServer()
        let calls = CallLog()
        let observations = QueryObservations(cache: server.cache)
        observations.observe(QueryDefinition<WorkspacesResponse>(key: .workspaces(q: "owner:me")) {
            calls.append("workspaces")
            return WorkspacesResponse(workspaces: [], count: 0)
        })
        await until { calls.calls.count == 1 }
        let model = await server.loaded()
        server.createError = URLError(.timedOut)
        model.name = "web"
        model.submit()
        await until { model.submitError != nil }
        await until { calls.calls.count == 2 }
    }

    @Test("Creating sends the name and the active version for the user, and hands on the workspace")
    func create() async throws {
        let server = CreateServer()
        server.immutable = ["size"]
        let model = await server.loaded()
        #expect(!model.canSubmit)
        // An immutable parameter takes its value now.
        model.form.setValue("large", for: "size")
        await settle(model)
        model.name = "web"
        #expect(model.canSubmit)
        model.submit()
        #expect(model.isCreating && !model.canSubmit)
        await until { model.created != nil }
        #expect(server.created.first?.user == "me")
        #expect(server.created.first?.request == CreateWorkspaceRequest(
            templateVersionID: "v2", name: "web",
            richParameterValues: [.init(name: "region", value: "us"), .init(name: "size", value: "large")]
        ))
    }

    @Test("Submitting commits a tag draft, evaluates it, and sends the derived values")
    func submitEvaluatesTagDraft() async throws {
        let server = tagServer()
        let model = await server.loaded()
        model.name = "web"
        model.form.setTagDraft("ios", for: "tags")
        model.submit()
        await until { model.created != nil }
        #expect(server.evaluated.last?["tags"] == #"["ios"]"#)
        let calls = server.log.calls
        #expect(calls.last == "create")
        #expect(calls.dropLast().last == "evaluate")
        let request = try #require(server.created.first?.request)
        #expect(request.richParameterValues == [
            .init(name: "region", value: "eu"),
            .init(name: "size", value: "small"),
            .init(name: "tags", value: #"["ios"]"#),
        ])
    }

    @Test("An evaluation diagnostic prevents creation and leaves the form editable")
    func submitTagDraftDiagnostic() async {
        let server = tagServer()
        let model = await server.loaded()
        model.name = "web"
        server.diagnostics["size"] = FriendlyDiagnostic(severity: .error, summary: "Invalid size", detail: "")
        model.form.setTagDraft("ios", for: "tags")
        model.submit()
        await until { !model.isCreating }
        #expect(server.evaluated.last?["tags"] == #"["ios"]"#)
        #expect(server.created.isEmpty)
        #expect(!model.isCreating && model.canEdit)
        #expect(model.form.rows.allSatisfy { !$0.disabled })
    }

    @Test("Submitting without a tag draft does not evaluate again")
    func submitWithoutTagDraftDoesNotEvaluate() async throws {
        let server = CreateServer()
        let model = await server.loaded()
        model.name = "web"
        let evaluations = server.evaluated.count
        model.submit()
        await until { model.created != nil }
        #expect(server.evaluated.count == evaluations)
    }

    @Test("A refused workspace keeps the form, and a new name clears the error")
    func createFails() async throws {
        let server = CreateServer()
        server.createError = APIError.http(status: 409, response: APIErrorResponse(
            message: "Workspace \"web\" already exists.",
            validations: [ValidationError(field: "name", detail: "This value is already in use and should be unique.")]
        ), body: nil)
        let model = await server.loaded()
        model.name = "web"
        model.submit()
        await until { !model.isCreating }
        #expect(model.formErrorText?.title == "Workspace \"web\" already exists.")
        #expect(model.created == nil && model.canSubmit)
        model.name = "web2"
        #expect(model.formErrorText == nil)
    }

    @Test("A preset parameter with a problem shows, and holds the submit back")
    func presetDiagnostic() async {
        let server = CreateServer()
        server.presets = [TemplateVersionPreset(id: "p", name: "P", parameters: [.init(name: "size", value: "huge")], isDefault: true)]
        server.diagnostics["size"] = FriendlyDiagnostic(severity: .error, summary: "Not an option", detail: "")
        let model = await server.loaded()
        model.name = "web"
        #expect(model.rows.map(\.name) == ["region", "size"])
        #expect(model.rows.last?.disabled == true)
        #expect(!model.canSubmit)
    }

    @Test("A required sign-in holds the submit back until the browser finished it")
    func requiredSignIn() async {
        let server = CreateServer()
        server.auth = [
            TemplateVersionExternalAuth(id: "github", displayName: "GitHub", authenticateURL: "https://x", authenticated: false),
            TemplateVersionExternalAuth(id: "jira", displayName: "Jira", authenticateURL: "https://y", authenticated: false, optional: true),
        ]
        let model = await server.loaded()
        model.name = "web"
        model.form.setValue("eu", for: "region")
        await settle(model)
        #expect(!model.canSubmit)
        server.auth[0].authenticated = true
        model.waitForSignIn("github")
        await until { model.signIns["github"] == .idle }
        #expect(model.canSubmit)
        #expect(model.form.value("region") == "eu")
    }

    @Test("A sign-in is given up after a minute, and can be checked again")
    func abandonedSignIn() async {
        let server = CreateServer()
        server.auth = [TemplateVersionExternalAuth(id: "github", displayName: "GitHub", authenticateURL: "https://x", authenticated: false)]
        let model = await server.loaded()
        let before = server.authReads
        model.waitForSignIn("github")
        await until { model.signIns["github"] == .abandoned }
        #expect(server.authReads - before == 60)
        server.auth[0].authenticated = true
        model.waitForSignIn("github")
        await until { model.hasRequiredSignIns }
    }

    @Test("The first missing thing is named")
    func theFirstMissingThingIsNamed() async {
        let server = CreateServer()
        server.auth = [
            TemplateVersionExternalAuth(id: "github", displayName: "GitHub", authenticateURL: "https://x", authenticated: false),
            TemplateVersionExternalAuth(id: "jira", displayName: "Jira", authenticateURL: "https://y", authenticated: false, optional: true),
        ]
        let model = await server.loaded()
        #expect(model.blocker == .name)
        #expect(model.blockerText == "Enter a workspace name")
        #expect(model.canSubmit || model.blocker != nil || !model.canEdit)
        model.name = "a b"
        #expect(model.blocker == .invalidName)
        #expect(model.blockerText == "Check the workspace name")
        #expect(model.canSubmit || model.blocker != nil || !model.canEdit)
        model.name = "web"
        #expect(model.blocker == .signIn(id: "github", name: "GitHub"))
        #expect(model.blockerText == "Sign in to GitHub first")
        #expect(model.canSubmit || model.blocker != nil || !model.canEdit)
        server.auth[0].authenticated = true
        await model.refreshExternalAuth()
        #expect(model.blocker == nil)
        #expect(model.canSubmit)
    }

    @Test("A parameter that blocks is named")
    func aParameterThatBlocksIsNamed() async {
        let requiredServer = CreateServer()
        requiredServer.diagnostics["region"] = FriendlyDiagnostic(severity: .error, summary: "Required", code: "required")
        let required = await requiredServer.loaded()
        required.name = "web"
        #expect(required.blocker == .missingParameter(name: "region", title: "region"))
        #expect(required.blockerText == "Fill in region")
        #expect(required.canSubmit || required.blocker != nil || !required.canEdit)

        let invalidServer = CreateServer()
        invalidServer.diagnostics["region"] = FriendlyDiagnostic(severity: .error, summary: "Invalid")
        let invalid = await invalidServer.loaded()
        invalid.name = "web"
        #expect(invalid.blocker == .invalidParameter(name: "region", title: "region"))
        #expect(invalid.blockerText == "Check region")
        #expect(invalid.canSubmit || invalid.blocker != nil || !invalid.canEdit)

        let regexServer = CreateServer()
        regexServer.evaluation = { _ in
            var response = Self.response([("region", "US"), ("size", "small")])
            response.parameters[0].validations = [PreviewParameterValidation(regex: "^[a-z]+$")]
            response.parameters[0].diagnostics = [FriendlyDiagnostic(severity: .error, summary: "Invalid")]
            return response
        }
        let regex = await regexServer.loaded()
        regex.name = "web"
        #expect(regex.blocker == .invalidParameter(name: "region", title: "region"))
        #expect(regex.canSubmit || regex.blocker != nil || !regex.canEdit)

        var validResponse = Self.response([("region", "US"), ("size", "small")])
        validResponse.parameters[0].validations = [PreviewParameterValidation(regex: "^[a-z]+$")]
        regex.form.apply(validResponse)
        #expect(regex.form.isValid)
        #expect(regex.canSubmit)
    }

    @Test("Nothing is named while an evaluation runs")
    func nothingIsNamedWhileAnEvaluationRuns() async {
        let server = CreateServer()
        let model = await server.loaded()
        model.name = "web"
        let requestGate = SleepGate()
        server.evaluation = { _ in
            await requestGate.sleep(.zero)
            throw URLError(.badServerResponse)
        }
        model.form.setValue("eu", for: "region")
        await until { requestGate.pending == 1 }
        #expect(model.blocker == nil)
        requestGate.release()
        await until { model.form.evaluationError != nil }
        #expect(model.blocker == .form)
        #expect(model.canSubmit || model.blocker != nil || !model.canEdit)
    }

    @Test("A grey button always has a reason")
    func aGreyButtonAlwaysHasAReason() async {
        let loading = CreateServer().model()
        #expect(!loading.canSubmit && (loading.blocker != nil || !loading.canEdit))
        let server = CreateServer()
        let model = await server.loaded()
        model.name = "web"
        #expect(model.canSubmit || model.blocker != nil || !model.canEdit)
        model.submit()
        #expect(model.isCreating)
        #expect(model.canSubmit || model.blocker != nil || !model.canEdit)
        await until { model.created != nil }
        #expect(model.canSubmit || model.blocker != nil || !model.canEdit)
    }

    @Test("A failed load can be retried")
    func loadFails() async {
        let server = CreateServer()
        var service = server.service
        let calls = CallLog()
        service.presets = { _ in
            calls.append("presets")
            if calls.calls.count == 1 { throw URLError(.timedOut) }
            return []
        }
        let model = CreateWorkspaceModel(
            template: server.template, userID: "me", deploymentURL: URL(string: "https://coder.example.com")!, service: service, cache: QueryCache()
        )
        model.load()
        await until { model.phase == .failed }
        #expect(model.errorText != nil)
        await Task.yield()
        model.load()
        await until { model.phase == .loaded }
        #expect(model.dashboardURL.absoluteString == "https://coder.example.com/templates/acme/go/workspace")
    }

    @Test("Suggested names are valid")
    func suggestions() {
        let model = CreateServer().model()
        for _ in 0..<200 {
            model.name = WorkspaceNameGenerator.make()
            #expect(model.nameError == nil, "\(model.name)")
        }
    }
}

@MainActor
struct WorkspaceTemplatesModelTests {
    private func model(
        _ templates: [Template], allowed: Set<String>, remembersCreate: Bool = false,
        onAnswer: @escaping @MainActor (Bool) -> Void = { _ in }
    ) -> WorkspaceTemplatesModel {
        var service = CreateServer().service
        service.templates = { templates }
        service.creatableOrganizations = { ids, user in
            #expect(user == "me")
            return ids.intersection(allowed)
        }
        return WorkspaceTemplatesModel(
            service: service, userID: "me", deploymentURL: URL(string: "https://x")!, cache: QueryCache(),
            remembersCreate: remembersCreate, onAnswer: onAnswer
        )
    }

    private func template(_ name: String, _ organization: String, users: Int, title: String = "") -> Template {
        Template(
            id: name, organizationID: organization, organizationName: organization, name: name, displayName: title,
            activeVersionID: "v", activeUserCount: users
        )
    }

    @Test("Only templates of organizations the user may create in, the most used first")
    func filterAndOrder() async {
        let model = model(
            [template("a", "one", users: 1), template("b", "two", users: 9), template("c", "one", users: 5), template("d", "one", users: 1)],
            allowed: ["one"]
        )
        #expect(!model.canCreate)
        await model.refresh()
        #expect(model.templates?.map(\.name) == ["c", "a", "d"])
        #expect(model.canCreate && !model.isDenied)
    }

    @Test("Without permission the entry points stay hidden; without templates nobody is denied")
    func denied() async {
        let denied = model([template("a", "one", users: 1)], allowed: [])
        await denied.refresh()
        #expect(!denied.canCreate && denied.isDenied)
        let empty = model([], allowed: ["one"])
        await empty.refresh()
        #expect(!empty.canCreate && !empty.isDenied)
    }

    @Test("Template creation is limited to the requested organization")
    func organizationScope() async {
        let model = model(
            [template("a", "one", users: 1), template("b", "two", users: 9)],
            allowed: ["one", "two"]
        )
        #expect(model.templates(in: nil) == nil)
        #expect(model.templates(in: "one") == nil)
        #expect(!model.canCreate(in: nil))
        #expect(!model.canCreate(in: "one"))
        await model.refresh()
        #expect(model.templates(in: nil)?.map(\.name) == ["b", "a"])
        #expect(model.templates(in: "one")?.map(\.name) == ["a"])
        #expect(model.templates(in: "two")?.map(\.name) == ["b"])
        #expect(model.templates(in: "three")?.isEmpty == true)
        #expect(model.canCreate(in: nil))
        #expect(model.canCreate(in: "one"))
        #expect(model.canCreate(in: "two"))
        #expect(!model.canCreate(in: "three"))
    }

    @Test("Search takes either name; a missing count reads as nobody")
    func searchAndCount() {
        let go = template("docker-go", "one", users: -1, title: "Go on Docker")
        #expect(WorkspaceTemplatesModel.matches(go, "GO ON"))
        #expect(WorkspaceTemplatesModel.matches(go, "docker-"))
        #expect(!WorkspaceTemplatesModel.matches(go, "node"))
        #expect(WorkspaceTemplatesModel.developers(go) == "No developers")
        #expect(WorkspaceTemplatesModel.developers(template("x", "one", users: 1)) == "1 developer")
        #expect(WorkspaceTemplatesModel.developers(template("x", "one", users: 3)) == "3 developers")
    }

    @Test func rememberedYes() async {
        var service = CreateServer().service
        service.templates = {
            try await Task.sleep(for: .seconds(1000))
            return []
        }
        let model = WorkspaceTemplatesModel(
            service: service, userID: "me", deploymentURL: URL(string: "https://x")!, cache: QueryCache(),
            remembersCreate: true
        )
        #expect(model.canCreate)
        let task = Task { await model.refresh() }
        await Task.yield()
        #expect(model.canCreate)
        #expect(!model.canCreate(in: "one"))
        task.cancel()
    }

    @Test func aNoReplacesARememberedYes() async {
        var answers: [Bool] = []
        let model = model([template("a", "one", users: 1)], allowed: [], remembersCreate: true,
            onAnswer: { answers.append($0) })
        await model.refresh()
        #expect(!model.canCreate)
        #expect(answers == [false])
    }

    @Test func aYesIsRemembered() async {
        var answers: [Bool] = []
        let model = model([template("a", "one", users: 1)], allowed: ["one"], onAnswer: { answers.append($0) })
        await model.refresh()
        #expect(answers == [true])
    }

    @Test func aFailedLoadKeepsTheRememberedAnswer() async {
        var service = CreateServer().service
        service.templates = { throw URLError(.timedOut) }
        var answers: [Bool] = []
        let model = WorkspaceTemplatesModel(
            service: service, userID: "me", deploymentURL: URL(string: "https://x")!, cache: QueryCache(),
            remembersCreate: true, onAnswer: { answers.append($0) }
        )
        await model.refresh()
        #expect(model.canCreate)
        #expect(answers.isEmpty)
    }

    @Test func rememberedAnswerStaysOffline() async {
        let offline = Flag(true)
        let answer = template("a", "one", users: 1)
        var service = CreateServer().service
        service.templates = {
            if offline.value {
                throw APIError.transport(code: -1009, description: "")
            }
            return [answer]
        }
        service.creatableOrganizations = { ids, _ in ids }
        let model = WorkspaceTemplatesModel(
            service: service, userID: "me", deploymentURL: URL(string: "https://x")!, cache: QueryCache(),
            remembersCreate: true
        )
        model.isServerUnreachable = { offline.value }
        await model.refresh()
        #expect(model.templates == nil)
        #expect(model.canCreate)
        #expect(model.isOffline)

        offline.value = false
        await model.refresh()
        #expect(model.templates?.map(\.name) == ["a"])
    }
}
