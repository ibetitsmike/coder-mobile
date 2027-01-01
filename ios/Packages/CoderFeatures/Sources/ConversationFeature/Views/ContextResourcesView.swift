import CoderModels
import DesignKit
import SwiftUI

/// One kind's pinned resources as the context sheet's sections
/// (`ContextUsageIndicator.tsx:565-681`): its directories, each with its
/// items, then the issues. Descriptions show inline, as the sheet has room
/// for them.
struct ContextResourceSections: View {
    let page: ContextSheetPage
    let list: PinnedContextList
    let onManageMCPs: (() -> Void)?

    var body: some View {
        switch page {
        case .context:
            EmptyView()
        case .files:
            ForEach(list.fileGroups, id: \.dir) { group in
                ContextResourceDirectory(dir: group.dir) {
                    ForEach(group.items, id: \.path) { file in
                        ContextResourceRow(icon: group.dir.isEmpty ? "doc" : nil, name: file.name)
                    }
                }
            }
            ContextResourceIssues(issues: list.issues(of: .instructionFile))
        case .skills:
            ForEach(list.skillGroups, id: \.dir) { group in
                ContextResourceDirectory(dir: group.dir) {
                    ForEach(group.items, id: \.source) { skill in
                        ContextResourceRow(icon: group.dir.isEmpty ? "bolt" : nil, name: skill.name, description: skill.description)
                    }
                }
            }
            ContextResourceIssues(issues: list.issues(of: .skill))
        case .mcp:
            if !list.mcpConfigs.isEmpty {
                Section {
                    ForEach(list.mcpConfigs, id: \.self) { config in
                        ContextResourcePath(icon: "doc", path: config)
                    }
                } header: {
                    Text(L10n.string("composer.context.mcpConfigs"))
                }
            }
            ForEach(list.mcpServers, id: \.name) { server in
                ContextResourceServer(server: server)
            }
            ContextResourceIssues(issues: list.issues(of: .mcpConfig))
            ContextServerIssues(issues: list.issues(of: .mcpServer), onManageMCPs: onManageMCPs)
        case .acp:
            ForEach(list.harnessGroups, id: \.dir) { group in
                ContextResourceDirectory(dir: group.dir) {
                    ForEach(group.items, id: \.slug) { harness in
                        ContextResourceRow(icon: group.dir.isEmpty ? "cpu" : nil, name: harness.slug)
                    }
                }
            }
            ContextResourceIssues(issues: list.issues(of: .acpHarness))
        }
    }
}

/// Resources under one directory: a section headed by the path. Resources
/// without a directory get no header (`ContextResourceTreeDirectory`).
private struct ContextResourceDirectory<Content: View>: View {
    let dir: String
    @ViewBuilder let content: Content

    var body: some View {
        if dir.isEmpty {
            Section { content }
        } else {
            Section {
                content
            } header: {
                ContextResourcePath(icon: "folder", path: dir)
            }
        }
    }
}

/// A directory or config path: one line, cut in the middle, except at
/// accessibility sizes, where it wraps.
private struct ContextResourcePath: View {
    let icon: String
    let path: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Label {
            // At accessibility sizes a path wraps after its slashes, not
            // inside a name (".mcp.js" over "on").
            Text(verbatim: typeSize.isAccessibilitySize ? path.replacing(#/\/(?=\S)/#, with: "/\u{200B}") : path)
                .coderTextStyle(.meta)
                .textCase(nil)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .truncationMode(.middle)
        } icon: {
            Image(systemName: icon)
                .accessibilityHidden(true)
        }
        .foregroundStyle(CoderColor.contentSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: path))
    }
}

