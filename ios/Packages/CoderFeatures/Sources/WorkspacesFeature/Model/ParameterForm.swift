import CoderAPI
import CoderModels
import Foundation
import Observation

/// A template version's parameters as a form (`DynamicParameter.tsx`): the
/// values, their evaluation and the rows the fields show. The parameters
/// screen and the create form share it (DECISIONS P33, P36).
///
/// The values live only here and in the submit's task; nothing writes them
/// to disk or to a log, masked or not.
@MainActor
@Observable
public final class ParameterForm {
    /// The control a parameter's `form_type` maps to (`DynamicParameter.tsx:246-470`).
    public enum Control: Equatable, Sendable {
        case text(masked: Bool)
        case number(min: Int?, max: Int?)
        case textArea(masked: Bool)
        case dropdown([PreviewParameterOption])
        case radio([PreviewParameterOption])
        case toggle
        case checkbox(label: String)
        case slider(min: Int, max: Int)
        /// A JSON string array of options (`MultiSelectCombobox`).
        case multiSelect([PreviewParameterOption])
        /// A JSON string array of free text (`TagInput`).
        case tags
        /// `form_type: error`: the parameter's diagnostics take its place.
        case error
        /// A form type the app does not know.
        case readOnly
    }

    /// One parameter as `DynamicParameter.tsx` labels it.
    public struct Row: Identifiable, Equatable, Sendable {
        public var name: String
        public var title: String
        public var required: Bool
        public var description: String
        /// The value as shown: an option's name in place of its value, empty
        /// when the form has none.
        public var value: String
        /// The value the form holds and submits.
        public var rawValue: String
        /// `styling.mask_input`: the value is never shown or spoken.
        public var masked: Bool
        public var immutable: Bool
        public var ephemeral: Bool
        /// The chosen preset sets the value, and nothing else can.
        public var preset = false
        public var control: Control
        public var placeholder: String
        /// The field takes no input: immutable, styled disabled, or the form
        /// is not editable now.
        public var disabled: Bool
        /// The server's `required` diagnostic, shown as a badge.
        public var missingRequired: Bool
        /// The other diagnostics, shown under the field.
        public var diagnostics: [FriendlyDiagnostic]

        public var id: String { name }

        /// What VoiceOver reads for the label: the title, then the badges
        /// and the description.
        public var accessibilityTitle: String {
            [
                title,
                required ? L10n.string("parameters.required") : nil,
                immutable ? L10n.string("parameters.immutable") : nil,
                ephemeral ? L10n.string("parameters.ephemeral") : nil,
                preset ? L10n.string("parameters.preset") : nil,
                description.isEmpty ? nil : description,
            ]
            .compactMap(\.self)
            .joined(separator: ", ")
        }

        /// What VoiceOver reads for the value.
        public var accessibilityValue: String {
            if masked { return L10n.string("parameters.hiddenValue") }
            return value.isEmpty ? L10n.string("parameters.noValue") : value
        }
    }

    /// An evaluation has been running for a second, so the form says why it cannot be submitted yet.
    public private(set) var isSlow = false
    /// The latest evaluation's form-wide diagnostics.
    public private(set) var diagnostics: [FriendlyDiagnostic] = []
    /// The latest evaluation failed; the next change sends another.
    public private(set) var evaluationError: (any Error)?
    /// Text typed into a tag field and not yet a tag, by parameter name.
    public private(set) var tagDrafts: [String: String] = [:]

    /// Sorted by `order` (`WorkspaceParametersPage.tsx:268-274`).
    private(set) var parameters: [PreviewParameter] = []
    private var values: [String: String] = [:]
    /// The chosen preset's values, by parameter name.
    private var presetValues: [String: String] = [:]

    /// A new workspace's form: immutable parameters take a value, and only
    /// the values the user or a preset set are evaluated, so the template
    /// still derives the others from them (`CreateWorkspacePageView.tsx:275-318`).
    @ObservationIgnored private let creates: Bool
    @ObservationIgnored var templateVersionID: String
    /// Whether the user may change the values at all, and whether now.
    @ObservationIgnored var isForm: @MainActor () -> Bool = { false }
    @ObservationIgnored var canEdit: @MainActor () -> Bool = { false }
    @ObservationIgnored private let ownerID: String
    @ObservationIgnored private let service: WorkspacesService
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let slowSleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var evaluation: Task<Void, Never>?
    @ObservationIgnored private var slowTimer: Task<Void, Never>?
    /// Names the user or the build set; a response leaves their values alone
    /// (`WorkspaceParametersPageView.tsx:102-127`, `useSyncFormParameters.ts`).
    @ObservationIgnored private var editedNames: Set<String> = []
    /// The value each field had before the user changed it.
    private var valuesBeforeEdit: [String: String] = [:]
    /// The newest evaluation sent. The evaluate endpoint answers every
    /// request with id 0 (`coderd/parameters.go:125-139`), so each request
    /// keeps its own number and a response to an older one is dropped.
    @ObservationIgnored private var latestRequest = 0

