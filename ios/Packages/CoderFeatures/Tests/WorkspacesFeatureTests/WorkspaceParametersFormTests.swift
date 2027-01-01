import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import WorkspacesFeature

/// Answers each evaluation when the test says so, in any order.
final class EvaluateServer: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [Int: CheckedContinuation<DynamicParametersResponse, Never>] = [:]
    private var inputs: [[String: String]] = []
    /// Answers right away from the inputs while set.
    var automatic: (@Sendable ([String: String]) -> DynamicParametersResponse)?

    var requests: [[String: String]] { lock.withLock { inputs } }

    func evaluate(_ values: [WorkspaceBuildParameter]) async -> DynamicParametersResponse {
        let dictionary = Dictionary(values.map { ($0.name, $0.value) }) { _, later in later }
        let (number, automatic) = lock.withLock { () -> (Int, (@Sendable ([String: String]) -> DynamicParametersResponse)?) in
            inputs.append(dictionary)
            return (inputs.count, self.automatic)
        }
        if let automatic { return automatic(dictionary) }
        return await withCheckedContinuation { continuation in
            lock.withLock { waiting[number] = continuation }
        }
    }

    func isWaiting(_ number: Int) -> Bool { lock.withLock { waiting[number] != nil } }

    func respond(_ number: Int, _ response: DynamicParametersResponse) {
        let continuation = lock.withLock { waiting.removeValue(forKey: number) }
        continuation?.resume(returning: response)
    }
}

/// A debounce that waits until the test lets it through.
final class SleepGate: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var slept: [Duration] = []

    var durations: [Duration] { lock.withLock { slept } }
    var pending: Int { lock.withLock { waiting.count } }

    func sleep(_ duration: Duration) async {
        await withCheckedContinuation { continuation in
            lock.withLock {
                slept.append(duration)
                waiting.append(continuation)
            }
        }
    }

    func release() {
        let all = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            defer { waiting = [] }
            return waiting
        }
        all.forEach { $0.resume() }
    }
}

@MainActor
@Suite("Workspace parameters form")
struct WorkspaceParametersFormTests {
    let dashboard = URL(string: "https://coder.example.com/@jordan/maintainer/settings/parameters")!

    nonisolated static func value(_ string: String) -> NullHCLString { NullHCLString(value: string, valid: true) }

    /// The demo's kind of template: a branch, CPU cores 2 to 16, a region,
    /// a switch, a slider, an immutable image and a masked token.
    nonisolated static func parameters(_ inputs: [String: String] = [:]) -> [PreviewParameter] {
        func v(_ name: String, _ fallback: String) -> NullHCLString { value(inputs[name] ?? fallback) }
        let cpu = inputs["cpu"] ?? "4"
        let cpuValid = Int(cpu).map { (2...16).contains($0) } ?? false
        return [
            PreviewParameter(name: "branch", ephemeral: false, value: v("branch", "main"), order: 1, formType: "input"),
            PreviewParameter(
                name: "cpu", ephemeral: false, value: v("cpu", "4"), order: 2, formType: "input", type: "number",
                validations: [PreviewParameterValidation(error: "Between {min} and {max}", min: 2, max: 16)],
                diagnostics: cpuValid ? [] : [FriendlyDiagnostic(
                    severity: .error, summary: "Invalid parameter value according to 'validation' block", detail: "Between 2 and 16"
                )]
            ),
            PreviewParameter(
                name: "region", ephemeral: false, value: v("region", "eu"),
                options: [
                    PreviewParameterOption(name: "Europe", value: value("eu")),
                    PreviewParameterOption(name: "United States", value: value("us")),
                ],
                order: 3, formType: "dropdown"
            ),
            PreviewParameter(name: "jetbrains", ephemeral: false, value: v("jetbrains", "false"), order: 4, formType: "switch", type: "bool"),
            PreviewParameter(
                name: "memory", ephemeral: false, value: v("memory", "8"), order: 5, formType: "slider", type: "number",
                validations: [PreviewParameterValidation(min: 4, max: 32)]
            ),
            PreviewParameter(name: "image", ephemeral: false, value: v("image", "ubuntu"), mutable: false, order: 6, formType: "input"),
            PreviewParameter(
                name: "token", ephemeral: false, value: v("token", "s3cret"), order: 7, formType: "input",
                styling: PreviewParameterStyling(maskInput: true)
            ),
        ]
    }

    nonisolated static let built = [
        WorkspaceBuildParameter(name: "branch", value: "main"),
        WorkspaceBuildParameter(name: "cpu", value: "4"),
        WorkspaceBuildParameter(name: "region", value: "eu"),
        WorkspaceBuildParameter(name: "jetbrains", value: "false"),
        WorkspaceBuildParameter(name: "memory", value: "8"),
        WorkspaceBuildParameter(name: "image", value: "ubuntu"),
        WorkspaceBuildParameter(name: "token", value: "s3cret"),
    ]

    nonisolated static func echo(_ inputs: [String: String]) -> DynamicParametersResponse {
        DynamicParametersResponse(id: 0, parameters: parameters(inputs))
    }

    struct Harness {
        let model: WorkspaceParametersModel
        let actions: WorkspaceActionsModel
        let log: CallLog
        let evaluator: EvaluateServer
        let store: WorkspaceSequenceStore
    }

