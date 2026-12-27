import CoderModels
import DesignKit
import SwiftUI
import WorkspacesFeature

struct DetailChooser<Content: View>: View {
    let symbol: String?
    let title: LocalizedStringKey
    let description: LocalizedStringKey
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(spacing: 10) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 30, weight: .medium))
                            .frame(width: 68, height: 68)
                            .background(CoderColor.surfaceSecondary, in: RoundedRectangle(cornerRadius: 18))
                            .accessibilityHidden(true)
                    }
                    Text(title)
                        .coderTextStyle(.title)
                        .accessibilityAddTraits(.isHeader)
                    Text(description)
                        .coderTextStyle(.body)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                content
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollDismissesKeyboard(.interactively)
        .background(CoderColor.surfacePrimary)
        .foregroundStyle(CoderColor.contentPrimary)
        .tint(CoderColor.contentPrimary)
    }
}

struct DetailChoice<Content: View>: View {
    let action: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                content
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(CoderColor.surfaceSecondary, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
    }
}

struct WorkspaceStartPage: View {
    let model: WorkspacesListModel
    let openWorkspace: (Workspace) -> Void
    let find: () -> Void

    var body: some View {
        DetailChooser(symbol: "display", title: "Choose a workspace",
                      description: "Open a workspace to see its status, agent chats and build history.") {
            if let workspaces = model.workspaces?.filter(\.isTemplateAvailable), !workspaces.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Recently used")
                        .coderTextStyle(.label)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(workspaces.sorted { $0.lastUsedAt > $1.lastUsedAt }.prefix(4)) { workspace in
                        choice(workspace)
                    }
                }
            }
            Button("Find a workspace", systemImage: "magnifyingglass", action: find)
                .buttonStyle(.bordered)
                .controlSize(.large)
                .hoverEffect(.highlight)
                .frame(maxWidth: .infinity)
        }
        .environment(\.isStatusStale, model.isStale)
    }

    private func choice(_ workspace: Workspace) -> some View {
        let status = WorkspaceStatusDisplay(workspace)
        let template = templateDisplayName(workspace)
        return DetailChoice(action: { openWorkspace(workspace) }) {
            LetterTile(template, size: 38)
            StackingRow(spacing: 12, fills: true, stackedSpacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: workspace.name).coderTextStyle(.rowTitle)
                    Text(verbatim: "\(workspace.ownerName) · \(template)")
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .lineLimit(2)
            } trailing: {
                WorkspaceStatusBadge(label: status.label, variant: status.variant, mark: status.mark)
            }
        }
    }
}