/// A resource name with its description under it.
private struct ContextResourceRow: View {
    var icon: String?
    let name: String
    var description: String?
    var isSecondary = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let icon {
                Image(systemName: icon)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: HiddenCharacters.shown(name, isFile: false))
                    .coderTextStyle(.callout)
                    .foregroundStyle(isSecondary ? CoderColor.contentSecondary : CoderColor.contentPrimary)
                if let description {
                    Text(verbatim: HiddenCharacters.shown(description, isFile: false))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A connected server is a section of its tools; a disconnected one
/// stays visible, dimmed, without them (`ContextResourceServer`).
private struct ContextResourceServer: View {
    let server: PinnedContextList.Server
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if server.connected {
            Section {
                ForEach(Array(server.tools.enumerated()), id: \.offset) { _, tool in
                    ContextResourceRow(name: tool.name, description: tool.description.flatMap { $0.isEmpty ? nil : $0 }, isSecondary: true)
                }
            } header: {
                Text(verbatim: HiddenCharacters.shown(server.name, isFile: false))
                    .textCase(nil)
            }
        } else {
            Section {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                layout {
                    Text(verbatim: HiddenCharacters.shown(server.name, isFile: false))
                        .coderTextStyle(.callout)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                    Label {
                        Text(L10n.string("mcp.notConnected"))
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(CoderColor.warning)
                    }
                    .coderTextStyle(.caption)
                }
                // Secondary, not the web's dimmed row, so it stays readable.
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// "Issues": resources of one kind the agent could not use, with their
/// errors (`ContextUsageIndicator.tsx:166-190`).
private struct ContextResourceIssues: View {
    let issues: [PinnedContextList.Issue]

    var body: some View {
        if !issues.isEmpty {
            ContextPanelSection {
                ContextAlertPanel(tone: .warning, title: L10n.string("composer.context.issues")) {
                    ForEach(issues, id: \.source) { issue in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(issueLine(issue))
                            if !issue.error.isEmpty {
                                Text(verbatim: issue.error)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

private func issueLine(_ issue: PinnedContextList.Issue) -> AttributedString {
    var name = AttributedString(HiddenCharacters.shown(issue.name, isFile: false) + " ")
    name.foregroundColor = CoderColor.contentPrimary
    return name + AttributedString("(\(issue.kindLabel): \(issue.status.rawValue))")
}

/// "{n} servers not running:" with their names and "Manage MCPs"
/// (`ContextUsageIndicator.tsx:192-227`).
private struct ContextServerIssues: View {
    let issues: [PinnedContextList.Issue]
    let onManageMCPs: (() -> Void)?

    var body: some View {
        if !issues.isEmpty {
            ContextPanelSection {
                ContextAlertPanel(
                    tone: .warning,
                    title: L10n.format(issues.count == 1 ? "composer.context.serversNotRunning.one" : "composer.context.serversNotRunning.other", issues.count),
                    titleWeight: .regular
                ) {
                    Text(verbatim: HiddenCharacters.shown(issues.map(\.name).joined(separator: ", "), isFile: false))
                        .fixedSize(horizontal: false, vertical: true)
                    if let onManageMCPs {
                        Button(L10n.string("composer.context.manageMCPs"), action: onManageMCPs)
                            .buttonStyle(.plain)
                            .foregroundStyle(CoderColor.contentLink)
                            .frame(minHeight: CoderMetrics.touchTarget)
                    }
                }
            }
        }
    }
}

/// A notice panel as a section of its own, drawn without the row's card.
struct ContextPanelSection<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Section {
            content
                .cardListRow()
        }
    }
}

/// `ContextAlert`'s severities (`ContextAlert.tsx`).
enum ContextAlertTone: Hashable, Sendable {
    case info
    case warning
    case error
}

/// The sheet's notice panel: a tone glyph and title over secondary text
/// (`ContextAlert.tsx`, the panel variant).
struct ContextAlertPanel<Content: View>: View {
    let tone: ContextAlertTone
    let title: String
    var titleWeight: Font.Weight = .medium
    @ViewBuilder let content: Content
    @ScaledMetric(relativeTo: .subheadline) private var glyphSize: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                glyph
                    .font(.system(size: glyphSize, weight: .semibold))
                    .accessibilityHidden(true)
                Text(verbatim: title)
                    .coderTextStyle(.callout)
                    .fontWeight(titleWeight)
                    .foregroundStyle(CoderColor.contentPrimary)
            }
            VStack(alignment: .leading, spacing: 6) { content }
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardChrome(border: CoderColor.border)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var glyph: some View {
        switch tone {
        case .info: Image(systemName: "info.circle").foregroundStyle(CoderColor.contentSecondary)
        case .warning: PinnedContextGlyph(tone: .warning)
        case .error: PinnedContextGlyph(tone: .error)
        }
    }
}

/// The context indicator's attention glyph: a circle for an error, a
/// triangle for a change or a resource issue.
struct PinnedContextGlyph: View {
    let tone: PinnedContextTone

    var body: some View {
        switch tone {
        case .warning: Image(systemName: "exclamationmark.triangle").foregroundStyle(CoderColor.warning)
        case .error: Image(systemName: "exclamationmark.circle").foregroundStyle(CoderColor.destructive)
        }
    }
}
