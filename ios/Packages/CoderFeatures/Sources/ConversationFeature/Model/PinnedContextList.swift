import CoderModels
import Foundation

/// The chat's pinned context resources as the context popover lists them
/// (`ContextUsageIndicator.tsx:315-410`).
struct PinnedContextList: Equatable {
    struct File: Equatable {
        let path: String
        let dir: String
        var name: String { contextPathBasename(path) }
    }

    struct Skill: Equatable {
        let source: String
        let name: String
        let description: String?
        let dir: String
    }

    struct Server: Equatable {
        let name: String
        let connected: Bool
        let tools: [ChatContextTool]
    }

    struct Harness: Equatable {
        let slug: String
        let dir: String
    }

    /// A pinned resource the agent could not use.
    struct Issue: Equatable {
        let name: String
        let kind: ChatContextResourceKind
        let status: ChatContextResourceStatus
        let error: String
        let source: String
    }

    /// Resources that share a parent directory, in first-seen order
    /// (`groupByDirectory`, `ContextUsageIndicator.tsx:142-164`).
    struct Group<Item: Equatable>: Equatable {
        let dir: String
        var items: [Item]
    }

    let files: [File]
    let skills: [Skill]
    /// MCP configs by full path, so several `.mcp.json` files stay apart.
    let mcpConfigs: [String]
    let mcpServers: [Server]
    let harnesses: [Harness]
    let issues: [Issue]

    init(_ resources: [ChatContextResource]) {
        func notBlank(_ value: String) -> Bool { !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        files = resources.filter { $0.kind == .instructionFile && $0.status == .ok }
            .map { File(path: $0.source, dir: contextPathDirname($0.source)) }
            .filter { notBlank($0.path) }
        skills = resources.filter { $0.kind == .skill && $0.status == .ok }
            .map {
                Skill(
                    source: $0.source,
                    name: $0.skillName.nonEmpty ?? contextPathBasename($0.source),
                    description: $0.skillDescription.nonEmpty,
                    dir: contextPathDirname($0.source)
                )
            }
            .filter { notBlank($0.name) }
        mcpConfigs = resources.filter { $0.kind == .mcpConfig && $0.status == .ok }.map(\.source).filter(notBlank)
        mcpServers = resources.filter { $0.kind == .mcpServer }
            .map { Server(name: $0.source, connected: $0.status == .ok, tools: $0.tools ?? []) }
            .filter { notBlank($0.name) }
        harnesses = resources.filter { $0.kind == .acpHarness && $0.status == .ok }
            .map { Harness(slug: $0.source, dir: $0.sourcePath ?? "") }
            .filter { notBlank($0.slug) }
        issues = resources.filter { $0.status != .ok }
            .map {
                Issue(
                    name: $0.skillName.nonEmpty ?? contextPathBasename($0.source).nonEmpty ?? $0.source,
                    kind: $0.kind,
                    status: $0.status,
                    error: $0.error ?? "",
                    source: $0.source
                )
            }
            .filter { notBlank($0.name) }
    }

    init(_ context: ChatContext?) {
        self.init(context?.resources ?? [])
    }

    var isEmpty: Bool {
        files.isEmpty && skills.isEmpty && mcpConfigs.isEmpty && mcpServers.isEmpty && harnesses.isEmpty && issues.isEmpty
    }

    var hasIssues: Bool { !issues.isEmpty }

    func issues(of kind: ChatContextResourceKind) -> [Issue] {
        issues.filter { $0.kind == kind }
    }

    var fileGroups: [Group<File>] { Self.grouped(files, by: \.dir) }
    var skillGroups: [Group<Skill>] { Self.grouped(skills, by: \.dir) }
    var harnessGroups: [Group<Harness>] { Self.grouped(harnesses, by: \.dir) }

    var showsFiles: Bool { !files.isEmpty || !issues(of: .instructionFile).isEmpty }
    var showsSkills: Bool { !skills.isEmpty || !issues(of: .skill).isEmpty }
    var hasMCP: Bool { !mcpConfigs.isEmpty || !mcpServers.isEmpty }
    var showsMCP: Bool { hasMCP || !issues(of: .mcpConfig).isEmpty || !issues(of: .mcpServer).isEmpty }
    var showsHarnesses: Bool { !harnesses.isEmpty || !issues(of: .acpHarness).isEmpty }

    var filesDetail: String {
        L10n.format(files.count == 1 ? "composer.context.files.one" : "composer.context.files.other", files.count)
    }

    var skillsDetail: String { L10n.format("composer.context.available", skills.count) }
    var harnessesDetail: String { L10n.format("composer.context.available", harnesses.count) }

    var mcpDetail: String {
        L10n.format("composer.context.mcpConnected", mcpServers.filter(\.connected).count, mcpServers.count)
    }

    static func grouped<Item: Equatable>(_ items: [Item], by dir: (Item) -> String) -> [Group<Item>] {
        var groups: [Group<Item>] = []
        for item in items {
            if let index = groups.firstIndex(where: { $0.dir == dir(item) }) {
                groups[index].items.append(item)
            } else {
                groups.append(Group(dir: dir(item), items: [item]))
            }
        }
        return groups
    }
}

/// A page of the context sheet. The raw value is the harness's
/// `-CoderContextSheet` argument.
enum ContextSheetPage: String, CaseIterable, Hashable, Sendable {
    case context
    case files
    case skills
    case mcp
    case acp
}

extension PinnedContextList {
    /// Context, then each kind that has a resource or an issue, in the
    /// web's section order (`ContextUsageIndicator.tsx:565-681`).
    var pages: [ContextSheetPage] {
        [.context] + [
            (showsFiles, ContextSheetPage.files),
            (showsSkills, .skills),
            (showsMCP, .mcp),
            (showsHarnesses, .acp),
        ].filter(\.0).map(\.1)
    }