    init(
        templateVersionID: String,
        ownerID: String,
        service: WorkspacesService,
        creates: Bool = false,
        sleep: @escaping @Sendable (Duration) async throws -> Void,
        slowSleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.creates = creates
        self.templateVersionID = templateVersionID
        self.ownerID = ownerID
        self.service = service
        self.sleep = sleep
        self.slowSleep = slowSleep
    }

    isolated deinit {
        debounce?.cancel()
        evaluation?.cancel()
        slowTimer?.cancel()
    }

    // MARK: State

    /// `hasUnsyncedParameters`: a debounce or a request is still pending.
    var hasUnevaluatedValues: Bool {
        values.contains { name, value in
            guard let parameter = parameters.first(where: { $0.name == name }) else { return true }
            return value != Self.validValue(parameter.value)
        }
    }

    /// The user entered something that leaving would lose.
    var hasEdits: Bool {
        tagDrafts.values.contains { !$0.isEmpty }
            || valuesBeforeEdit.contains { name, before in values[name].map { $0 != before } ?? false }
    }

    /// No error diagnostic, and every value passes its validation.
    var isValid: Bool {
        guard !diagnostics.contains(where: { $0.severity == .error }) else { return false }
        return !parameters.contains { isInvalid($0.name) }
    }

    func isInvalid(_ name: String) -> Bool {
        guard let parameter = parameters.first(where: { $0.name == name }) else { return false }
        return parameter.diagnostics.contains { $0.severity == .error } ||
            !Self.passesValidation(parameter, value: values[parameter.name] ?? "")
    }

    /// The values a build is asked for with.
    func buildParameters(where included: (PreviewParameter) -> Bool = { _ in true }) -> [WorkspaceBuildParameter] {
        parameters.filter(included).map { WorkspaceBuildParameter(name: $0.name, value: values[$0.name] ?? "") }
    }

    /// `getInitialParameterValues` (`DynamicParameter.tsx:665-692`): the
    /// build's value where it is still a valid option, else the evaluation's;
    /// an ephemeral parameter always starts from the evaluation's.
    func start(_ response: DynamicParametersResponse, built: [WorkspaceBuildParameter]) {
        let parameters = Self.sorted(response.parameters)
        let builtValues = Dictionary(built.map { ($0.name, $0.value) }) { _, later in later }
        values = Dictionary(parameters.map { parameter in
            guard !parameter.ephemeral, let value = builtValues[parameter.name], Self.isValidOption(value, parameter) else {
                return (parameter.name, Self.validValue(parameter.value))
            }
            return (parameter.name, value)
        }) { _, later in later }
        editedNames = Set(built.map(\.name))
        valuesBeforeEdit = [:]
        self.parameters = parameters
        diagnostics = response.diagnostics
    }

    // MARK: Edit

    public func value(_ name: String) -> String { values[name] ?? "" }

