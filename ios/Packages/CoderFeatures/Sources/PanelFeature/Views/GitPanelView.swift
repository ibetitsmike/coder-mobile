import CoderAPI
import CoderModels
import DesignKit
import DiffKit
import SwiftUI
import UIKit

/// A file of the Git tab, pushed on compact (docs/10 screen 13).
public struct GitFileRoute: Hashable {
    public var name: String
}

/// The Git tab (docs/10 screen 12, docs/07 section 7.4). On compact the file
/// list pushes each file's diff; inline, a page of the card has every diff.
struct GitPanelView: View {
    @Bindable var model: GitPanelModel
    let isInline: Bool
    @State private var collection = InlineDiffController()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.GitPanel")
#endif
        VStack(spacing: 0) {
            if !isInline {
                scrollingContent
            } else if inlineTarget != nil {
                diffPage
            } else {
                GitFilesCard(model: model) { content }
            }
            if let commitRoot {
                commitFooter(repoRoot: commitRoot)
            }
        }
        .overlay(alignment: .top) { CoderToastOverlay(toast: $model.toast) }
        // Else its page would come up by itself when the file changes again.
        .onChange(of: isInline && model.hasLostOpenFile, initial: true) { _, isLost in
            if isLost { model.openFile = nil }
        }
        .task(id: model.remoteDiffKey) { await model.observeRemoteDiff() }
        .task(id: model.fileAccessID) { await model.checkFileAccess() }
    }

    /// Every file's diff in the card, from the chosen file on.
    private var diffPage: some View {
        VStack(spacing: 0) {
            PanelPageHeader(title: model.activeItem.map(model.segmentTitle) ?? "", onBack: { model.openFile = nil }) {
                DiffOptionsMenu(model: model, allowsSplit: sizeClass == .regular)
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                PanelSizeButton()
                GitRefreshButton(model: model, isInline: true)
            }
            .padding(.bottom, CoderMetrics.space4)
            Group {
                if let files = collectionFiles {
                    let hidden = Dictionary(uniqueKeysWithValues: files.compactMap { file in
                        model.hiddenLines(in: file).map { (file.name, $0) }
                    })
                    InlineDiffCollection(
                        model: model, files: files, hidden: hidden, commentBox: model.commentBox, wraps: model.wrapsLines, controller: collection
                    )
                    .onChange(of: inlineTarget, initial: true) { _, target in
                        if let target { collection.scrollTo(file: target) }
                    }
                } else {
                    scrollingContent
                }
            }
            .background(CoderColor.surfacePrimary)
        }
        .panelPage { model.openFile = nil }
    }

    /// The inline files when they show unified: a collection view keeps the
    /// rows lazy, where a lazy stack in each pinned section redrew the shown
    /// rows on every scrolled frame, and lets each file scroll sideways.
    private var collectionFiles: [GitFileDiff]? {
        guard isInline, !(model.diffStyle == .split && sizeClass == .regular),
              case .files(let files, _) = model.content, !files.isEmpty else { return nil }
        return files
    }

    private var scrollingContent: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16, pinnedViews: isInline ? [.sectionHeaders] : []) {
                    if !isInline {
                        header
                        if let pullRequest = model.pullRequest {
                            PullRequestRow(pullRequest: pullRequest)
                        }
                    }
                    content
                    if !isInline, dynamicTypeSize.isAccessibilitySize, commitRoot != nil {
                        commitExplanation.frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, isInline ? 0 : 16)
                .padding(.top, 8)
                .padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            // A diff pushed on compact becomes the inline list scrolled
            // to that file (docs/11 "Fold and unfold transitions").
            .onChange(of: isInline ? inlineTarget : nil, initial: true) { _, target in
                guard let target else { return }
                proxy.scrollTo(target, anchor: .top)
            }
        }
    }

    /// The open file once the view has it.
    private var inlineTarget: String? {
        guard let name = model.openFile, case .files(let files, _) = model.content,
              files.contains(where: { $0.name == name }) else { return nil }
        return name
    }

    // MARK: Header

    @ViewBuilder
    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                if let branch = model.branchHeader {
                    BranchHeaderView(header: branch)
                } else {
                    Spacer()
                }
                GitRefreshButton(model: model)
            }
            GitViewSwitcher(model: model)
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch model.content {
        case .empty(let title, let body):
            PanelEmptyState(
                systemImage: model.hasGitContext ? "arrow.left.arrow.right" : "arrow.triangle.branch",
                title: title,
                message: body
            )
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 120)
                .accessibilityLabel(L10n.string("git.diff.loading"))
        case .failed(let error):
            // `DiffViewer.tsx:528-530`.
            ErrorAlertBox(message: error.message, detail: error.detail, showsWorkspacesLink: error.showsWorkspacesLink) {
                Button(L10n.string("git.retry")) { model.refresh() }
                    .secondaryActionStyle(controlSize: .regular)
                    .padding(.top, 8)
            }
        case .authenticationRequired(let prompt):
            GitAuthenticationAlert(prompt: prompt, onReturn: model.refreshRemoteDiffs)
                .id(prompt.loginURL)
        case .files(let files, let stats):
            if files.isEmpty {
                Text(L10n.string(model.effectiveView.isLocal ? "git.files.empty.local" : "git.files.empty.remote"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else if isInline {
                InlineDiffList(model: model, files: files)
            } else {
                fileList(files, stats: stats)
            }
        }
    }

    private func fileList(_ files: [GitFileDiff], stats: DiffStats) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(sectionTitle)
                Spacer()
                DiffStatText(additions: stats.additions, deletions: stats.deletions)
            }
            .padding(.horizontal, 8)
            VStack(spacing: 0) {
                ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                    if index > 0 { Divider().overlay(CoderColor.border) }
                    NavigationLink(value: GitFileRoute(name: file.name)) {
                        GitFileRow(file: file)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius).fill(CoderColor.surfaceSecondary))
            .overlay(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius).strokeBorder(CoderColor.border))
        }
    }

    private var sectionTitle: String {
        model.effectiveView.isLocal ? L10n.string("git.section.working") : (model.activeItem?.itemPrimary ?? "")
    }

    // MARK: Commit

    private var commitRoot: String? {
        guard case .local(let root) = model.effectiveView, model.watcher.repositories[root] != nil else { return nil }
        return root
    }

    private var commitExplanation: some View {
        Text(L10n.string("git.commit.footer"))
            .coderTextStyle(.caption)
            .foregroundStyle(CoderColor.contentSecondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func commitFooter(repoRoot: String) -> some View {
        VStack(spacing: 10) {
            Button {
                model.commit(repoRoot: repoRoot)
            } label: {
                ActionLabel(title: L10n.string("git.commit"), systemImage: "smallcircle.filled.circle")
            }
            .primaryActionStyle()
            .disabled(!model.canCommit(repoRoot: repoRoot))
            if !isInline, !dynamicTypeSize.isAccessibilitySize {
                commitExplanation
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .overlay(alignment: .top) { Divider().overlay(CoderColor.border) }
    }
}

private struct GitAuthenticationAlert: View {
    let prompt: GitPanelModel.ExternalAuthPrompt
    let onReturn: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.showsDeploymentLinks) private var showsDeploymentLinks
    @State private var awaitingLogin = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error = prompt.error {
                ErrorAlertBox(message: error.message, detail: error.detail, showsWorkspacesLink: error.showsWorkspacesLink)
            }
            CardIconStack {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(CoderColor.warning)
                    .accessibilityHidden(true)
            } content: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: L10n.format("git.auth.title", prompt.displayName))
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                    Text(verbatim: L10n.format(prompt.isOwner ? "git.auth.owner" : "git.auth.viewer", prompt.displayName))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                    if showsDeploymentLinks, let url = prompt.loginURL {
                        Button(L10n.format("git.auth.login", prompt.displayName)) {
                            awaitingLogin = true
                            openURL(url)
                        }
                        .secondaryActionStyle(controlSize: .regular)
                        .hoverEffect(.highlight)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .cardChrome(border: CoderColor.warning.opacity(0.5))
        }
        .onChange(of: scenePhase) { _, phase in
            if awaitingLogin, phase == .active { onReturn() }
        }
    }
}