    func title(of page: ContextSheetPage) -> String {
        switch page {
        case .context: L10n.string("composer.context.popoverTitle")
        case .files: L10n.string("composer.context.files")
        case .skills: L10n.string("composer.context.skills")
        case .mcp: L10n.string("composer.context.mcp")
        case .acp: L10n.string("composer.context.acpAgents")
        }
    }

    /// Whether some of the page's resources failed to load.
    func hasIssues(on page: ContextSheetPage) -> Bool {
        switch page {
        case .context: false
        case .files: !issues(of: .instructionFile).isEmpty
        case .skills: !issues(of: .skill).isEmpty
        case .mcp: !issues(of: .mcpConfig).isEmpty || !issues(of: .mcpServer).isEmpty
        case .acp: !issues(of: .acpHarness).isEmpty
        }
    }

    /// The count the page's menu item and row carry; none for Context.
    func detail(of page: ContextSheetPage) -> String? {
        switch page {
        case .context: nil
        case .files: filesDetail
        case .skills: skillsDetail
        case .mcp: mcpDetail
        case .acp: harnessesDetail
        }
    }
}

extension PinnedContextList.Issue {
    /// "{name} ({kind}: {status})" (`ContextUsageIndicator.tsx:179-184`).
    var kindLabel: String {
        switch kind {
        case .instructionFile: L10n.string("composer.context.kind.file")
        case .skill: L10n.string("composer.context.kind.skill")
        case .mcpConfig: L10n.string("composer.context.kind.mcpConfig")
        case .mcpServer: L10n.string("composer.context.kind.mcpServer")
        case .acpHarness: L10n.string("composer.context.kind.acpHarness")
        case .unknown(let value): value
        }
    }
}

/// `getPathBasename` (`utils/path.ts`).
func contextPathBasename(_ path: String) -> String {
    guard let slash = path.lastIndex(of: "/") else { return path }
    let basename = String(path[path.index(after: slash)...])
    return basename.isEmpty ? path : basename
}

/// `getPathDirname` (`utils/path.ts`): "" without a directory, "/" at the root.
func contextPathDirname(_ path: String) -> String {
    guard let slash = path.lastIndex(of: "/") else { return "" }
    if slash == path.startIndex { return "/" }
    return String(path[..<slash])
}

private extension Optional where Wrapped == String {
    var nonEmpty: String? {
        guard let self, !self.isEmpty else { return nil }
        return self
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