    func harness(
        _ workspace: Workspace,
        permissions: AuthorizationResponse = [AuthorizationRequest.WorkspacePermission.updateWorkspace: true],
        script: BuildScript = BuildScript([:]),
        requestedVersionID: String? = nil,
        evaluator: EvaluateServer = { let server = EvaluateServer(); server.automatic = { echo($0) }; return server }(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in },
        configure: (inout WorkspacesService) -> Void = { _ in }
    ) -> Harness {
        let log = CallLog()
        var service = stubService(workspace, log: log, script: script)
        service.buildParameters = { _ in Self.built }
        service.evaluateParameters = { version, _, values in
            log.append("evaluate \(version)")
            return await evaluator.evaluate(values)
        }
        service.startWithParameters = { _, version, values in
            log.append("start \(version) \(values.map { "\($0.name)=\($0.value)" }.joined(separator: ","))")
            return build(from: workspace, number: workspace.latestBuild.buildNumber + 2, transition: .start)
        }
        service.templateVersion = { id in
            log.append("version \(id)")
            return TemplateVersion(id: id, name: "v13", message: "")
        }
        configure(&service)
        let store = WorkspaceSequenceStore.memory()
        let actions = WorkspaceActionsModel(
            cache: QueryCache(), service: service, deploymentURL: URL(string: "https://coder.example.com")!, isOwner: false,
            registry: WorkspaceSequenceRegistry(store: store), sleep: { _ in }
        )
        let model = WorkspaceParametersModel(
            workspace: workspace, service: service, dashboardURL: dashboard, actions: actions, permissions: { permissions },
            requestedVersionID: requestedVersionID, sleep: sleep
        )
        return Harness(model: model, actions: actions, log: log, evaluator: evaluator, store: store)
    }

    func loaded(_ h: Harness) async {
        h.model.load()
        await until { h.model.phase == .loaded }
    }

    func stopped() throws -> Workspace {
        try Fixture.workspace {
            $0.latestBuild.status = .stopped
            $0.latestBuild.transition = .stop
        }
    }

    // MARK: Form

