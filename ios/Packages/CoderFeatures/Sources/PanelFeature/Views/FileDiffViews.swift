import CoderModels
import DesignKit
import DiffKit
import SwiftUI

// MARK: - Compact: one file per screen

/// A pushed file diff (docs/10 screen 13).
struct FileDiffScreen: View {
    @Bindable var model: GitPanelModel
    @State var fileName: String
    @State private var viewportWidth: CGFloat = 0
    @State private var hasHiddenCharacters = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let files = model.currentFiles
#if DEBUG
        let _ = StreamPerfSpans.count("body.FileDiffScreen")
#endif
        let index = files.firstIndex { $0.name == fileName }
        // Unwrapped unified lines scroll sideways together, so the rows can
        // be lazy in one scroll view.
        let scrollsSideways = layout == .unified && !model.wrapsLines
        ScrollView(scrollsSideways ? [.vertical, .horizontal] : .vertical) {
            if let index {
                let file = files[index]
                FileDiffContent(
                    file: file,
                    layout: layout,
                    wraps: model.wrapsLines,
                    commentBox: $model.commentBox,
                    draft: $model.commentDraft,
                    sidewaysViewport: scrollsSideways ? viewportWidth : nil,
                    hidden: model.hiddenLines(in: file),
                    onOpenHidden: { lines, end in Task { await model.openHiddenLines(lines, end, in: file) } }
                ) { comment in
                    model.addComment(comment, focusComposer: false)
                }
                .padding(.bottom, 96)
            }
        }
        .onChange(of: files.isEmpty && requiresLogin, initial: true) { _, required in
            if required { model.openFile = nil }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if hasHiddenCharacters {
                Text(L10n.string("diff.hiddenCharacters"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(CoderColor.surfacePrimary)
            }
        }
        .task(id: index.map { files[$0] }) { hasHiddenCharacters = index.map { files[$0].hasHiddenCharacters } ?? false }
        .scrollIndicators(.hidden, axes: .horizontal)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewportWidth = $0 }
        .scrollDismissesKeyboard(.interactively)
        .background(CoderColor.surfacePrimary)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if let index { title(files[index]) }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    guard let index, !files.isEmpty else { return }
                    model.commentBox = nil
                    fileName = files[(index + 1) % files.count].name
                } label: {
                    Image(systemName: "chevron.down")
                }
                .disabled(files.count < 2)
                .accessibilityLabel(L10n.string("diff.nextFile"))
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                DiffOptionsMenu(model: model, allowsSplit: sizeClass == .regular)
            }
        }
        .safeAreaInset(edge: .bottom) {
            // At accessibility sizes the bar waits while a comment is being
            // written: with the keyboard it left the editor's buttons no room.
            if model.pendingCommentCount > 0, !(dynamicTypeSize.isAccessibilitySize && model.commentBox != nil) {
                PendingCommentsBar(count: model.pendingCommentCount) { model.reviewComments?() }
            }
        }
    }

    private var requiresLogin: Bool {
        if case .authenticationRequired = model.content { true } else { false }
    }

    private var layout: DiffLayout {
        model.diffStyle == .split && sizeClass == .regular ? .split : .unified
    }

    private func title(_ file: GitFileDiff) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: file.fileName)
                .coderTextStyle(.codeTitle)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(1)
            HStack(spacing: 6) {
                if !file.directory.isEmpty {
                    Text(verbatim: "\(file.directory) \u{00B7}")
                        .lineLimit(1)
                        .truncationMode(.head)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                DiffStatText(additions: file.additions, deletions: file.deletions)
            }
            .coderTextStyle(.meta)
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Unified diff", "Split diff" (regular width only) and wrap lines.
struct DiffOptionsMenu: View {
    @Bindable var model: GitPanelModel
    let allowsSplit: Bool
    @Environment(\.shellLayout) private var layout

    var body: some View {
        Menu {
            Picker(L10n.string("diff.style"), selection: Binding { model.diffStyle } set: { model.setDiffStyle($0) }) {
                Label(L10n.string("diff.unified"), systemImage: "rectangle.grid.1x2").tag(DiffStyle.unified)
                if allowsSplit {
                    Label(L10n.string("diff.split"), systemImage: "rectangle.split.2x1").tag(DiffStyle.split)
                }
            }
            .disabled(!model.hasGitContext)
            Toggle(isOn: $model.wrapsLines) {
                Label(L10n.string("diff.wrap"), systemImage: "text.word.spacing")
            }
        } label: {
            if layout == .regular { PanelRoundIcon(systemImage: "ellipsis", isMenu: true) } else { Image(systemName: "ellipsis") }
        }
        .background { if layout == .regular { PanelRoundIcon.glass } }
        .accessibilityLabel(L10n.string("diff.options"))
    }
}

struct PendingCommentsBar: View {
    let count: Int
    let onReview: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At accessibility sizes Review goes under the text: beside it both
        // broke inside their words ("comme" over "nt", "Rev" over "iew").
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                Text(count, format: .number)
                    .coderTextStyle(.meta)
                    .foregroundStyle(CoderColor.contentLink)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(CoderColor.contentLink.opacity(0.18)))
                Text(L10n.string(count == 1 ? "diff.pending.one" : "diff.pending.other"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(action: onReview) {
                Text(L10n.string("diff.review")).coderTextStyle(.rowTitle)
            }
            .primaryActionStyle(controlSize: .large)
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 26).fill(CoderColor.surfaceSecondary))
        .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(CoderColor.border))
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Inline: every file in place (regular width)

