import CoderAPI
import CoderModels
import Foundation

/// The templates' parameters, which the demo's form edits. docker-go takes
/// a branch, CPU cores from 2 to 16, a region, a switch, a memory slider, an
/// immutable base image and a masked registry token. docker-node's v12
/// changed v11's: it dropped a region and the switch, lowered the worker
/// limit, added a required project, an immutable tier and an ephemeral
/// cache switch, IDEs to pick and free labels, and turned the immutable
/// flavor into a dropdown. So
/// docs-site's update needs new values, data-pipeline's is blocked, and a
/// start of a v12 workspace on its page asks about the switch first.
enum DemoParameters {
    static let templateVersionID = "f9c3f99b-ce38-563e-bc0c-2d57bea36daa"
    static let nodeV11 = "648a38e9-b5da-5a49-8202-06caf067725c"
    static let nodeV12 = "cc86e8c5-ecc0-5243-8824-4e975a9456ce"

    /// What every docker-go build was built with.
    static let defaults = [
        WorkspaceBuildParameter(name: "branch", value: "main"),
        WorkspaceBuildParameter(name: "cpu", value: "4"),
        WorkspaceBuildParameter(name: "region", value: "us-east"),
        WorkspaceBuildParameter(name: "jetbrains", value: "false"),
        WorkspaceBuildParameter(name: "memory", value: "8"),
        WorkspaceBuildParameter(name: "image", value: "codercom/enterprise-golang:ubuntu"),
        WorkspaceBuildParameter(name: "registry_token", value: "demo-registry-token"),
    ]