    /// The user changed a field: marked edited before its value changes, so
    /// a response arriving in between cannot write over it, then evaluated
    /// after 500 ms for typed fields and at once for the rest
    /// (`WorkspaceParametersPageView.tsx:78-127`).
    public func setValue(_ value: String, for name: String) {
        guard canEdit(), presetValues[name] == nil, let parameter = parameters.first(where: { $0.name == name }),
              parameter.mutable || creates, parameter.styling.disabled != true else { return }
        editedNames.insert(name)
        if valuesBeforeEdit[name] == nil { valuesBeforeEdit[name] = values[name] ?? "" }
        values[name] = value
        debounce?.cancel()
        let typed = parameter.formType == "input" || parameter.formType == "textarea"
        let sleep = sleep
        debounce = Task { [weak self] in
            if typed {
                do { try await sleep(.milliseconds(500)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            self?.evaluate()
        }
    }

    /// The chosen preset sets its values and keeps them set, also in the
    /// parameters a later answer adds. Without one, the values stay as they
    /// are and take input again (`CreateWorkspacePageView.tsx:333-405`).
    func applyPreset(_ values: [String: String]) {
        presetValues = values
        let changed = takePresetValues()
        // A preset picked while another one is evaluated can fix a value that the
        // running evaluation did not get, and its answer would then differ from the form for good.
        if changed || hasUnevaluatedValues {
            debounce?.cancel()
            evaluate()
        }
    }

    /// Whether a value changed.
    private func takePresetValues() -> Bool {
        var changed = false
        for parameter in parameters {
            guard let value = presetValues[parameter.name] else { continue }
            editedNames.insert(parameter.name)
            tagDrafts[parameter.name] = nil
            guard values[parameter.name] != value else { continue }
            values[parameter.name] = value
            changed = true
        }
        return changed
    }

    private func evaluate() {
        latestRequest += 1
        let request = latestRequest
        let inputs = values.filter { !creates || editedNames.contains($0.key) }.sorted { $0.key < $1.key }.map { WorkspaceBuildParameter(name: $0.key, value: $0.value) }
        let service = service
        let versionID = templateVersionID
        let ownerID = ownerID
        if slowTimer == nil {
            let slowSleep = slowSleep
            slowTimer = Task { [weak self] in
                do { try await slowSleep(.seconds(1)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.isSlow = true
            }
        }
        // A newer request makes the older one's answer useless; cancelling
        // it saves the round trip a slider drag would otherwise queue.
        evaluation?.cancel()
        evaluation = Task { [weak self] in
            do {
                let response = try await service.evaluateParameters(versionID, ownerID, inputs)
                guard let self, request == self.latestRequest else { return }
                self.evaluationError = nil
                self.apply(response)
                if self.takePresetValues() {
                    self.evaluate()
                } else {
                    self.evaluationEnded()
                }
            } catch {
                guard let self, !Task.isCancelled, request == self.latestRequest else { return }
                self.evaluationError = error
                self.evaluationEnded()
            }
        }
    }

    private func evaluationEnded() {
        slowTimer?.cancel()
        slowTimer = nil
        isSlow = false
    }

    /// `useSyncFormParameters`: the response's parameters replace the
    /// list; an edited value stays, any other takes the response's.
    func apply(_ response: DynamicParametersResponse) {
        let parameters = Self.sorted(response.parameters)
        values = Dictionary(parameters.map { parameter in
            if editedNames.contains(parameter.name), let value = values[parameter.name] { return (parameter.name, value) }
            return (parameter.name, Self.validValue(parameter.value))
        }) { _, later in later }
        self.parameters = parameters
        diagnostics = response.diagnostics
    }

    // MARK: Lists

    /// `parseStringArrayValue` (`DynamicParameter.tsx:585-603`): a value
    /// that is no JSON array is empty, and its diagnostic says why.
    static func listValues(_ raw: String) -> [String] {
        (try? JSONDecoder().decode([String].self, from: Data(raw.utf8))) ?? []
    }

    /// `JSON.stringify` of the values: slashes stay as they are.
    static func listValue(_ values: [String]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return (try? encoder.encode(values)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    /// A multi-select option tapped: chosen ones go, others join at the end.
    public func toggleOption(_ value: String, for name: String) {
        var values = Self.listValues(self.value(name))
        if let index = values.firstIndex(of: value) { values.remove(at: index) } else { values.append(value) }
        setValue(Self.listValue(values), for: name)
    }

    /// A tag typed into a tag-select. Unlike the web's `TagInput`, an empty
    /// or repeated tag is not added (DECISIONS P36).
    public func addTag(_ text: String, for name: String) {
        let tag = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var values = Self.listValues(value(name))
        guard !tag.isEmpty, !values.contains(tag) else { return }
        values.append(tag)
        setValue(Self.listValue(values), for: name)
    }

    /// A tag field's text: each part before a "," becomes a tag, and what
    /// follows stays in the field.
    public func setTagDraft(_ text: String, for name: String) {
        tagDrafts[name] = text.contains(",") ? takeTags(from: text, for: name) : text
    }

    /// Return or leaving the field: the text becomes a tag.
    public func commitTagDraft(for name: String) {
        guard let draft = tagDrafts.removeValue(forKey: name) else { return }
        addTag(draft, for: name)
    }

    /// Text still in a tag field becomes a tag.
    func commitTagDrafts() {
        for name in tagDrafts.keys.sorted() { commitTagDraft(for: name) }
    }

    /// Text still in a tag field becomes a tag, and its evaluation ends before
    /// this returns. Whether the values can be submitted then.
    func commitTagDraftsAndEvaluate() async -> Bool {
        commitTagDrafts()
        if !hasUnevaluatedValues { return isValid }
        debounce?.cancel()
        evaluate()
        while true {
            let request = latestRequest
            let evaluation = evaluation
            await evaluation?.value
            if request == latestRequest { break }
        }
        return evaluationError == nil && !hasUnevaluatedValues && isValid
    }

    /// The field's text after a ",": each part before the last comma is a
    /// tag, and what follows stays in the field.
    private func takeTags(from draft: String, for name: String) -> String {
        var parts = draft.components(separatedBy: ",")
        let rest = parts.removeLast()
        parts.forEach { addTag($0, for: name) }
        return rest
    }

    public func removeListValue(_ value: String, for name: String) {
        setValue(Self.listValue(Self.listValues(self.value(name)).filter { $0 != value }), for: name)
    }

    // MARK: Rows

    public var rows: [Row] {
        let canEdit = canEdit()
        return parameters.map { row($0, canEdit: canEdit) }
    }

    private func row(_ parameter: PreviewParameter, canEdit: Bool) -> Row {
        let raw = values[parameter.name] ?? Self.validValue(parameter.value)
        let control = isForm() ? Self.control(parameter) : .readOnly
        return Row(
            name: parameter.name,
            title: parameter.displayName.isEmpty ? parameter.name : parameter.displayName,
            required: parameter.required,
            description: parameter.description,
            value: Self.displayValue(raw, parameter: parameter),
            rawValue: raw,
            masked: parameter.styling.maskInput == true,
            immutable: !parameter.mutable,
            ephemeral: parameter.ephemeral,
            preset: presetValues[parameter.name] != nil,
            control: control,
            placeholder: parameter.styling.placeholder ?? "",
            disabled: !canEdit || !(parameter.mutable || creates) || presetValues[parameter.name] != nil || parameter.styling.disabled == true || control == .readOnly,
            missingRequired: parameter.diagnostics.contains { $0.code == "required" },
            diagnostics: parameter.diagnostics.filter { $0.code != "required" }
        )
    }

    static func control(_ parameter: PreviewParameter) -> Control {
        let validation = parameter.validations.first
        let masked = parameter.styling.maskInput == true
        switch parameter.formType {
        case "input":
            // Only text can be masked (`DynamicParameter.tsx:269-273`).
            return parameter.type == "number" ? .number(min: validation?.min, max: validation?.max) : .text(masked: masked)
        case "textarea": return .textArea(masked: masked)
        case "dropdown": return .dropdown(parameter.options)
        case "radio": return .radio(parameter.options)
        case "switch": return .toggle
        case "checkbox": return .checkbox(label: parameter.styling.label ?? "")
        case "slider": return .slider(min: validation?.min ?? 0, max: validation?.max ?? 100)
        case "multi-select": return .multiSelect(parameter.options)
        case "tag-select": return .tags
        case "error": return .error
        default: return .readOnly
        }
    }

    static func sorted(_ parameters: [PreviewParameter]) -> [PreviewParameter] {
        parameters.enumerated()
            .sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }
            .map(\.element)
    }

    static func validValue(_ value: NullHCLString) -> String { value.valid ? value.value : "" }

    /// `isValidParameterOption` (`DynamicParameter.tsx:698-733`).
    static func isValidOption(_ value: String, _ parameter: PreviewParameter) -> Bool {
        let valid = Set(parameter.options.map(\.value.value))
        if parameter.formType == "multi-select" {
            guard let list = try? JSONDecoder().decode([String].self, from: Data(value.utf8)) else { return false }
            return !valid.isEmpty && list.contains { valid.contains($0) }
        }
        return valid.isEmpty || valid.contains(value)
    }

    /// `useValidationSchemaForDynamicParameters` (`DynamicParameter.tsx:735-864`),
    /// without the monotonic check. Number limits hold the submit back; a
    /// string pattern is left to the server's diagnostic on the parameter.
    static func passesValidation(_ parameter: PreviewParameter, value: String) -> Bool {
        switch parameter.type {
        case "number":
            // JavaScript's `Number`: blank is 0, and text that is no number
            // fails no comparison.
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let number = trimmed.isEmpty ? 0 : Double(trimmed) ?? .nan
            if let min = parameter.validations.first(where: { $0.min != nil })?.min, number < Double(min) { return false }
            if let max = parameter.validations.first(where: { $0.max != nil })?.max, number > Double(max) { return false }
            return true
        default:
            return true
        }
    }

    /// Options show their names; a multi-select's JSON array shows each.
    static func displayValue(_ raw: String, parameter: PreviewParameter) -> String {
        let values: [String] = if parameter.formType == "multi-select" || parameter.formType == "tag-select",
                                  let list = try? JSONDecoder().decode([String].self, from: Data(raw.utf8)) {
            list
        } else {
            [raw]
        }
        let names = values.map { value in
            parameter.options.first { $0.value.value == value }?.name ?? value
        }
        return names.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