extension GitView {
    var isLocal: Bool {
        if case .local = self { true } else { false }
    }
}

// MARK: - Header parts

struct GitRefreshButton: View {
    let model: GitPanelModel
    var isInline = false
    @State private var turns = 0.0

    var body: some View {
        Button {
            model.refresh()
            withAnimation(.easeInOut(duration: 0.6)) { turns += 1 }
        } label: {
            if isInline {
                PanelRoundIcon(systemImage: "arrow.clockwise").rotationEffect(.degrees(turns * 360))
            } else {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 17, weight: .medium))
                    .rotationEffect(.degrees(turns * 360))
                    .frame(width: 32, height: 32)
            }
        }
        .modifier(RefreshButtonStyle(isInline: isInline))
        .help(L10n.string("git.refresh"))
        .accessibilityLabel(L10n.string("git.refresh"))
    }
}

private struct RefreshButtonStyle: ViewModifier {
    let isInline: Bool

    func body(content: Content) -> some View {
        if isInline {
            content.buttonStyle(.plain).hoverEffect(.highlight)
        } else {
            content.buttonStyle(.glass).buttonBorderShape(.circle)
        }
    }
}

struct PullRequestActions: View {
    let url: URL

    var body: some View {
        Link(destination: url) {
            Label(L10n.string("git.viewPR"), systemImage: "arrow.up.right.square")
        }
        Button { UIPasteboard.general.url = url } label: {
            Label(L10n.string("git.copyLink"), systemImage: "doc.on.doc")
        }
        ShareLink(item: url)
    }
}