    /// The values every build of a workspace was built with, by workspace
    /// name, for the docker-node workspaces.
    static let nodeValues: [String: [WorkspaceBuildParameter]] = [
        "mobile-app": [
            WorkspaceBuildParameter(name: "region", value: "us-east"),
            WorkspaceBuildParameter(name: "workers", value: "2"),
            WorkspaceBuildParameter(name: "project", value: "mobile"),
            WorkspaceBuildParameter(name: "tier", value: "standard"),
            WorkspaceBuildParameter(name: "flavor", value: "plain"),
            WorkspaceBuildParameter(name: "clean_cache", value: "false"),
            WorkspaceBuildParameter(name: "ides", value: #"["vscode","jetbrains"]"#),
            WorkspaceBuildParameter(name: "labels", value: #"["ios"]"#),
        ],
        "docs-site": [
            WorkspaceBuildParameter(name: "region", value: "eu-west"),
            WorkspaceBuildParameter(name: "workers", value: "6"),
            WorkspaceBuildParameter(name: "verbose", value: "true"),
            WorkspaceBuildParameter(name: "flavor", value: "plain"),
        ],
        "billing-worker": [
            WorkspaceBuildParameter(name: "region", value: "ap-south"),
            WorkspaceBuildParameter(name: "workers", value: "4"),
            WorkspaceBuildParameter(name: "project", value: "billing"),
            WorkspaceBuildParameter(name: "tier", value: "standard"),
            WorkspaceBuildParameter(name: "flavor", value: "spicy"),
            WorkspaceBuildParameter(name: "clean_cache", value: "false"),
            WorkspaceBuildParameter(name: "ides", value: #"["zed"]"#),
            WorkspaceBuildParameter(name: "labels", value: "[]"),
        ],
        "data-pipeline": [
            WorkspaceBuildParameter(name: "region", value: "us-east"),
            WorkspaceBuildParameter(name: "workers", value: "2"),
            WorkspaceBuildParameter(name: "verbose", value: "false"),
            WorkspaceBuildParameter(name: "flavor", value: "vanilla"),
        ],
    ]

    /// `GET .../presets`: two sizes for docker-go, none for docker-node.
    static func presets(_ versionID: String) -> [TemplateVersionPreset] {
        guard versionID == templateVersionID else { return [] }
        return [
            TemplateVersionPreset(
                id: "de300000-0000-4000-8000-000000000001", name: "Standard",
                parameters: [.init(name: "cpu", value: "4"), .init(name: "memory", value: "8")],
                isDefault: true, description: "4 cores and 8 GB, enough for most services."
            ),
            TemplateVersionPreset(
                id: "de300000-0000-4000-8000-000000000002", name: "Large",
                parameters: [.init(name: "cpu", value: "8"), .init(name: "memory", value: "16")],
                description: "8 cores and 16 GB for large builds."
            ),
        ]
    }

    /// `POST .../dynamic-parameters/evaluate` for the inputs: each value as
    /// given, else the default, with the provider's diagnostics
    /// (`terraform-provider-coder` `validValue`). The server answers every
    /// evaluation with id 0. Nil for a version the demo knows no
    /// parameters of.
    static func evaluate(_ versionID: String, _ inputs: [String: String]) -> DynamicParametersResponse? {
        switch versionID {
        case templateVersionID: dockerGo(inputs)
        case nodeV11: nodeV11Parameters(inputs)
        case nodeV12: nodeV12Parameters(inputs)
        default: nil
        }
    }

    /// The values a start on the version builds with: the last build's
    /// (an immutable one cannot change, an ephemeral one is not kept), the
    /// request's on top, and the defaults of the rest, of the version's
    /// parameters only. A value the evaluation rejects is a validation
    /// error, as `wsbuilder` reports it.
    static func resolve(
        _ versionID: String, previous: [WorkspaceBuildParameter], requested: [WorkspaceBuildParameter]
    ) -> (values: [WorkspaceBuildParameter], errors: [ValidationError]) {
        var inputs = Dictionary(previous.map { ($0.name, $0.value) }) { _, later in later }
        let parameters = evaluate(versionID, inputs)?.parameters ?? []
        for parameter in parameters where parameter.ephemeral { inputs[parameter.name] = nil }
        let immutable = Set(parameters.filter { !$0.mutable }.map(\.name))
        for value in requested where !(immutable.contains(value.name) && inputs[value.name] != nil) {
            inputs[value.name] = value.value
        }
        guard let response = evaluate(versionID, inputs) else {
            var values = previous
            for value in requested {
                values.removeAll { $0.name == value.name }
                values.append(value)
            }
            return (values, [])
        }
        let values = response.parameters.map { WorkspaceBuildParameter(name: $0.name, value: $0.value.value) }
        let errors = response.parameters.compactMap { parameter in
            parameter.diagnostics.first { $0.severity == .error }.map {
                ValidationError(field: parameter.name, detail: "\($0.summary); \($0.detail)")
            }
        }
        return (values, errors)
    }

    private static func dockerGo(_ inputs: [String: String]) -> DynamicParametersResponse {
        let fallback = Dictionary(defaults.map { ($0.name, $0.value) }) { _, later in later }
        func value(_ name: String) -> NullHCLString { NullHCLString(value: inputs[name] ?? fallback[name] ?? "", valid: true) }
        let cpu = value("cpu").value
        let cpuValidation = PreviewParameterValidation(error: "CPU cores must be between {min} and {max}.", min: 2, max: 16)
        let cpuDiagnostics: [FriendlyDiagnostic] = switch Double(cpu) {
        case let number? where (2...16).contains(number): []
        case .some:
            [FriendlyDiagnostic(
                severity: .error,
                summary: "Invalid parameter value according to 'validation' block",
                detail: "CPU cores must be between 2 and 16."
            )]
        case nil:
            [FriendlyDiagnostic(
                severity: .error,
                summary: "Parameter value is not of type \"number\"",
                detail: "value \"\(cpu)\" is not a number"
            )]
        }
        return DynamicParametersResponse(id: 0, parameters: [
            PreviewParameter(
                name: "branch", displayName: "Git branch", description: "The branch the repository is checked out on.",
                ephemeral: false, value: value("branch"), required: true, order: 1, formType: "input",
                styling: PreviewParameterStyling(placeholder: "main")
            ),
            PreviewParameter(
                name: "cpu", displayName: "CPU cores", description: "Cores for the workspace container, from 2 to 16.",
                ephemeral: false, value: value("cpu"), order: 2, formType: "input", type: "number",
                validations: [cpuValidation], diagnostics: cpuDiagnostics
            ),
            PreviewParameter(
                name: "region", displayName: "Region", description: "Where the workspace runs.",
                ephemeral: false, value: value("region"),
                options: [option("US East", "us-east"), option("Europe West", "eu-west"), option("Asia Pacific", "ap-south")],
                order: 3, formType: "dropdown"
            ),
            PreviewParameter(
                name: "jetbrains", displayName: "JetBrains Gateway", description: "Install the Gateway backend on start.",
                ephemeral: false, value: value("jetbrains"), order: 4, formType: "switch", type: "bool"
            ),
            PreviewParameter(
                name: "memory", displayName: "Memory (GiB)", ephemeral: false, value: value("memory"),
                order: 5, formType: "slider", type: "number", validations: [PreviewParameterValidation(min: 4, max: 32)]
            ),
            PreviewParameter(
                name: "image", displayName: "Base image", description: "The container image the workspace was created from.",
                ephemeral: false, value: value("image"), mutable: false, order: 6, formType: "input"
            ),
            PreviewParameter(
                name: "registry_token", displayName: "Registry token", description: "Pulls private images.",
                ephemeral: false, value: value("registry_token"), order: 7, formType: "input",
                styling: PreviewParameterStyling(maskInput: true)
            ),
        ])
    }

    private static func nodeV11Parameters(_ inputs: [String: String]) -> DynamicParametersResponse {
        DynamicParametersResponse(id: 0, parameters: [
            region(inputs, [option("US East", "us-east"), option("Europe West", "eu-west"), option("Asia Pacific", "ap-south")]),
            workers(inputs, max: 8),
            PreviewParameter(
                name: "verbose", displayName: "Verbose logs", description: "Log every request the server handles.",
                ephemeral: false, value: NullHCLString(value: inputs["verbose"] ?? "false", valid: true),
                order: 3, formType: "switch", type: "bool"
            ),
            PreviewParameter(
                name: "flavor", displayName: "Flavor", description: "The image flavor the workspace was created with.",
                ephemeral: false, value: NullHCLString(value: inputs["flavor"] ?? "plain", valid: true),
                mutable: false, order: 4, formType: "input"
            ),
        ])
    }

    private static func nodeV12Parameters(_ inputs: [String: String]) -> DynamicParametersResponse {
        let project = inputs["project"].flatMap { $0.isEmpty ? nil : $0 }
        return DynamicParametersResponse(id: 0, parameters: [
            region(inputs, [option("US East", "us-east"), option("Asia Pacific", "ap-south")]),
            workers(inputs, max: 4),
            PreviewParameter(
                name: "project", displayName: "Project", description: "The project the workspace builds.",
                ephemeral: false, value: NullHCLString(value: project ?? "", valid: project != nil),
                required: true, order: 3, formType: "input",
                diagnostics: project == nil ? [FriendlyDiagnostic(
                    severity: .error, summary: "Required parameter not provided", detail: "parameter value is null", code: "required"
                )] : []
            ),
            PreviewParameter(
                name: "tier", displayName: "Tier", description: "The support tier, set when the workspace is created.",
                ephemeral: false, value: NullHCLString(value: inputs["tier"] ?? "standard", valid: true),
                mutable: false, order: 4, formType: "input"
            ),
            dropdown(
                inputs, name: "flavor", displayName: "Flavor", description: "The image flavor the workspace was created with.",
                options: [option("Plain", "plain"), option("Spicy", "spicy")], fallback: "plain", mutable: false, order: 5
            ),
            PreviewParameter(
                name: "clean_cache", displayName: "Clear build cache", description: "Wipes node_modules and the build cache on this start.",
                ephemeral: true, value: NullHCLString(value: inputs["clean_cache"] ?? "false", valid: true),
                order: 6, formType: "switch", type: "bool"
            ),
            list(
                inputs, name: "ides", displayName: "IDEs", description: "The editors installed in the workspace.", fallback: #"["vscode"]"#,
                options: [
                    option("VS Code", "vscode", "code-server in the browser"),
                    option("JetBrains Gateway", "jetbrains", "IntelliJ IDEA and WebStorm backends"),
                    option("Cursor", "cursor", "Connects over SSH"),
                    option("Zed", "zed", "Remote development over SSH"),
                ],
                order: 7, formType: "multi-select"
            ),
            list(
                inputs, name: "labels", displayName: "Labels", description: "Free-form labels for the workspace's metrics.", fallback: "[]",
                options: [], order: 8, formType: "tag-select"
            ),
        ])
    }

    private static func option(_ name: String, _ value: String, _ description: String = "") -> PreviewParameterOption {
        PreviewParameterOption(name: name, description: description, value: NullHCLString(value: value, valid: true))
    }

    /// A `list(string)`: a value that is no JSON array, or a multi-select
    /// value that is no option, gets the provider's diagnostic.
    private static func list(
        _ inputs: [String: String], name: String, displayName: String, description: String, fallback: String,
        options: [PreviewParameterOption], order: Int, formType: String
    ) -> PreviewParameter {
        let value = inputs[name] ?? fallback
        let diagnostics: [FriendlyDiagnostic]
        if let values = try? JSONDecoder().decode([String].self, from: Data(value.utf8)) {
            let valid = Set(options.map(\.value.value))
            diagnostics = options.isEmpty ? [] : values.filter { !valid.contains($0) }.map {
                FriendlyDiagnostic(severity: .error, summary: "Value must be a valid option", detail: "the value \"\($0)\" must be defined as one of options")
            }
        } else {
            diagnostics = [FriendlyDiagnostic(
                severity: .error, summary: "Parameter value is not of type \"list(string)\"", detail: "value \"\(value)\" is not a list of strings"
            )]
        }
        return PreviewParameter(
            name: name, displayName: displayName, description: description, ephemeral: false,
            value: NullHCLString(value: value, valid: true), options: options, order: order, formType: formType,
            type: "list(string)", diagnostics: diagnostics
        )
    }

    private static func region(_ inputs: [String: String], _ options: [PreviewParameterOption]) -> PreviewParameter {
        dropdown(
            inputs, name: "region", displayName: "Region", description: "Where the workspace runs.",
            options: options, fallback: "us-east", mutable: true, order: 1
        )
    }

    /// A value that is no longer an option keeps the provider's
    /// diagnostic until the user picks another.
    private static func dropdown(
        _ inputs: [String: String], name: String, displayName: String, description: String,
        options: [PreviewParameterOption], fallback: String, mutable: Bool, order: Int
    ) -> PreviewParameter {
        let value = inputs[name] ?? fallback
        let valid = options.contains { $0.value.value == value }
        return PreviewParameter(
            name: name, displayName: displayName, description: description, ephemeral: false,
            value: NullHCLString(value: value, valid: true), options: options, mutable: mutable, order: order, formType: "dropdown",
            diagnostics: valid ? [] : [FriendlyDiagnostic(
                severity: .error, summary: "Value must be a valid option",
                detail: "the value \"\(value)\" must be defined as one of options"
            )]
        )
    }

    private static func workers(_ inputs: [String: String], max: Int) -> PreviewParameter {
        let value = inputs["workers"] ?? "2"
        let diagnostics: [FriendlyDiagnostic] = switch Int(value) {
        case let number? where (1...max).contains(number): []
        case let number? where number > max:
            [FriendlyDiagnostic(
                severity: .error, summary: "Invalid parameter value according to 'validation' block",
                detail: "value \(number) is more than the maximum \(max)"
            )]
        case let number?:
            [FriendlyDiagnostic(
                severity: .error, summary: "Invalid parameter value according to 'validation' block",
                detail: "value \(number) is less than the minimum 1"
            )]
        case nil:
            [FriendlyDiagnostic(
                severity: .error, summary: "Parameter value is not of type \"number\"", detail: "value \"\(value)\" is not a number"
            )]
        }
        return PreviewParameter(
            name: "workers", displayName: "Workers", description: "Server worker processes, from 1 to \(max).",
            ephemeral: false, value: NullHCLString(value: value, valid: true), order: 2, formType: "input", type: "number",
            validations: [PreviewParameterValidation(min: 1, max: max)], diagnostics: diagnostics
        )
    }
}
