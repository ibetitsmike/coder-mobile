import CoderModels
import DesignKit
import SwiftUI

/// Stays above the composer while the agent waits for a yes or no to the workspace it wants to use.
struct WorkspaceRequestCard: View {
    let composer: ComposerModel
    let request: ChatWorkspaceRequest
    let limit: CGFloat
    @State private var controlsHeight: CGFloat = 0

    var body: some View {
        let workspace = request.workspace
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Label(L10n.string("workspaceRequest.title"), systemImage: toolIconNames[requestWorkspaceTool] ?? "wrench")
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                Text(verbatim: "\(workspace.owner)/\(workspace.name)")
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                // Above the template, so that large text does not push it out of view.
                if workspace.shared == true {
                    Text(L10n.format("workspaceRequest.shared", workspace.owner))
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentPrimary)
                }
                Text(L10n.format("workspaceRequest.detail", workspace.template, workspace.status))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .id("request")
            .scrollsPast(max(48, limit - controlsHeight), keepingInView: "request")
            .clipped()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(spacing: 8) { buttons }
            }
            .disabled(!composer.canAnswerWorkspace)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .overlay(alignment: .top) { Rectangle().fill(CoderColor.border).frame(height: 1) }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
        }
        .questionChrome()
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var buttons: some View {
        button("workspaceRequest.approve", approve: true)
        button("workspaceRequest.decline", approve: false)
    }

    private func button(_ title: String, approve: Bool) -> some View {
        Button {
            Task { await composer.answerWorkspaceRequest(approve: approve) }
        } label: {
            ActionLabel(title: L10n.string(title))
        }
        .outlineActionStyle(border: CoderColor.borderSecondary)
    }
}