struct BranchHeaderView: View {
    let header: GitPanelModel.BranchHeader

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 16))
                .foregroundStyle(CoderColor.contentSecondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: header.branch)
                    .font(.custom(CoderFonts.Face.codeMedium.name, size: 14, relativeTo: .subheadline))
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1, atAccessibilitySizes: 3)
                    .truncationMode(.middle)
                if let meta {
                    SeparatedText(meta)
                        .coderTextStyle(.meta)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(2, atAccessibilitySizes: nil)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contextMenu {
            Button(L10n.string("git.copyBranch"), systemImage: "doc.on.doc") {
                UIPasteboard.general.string = header.branch
            }
        }
    }

    private var meta: String? {
        var parts: [String] = []
        if let repository = header.repository { parts.append(repository) }
        if let base = header.baseBranch {
            if let commits = header.commitsAhead, commits > 0 {
                parts.append(L10n.format(commits == 1 ? "git.header.commitAhead" : "git.header.commitsAhead", commits, base))
            } else {
                parts.append(L10n.format("git.header.base", base))
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }
}

/// The view switcher (`GitViewSwitcher`, `GitPanel.tsx:566-669`): segments
/// for two or three entries, a menu for more, a label for one.
struct GitViewSwitcher: View {
    @Bindable var model: GitPanelModel
    var prefersMenu = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.GitSwitcher")
#endif
        let items = model.items
        if items.isEmpty {
            Label(L10n.string("git.noChanges"), systemImage: "arrow.triangle.branch")
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
        } else if items.count == 1, let item = items.first {
            Text(verbatim: model.segmentTitle(item))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, pillVerticalPadding)
                .frame(minHeight: 36)
                .background(pill(filled: true))
        } else if model.usesSegments, !prefersMenu {
            Picker(L10n.string("git.switchView"), selection: selection) {
                ForEach(items) { item in
                    Text(verbatim: model.segmentTitle(item)).tag(item.id)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
        } else {
            let active = model.activeItem
            let activeIndicator = active?.state.pullRequestIndicator
            let activeStateLabel = activeIndicator == nil ? nil : active?.state.label
            let activeTitle = active.map(model.segmentTitle) ?? ""
            Menu {
                GitViewChoices(model: model)
            } label: {
                HStack(spacing: 6) {
                    // The web's trigger pill: the state's glyph and label (`GitPanel.tsx:586-605`).
                    if let activeIndicator, let activeStateLabel {
                        PullRequestGlyph(activeIndicator, scale: .medium)
                        if !dynamicTypeSize.isAccessibilitySize {
                            Text(verbatim: activeStateLabel)
                                .foregroundStyle(activeIndicator.color)
                        }
                    }
                    if dynamicTypeSize.isAccessibilitySize {
                        // One text, so a wrap falls between words: two broke
                        // "Merged" into "Merge", "d".
                        Text(Self.triggerTitle(state: activeStateLabel, color: activeIndicator?.color, title: activeTitle))
                    } else {
                        Text(verbatim: activeTitle)
                    }
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
                .lineLimit(1, atAccessibilitySizes: 3)
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, pillVerticalPadding)
                .frame(minHeight: 36)
                .background(pill(filled: false))
            }
            .buttonStyle(.plain)
            .menuOrder(.fixed)
            .hoverEffect(.highlight)
            .accessibilityLabel(L10n.string("git.switchView"))
            .accessibilityValue([activeStateLabel, activeTitle].compactMap { $0 }.joined(separator: " "))
        }
    }

    /// A capsule, a rounded rectangle at accessibility sizes, where the
    /// label wraps and a two-line capsule read as an oval ("PR\n#18411").
    @ViewBuilder
    private func pill(filled: Bool) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            pill(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous), filled: filled)
        } else {
            pill(Capsule(), filled: filled)
        }
    }

    @ViewBuilder
    private func pill(_ shape: some InsettableShape, filled: Bool) -> some View {
        if filled {
            shape.fill(CoderColor.surfaceSecondary)
        } else {
            shape.strokeBorder(CoderColor.border)
        }
    }

    private var pillVerticalPadding: CGFloat { dynamicTypeSize.isAccessibilitySize ? 8 : 0 }

    private static func triggerTitle(state: String?, color: Color?, title: String) -> AttributedString {
        guard let state else { return AttributedString(title) }
        var text = AttributedString(state)
        text.foregroundColor = color
        return text + AttributedString(" " + title)
    }

    private var selection: Binding<String> { GitViewChoices.selection(model) }
}

