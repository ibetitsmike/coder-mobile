import CoderModels
import DesignKit
import DiffKit
import SwiftUI
import UIKit

/// Scrolls the inline diff collection to a file.
@MainActor
final class InlineDiffController {
    fileprivate weak var viewController: InlineDiffViewController?
    /// A file the collection did not show yet; its next update scrolls to it.
    fileprivate var pendingFile: String?

    func scrollTo(file: String) {
        if viewController?.scrollTo(file: file) == true { return }
        pendingFile = file
    }
}

/// The inline Git tab's unified files (docs/10 screen 12) as a collection
/// view: one lazy cell per line and pinned file headers. Unwrapped, each
/// file scrolls sideways on its own as wide as its widest line.
struct InlineDiffCollection: UIViewControllerRepresentable {
    let model: GitPanelModel
    let files: [GitFileDiff]
    let hidden: [String: HiddenLinesDisplay]
    let commentBox: DiffCommentBox?
    let wraps: Bool
    let controller: InlineDiffController

    func makeUIViewController(context: Context) -> InlineDiffViewController {
        let viewController = InlineDiffViewController(model: model, showsDeploymentLinks: context.environment.showsDeploymentLinks)
        viewController.controller = controller
        controller.viewController = viewController
        return viewController
    }

    func updateUIViewController(_ viewController: InlineDiffViewController, context: Context) {
        viewController.apply(files: files, hidden: hidden, commentBox: commentBox, wraps: wraps, typeSize: context.environment.dynamicTypeSize)
    }
}

final class InlineDiffCell: UICollectionViewCell {
    /// The file version the cell last drew.
    var version = 0
}