    @Test("Each form type gets its control; immutable and read-only forms take no input")
    func controlsFollowFormType() async throws {
        let h = harness(try Fixture.workspace())
        await loaded(h)
        #expect(h.model.isForm)
        #expect(h.model.canEdit)
        #expect(h.model.form.rows.map(\.control) == [
            .text(masked: false), .number(min: 2, max: 16), .dropdown(Self.parameters()[2].options), .toggle, .slider(min: 4, max: 32),
            .text(masked: false), .text(masked: true),
        ])
        #expect(h.model.form.rows.map(\.disabled) == [false, false, false, false, false, true, false])
        #expect(!h.model.needsDashboard)

        let control = ParameterForm.control
        #expect(control(PreviewParameter(name: "a", ephemeral: false, formType: "textarea", styling: .init(maskInput: true))) == .textArea(masked: true))
        #expect(control(PreviewParameter(name: "a", ephemeral: false, formType: "radio")) == .radio([]))
        #expect(control(PreviewParameter(name: "a", ephemeral: false, formType: "checkbox", styling: .init(label: "Agree"))) == .checkbox(label: "Agree"))
        #expect(control(PreviewParameter(name: "a", ephemeral: false, formType: "slider")) == .slider(min: 0, max: 100))
        #expect(control(PreviewParameter(name: "a", ephemeral: false, formType: "input", styling: .init(maskInput: true), type: "number")) == .number(min: nil, max: nil))
        #expect(control(PreviewParameter(name: "a", ephemeral: false, formType: "error")) == .error)
        let options = [PreviewParameterOption(name: "A", value: Self.value("a"))]
        #expect(control(PreviewParameter(name: "a", ephemeral: false, options: options, formType: "multi-select")) == .multiSelect(options))
        #expect(control(PreviewParameter(name: "a", ephemeral: false, formType: "tag-select")) == .tags)
        #expect(control(PreviewParameter(name: "a", ephemeral: false, formType: "key-value")) == .readOnly)
    }

    @Test("Without updateWorkspace the screen stays read-only with the dashboard link")
    func readOnlyWithoutPermission() async throws {
        let h = harness(try Fixture.workspace(), permissions: [AuthorizationRequest.WorkspacePermission.updateWorkspace: false])
        await loaded(h)
        #expect(!h.model.isForm)
        #expect(!h.model.canEdit)
        #expect(h.model.needsDashboard)
        #expect(h.model.form.rows.allSatisfy { $0.control == .readOnly && $0.disabled })
        h.model.form.setValue("dev", for: "branch")
        #expect(h.model.form.value("branch") == "main")
    }

    @Test("List fields are part of the form, so it needs no dashboard link; an unknown form type still does")
    func listFieldsNeedNoDashboard() async throws {
        let evaluator = EvaluateServer()
        evaluator.automatic = { _ in
            DynamicParametersResponse(id: 0, parameters: [
                PreviewParameter(name: "ides", ephemeral: false, formType: "multi-select", type: "list(string)"),
                PreviewParameter(name: "labels", ephemeral: false, formType: "tag-select", type: "list(string)"),
            ])
        }
        let h = harness(try Fixture.workspace(), evaluator: evaluator)
        await loaded(h)
        #expect(h.model.isForm)
        #expect(!h.model.needsDashboard)

        let unknown = EvaluateServer()
        unknown.automatic = { _ in DynamicParametersResponse(id: 0, parameters: [PreviewParameter(name: "pairs", ephemeral: false, formType: "key-value")]) }
        let other = harness(try Fixture.workspace(), evaluator: unknown)
        await loaded(other)
        #expect(other.model.needsDashboard)
    }

    @Test("Leaving asks only while a field differs from what it was, and never once the build was asked for")
    func leavingWithEditsAsks() async throws {
        let h = harness(try stopped())
        await loaded(h)
        #expect(!h.model.asksBeforeLeaving)
        h.model.form.setValue("dev", for: "branch")
        #expect(h.model.asksBeforeLeaving)
        await until { !h.model.form.hasUnevaluatedValues }
        #expect(h.model.asksBeforeLeaving)
        h.model.form.setValue("main", for: "branch")
        #expect(!h.model.asksBeforeLeaving)
        h.model.form.setTagDraft("new", for: "labels")
        #expect(h.model.asksBeforeLeaving)
        h.model.form.setTagDraft("", for: "labels")

        h.model.form.setValue("dev", for: "branch")
        await until { h.model.canSubmit }
        h.model.submit()
        #expect(!h.model.asksBeforeLeaving)
        await until { h.model.finished }
        #expect(!h.model.asksBeforeLeaving)
    }

    @Test("A typed field waits 500 ms before it is evaluated; a switch is evaluated at once")
    func typedFieldsDebounce() async throws {
        let gate = SleepGate()
        let h = harness(try Fixture.workspace(), sleep: { await gate.sleep($0) })
        await loaded(h)
        h.model.form.setValue("dev", for: "branch")
        await until { gate.pending == 1 }
        #expect(gate.durations == [.milliseconds(500)])
        #expect(h.evaluator.requests.count == 1)
        gate.release()
        await until { h.evaluator.requests.count == 2 }
        #expect(h.evaluator.requests.last?["branch"] == "dev")
        #expect(h.evaluator.requests.last?["token"] == "s3cret")

        h.model.form.setValue("true", for: "jetbrains")
        await until { h.evaluator.requests.count == 3 }
        #expect(gate.durations.count == 1)
        #expect(h.model.form.value("jetbrains") == "true")
    }

    @Test("A late response cannot overwrite a value the user just typed")
    func lateResponseCannotOverwriteTypedValue() async throws {
        let evaluator = EvaluateServer()
        let gate = SleepGate()
        let h = harness(try Fixture.workspace(), evaluator: evaluator, sleep: { await gate.sleep($0) })
        var inputs = Dictionary(Self.built.map { ($0.name, $0.value) }) { _, later in later }
        func answer(_ tag: String) -> DynamicParametersResponse {
            DynamicParametersResponse(id: 0, diagnostics: [FriendlyDiagnostic(severity: .warning, summary: tag)], parameters: Self.parameters(inputs))
        }
        h.model.load()
        await until { evaluator.isWaiting(1) }
        evaluator.respond(1, answer("1"))
        await until { h.model.phase == .loaded }

        // The switch goes out as request 2. While it is out, the user types
        // a branch, whose request waits for the debounce.
        h.model.form.setValue("true", for: "jetbrains")
        await until { evaluator.isWaiting(2) }
        h.model.form.setValue("feature", for: "branch")
        await until { gate.pending == 1 }
        // Request 2's answer holds the old branch. It is the newest answer,
        // so it is applied, but the edited branch keeps the typed value.
        inputs["jetbrains"] = "true"
        evaluator.respond(2, answer("2"))
        await until { h.model.form.diagnostics.first?.summary == "2" }
        #expect(h.model.form.value("branch") == "feature")
        #expect(!h.model.canSubmit)

        // Request 3 carries the branch, request 4 a CPU count the server
        // rejects. Request 3's answer arrives after request 4's.
        gate.release()
        await until { evaluator.isWaiting(3) }
        h.model.form.setValue("40", for: "cpu")
        await until { gate.pending == 1 }
        gate.release()
        await until { evaluator.isWaiting(4) }
        inputs["branch"] = "feature"
        inputs["cpu"] = "40"
        evaluator.respond(4, answer("4"))
        await until { h.model.form.diagnostics.first?.summary == "4" }
        inputs["cpu"] = "4"
        inputs["branch"] = "main"
        evaluator.respond(3, answer("3"))
        try await Task.sleep(for: .milliseconds(50))
        #expect(h.model.form.diagnostics.first?.summary == "4")
        #expect(h.model.form.value("branch") == "feature")
        #expect(h.model.form.value("cpu") == "40")
        #expect(h.model.form.rows.first { $0.name == "cpu" }?.diagnostics.map(\.detail) == ["Between 2 and 16"])
        #expect(!h.model.canSubmit)
    }

    @Test("A value the response no longer matches, an error diagnostic or a failed validation holds the submit back")
    func submitNeedsEvaluatedValidValues() async throws {
        let gate = SleepGate()
        let h = harness(try stopped(), sleep: { await gate.sleep($0) })
        await loaded(h)
        #expect(h.model.canSubmit)
        h.model.form.setValue("dev", for: "branch")
        #expect(!h.model.canSubmit)
        await until { gate.pending == 1 }
        gate.release()
        await until { h.model.canSubmit }

        let number = Self.parameters()[1]
        #expect(ParameterForm.passesValidation(number, value: "16"))
        #expect(!ParameterForm.passesValidation(number, value: "17"))
        #expect(!ParameterForm.passesValidation(number, value: ""))
        // As `Number("x")`: no comparison fails, the server's diagnostic reports it.
        #expect(ParameterForm.passesValidation(number, value: "x"))
        var branchResponse = DynamicParametersResponse(id: 0, parameters: Self.parameters(["branch": "Dev"]))
        branchResponse.parameters[0].validations = [PreviewParameterValidation(error: "e", regex: "^[a-z]+$")]
        branchResponse.parameters[0].diagnostics = [FriendlyDiagnostic(severity: .error, summary: "Invalid")]
        h.model.form.start(branchResponse, built: [])
        #expect(!h.model.form.hasUnevaluatedValues)
        #expect(!h.model.canSubmit)

        branchResponse.parameters[0].diagnostics = []
        h.model.form.start(branchResponse, built: [])
        #expect(h.model.form.isValid)
        #expect(h.model.canSubmit)

        h.model.form.apply(DynamicParametersResponse(id: 0, diagnostics: [FriendlyDiagnostic(severity: .warning, summary: "w")], parameters: Self.parameters(["branch": "dev"])))
        #expect(h.model.canSubmit)
        h.model.form.apply(DynamicParametersResponse(id: 0, diagnostics: [FriendlyDiagnostic(severity: .error, summary: "e")], parameters: Self.parameters(["branch": "dev"])))
        #expect(!h.model.canSubmit)
    }

    @Test("A string pattern is left to the server")
    func stringPatternIsLeftToServer() async throws {
        let h = harness(try Fixture.workspace())
        await loaded(h)
        var response = DynamicParametersResponse(id: 0, parameters: Self.parameters())
        response.parameters[0].value = Self.value(String(repeating: "a", count: 40) + "!")
        response.parameters[0].validations = [PreviewParameterValidation(regex: "^(a+)+$")]
        h.model.form.start(response, built: [])
        let start = ContinuousClock.now
        let valid = h.model.form.isValid
        let elapsed = start.duration(to: .now)
        #expect(valid)
        #expect(elapsed < .milliseconds(500))
    }

    @Test("A build value that is no longer an option starts from the evaluation's value")
    func invalidBuildOptionUsesEvaluation() async throws {
        let evaluator = EvaluateServer()
        evaluator.automatic = { _ in DynamicParametersResponse(id: 0, parameters: Self.parameters()) }
        let h = harness(try Fixture.workspace(), evaluator: evaluator, configure: {
            $0.buildParameters = { _ in [WorkspaceBuildParameter(name: "region", value: "mars"), WorkspaceBuildParameter(name: "branch", value: "dev")] }
        })
        await loaded(h)
        #expect(evaluator.requests.first?["region"] == "mars")
        #expect(h.model.form.value("region") == "eu")
        #expect(h.model.form.value("branch") == "dev")
    }

    // MARK: Submit

    @Test("A stopped workspace starts with only the mutable values and the build's version")
    func stoppedStartsWithMutableValues() async throws {
        let workspace = try stopped()
        let h = harness(workspace)
        await loaded(h)
        #expect(h.model.submitLabel == "Update and start")
        h.model.submit()
        #expect(!h.model.confirmingRestart)
        #expect(h.model.submitLabel == "Starting workspace")
        await until { h.model.finished }
        #expect(h.log.calls.last == "start \(workspace.latestBuild.templateVersionID) branch=main,cpu=4,region=eu,jetbrains=false,memory=8,token=s3cret")
        #expect(!h.log.calls.contains { $0.hasPrefix("stop") })
    }

    @Test("A running workspace asks first, then stops, waits and starts with the values")
    func runningConfirmsThenRestarts() async throws {
        let workspace = try Fixture.workspace()
        let stop = workspace.latestBuild.buildNumber + 1
        let gate = SleepGate()
        let h = harness(workspace, script: BuildScript([stop: [.running, .succeeded]]), configure: { service in
            let stop = service.stop
            service.stop = { id in
                await gate.sleep(.zero)
                return try await stop(id)
            }
        })
        await loaded(h)
        #expect(h.model.submitLabel == "Update and restart")
        h.model.submit()
        #expect(h.model.confirmingRestart)
        #expect(!h.log.calls.contains { $0.hasPrefix("stop") })
        h.model.cancelRestart()
        #expect(!h.model.confirmingRestart)
        h.model.submit()
        h.model.confirmRestart()
        #expect(h.model.submitLabel == "Stopping workspace")
        #expect(!h.model.canEdit)
        await until { gate.pending == 1 }
        // The detail shows Restarting, with Cancel where the template allows it.
        #expect(h.actions.sequences[workspace.id] == .restart)
        gate.release()
        await until { h.model.finished }
        let calls = h.log.calls.filter { !$0.hasPrefix("evaluate") }
        #expect(calls == [
            "stop \(workspace.id)", "poll \(stop)", "poll \(stop)",
            "start \(workspace.latestBuild.templateVersionID) branch=main,cpu=4,region=eu,jetbrains=false,memory=8,token=s3cret",
        ])
        #expect(h.actions.sequences[workspace.id] == nil)
    }

    @Test("The restart's values are never written to the sequence store")
    func restartIsNeverPersisted() async throws {
        let workspace = try Fixture.workspace()
        let stop = workspace.latestBuild.buildNumber + 1
        let h = harness(workspace, script: BuildScript([stop: [.running, .running, .running, .succeeded]]))
        await loaded(h)
        h.model.submit()
        h.model.confirmRestart()
        await until { h.log.calls.contains("poll \(stop)") }
        #expect(h.store.load().isEmpty)
        await until { h.model.finished }
        #expect(h.store.load().isEmpty)
    }

    @Test("A canceled stop ends the restart without a start")
    func canceledStopBails() async throws {
        let workspace = try Fixture.workspace()
        let stop = workspace.latestBuild.buildNumber + 1
        let h = harness(workspace, script: BuildScript([stop: [.canceled]]))
        await loaded(h)
        h.model.submit()
        h.model.confirmRestart()
        await until { h.model.finished }
        #expect(!h.log.calls.contains { $0.hasPrefix("start") })
        #expect(h.model.formErrorText == nil)
        #expect(h.actions.sequences[workspace.id] == nil)
    }

    @Test("A failed start after the stop shows the server's error and that the workspace is stopped")
    func failedStartShowsError() async throws {
        let workspace = try Fixture.workspace()
        let h = harness(workspace, configure: {
            $0.startWithParameters = { _, _, _ in
                throw APIError.http(status: 400, response: APIErrorResponse(message: "Invalid build parameters.", detail: "cpu"), body: nil)
            }
        })
        await loaded(h)
        h.model.submit()
        h.model.confirmRestart()
        await until { h.model.formErrorText != nil }
        #expect(!h.model.finished)
        #expect(h.model.formErrorText?.title == "Invalid build parameters.")
        #expect(h.model.formErrorText?.detail == "cpu\nThe workspace was stopped and is still stopped.")
        #expect(h.model.canEdit)
    }

    @Test("A user held to the active version edits and builds against it")
    func requireActiveVersionUsesActive() async throws {
        let workspace = try Fixture.workspace {
            $0.latestBuild.status = .stopped
            $0.latestBuild.transition = .stop
            $0.templateRequireActiveVersion = true
            $0.templateActiveVersionID = "active-version"
            $0.outdated = true
        }
        let h = harness(workspace)
        await loaded(h)
        #expect(h.log.calls.first { $0.hasPrefix("evaluate ") } == "evaluate active-version")
        h.model.submit()
        await until { h.model.finished }
        #expect(h.log.calls.last?.hasPrefix("start active-version ") == true)

        let admin = harness(workspace, permissions: [
            AuthorizationRequest.WorkspacePermission.updateWorkspace: true,
            AuthorizationRequest.WorkspacePermission.updateWorkspaceVersion: true,
        ])
        await loaded(admin)
        #expect(admin.log.calls.first == "evaluate \(workspace.latestBuild.templateVersionID)")
    }

    @Test("A workspace that cannot take a build shows the form without input")
    func busyWorkspaceDisablesForm() async throws {
        let h = harness(try Fixture.workspace { $0.latestBuild.status = .starting })
        await loaded(h)
        #expect(h.model.isForm)
        #expect(!h.model.canEdit)
        #expect(!h.model.canSubmit)
        #expect(h.model.form.rows.allSatisfy { $0.disabled })
    }

    // MARK: Another version

    /// The next version: the region dropped "eu", the switch is gone, and
    /// an immutable tier is new.
    nonisolated static func nextVersion(_ inputs: [String: String]) -> DynamicParametersResponse {
        var parameters = parameters(inputs).filter { $0.name != "jetbrains" }
        let region = inputs["region"] ?? "us"
        parameters[2].options = [PreviewParameterOption(name: "United States", value: value("us"))]
        parameters[2].value = value(region)
        parameters[2].diagnostics = region == "us" ? [] : [FriendlyDiagnostic(
            severity: .error, summary: "Value must be a valid option", detail: "the value \"\(region)\" must be defined as one of options"
        )]
        parameters.append(PreviewParameter(name: "tier", ephemeral: false, value: value(inputs["tier"] ?? "standard"), mutable: false, order: 8, formType: "input"))
        return DynamicParametersResponse(id: 0, parameters: parameters)
    }

    func nextVersionHarness(_ workspace: Workspace, requestedVersionID: String? = "v13-id") -> Harness {
        let evaluator = EvaluateServer()
        evaluator.automatic = { Self.nextVersion($0) }
        return harness(workspace, requestedVersionID: requestedVersionID, evaluator: evaluator)
    }

    @Test("A requested version is the one the form evaluates, builds and names")
    func formTargetsGivenVersion() async throws {
        let h = nextVersionHarness(try stopped())
        await loaded(h)
        #expect(h.log.calls.contains("evaluate v13-id"))
        #expect(h.log.calls.contains("version v13-id"))
        #expect(h.model.versionNote == "Updating to template version v13.")
        h.model.form.setValue("us", for: "region")
        await until { h.model.canSubmit }
        h.model.submit()
        await until { h.model.finished }
        #expect(h.log.calls.last?.hasPrefix("start v13-id ") == true)
    }

    @Test("The version note shows only for a version other than the latest build's")
    func versionNoteOnlyWhenNotLatest() async throws {
        let workspace = try stopped()
        let latest = nextVersionHarness(workspace, requestedVersionID: workspace.latestBuild.templateVersionID)
        await loaded(latest)
        #expect(latest.model.versionNote == nil)
        #expect(!latest.log.calls.contains { $0.hasPrefix("version ") })

        let unnamed = harness(workspace, requestedVersionID: "v13-id", configure: {
            $0.templateVersion = { _ in throw URLError(.timedOut) }
        })
        await loaded(unnamed)
        #expect(unnamed.model.versionNote == nil)
        #expect(unnamed.log.calls.first == "evaluate v13-id")
    }

    @Test("A user held to the active version edits it whatever version was asked for")
    func heldToActiveVersionIgnoresRequestedVersion() async throws {
        let workspace = try Fixture.workspace {
            $0.latestBuild.status = .stopped
            $0.latestBuild.transition = .stop
            $0.templateRequireActiveVersion = true
            $0.templateActiveVersionID = "active-version"
            $0.outdated = true
        }
        let h = nextVersionHarness(workspace)
        await loaded(h)
        #expect(h.log.calls.contains("evaluate active-version"))
        #expect(!h.log.calls.contains("evaluate v13-id"))
    }

    @Test("A parameter the new version removed is not submitted")
    func removedParameterIsNotSubmitted() async throws {
        let h = nextVersionHarness(try stopped())
        await loaded(h)
        #expect(h.evaluator.requests.first?["jetbrains"] == "false")
        #expect(!h.model.form.rows.contains { $0.name == "jetbrains" })
        h.model.form.setValue("us", for: "region")
        await until { h.model.canSubmit }
        h.model.submit()
        await until { h.model.finished }
        #expect(h.log.calls.last == "start v13-id branch=main,cpu=4,region=us,memory=8,token=s3cret")
    }

    @Test("A value that is no longer an option holds the submit back until the user picks another")
    func droppedOptionNeedsNewChoice() async throws {
        let h = nextVersionHarness(try stopped())
        await loaded(h)
        let region = try #require(h.model.form.rows.first { $0.name == "region" })
        #expect(region.diagnostics.map(\.summary) == ["Value must be a valid option"])
        #expect(!h.model.canSubmit)
        #expect(!h.model.isBlocked)
        h.model.form.setValue("us", for: "region")
        await until { h.model.canSubmit }
        #expect(h.model.form.rows.first { $0.name == "region" }?.diagnostics.isEmpty == true)
    }

    @Test("A new immutable parameter takes its default and is not submitted")
    func newImmutableTakesDefault() async throws {
        let h = nextVersionHarness(try stopped())
        await loaded(h)
        #expect(h.model.form.value("tier") == "standard")
        #expect(h.model.form.rows.first { $0.name == "tier" }?.disabled == true)
        h.model.form.setValue("premium", for: "tier")
        #expect(h.model.form.value("tier") == "standard")
        h.model.form.setValue("us", for: "region")
        await until { h.model.canSubmit }
        h.model.submit()
        await until { h.model.finished }
        #expect(h.log.calls.last?.contains("tier") == false)
    }

    @Test("An immutable parameter with a diagnostic blocks the update")
    func immutableDiagnosticShowsBlocked() async throws {
        let evaluator = EvaluateServer()
        evaluator.automatic = { inputs in
            var response = Self.nextVersion(inputs)
            if let image = response.parameters.firstIndex(where: { $0.name == "image" }) {
                response.parameters[image].diagnostics = [FriendlyDiagnostic(severity: .error, summary: "Value must be a valid option")]
            }
            return response
        }
        let h = harness(try stopped(), requestedVersionID: "v13-id", evaluator: evaluator)
        await loaded(h)
        #expect(h.model.isBlocked)
        h.model.form.setValue("us", for: "region")
        await until { h.evaluator.requests.count == 2 }
        #expect(h.model.isBlocked)
        #expect(!h.model.canSubmit)
    }

    // MARK: Ephemeral

    /// The web's form short-circuits an ephemeral parameter to the
    /// evaluation's value (`DynamicParameter.tsx:670-677`), here the
    /// evaluation of the build's values, as the web's first message is.
    @Test("An ephemeral parameter takes the evaluation's value, shows its badge and is submitted")
    func ephemeralValueStartsFromEvaluationAndIsSubmitted() async throws {
        let evaluator = EvaluateServer()
        evaluator.automatic = { inputs in
            var response = Self.echo(inputs)
            response.parameters.append(PreviewParameter(
                name: "clean_cache", ephemeral: true, value: Self.value(inputs["clean_cache"] ?? "false"), order: 8, formType: "switch", type: "bool"
            ))
            return response
        }
        let h = harness(try stopped(), evaluator: evaluator, configure: {
            $0.buildParameters = { _ in Self.built + [WorkspaceBuildParameter(name: "clean_cache", value: "false")] }
        })
        await loaded(h)
        #expect(h.model.form.value("clean_cache") == "false")
        let row = try #require(h.model.form.rows.first { $0.name == "clean_cache" })
        #expect(row.ephemeral)
        #expect(row.control == .toggle)
        #expect(!row.disabled)
        h.model.form.setValue("true", for: "clean_cache")
        await until { h.evaluator.requests.count == 2 }
        await until { h.model.canSubmit }
        h.model.submit()
        await until { h.model.finished }
        #expect(h.log.calls.last?.hasSuffix(",token=s3cret,clean_cache=true") == true)
    }

    // MARK: Lists

    nonisolated static let ideOptions = [
        PreviewParameterOption(name: "VS Code", value: value("vscode")),
        PreviewParameterOption(name: "JetBrains", value: value("jetbrains")),
        PreviewParameterOption(name: "Docs", value: value("https://coder.com/docs")),
    ]

    /// A multi-select of IDEs and a tag-select of labels, echoing the inputs.
    nonisolated static func lists(_ inputs: [String: String], immutable: Bool = false) -> DynamicParametersResponse {
        DynamicParametersResponse(id: 0, parameters: [
            PreviewParameter(
                name: "ides", ephemeral: false, value: value(inputs["ides"] ?? #"["vscode"]"#), options: ideOptions,
                mutable: !immutable, order: 1, formType: "multi-select", type: "list(string)"
            ),
            PreviewParameter(
                name: "labels", ephemeral: false, value: value(inputs["labels"] ?? "[]"),
                mutable: !immutable, order: 2, formType: "tag-select", type: "list(string)"
            ),
        ])
    }

    func listHarness(
        _ built: [WorkspaceBuildParameter], immutable: Bool = false, running: Bool = false,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in }
    ) throws -> Harness {
        let evaluator = EvaluateServer()
        evaluator.automatic = { Self.lists($0, immutable: immutable) }
        let workspace = running ? try Fixture.workspace() : try stopped()
        return harness(workspace, evaluator: evaluator, sleep: sleep, configure: { $0.buildParameters = { _ in built } })
    }

    @Test("A multi-select toggles options into a JSON array in the order chosen, slashes unescaped, evaluated at once")
    func multiSelectTogglesOptionsAsJSON() async throws {
        let gate = SleepGate()
        let h = try listHarness([WorkspaceBuildParameter(name: "ides", value: #"["vscode"]"#)], sleep: { await gate.sleep($0) })
        await loaded(h)
        #expect(h.model.form.rows.first?.control == .multiSelect(Self.ideOptions))
        h.model.form.toggleOption("https://coder.com/docs", for: "ides")
        h.model.form.toggleOption("jetbrains", for: "ides")
        #expect(h.model.form.value("ides") == #"["vscode","https://coder.com/docs","jetbrains"]"#)
        h.model.form.toggleOption("vscode", for: "ides")
        #expect(h.model.form.value("ides") == #"["https://coder.com/docs","jetbrains"]"#)
        // Each change replaces the one not yet sent; none waits.
        await until { h.evaluator.requests.count == 2 }
        #expect(gate.pending == 0)
        #expect(h.evaluator.requests.last?["ides"] == #"["https://coder.com/docs","jetbrains"]"#)
        await until { h.model.canSubmit }
        h.model.submit()
        await until { h.model.finished }
        #expect(h.log.calls.last?.hasSuffix(#"ides=["https://coder.com/docs","jetbrains"],labels=[]"#) == true)
    }

    @Test("A multi-select value that is no option stays, while another value still is one, and can be removed")
    func multiSelectKeepsUnknownValueAsChip() async throws {
        let h = try listHarness([WorkspaceBuildParameter(name: "ides", value: #"["jetbrains","emacs"]"#)])
        await loaded(h)
        #expect(ParameterForm.listValues(h.model.form.value("ides")) == ["jetbrains", "emacs"])
        h.model.form.removeListValue("emacs", for: "ides")
        #expect(h.model.form.value("ides") == #"["jetbrains"]"#)
    }

    @Test("A tag-select adds a tag for each comma, on Return and when the field is left, trimmed")
    func tagSelectAddsOnCommaReturnAndBlur() async throws {
        let gate = SleepGate()
        let h = try listHarness([], sleep: { await gate.sleep($0) })
        await loaded(h)
        #expect(h.model.form.rows.last?.control == .tags)
        h.model.form.setTagDraft("alpha, beta ,gam", for: "labels")
        #expect(h.model.form.tagDrafts["labels"] == "gam")
        #expect(h.model.form.value("labels") == #"["alpha","beta"]"#)
        h.model.form.commitTagDraft(for: "labels")
        #expect(h.model.form.value("labels") == #"["alpha","beta","gam"]"#)
        #expect(h.model.form.tagDrafts["labels"] == nil)
        h.model.form.addTag(" gamma ", for: "labels")
        #expect(h.model.form.value("labels") == #"["alpha","beta","gam","gamma"]"#)
        await until { h.evaluator.requests.count == 2 }
        #expect(gate.pending == 0)
    }

    @Test("Unlike the web, an empty or repeated tag is not added")
    func tagSelectSkipsEmptyAndDuplicateTags() async throws {
        let h = try listHarness([WorkspaceBuildParameter(name: "labels", value: #"["ios"]"#)])
        await loaded(h)
        h.model.form.setTagDraft(",,ios,", for: "labels")
        #expect(h.model.form.tagDrafts["labels"] == "")
        h.model.form.addTag("   ", for: "labels")
        #expect(h.model.form.value("labels") == #"["ios"]"#)
        #expect(h.evaluator.requests.count == 1)
    }

    @Test("Removing a tag removes the tapped one only")
    func tagSelectRemovesTappedChip() async throws {
        let h = try listHarness([WorkspaceBuildParameter(name: "labels", value: #"["ios","beta","ops"]"#)])
        await loaded(h)
        h.model.form.removeListValue("beta", for: "labels")
        #expect(h.model.form.value("labels") == #"["ios","ops"]"#)
    }

    @Test("A list value that is no JSON array starts empty")
    func listValueThatIsNotJSONStartsEmpty() async throws {
        let h = try listHarness([WorkspaceBuildParameter(name: "labels", value: "ios, beta")])
        await loaded(h)
        #expect(ParameterForm.listValues(h.model.form.value("labels")).isEmpty)
        h.model.form.addTag("ops", for: "labels")
        #expect(h.model.form.value("labels") == #"["ops"]"#)
    }

    @Test("Immutable list fields take no input, the tag field included, unlike the web's TagInput")
    func immutableListFieldsTakeNoInput() async throws {
        let h = try listHarness([WorkspaceBuildParameter(name: "labels", value: #"["ios"]"#)], immutable: true)
        await loaded(h)
        #expect(h.model.form.rows.allSatisfy { $0.disabled })
        h.model.form.toggleOption("jetbrains", for: "ides")
        h.model.form.addTag("beta", for: "labels")
        #expect(h.model.form.value("ides") == #"["vscode"]"#)
        #expect(h.model.form.value("labels") == #"["ios"]"#)
    }

    @Test("Submit evaluates a typed tag before sending dependent values")
    func submitEvaluatesTypedTagBeforeBuild() async throws {
        let evaluator = EvaluateServer()
        evaluator.automatic = { inputs in
            var response = Self.lists(inputs)
            if inputs["labels"] == #"["alpha","beta"]"# {
                response.parameters[0].value = Self.value(#"["jetbrains"]"#)
            }
            return response
        }
        let h = harness(try stopped(), evaluator: evaluator, configure: {
            $0.buildParameters = { _ in [WorkspaceBuildParameter(name: "labels", value: #"["alpha"]"#)] }
        })
        await loaded(h)
        h.model.form.setTagDraft("beta", for: "labels")
        await until { h.model.canSubmit }
        h.model.submit()
        await until { h.model.finished }
        #expect(h.model.form.value("ides") == #"["jetbrains"]"#)
        #expect(h.log.calls.last { $0.hasPrefix("start") }?.hasSuffix(#"ides=["jetbrains"],labels=["alpha","beta"]"#) == true)
    }

    @Test("An evaluation diagnostic prevents a build and leaves the form editable")
    func submitTagDraftErrorDiagnostic() async throws {
        let evaluator = EvaluateServer()
        evaluator.automatic = { inputs in
            var response = Self.lists(inputs)
            if inputs["labels"] == #"["alpha","beta"]"# {
                response.diagnostics = [FriendlyDiagnostic(severity: .error, summary: "Invalid tags")]
            }
            return response
        }
        let h = harness(try Fixture.workspace(), evaluator: evaluator, configure: {
            $0.buildParameters = { _ in [WorkspaceBuildParameter(name: "labels", value: #"["alpha"]"#)] }
        })
        await loaded(h)
        h.model.form.setTagDraft("beta", for: "labels")
        await until { h.model.canSubmit }
        h.model.submit()
        await until { !h.model.isEvaluatingSubmit && h.model.form.diagnostics.contains { $0.severity == .error } }
        #expect(!h.model.confirmingRestart)
        #expect(!h.log.calls.contains { $0.hasPrefix("start") || $0.hasPrefix("stop") })
        #expect(h.model.canEdit)
        #expect(h.model.form.rows.allSatisfy { !$0.disabled })
    }

    @Test("A running workspace asks about restart only after the tag evaluation")
    func restartWaitsForTagEvaluation() async throws {
        let gate = SleepGate()
        let evaluator = EvaluateServer()
        evaluator.automatic = { Self.lists($0) }
        let h = harness(try Fixture.workspace(), evaluator: evaluator, configure: { service in
            service.buildParameters = { _ in [WorkspaceBuildParameter(name: "labels", value: #"["alpha"]"#)] }
            let evaluate = service.evaluateParameters
            service.evaluateParameters = { version, owner, values in
                if values.contains(where: { $0.name == "labels" && $0.value == #"["alpha","beta"]"# }) {
                    await gate.sleep(.zero)
                }
                return try await evaluate(version, owner, values)
            }
        })
        await loaded(h)
        h.model.form.setTagDraft("beta", for: "labels")
        await until { h.model.canSubmit }
        h.model.submit()
        #expect(h.model.isEvaluatingSubmit)
        #expect(!h.model.canEdit)
        #expect(!h.model.confirmingRestart)
        await until { gate.pending > 0 }
        #expect(!h.model.confirmingRestart)
        gate.release()
        await until { h.model.confirmingRestart }
        #expect(!h.model.isEvaluatingSubmit)
        #expect(h.evaluator.requests.last?["labels"] == #"["alpha","beta"]"#)
    }

    @Test("Submit adds the text still typed in a tag field, before a start and before the restart confirmation")
    func submitAddsPendingTagText() async throws {
        let stopped = try listHarness([WorkspaceBuildParameter(name: "labels", value: #"["alpha"]"#)])
        await loaded(stopped)
        stopped.model.form.setTagDraft(" beta ", for: "labels")
        await until { stopped.model.canSubmit }
        stopped.model.submit()
        #expect(stopped.model.form.tagDrafts.isEmpty)
        // The added tag is evaluated too, so the start is not the last call.
        await until { stopped.model.finished }
        #expect(stopped.log.calls.last { $0.hasPrefix("start") }?.hasSuffix(#"labels=["alpha","beta"]"#) == true)

        let running = try listHarness([WorkspaceBuildParameter(name: "labels", value: #"["alpha"]"#)], running: true)
        await loaded(running)
        running.model.form.setTagDraft("beta", for: "labels")
        await until { running.model.canSubmit }
        running.model.submit()
        await until { running.model.confirmingRestart }
        #expect(running.model.form.value("labels") == #"["alpha","beta"]"#)
        running.model.confirmRestart()
        await until { running.model.finished }
        #expect(running.log.calls.last { $0.hasPrefix("start") }?.hasSuffix(#"labels=["alpha","beta"]"#) == true)

        let duplicate = try listHarness([WorkspaceBuildParameter(name: "labels", value: #"["alpha"]"#)])
        await loaded(duplicate)
        duplicate.model.form.setTagDraft("alpha", for: "labels")
        await until { duplicate.model.canSubmit }
        duplicate.model.submit()
        await until { duplicate.model.finished }
        #expect(duplicate.log.calls.last { $0.hasPrefix("start") }?.hasSuffix(#"labels=["alpha"]"#) == true)
    }
}