/// The entries of the menu that switches the view.
struct GitViewChoices: View {
    let model: GitPanelModel

    var body: some View {
        let selection = Self.selection(model)
        ForEach(model.items) { item in
            Toggle(isOn: Binding(
                get: { selection.wrappedValue == item.id },
                set: { _ in selection.wrappedValue = item.id }
            )) {
                Text(verbatim: item.itemPrimary)
                if let detail = Self.menuDetail(item) {
                    Text(verbatim: detail)
                }
                if let indicator = item.state.pullRequestIndicator,
                   let image = UIImage(systemName: indicator.symbolName)?
                       .withTintColor(UIColor(indicator.color), renderingMode: .alwaysOriginal) {
                    Image(uiImage: image)
                }
            }
        }
    }

    /// A menu's icon is not read by VoiceOver, so a pull request's state is
    /// repeated in the second line.
    nonisolated static func menuDetail(_ item: GitViewItem) -> String? {
        guard let secondary = item.itemSecondary, !secondary.isEmpty else {
            return item.state.pullRequestIndicator == nil ? nil : item.state.label
        }
        guard item.state.pullRequestIndicator != nil else { return secondary }
        return item.state.label + " · " + secondary
    }

    static func selection(_ model: GitPanelModel) -> Binding<String> {
        Binding {
            model.activeItem?.id ?? ""
        } set: { id in
            if let item = model.items.first(where: { $0.id == id }) { model.select(item) }
        }
    }
}

extension GitViewState {
    var pullRequestIndicator: PullRequestIndicator? {
        switch self {
        case .open: .open
        case .draft: .draft
        case .merged: .merged
        case .closed: .closed
        case .branch, .working: nil
        }
    }
}