/// Lets a file's sideways pan take a horizontal drag over its lines.
final class InlineDiffCollectionView: UICollectionView {
    var yieldsPan: (UIPanGestureRecognizer) -> Bool = { _ in false }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer, yieldsPan(panGestureRecognizer) { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

/// Never shown: its pan, moved onto the collection view, scrolls the file
/// under the drag with the system's sideways deceleration and bounce.
final class InlineDiffSidewaysScroller: UIScrollView {
    var beginsPan: (UIPanGestureRecognizer) -> Bool = { _ in false }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGestureRecognizer, beginsPan(panGestureRecognizer) else { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

final class InlineDiffViewController: UIViewController, UICollectionViewDelegate, UIScrollViewDelegate {
    /// Files are numbered once by name, so identifiers hash cheaply.
    enum Section: Hashable {
        case header
        case file(Int)
    }

    enum Item: Hashable {
        case header
        /// A file's row (`DiffRow.id`): a hunk header, hidden-lines row or line.
        case row(Int, Int)
        case editor(Int)
    }

    weak var controller: InlineDiffController?
    private let model: GitPanelModel
    private let showsDeploymentLinks: Bool
    private var collectionView: InlineDiffCollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private let sideways = InlineDiffSidewaysScroller()
    private var files: [GitFileDiff] = []
    private var fileIDs: [String: Int] = [:]
    private var fileNames: [Int: String] = [:]
    /// The files and their items as last applied.
    private var appliedOrder: [Section] = []
    private var appliedItems: [String: [Item]] = [:]
    /// Bumped when a file's cells must redraw; a prefetched cell drawn
    /// before the bump redraws when it shows.
    private var versions: [String: Int] = [:]
    private var filesByName: [String: GitFileDiff] = [:]
    private var hidden: [String: HiddenLinesDisplay] = [:]
    private var rowsByFile: [String: [DiffRow]] = [:]
    private var commentBox: DiffCommentBox?
    private var wraps = false
    private var typeSize: DynamicTypeSize?
    private var emphasis: [String: DiffEmphasis] = [:]
    private var emphasisTasks: [String: Task<Void, Never>] = [:]
    private var rowWidths: [String: CGFloat] = [:]
    /// How far each file is scrolled sideways.
    private var offsets: [String: CGFloat] = [:]
    /// The file the sideways scroller moves.
    private var sidewaysFile: String?
    private var viewportWidth: CGFloat = 0

    init(model: GitPanelModel, showsDeploymentLinks: Bool) {
        self.model = model
        self.showsDeploymentLinks = showsDeploymentLinks
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        for task in emphasisTasks.values { task.cancel() }
    }

    override func loadView() {
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.interSectionSpacing = 16
        let layout = UICollectionViewCompositionalLayout(sectionProvider: { [weak self] index, _ in
            MainActor.assumeIsolated { self?.layoutSection(index) }
        }, configuration: configuration)
        let collectionView = InlineDiffCollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.allowsSelection = false
        collectionView.delegate = self
        collectionView.accessibilityIdentifier = "git.inlineDiff"
        collectionView.yieldsPan = { [weak self] pan in self?.isSidewaysDrag(pan) ?? false }
        sideways.delegate = self
        sideways.showsHorizontalScrollIndicator = false
        sideways.showsVerticalScrollIndicator = false
        sideways.alwaysBounceHorizontal = true
        sideways.beginsPan = { [weak self] pan in self?.beginSideways(pan) ?? false }
        collectionView.addGestureRecognizer(sideways.panGestureRecognizer)
        self.collectionView = collectionView

        let rowRegistration = UICollectionView.CellRegistration<InlineDiffCell, Item> { [weak self] cell, _, item in
            self?.configure(cell, item: item)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: rowRegistration, for: indexPath, item: item)
        }
        let headerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] view, _, indexPath in
            self?.configureHeader(view, section: indexPath.section)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }

        let view = UIView()
        // Behind the collection view, which covers it.
        view.addSubview(sideways)
        view.addSubview(collectionView)
        self.view = view
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        collectionView.frame = view.bounds
        sideways.frame = view.bounds
        guard view.bounds.width != viewportWidth else { return }
        viewportWidth = view.bounds.width
        for (name, offset) in offsets {
            offsets[name] = min(offset, maxOffset(name))
        }
        applyNow(reconfiguring: Set(files.map(\.name)))
        shiftVisibleLines()
        scrollToPendingFile()
    }

    // MARK: Layout

    private func layoutSection(_ index: Int) -> NSCollectionLayoutSection {
        let estimate = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(22))
        let section = NSCollectionLayoutSection(group: .vertical(layoutSize: estimate, subitems: [NSCollectionLayoutItem(layoutSize: estimate)]))
        let isLast = index == collectionView.numberOfSections - 1
        if index == 0 {
            section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 0, bottom: isLast ? 16 : 0, trailing: 0)
        } else {
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(40)),
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            )
            header.pinToVisibleBounds = true
            header.zIndex = 2
            section.boundarySupplementaryItems = [header]
            section.contentInsets = NSDirectionalEdgeInsets(top: 16, leading: 0, bottom: isLast ? 16 : 0, trailing: 0)
        }
        return section
    }

    // MARK: Updates

    func apply(files: [GitFileDiff], hidden: [String: HiddenLinesDisplay], commentBox: DiffCommentBox?, wraps: Bool, typeSize: DynamicTypeSize) {
        guard files != self.files || hidden != self.hidden || commentBox != self.commentBox || wraps != self.wraps || typeSize != self.typeSize else { return }
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("gitList.apply", span) }
        #endif
        var reconfigured: Set<String> = []
        if typeSize != self.typeSize {
            self.typeSize = typeSize
            rowWidths = [:]
            reconfigured.formUnion(files.map(\.name))
        }
        if wraps != self.wraps {
            self.wraps = wraps
            reconfigured.formUnion(files.map(\.name))
        }
        if commentBox != self.commentBox {
            if let name = self.commentBox?.fileName { reconfigured.insert(name) }
            if let name = commentBox?.fileName { reconfigured.insert(name) }
            self.commentBox = commentBox
        }
        var byName: [String: GitFileDiff] = [:]
        for file in files {
            byName[file.name] = file
            let patchChanged = filesByName[file.name] != file
            if patchChanged || hidden[file.name] != self.hidden[file.name] {
                if filesByName[file.name] != nil { reconfigured.insert(file.name) }
                rowsByFile[file.name] = hidden[file.name]?.expanded.rows(layout: .unified) ?? file.rows(layout: .unified)
                rowWidths[file.name] = nil
            }
            guard patchChanged else { continue }
            emphasis[file.name] = nil
            emphasisTasks.removeValue(forKey: file.name)?.cancel()
        }
        for name in filesByName.keys where byName[name] == nil {
            rowsByFile[name] = nil
            appliedItems[name] = nil
            rowWidths[name] = nil
            offsets[name] = nil
            emphasis[name] = nil
            emphasisTasks.removeValue(forKey: name)?.cancel()
        }
        self.hidden = hidden
        self.files = files
        filesByName = byName
        for name in reconfigured {
            offsets[name] = offsets[name].map { min($0, maxOffset(name)) }
        }
        applyNow(reconfiguring: reconfigured)
        shiftVisibleLines()
        scrollToPendingFile()
    }

    private func scrollToPendingFile() {
        if let file = controller?.pendingFile, scrollTo(file: file) {
            controller?.pendingFile = nil
        }
    }

    private func applyNow(reconfiguring names: Set<String>) {
        guard dataSource != nil else { return }
        let order = files.map { Section.file(id($0.name)) }
        let items = files.map { self.items(for: $0.name) }
        let unchanged = appliedOrder == order && zip(files, items).allSatisfy { appliedItems[$0.name] == $1 }
        for name in names { versions[name, default: 0] += 1 }
        if unchanged {
            // A diffed snapshot of every line costs tens of milliseconds on
            // each edit; with the same items, the shown cells only redraw.
            // The diffable data source refuses `reconfigureItems(at:)`.
            for cell in collectionView.visibleCells {
                guard let cell = cell as? InlineDiffCell, let path = collectionView.indexPath(for: cell),
                      let item = dataSource.itemIdentifier(for: path), cell.version != version(of: item) else { continue }
                configure(cell, item: item)
            }
        } else {
            let previous = Set(appliedOrder)
            var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
            snapshot.appendSections([.header])
            snapshot.appendItems([.header], toSection: .header)
            var reconfigured: [Item] = []
            for (section, fileItems) in zip(order, items) {
                snapshot.appendSections([section])
                snapshot.appendItems(fileItems, toSection: section)
                if case .file(let file) = section, previous.contains(section), let name = fileNames[file], names.contains(name) {
                    reconfigured += fileItems
                }
            }
            if !reconfigured.isEmpty { snapshot.reconfigureItems(reconfigured) }
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        appliedOrder = order
        for (file, fileItems) in zip(files, items) { appliedItems[file.name] = fileItems }
        for name in names { reconfigureHeader(name) }
    }

    private func id(_ name: String) -> Int {
        if let id = fileIDs[name] { return id }
        let id = fileIDs.count
        fileIDs[name] = id
        fileNames[id] = name
        return id
    }

    private func items(for name: String) -> [Item] {
        let file = id(name)
        let end = commentBox.flatMap { $0.fileName == name ? DiffLineRef(side: $0.endSide, number: $0.end) : nil }
        return FileDiffContent.segments(rowsByFile[name] ?? [], editorAfter: end).flatMap { segment -> [Item] in
            switch segment {
            case .header(let index, _), .hidden(let index, _): [.row(file, index)]
            case .lines(_, let rows): rows.map { .row(file, $0.id) }
            case .editor: [.editor(file)]
            }
        }
    }

    // MARK: Cells

    private func configure(_ cell: InlineDiffCell, item: Item) {
        cell.backgroundConfiguration = .clear()
        cell.contentConfiguration = configuration(for: item)
        cell.version = version(of: item)
    }

    private func version(of item: Item) -> Int {
        switch item {
        case .header: 0
        case .row(let file, _), .editor(let file): fileNames[file].flatMap { versions[$0] } ?? 0
        }
    }

    private func configuration(for item: Item) -> UIContentConfiguration? {
        #if DEBUG
        StreamPerfSpans.count("cell.InlineDiff")
        #endif
        let typeSize = typeSize ?? .large
        switch item {
        case .header:
            return UIHostingConfiguration {
                InlineGitHeader(model: model)
                    .environment(\.dynamicTypeSize, typeSize)
                    .environment(\.showsDeploymentLinks, showsDeploymentLinks)
            }
            .margins(.all, 0)
        case .row(let fileID, let index):
            guard let name = fileNames[fileID], let file = filesByName[name],
                  let shownFile = shown(name), let row = rowsByFile[name]?[safe: index] else { return nil }
            ensureEmphasis(file)
            let ranges: [Range<Int>]
            var isSelected = false
            if case .unified(_, let line) = row {
                ranges = emphasis[name]?.ranges(for: line) ?? []
                if let ref = line.ref, let box = commentBox, box.fileName == name {
                    isSelected = box.contains(line: ref.number, side: ref.side)
                }
            } else {
                ranges = []
            }
            let model = model
            return UIHostingConfiguration {
                InlineDiffRow(
                    row: row, numberDigits: shownFile.hunks.lineNumberDigits, isSelected: isSelected, emphasis: ranges,
                    wraps: wraps, viewport: viewportWidth, width: wraps ? 0 : rowWidth(name),
                    hidden: hidden[name],
                    onOpenHidden: { lines, end in Task { await model.openHiddenLines(lines, end, in: file) } }
                ) { [weak self] ref in self?.tap(ref, in: name) }
                    .environment(\.dynamicTypeSize, typeSize)
            }
            .margins(.all, 0)
        case .editor(let fileID):
            guard let box = commentBox, let name = fileNames[fileID], box.fileName == name,
                  let file = shown(name) else { return nil }
            let model = model
            return UIHostingConfiguration {
                DiffBoxEditor(
                    box: box, files: [file],
                    commentBox: Bindable(model).commentBox, draft: Bindable(model).commentDraft
                ) { comment in
                    model.addComment(comment, focusComposer: true)
                }
                .environment(\.dynamicTypeSize, typeSize)
            }
            .margins(.all, 0)
        }
    }

    private func configureHeader(_ view: UICollectionViewCell, section: Int) {
        guard case .file(let fileID) = dataSource.sectionIdentifier(for: section),
              let file = fileNames[fileID].flatMap({ filesByName[$0] }) else { return }
        let typeSize = typeSize ?? .large
        view.backgroundConfiguration = .clear()
        view.contentConfiguration = UIHostingConfiguration {
            InlineFileHeader(file: file).environment(\.dynamicTypeSize, typeSize)
        }
        .margins(.all, 0)
    }

    private func reconfigureHeader(_ name: String) {
        guard let section = dataSource.index(for: .file(id(name))),
              let view = collectionView.supplementaryView(
                forElementKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section)
              ) as? UICollectionViewCell else { return }
        configureHeader(view, section: section)
    }

    private func tap(_ ref: DiffLineRef, in name: String) {
        FileDiffContent.tap(ref, in: name, commentBox: &model.commentBox, draft: &model.commentDraft)
    }

    /// Computes a file's word emphasis off the main actor the first time a
    /// row of it shows, then redraws its rows.
    private func ensureEmphasis(_ file: GitFileDiff) {
        let name = file.name
        guard emphasis[name] == nil, emphasisTasks[name] == nil else { return }
        let key = DiffEmphasisKey(file)
        if let cached = DiffEmphasisCache.shared.cached(key) {
            emphasis[name] = cached
            return
        }
        emphasisTasks[name] = Task { [weak self] in
            guard let computed = try? await DiffEmphasisCache.shared.emphasis(for: key), let self,
                  !Task.isCancelled, filesByName[name] == file else { return }
            emphasisTasks[name] = nil
            emphasis[name] = computed
            applyNow(reconfiguring: [name])
        }
    }

    // MARK: Sideways scrolling

    private func shown(_ name: String) -> GitFileDiff? {
        hidden[name]?.expanded.file ?? filesByName[name]
    }

    private func rowWidth(_ name: String) -> CGFloat {
        if let width = rowWidths[name] { return width }
        guard let file = shown(name), let font = CoderTextStyle.code.uiFont(typeSize ?? .large) else { return 0 }
        let width = file.hunks.unwrappedRowWidth(font: font)
        rowWidths[name] = width
        return width
    }

    private func maxOffset(_ name: String) -> CGFloat {
        max(0, rowWidth(name) - viewportWidth)
    }

    /// The file whose line is under the drag, if it moves more across than
    /// down.
    private func sidewaysFile(for pan: UIPanGestureRecognizer) -> String? {
        let translation = pan.translation(in: collectionView)
        guard abs(translation.x) > abs(translation.y),
              let indexPath = collectionView.indexPathForItem(at: pan.location(in: collectionView)) else { return nil }
        return lineFile(dataSource.itemIdentifier(for: indexPath))
    }

    /// The file of an unwrapped line row; hunk headers and the editor stay
    /// in place.
    private func lineFile(_ item: Item?) -> String? {
        guard !wraps, case .row(let file, let index) = item, let name = fileNames[file],
              case .unified = rowsByFile[name]?[safe: index] else { return nil }
        return name
    }

    private func isSidewaysDrag(_ pan: UIPanGestureRecognizer) -> Bool {
        sidewaysFile(for: pan) != nil
    }

    private func beginSideways(_ pan: UIPanGestureRecognizer) -> Bool {
        guard let name = sidewaysFile(for: pan) else { return false }
        sidewaysFile = nil
        sideways.contentSize = CGSize(width: max(viewportWidth, rowWidth(name)), height: sideways.bounds.height)
        sideways.contentOffset = CGPoint(x: offsets[name] ?? 0, y: 0)
        sidewaysFile = name
        return true
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === sideways, let name = sidewaysFile else { return }
        offsets[name] = scrollView.contentOffset.x
        shiftVisibleLines()
    }

    private func shiftVisibleLines() {
        for cell in collectionView.visibleCells {
            guard let indexPath = collectionView.indexPath(for: cell) else { continue }
            shift(cell, by: lineFile(dataSource.itemIdentifier(for: indexPath)).flatMap { offsets[$0] } ?? 0)
        }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        let item = dataSource.itemIdentifier(for: indexPath)
        if let cell = cell as? InlineDiffCell, let item, cell.version != version(of: item) {
            configure(cell, item: item)
        }
        shift(cell, by: lineFile(item).flatMap { offsets[$0] } ?? 0)
    }

    /// Moves the drawn line, not the cell, so the layout never changes.
    private func shift(_ cell: UICollectionViewCell, by offset: CGFloat) {
        cell.layer.sublayerTransform = CATransform3DMakeTranslation(-offset, 0, 0)
    }

    // MARK: Scrolling to a file

    /// Puts the file's header at the top; false until the collection shows
    /// the file.
    func scrollTo(file name: String) -> Bool {
        guard let section = dataSource.index(for: .file(id(name))),
              collectionView.numberOfSections > section,
              collectionView.numberOfItems(inSection: section) > 0 else { return false }
        collectionView.layoutIfNeeded()
        let first = IndexPath(item: 0, section: section)
        guard let item = collectionView.layoutAttributesForItem(at: first),
              let header = collectionView.layoutAttributesForSupplementaryElement(
                ofKind: UICollectionView.elementKindSectionHeader, at: first
              ) else { return false }
        let inset = collectionView.adjustedContentInset
        let top = item.frame.minY - 16 - header.frame.height - inset.top
        let maxY = max(collectionView.contentSize.height + inset.bottom - collectionView.bounds.height, -inset.top)
        collectionView.setContentOffset(CGPoint(x: 0, y: min(max(top, -inset.top), maxY)), animated: false)
        return true
    }
}