struct InlineDiffList: View {
    @Bindable var model: GitPanelModel
    let files: [GitFileDiff]
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        ForEach(files) { file in
#if DEBUG
        let _ = StreamPerfSpans.count("body.InlineDiffList")
#endif
            Section {
                FileDiffContent(
                    file: file,
                    layout: model.diffStyle == .split && sizeClass == .regular ? .split : .unified,
                    wraps: model.wrapsLines,
                    commentBox: $model.commentBox,
                    draft: $model.commentDraft,
                    hidden: model.hiddenLines(in: file),
                    onOpenHidden: { lines, end in Task { await model.openHiddenLines(lines, end, in: file) } }
                ) { comment in
                    model.addComment(comment, focusComposer: true)
                }
            } header: {
                InlineFileHeader(file: file)
            }
            .id(file.name)
        }
    }
}

struct InlineFileHeader: View {
    let file: GitFileDiff

    var body: some View {
        HStack(spacing: 12) {
            ChangeBadge(change: file.change)
            Text(verbatim: file.shownName)
                .coderTextStyle(.code)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(1, atAccessibilitySizes: 2)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
            DiffStatText(additions: file.additions, deletions: file.deletions)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(CoderColor.surfacePrimary)
        .overlay(alignment: .top) { Divider().overlay(CoderColor.border) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - One file's lines with the comment editor

/// A file's hunks and lines. Tapping a line opens the comment editor under
/// it; tapping another line while it is open extends the selection.
struct FileDiffContent: View {
    let file: GitFileDiff
    let layout: DiffLayout
    let wraps: Bool
    @Binding var commentBox: DiffCommentBox?
    @Binding var draft: String
    /// The visible width when the enclosing scroll view scrolls the whole
    /// file sideways: rows are then lazy and as wide as the widest line, and
    /// hunk headers and the editor stay in view.
    var sidewaysViewport: CGFloat?
    let hidden: HiddenLinesDisplay?
    let onOpenHidden: (HiddenLines, HiddenLinesModel.End) -> Void
    let onSubmit: (DiffLineComment) -> Void
    @State private var width: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var shown: GitFileDiff { hidden?.expanded.file ?? file }

    enum Segment: Identifiable, Equatable {
        case header(Int, String)
        case hidden(Int, HiddenLines)
        case lines(Int, [DiffRow])
        case editor

        var id: Int {
            switch self {
            case .header(let id, _), .hidden(let id, _), .lines(let id, _): id
            case .editor: -1
            }
        }
    }

    var body: some View {
        DiffEmphasisReader(DiffEmphasisKey(file)) { emphasis in
#if DEBUG
        let _ = StreamPerfSpans.count("body.FileDiffContent")
#endif
            if let sidewaysViewport {
                lazyContent(emphasis, viewport: sidewaysViewport)
            } else if wraps || layout == .split {
                lazyContent(emphasis, viewport: nil)
            } else {
                content(emphasis)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// Unwrapped unified hunks, each scrolling sideways on its own.
    private func content(_ emphasis: DiffEmphasis) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(segments) { segment in
                switch segment {
                case .header(_, let text):
                    DiffHunkHeaderView(text)
                case .hidden(_, let lines):
                    HiddenLinesRow(
                        lines: lines,
                        isLoading: hidden?.loading == lines.stretch,
                        failure: hidden?.failure?.stretch == lines.stretch ? hidden?.failure : nil,
                        onOpen: { onOpenHidden(lines, $0) }
                    )
                case .lines(_, let rows):
                    lines(rows, emphasis: emphasis)
                case .editor:
                    editor
                }
            }
        }
        .coordinateSpace(.diffRows)
    }

    private enum Item: Identifiable {
        case header(Int, String)
        case hidden(Int, HiddenLines)
        case row(DiffRow)
        case editor

        var id: Int {
            switch self {
            case .header(let id, _), .hidden(let id, _): id
            case .row(let row): row.id
            case .editor: -1
            }
        }
    }

    /// One lazy row per line. With a `viewport`, the enclosing scroll view
    /// also scrolls sideways and the rows fit the widest line.
    @ViewBuilder
    private func lazyContent(_ emphasis: DiffEmphasis, viewport: CGFloat?) -> some View {
        let items: [Item] = segments.flatMap { segment -> [Item] in
            switch segment {
            case .header(let id, let text): [.header(id, text)]
            case .hidden(let id, let hidden): [.hidden(id, hidden)]
            case .lines(_, let rows): rows.map(Item.row)
            case .editor: [.editor]
            }
        }
        let stack = LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                switch item {
                case .header(_, let text):
                    DiffHunkHeaderView(text).keepsInView(width: viewport)
                case .hidden(_, let lines):
                    HiddenLinesRow(
                        lines: lines,
                        isLoading: hidden?.loading == lines.stretch,
                        failure: hidden?.failure?.stretch == lines.stretch ? hidden?.failure : nil,
                        onOpen: { onOpenHidden(lines, $0) }
                    )
                    .keepsInView(width: viewport)
                case .row(let row):
                    rowView(row, emphasis: emphasis)
                case .editor:
                    editor.keepsInView(width: viewport)
                }
            }
        }
        .coordinateSpace(.diffRows)
        if let viewport {
            stack.frame(width: Swift.max(viewport, unwrappedRowWidth))
        } else {
            stack
        }
    }

    private var unwrappedRowWidth: CGFloat {
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("diff.width", span) }
        #endif
        guard let font = CoderTextStyle.code.uiFont(dynamicTypeSize) else { return 0 }
        return shown.hunks.unwrappedRowWidth(font: font)
    }

    @ViewBuilder
    private var editor: some View {
        if let box = activeBox {
            DiffBoxEditor(box: box, files: [shown], commentBox: $commentBox, draft: $draft, onSubmit: onSubmit)
        }
    }

    private var activeBox: DiffCommentBox? {
        guard let commentBox, commentBox.fileName == file.name else { return nil }
        return commentBox
    }

    private var segments: [Segment] {
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("diff.segments", span) }
        #endif
        return Self.segments(hidden?.expanded.rows(layout: layout) ?? file.rows(layout: layout), editorAfter: activeBox.map { DiffLineRef(side: $0.endSide, number: $0.end) })
    }

    /// Hunk headers, runs of lines, and the editor after the row that shows
    /// `end`, the selection's end.
    nonisolated static func segments(_ rows: [DiffRow], editorAfter end: DiffLineRef?) -> [Segment] {
        var segments: [Segment] = []
        var run: [DiffRow] = []
        func flush() {
            if let first = run.first { segments.append(.lines(first.id, run)) }
            run.removeAll()
        }
        for row in rows {
            if case .hunkHeader(let index, let text) = row {
                flush()
                segments.append(.header(index, text))
                continue
            }
            if case .hiddenLines(let index, let hidden) = row {
                flush()
                segments.append(.hidden(index, hidden))
                continue
            }
            run.append(row)
            if let end, row.refs.contains(end) {
                flush()
                segments.append(.editor)
            }
        }
        flush()
        return segments
    }

    private func lines(_ rows: [DiffRow], emphasis: DiffEmphasis) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in rowView(row, emphasis: emphasis) }
            }
            .frame(minWidth: width, alignment: .leading)
        }
    }

    @ViewBuilder
    private func rowView(_ row: DiffRow, emphasis: DiffEmphasis) -> some View {
        switch row {
        case .hunkHeader, .hiddenLines:
            EmptyView()
        case .unified(_, let line):
            DiffLineView(line: line, number: line.newNumber ?? line.oldNumber, numberDigits: shown.hunks.lineNumberDigits, isSelected: isSelected(line.ref), wraps: wraps, emphasis: emphasis.ranges(for: line))
                .contentShape(Rectangle())
                .onTapGesture { tap(line.ref) }
        case .split(_, let left, let right):
            let leftRef = left?.oldNumber.map { DiffLineRef(side: .deletions, number: $0) }
            let rightRef = right?.newNumber.map { DiffLineRef(side: .additions, number: $0) }
            HStack(spacing: 0) {
                DiffLineView(line: left, number: left?.oldNumber, numberDigits: shown.hunks.lineNumberDigits, isSelected: isSelected(leftRef), wraps: true, emphasis: emphasis.ranges(for: left), fillsHeight: true)
                    .contentShape(Rectangle())
                    .onTapGesture { tap(leftRef) }
                Divider().overlay(CoderColor.border)
                DiffLineView(line: right, number: right?.newNumber, numberDigits: shown.hunks.lineNumberDigits, isSelected: isSelected(rightRef), wraps: true, emphasis: emphasis.ranges(for: right), fillsHeight: true)
                    .contentShape(Rectangle())
                    .onTapGesture { tap(rightRef) }
            }
            // The row is as tall as its taller side, and both sides fill it.
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func isSelected(_ ref: DiffLineRef?) -> Bool {
        guard let ref, let box = activeBox else { return false }
        return box.contains(line: ref.number, side: ref.side)
    }

    private func tap(_ ref: DiffLineRef?) {
        guard let ref else { return }
        Self.tap(ref, in: file.name, commentBox: &commentBox, draft: &draft)
    }

    /// A tap on a line extends the file's open selection, or opens the
    /// editor on that line with an empty draft.
    static func tap(_ ref: DiffLineRef, in fileName: String, commentBox: inout DiffCommentBox?, draft: inout String) {
        if let box = commentBox, box.fileName == fileName {
            commentBox = box.extended(to: ref.number, side: ref.side)
        } else {
            commentBox = DiffCommentBox(fileName: fileName, line: ref.number, side: ref.side)
            draft = ""
        }
    }
}

/// The comment editor under a selection, which adds the comment or closes.
struct DiffBoxEditor: View {
    let box: DiffCommentBox
    let files: [GitFileDiff]
    @Binding var commentBox: DiffCommentBox?
    @Binding var draft: String
    let onSubmit: (DiffLineComment) -> Void

    var body: some View {
        DiffCommentEditor(box: box, text: $draft) {
            commentBox = nil
        } onAdd: {
            if let comment = DiffLineComment(box: box, files: files, text: draft) {
                onSubmit(comment)
            }
            commentBox = nil
            draft = ""
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

/// The inline comment input (`InlinePromptInput`, docs/10 screen 13).
struct DiffCommentEditor: View {
    let box: DiffCommentBox
    @Binding var text: String
    let onCancel: () -> Void
    let onAdd: () -> Void
    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: label)
                .coderTextStyle(.label)
                .foregroundStyle(CoderColor.contentLink)
            TextField(L10n.string("diff.comment.placeholder"), text: $text, axis: .vertical)
                .lineLimit(2...8)
                .coderTextStyle(.body)
                .foregroundStyle(CoderColor.contentPrimary)
                .focused($isFocused)
            // At accessibility sizes the buttons stack, Add first: side by
            // side they broke into "Can-" "cel" and "Add to Mes-" "sage".
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 10) {
                    Button(action: onAdd) { ActionLabel(title: L10n.string("diff.comment.add")) }
                        .primaryActionStyle(controlSize: .large)
                        .disabled(isEmpty)
                    Button(action: onCancel) { ActionLabel(title: L10n.string("diff.comment.cancel")) }
                        .secondaryActionStyle(controlSize: .large)
                }
            } else {
                HStack(spacing: 10) {
                    Spacer()
                    cancelButton
                    addButton
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius).fill(CoderColor.surfaceSecondary))
        .overlay(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius).strokeBorder(CoderColor.contentLink.opacity(0.6)))
        .onAppear { isFocused = true }
    }

    private var cancelButton: some View {
        Button(L10n.string("diff.comment.cancel"), action: onCancel)
            .secondaryActionStyle(controlSize: .large)
    }

    private var addButton: some View {
        Button(L10n.string("diff.comment.add"), action: onAdd)
            .primaryActionStyle(controlSize: .large)
            .disabled(isEmpty)
    }

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var label: String {
        let range = box.contentRange
        return range.startLine == range.endLine
            ? L10n.format("diff.comment.line", range.startLine)
            : L10n.format("diff.comment.lines", range.startLine, range.endLine)
    }
}

private extension View {
    /// Sizes the view to the visible width and holds it there while the
    /// file scrolls sideways under it.
    @ViewBuilder
    func keepsInView(width: CGFloat?) -> some View {
        if let width {
            frame(width: width)
                .visualEffect { content, proxy in
                    content.offset(x: -proxy.frame(in: .scrollView).minX)
                }
        } else {
            self
        }
    }
}
