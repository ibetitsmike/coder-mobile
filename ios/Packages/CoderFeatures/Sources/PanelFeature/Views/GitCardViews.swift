import CoderModels
import DesignKit
import DiffKit
import SwiftUI

/// The Git tab in the regular layout's card: the repository, the selected
/// view with its numbers, and the files, each of which opens its diff.
struct GitFilesCard<Status: View>: View {
    let model: GitPanelModel
    /// In place of the files while there are none.
    @ViewBuilder let status: Status
    @Environment(\.showsDeploymentLinks) private var showsDeploymentLinks

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CoderMetrics.space12) {
                repository
                if !model.items.isEmpty { GitViewMenu(model: model) }
                if let pullRequest = model.pullRequest { details(pullRequest) }
                files
            }
            .padding(.horizontal, CoderMetrics.space16)
            .padding(.bottom, CoderMetrics.space24)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var repository: some View {
        HStack(spacing: 0) {
            Group {
                if let header = model.branchHeader {
                    Label {
                        Text(verbatim: header.repository ?? header.branch)
                            .lineLimit(1, atAccessibilitySizes: 3)
                            .truncationMode(.middle)
                    } icon: {
                        Image(systemName: "book.closed").foregroundStyle(CoderColor.contentSecondary).accessibilityHidden(true)
                    }
                    .coderTextStyle(.rowTitle, size: 15)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .contextMenu {
                        Button(L10n.string("git.copyBranch"), systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = header.branch
                        }
                    }
                } else if model.items.isEmpty {
                    Label(L10n.string("git.noChanges"), systemImage: "arrow.triangle.branch")
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PanelSizeButton()
            GitRefreshButton(model: model, isInline: true)
        }
        .glassNeighbours()
        .padding(.trailing, -CoderMetrics.space4)
    }

    private func details(_ pullRequest: GitPanelModel.PullRequest) -> some View {
        // The row above has the number only where it shows the pull request itself.
        let number = model.effectiveView.isLocal ? L10n.format("git.item.pullRequest", pullRequest.number) : ""
        let parts = [number, pullRequest.state.label, pullRequest.title].filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 0) {
            SeparatedText(parts.joined(separator: SeparatedText.separator))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if showsDeploymentLinks, let url = pullRequest.url {
                Link(L10n.string("git.viewPR"), destination: url)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentLink)
                    .frame(minHeight: CoderMetrics.touchTarget)
                    .contentShape(Rectangle())
                    .hoverEffect(.highlight)
                    .contextMenu { PullRequestActions(url: url) }
                    .accessibilityLabel("\(L10n.string("git.viewPR")) #\(pullRequest.number) \(pullRequest.title)")
                    .padding(.vertical, -6)
            }
        }
        .padding(.horizontal, 2)
    }

    @ViewBuilder
    private var files: some View {
        let files = model.currentFiles
        if files.isEmpty {
            status
        } else {
            PlaceSectionLabel(files.count == 1
                ? L10n.string("git.filesChanged.one") : L10n.format("git.filesChanged.many", String(files.count)))
                .padding(.horizontal, 2)
                .padding(.top, CoderMetrics.space4)
                .accessibilityAddTraits(.isHeader)
            OutlinedRows(items: files) { file in
                Button { model.openFile = file.name } label: { GitFileRow(file: file, isInline: true) }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The selected pull request, branch or working changes. With more than one it opens the choice.
private struct GitViewMenu: View {
    @Bindable var model: GitPanelModel

    var body: some View {
        if model.items.count == 1 {
            row(hasChoice: false).accessibilityElement(children: .combine)
        } else {
            Menu {
                GitViewChoices(model: model)
            } label: {
                row(hasChoice: true)
            }
            .buttonStyle(.plain)
            .menuOrder(.fixed)
            .hoverEffect(.highlight)
            .accessibilityLabel(L10n.string("git.switchView"))
            .accessibilityValue(accessibilityValue)
        }
    }

    private var title: String { model.activeItem.map(model.segmentTitle) ?? "" }

    private var accessibilityValue: String {
        let stats = model.activeStats
        let state = model.activeItem.flatMap { $0.state.pullRequestIndicator == nil ? nil : $0.state.label }
        return [state, title, "+\(stats.additions) \u{2212}\(stats.deletions)"].compactMap { $0 }.joined(separator: " ")
    }

    private func row(hasChoice: Bool) -> some View {
        let stats = model.activeStats
        return HStack(spacing: CoderMetrics.space12) {
            if let indicator = model.activeItem?.state.pullRequestIndicator {
                PullRequestGlyph(indicator, scale: .medium)
            } else {
                Image(systemName: "arrow.triangle.branch").foregroundStyle(CoderColor.contentSecondary).accessibilityHidden(true)
            }
            StackingRow(spacing: CoderMetrics.space8) {
                Text(verbatim: title)
                    .coderTextStyle(.rowTitle, size: 15)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1, atAccessibilitySizes: 3)
                    .truncationMode(.middle)
            } trailing: {
                DiffStatText(additions: stats.additions, deletions: stats.deletions)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if hasChoice { RowChevron(systemImage: "chevron.down") }
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space8)
        .frame(minHeight: CoderMetrics.touchTarget)
        .background { CardRowBackground(.only, on: CoderColor.surfaceSecondary) }
        .contentShape(Rectangle())
    }
}