struct PullRequestRow: View {
    let pullRequest: GitPanelModel.PullRequest
    @Environment(\.openURL) private var openURL
    @Environment(\.showsDeploymentLinks) private var showsDeploymentLinks
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At accessibility sizes "View PR" beside the text left both a word
        // or two a line: it goes under the text.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space12))
            : AnyLayout(HStackLayout(spacing: 14))
        layout {
            HStack(spacing: 14) {
                PullRequestGlyph(indicator)
                    .font(.system(size: 20))
                details
            }
            if showsDeploymentLinks, let url = pullRequest.url {
                Button(L10n.string("git.viewPR")) { openURL(url) }
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentLink)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius).fill(CoderColor.surfaceSecondary))
        .overlay(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius).strokeBorder(CoderColor.border))
        .accessibilityElement(children: .combine)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: L10n.format("git.pr.title", stateLabel, pullRequest.number))
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
            if !pullRequest.title.isEmpty {
                Text(verbatim: pullRequest.title)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .lineLimit(2, atAccessibilitySizes: 5)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var indicator: PullRequestIndicator {
        switch pullRequest.state {
        case .merged: .merged
        case .closed: .closed
        case .draft: .draft
        default: .open
        }
    }

    private var stateLabel: String {
        switch pullRequest.state {
        case .merged: L10n.string("git.pr.merged")
        case .closed: L10n.string("git.pr.closed")
        case .draft: L10n.string("git.pr.draft")
        default: L10n.string("git.pr.open")
        }
    }
}

// MARK: - Files

/// The change badge: A, M, D or R, colored like the web's `changeColor`
/// (`utils/diffColors.ts`), which paints renames as modified.
struct ChangeBadge: View {
    let change: GitFileChange
    var isOutlined = false

    var body: some View {
        Text(verbatim: letter)
            .coderTextStyle(.code)
            .minimumScaleFactor(0.5)
            .foregroundStyle(color)
            .frame(width: 28, height: 28)
            .background {
                if isOutlined {
                    RoundedRectangle(cornerRadius: CoderMetrics.tileSmallRadius).fill(color.opacity(0.12)).strokeBorder(color, lineWidth: 1.5)
                } else {
                    Circle().fill(color.opacity(0.18))
                }
            }
            .accessibilityLabel(L10n.string(labelKey))
    }

    private var letter: String {
        switch change {
        case .added: "A"
        case .modified: "M"
        case .deleted: "D"
        case .renamed: "R"
        }
    }

    private var labelKey: String {
        switch change {
        case .added: "git.change.added"
        case .modified: "git.change.modified"
        case .deleted: "git.change.deleted"
        case .renamed: "git.change.renamed"
        }
    }

    private var color: Color {
        switch change {
        case .added: CoderColor.gitAdded
        case .modified, .renamed: CoderColor.gitModified
        case .deleted: CoderColor.gitDeleted
        }
    }
}

struct GitFileRow: View {
    let file: GitFileDiff
    /// In the regular layout's card, where the counts stand under the path.
    var isInline = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 14) {
#if DEBUG
        let _ = StreamPerfSpans.count("body.GitFileRow")
#endif
            ChangeBadge(change: file.change, isOutlined: isInline)
            // At accessibility sizes the counts go under the path: beside
            // it the name kept "clock…".
            let stacks = isInline || dynamicTypeSize.isAccessibilitySize
            VStack(alignment: .leading, spacing: 3) {
                DotBreakingText(file.fileName, breaks: dynamicTypeSize.isAccessibilitySize)
                    .coderTextStyle(.code)
                    .fontWeight(isInline ? .semibold : nil)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1, atAccessibilitySizes: 3)
                if !file.directory.isEmpty {
                    Text(verbatim: file.directory)
                        .coderTextStyle(.meta)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(1, atAccessibilitySizes: 2)
                        .truncationMode(.head)
                }
                if stacks { DiffStatText(additions: file.additions, deletions: file.deletions) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !stacks { DiffStatText(additions: file.additions, deletions: file.deletions) }
            RowChevron()
        }
        .padding(.horizontal, isInline ? 0 : 16)
        .padding(.vertical, isInline ? 6 : 12)
        .frame(minHeight: CoderMetrics.rowMinHeight)
        .contentShape(Rectangle())
    }
}

// MARK: - Shared

struct PanelEmptyState<Actions: View>: View {
    let systemImage: String
    let title: String
    let message: String?
    @ViewBuilder var actions: () -> Actions

    init(systemImage: String, title: String, message: String?, @ViewBuilder actions: @escaping () -> Actions = { EmptyView() }) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.actions = actions
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 20))
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 10).fill(CoderColor.surfaceSecondary))
            Text(verbatim: title)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
            if let message {
                Text(verbatim: message)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            actions()
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
    }
}