/// A hunk header, hidden-lines row, or diff line. Lines are wrapped, or as
/// wide as the file's widest line.
private struct InlineDiffRow: View {
    let row: DiffRow
    let numberDigits: Int
    let isSelected: Bool
    let emphasis: [Range<Int>]
    let wraps: Bool
    let viewport: CGFloat
    let width: CGFloat
    let hidden: HiddenLinesDisplay?
    let onOpenHidden: (HiddenLines, HiddenLinesModel.End) -> Void
    let onTap: (DiffLineRef) -> Void

    var body: some View {
        switch row {
        case .hunkHeader(_, let text):
            DiffHunkHeaderView(text)
        case .unified(_, let line):
            let view = DiffLineView(
                line: line, number: line.newNumber ?? line.oldNumber, numberDigits: numberDigits,
                isSelected: isSelected, wraps: wraps, emphasis: emphasis
            )
            .contentShape(Rectangle())
            .onTapGesture { if let ref = line.ref { onTap(ref) } }
            if wraps {
                view
            } else {
                view
                    .frame(width: Swift.max(viewport, width), alignment: .leading)
                    .frame(width: viewport, alignment: .leading)
            }
        case .hiddenLines(_, let lines):
            HiddenLinesRow(
                lines: lines,
                isLoading: hidden?.loading == lines.stretch,
                failure: hidden?.failure?.stretch == lines.stretch ? hidden?.failure : nil,
                onOpen: { onOpenHidden(lines, $0) }
            )
        case .split:
            EmptyView()
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
