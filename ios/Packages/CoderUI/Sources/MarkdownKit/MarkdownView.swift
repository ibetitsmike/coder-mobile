import CoderModels
import DesignKit
import HighlightKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Text styles for a rendered message (`k-say` for answers, secondary
/// small text for thinking and tool bodies).
public struct MarkdownStyle: Sendable {
    public var size: CGFloat
    public var lineHeight: CGFloat
    public var color: Color

    public init(size: CGFloat, lineHeight: CGFloat, color: Color) {
        self.size = size
        self.lineHeight = lineHeight
        self.color = color
    }

    /// `k-say`: 16 pt, line height 1.5, primary text.
    public static let assistant = MarkdownStyle(size: 16, lineHeight: 1.5, color: CoderColor.contentPrimary)
    /// `k-bubble`: 16 pt, line height 1.4.
    public static let user = MarkdownStyle(size: 16, lineHeight: 1.4, color: CoderColor.contentPrimary)
    /// Reasoning and tool bodies: small secondary text.
    public static let secondary = MarkdownStyle(size: 14, lineHeight: 1.45, color: CoderColor.contentSecondary)
    /// Text between the steps of a working block.
    public static let step = MarkdownStyle(size: 15, lineHeight: 22.0 / 15, color: CoderColor.contentPrimary)
}

/// Renders Markdown as SwiftUI (docs/02: swift-markdown plus a custom
/// renderer). Raw HTML shows as text; links open in the browser.
public struct MarkdownView: View {
    private let content: MarkdownContent
    private let style: MarkdownStyle
    private let isCut: Bool
    private let copiesAll: Bool

    /// `isStreaming` marks the text of a message that is still arriving
    /// (streamdown's streaming mode): only the blocks after the finished ones
    /// parse again as it grows, a last code block whose fence is still open
    /// is incomplete, and a Mermaid diagram waits for its end.
    /// `copiesAll`: the copy button of the text copies all of `source`.
    public init(
        _ source: String, style: MarkdownStyle = .assistant, preservesSoftBreaks: Bool = false, isStreaming: Bool = false,
        copiesAll: Bool = false
    ) {
        let text = LongText(source, limit: .message), source = text.shown
        isCut = text.isCut
        self.copiesAll = copiesAll
        let options = MarkdownParseOptions(preservesSoftBreaks: preservesSoftBreaks)
        self.content = isStreaming ? .streaming(source, options) : .parsed(parseMarkdown(source, options: options))
        self.style = style
    }

    public init(blocks: [MarkdownBlock], style: MarkdownStyle = .assistant) {
        self.content = .parsed(blocks)
        self.style = style
        isCut = false
        copiesAll = false
    }

    public var body: some View {
        if isCut {
            VStack(alignment: .leading, spacing: style.size * 0.75) {
                MarkdownContentStack(content: content, style: style).environment(\.isMessageCut, true)
                RestTooLong(copiesAll: copiesAll)
            }
        } else {
            MarkdownContentStack(content: content, style: style)
        }
    }
}

private enum MarkdownContent {
    case parsed([MarkdownBlock])
    case streaming(String, MarkdownParseOptions)
}

/// One view type whether or not the text streams, so the blocks keep their
/// views when the stream ends.
private struct MarkdownContentStack: View {
    let content: MarkdownContent
    let style: MarkdownStyle
    @State private var parser = MarkdownStreamParser()

    var body: some View {
        let parsed = switch content {
        case .parsed(let blocks): (blocks: blocks, endsInOpenFence: false)
        case .streaming(let source, let options): parser.parse(source, options: options)
        }
        BlockStack(blocks: parsed.blocks, style: style, endsInOpenFence: parsed.endsInOpenFence)
    }
}

private struct BlockStack: View {
    let blocks: [MarkdownBlock]
    let style: MarkdownStyle
    var endsInOpenFence = false

    var body: some View {
        VStack(alignment: .leading, spacing: style.size * 0.75) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                BlockView(block: block, style: style, isIncomplete: endsInOpenFence && index == blocks.count - 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BlockView: View {
    let block: MarkdownBlock
    let style: MarkdownStyle
    var isIncomplete = false

    var body: some View {
        switch block {
        case .paragraph(let inlines):
            InlineFlow(inlines: inlines, style: style)
        case .heading(let level, let inlines):
            InlineFlow(inlines: inlines, style: style, weight: .semibold, scale: headingScale(level))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, level <= 2 ? 4 : 0)
        case .code(let language, let text):
            #if canImport(UIKit)
            if language == "mermaid", !text.trimmingTrailingWhitespace.isEmpty {
                MermaidBlockView(source: text.trimmingTrailingWhitespace, isIncomplete: isIncomplete)
            } else {
                CodeBlockView(language: language, text: text, isGrowing: isIncomplete)
            }
            #else
            CodeBlockView(language: language, text: text, isGrowing: isIncomplete)
            #endif
        case .list(let ordered, let start, let items):
            ListView(ordered: ordered, start: start, items: items, style: style)
        case .quote(let children):
            HStack(alignment: .top, spacing: 12) {
                Rectangle().fill(CoderColor.border).frame(width: 3)
                BlockStack(blocks: children, style: MarkdownStyle(size: style.size, lineHeight: style.lineHeight, color: CoderColor.contentSecondary))
            }
            .fixedSize(horizontal: false, vertical: true)
        case .table(let table):
            TableView(table: table, style: style)
        case .thematicBreak:
            Rectangle().fill(CoderColor.border).frame(height: 1).padding(.vertical, 4)
        }
    }

    private func headingScale(_ level: Int) -> CGFloat {
        switch level {
        case 1: 1.3
        case 2: 1.18
        case 3: 1.08
        default: 1
        }
    }
}

/// A paragraph's text runs, with its images between them: a `Text` cannot
/// hold a button or a loaded image, so the images split the paragraph.
private struct InlineFlow: View {
    let inlines: [MarkdownInline]
    let style: MarkdownStyle
    var weight: Font.Weight = .regular
    var scale: CGFloat = 1

    var body: some View {
        let segments = inlineSegments(inlines)
        if segments.count == 1, case .text(let only) = segments[0] {
            InlineText(inlines: only, style: style, weight: weight, scale: scale)
        } else {
            VStack(alignment: .leading, spacing: style.size * 0.5) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    switch segment {
                    case .text(let inlines):
                        InlineText(inlines: inlines, style: style, weight: weight, scale: scale)
                    case .images(let images):
                        ImageRow {
                            ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                                MarkdownImageView(alt: image.alt, source: image.source)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

enum InlineSegment: Equatable {
    case text([MarkdownInline])
    /// Images next to each other, with only white space between them.
    case images([MarkdownImageRef])
}

struct MarkdownImageRef: Equatable {
    var alt: String
    var source: String
}

/// Splits inlines at their images, including images inside links and
/// emphasis, whose text keeps its styling on either side.
func inlineSegments(_ inlines: [MarkdownInline]) -> [InlineSegment] {
    let pieces = splitAtImages(inlines)
    guard pieces.contains(where: { if case .image = $0 { true } else { false } }) else { return [.text(inlines)] }
    var segments: [InlineSegment] = []
    for piece in pieces {
        switch piece {
        case .inlines(let run):
            guard !isBlank(run) else { continue }
            segments.append(.text(trimmingEdges(run)))
        case .image(let image):
            if case .images(let previous)? = segments.last {
                segments[segments.count - 1] = .images(previous + [image])
            } else {
                segments.append(.images([image]))
            }
        }
    }
    return segments
}

private enum InlinePiece {
    case inlines([MarkdownInline])
    case image(MarkdownImageRef)
}

private func splitAtImages(_ inlines: [MarkdownInline]) -> [InlinePiece] {
    var pieces: [InlinePiece] = []
    var run: [MarkdownInline] = []
    func flush() {
        if !run.isEmpty { pieces.append(.inlines(run)) }
        run = []
    }
    for inline in inlines {
        let wrap: (([MarkdownInline]) -> MarkdownInline)?
        let children: [MarkdownInline]
        switch inline {
        case .image(let alt, let source):
            flush()
            pieces.append(.image(MarkdownImageRef(alt: alt, source: source)))
            continue
        case .emphasis(let inner): (wrap, children) = ({ .emphasis($0) }, inner)
        case .strong(let inner): (wrap, children) = ({ .strong($0) }, inner)
        case .strikethrough(let inner): (wrap, children) = ({ .strikethrough($0) }, inner)
        case .link(let destination, let inner): (wrap, children) = ({ .link(destination: destination, children: $0) }, inner)
        case .text, .code, .lineBreak: (wrap, children) = (nil, [])
        }
        guard let wrap else {
            run.append(inline)
            continue
        }
        let inner = splitAtImages(children)
        guard inner.contains(where: { if case .image = $0 { true } else { false } }) else {
            run.append(inline)
            continue
        }
        for piece in inner {
            switch piece {
            case .inlines(let children): run.append(wrap(children))
            case .image(let image):
                flush()
                pieces.append(.image(image))
            }
        }
    }
    flush()
    return pieces
}

/// The spaces that sat next to an image would indent the line it now
/// starts or trail the one it ends.
private func trimmingEdges(_ run: [MarkdownInline]) -> [MarkdownInline] {
    var run = run
    if case .text(let first)? = run.first {
        run[0] = .text(String(first.drop(while: \.isWhitespace)))
    }
    if case .text(let last)? = run.last {
        run[run.count - 1] = .text(String(last.reversed().drop(while: \.isWhitespace).reversed()))
    }
    return run
}

private func isBlank(_ inlines: [MarkdownInline]) -> Bool {
    inlines.allSatisfy { inline in
        switch inline {
        case .text(let text): text.allSatisfy(\.isWhitespace)
        case .lineBreak: true
        case .emphasis(let inner), .strong(let inner), .strikethrough(let inner): isBlank(inner)
        case .code, .link, .image: false
        }
    }
}

/// A paragraph as one `Text`, so selection and wrapping behave like prose.
struct InlineText: View {
    let inlines: [MarkdownInline]
    let style: MarkdownStyle
    var weight: Font.Weight = .regular
    var scale: CGFloat = 1

    /// Only for the line spacing: the run fonts scale with Dynamic Type
    /// themselves (`CoderTextStyle.font(size:)` is relative to a text
    /// style), so scaling their size too grew text twice.
    @ScaledMetric(relativeTo: .body) private var unit: CGFloat = 1
    @Environment(\.markdownImages) private var images
    @Environment(\.markdownPortForward) private var portForward
    @Environment(\.markdownLinkBase) private var linkBase
    @Environment(\.markdownRepository) private var repository
    @Environment(\.markdownKnownHosts) private var knownHosts

    var body: some View {
        let text = attributed(size: style.size * scale)
        if text.runs.contains(where: { $0.link?.scheme == AskedLink.scheme }) {
            styled(text).modifier(AsksBeforeOpening())
        } else {
            styled(text)
        }
    }

    private func styled(_ text: AttributedString) -> some View {
        let size = style.size * scale
        return Text(text)
            .foregroundStyle(style.color)
            .lineSpacing(max(0, (style.lineHeight - 1.2) * size * unit))
            .tint(CoderColor.contentLink)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func attributed(size: CGFloat) -> AttributedString {
        var context = InlineContext()
        context.deployment = images?.deployment
        context.portForward = portForward?.host
        context.linkBase = linkBase
        context.repository = repository
        context.knownHosts = knownHosts
        if weight != .regular { context.strong = true }
        return render(inlines, context: context, size: size)
    }
}

struct InlineContext {
    var strong = false
    var emphasis = false
    var strikethrough = false
    var link: URL?
    var deployment: URL?
    var portForward: PortForwardHost?
    var linkBase: URL?
    var repository: URL?
    var knownHosts: Set<String> = []

    private static let reference = try! NSRegularExpression(pattern: #"(?<![\w/#])(?:#[1-9][0-9]*|[a-fA-F0-9]{7,40})(?!\w)"#)

    func linkReferences(in run: inout AttributedString, text: String, isCode: Bool = false) {
        guard let repository, repository.scheme == "https" else { return }
        for match in Self.reference.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range<AttributedString.Index>(match.range, in: run) else { continue }
            let token = String(run[range].characters)
            if token.hasPrefix("#") {
                run[range].link = repository.appending(path: "pull/\(token.dropFirst())")
            } else if token.contains(where: \.isLetter), isCode || token.contains(where: \.isNumber) {
                run[range].link = repository.appending(path: "commit/\(token)")
            } else {
                continue
            }
            run[range].foregroundColor = CoderColor.contentLink
            run[range].underlineStyle = .single
        }
    }

    func destination(_ url: String) -> String {
        portForward?.rewritingLocalhost(url) ?? url
    }

    /// A link's URL; a path resolves against `linkBase` when one is set.
    func linkDestination(_ url: String) -> String {
        if let linkBase, url.hasPrefix("/"), !url.hasPrefix("//"),
           let resolved = URL(string: url, relativeTo: linkBase)?.absoluteString {
            return resolved
        }
        return destination(url)
    }
}

extension EnvironmentValues {
    /// Where a link that is a path (`/@me/dev`) points: the deployment for
    /// text the server wrote, such as an inbox notification. Unset, such a
    /// link stays plain text.
    @Entry public var markdownLinkBase: URL?
    @Entry public var markdownRepository: URL?
}

func render(_ inlines: [MarkdownInline], context: InlineContext, size: CGFloat) -> AttributedString {
    var out = AttributedString()
    for inline in inlines {
        switch inline {
        case .text(let text):
            var run = styled(text, context: context, size: size)
            context.linkReferences(in: &run, text: text)
            out += run
        case .code(let source):
            let code = HiddenCharacters.shown(source)
            var run = AttributedString(code)
            run.font = CoderTextStyle.code.font(size: size * 0.88)
            run.backgroundColor = CoderColor.surfaceTertiary
            if let link = context.link { run.link = link }
            context.linkReferences(in: &run, text: code, isCode: true)
            out += run
        case .emphasis(let children):
            var next = context
            next.emphasis = true
            out += render(children, context: next, size: size)
        case .strong(let children):
            var next = context
            next.strong = true
            out += render(children, context: next, size: size)
        case .strikethrough(let children):
            var next = context
            next.strikethrough = true
            out += render(children, context: next, size: size)
        case .link(let destination, let children):
            var next = context
            next.link = safeURL(context.linkDestination(destination))
            // Compared before a local address becomes the forwarded one.
            if let link = next.link, isMisleadingLabel(children.plainText, destination: safeURL(destination) ?? link, knownHosts: context.knownHosts) {
                next.link = AskedLink.url(for: link)
            }
            next.repository = nil
            var run = render(children, context: next, size: size)
            if next.link != nil {
                run.foregroundColor = CoderColor.contentLink
                run.underlineStyle = .single
            }
            out += run
        case .image(let alt, let source):
            // Only text that never reaches `InlineFlow` keeps an image inline.
            var run = styled(imagePlaceholder(alt: alt, source: MarkdownImageSource(context.destination(source), deployment: context.deployment)), context: context, size: size)
            run.foregroundColor = CoderColor.contentSecondary
            out += run
        case .lineBreak:
            out += AttributedString("\n")
        }
    }
    return out
}

private func styled(_ text: String, context: InlineContext, size: CGFloat) -> AttributedString {
    var run = AttributedString(text)
    let face: CoderTextStyle = context.strong ? .rowTitle : .body
    var font = face.font(size: size)
    if context.strong { font = font.weight(.semibold) }
    if context.emphasis { font = font.italic() }
    run.font = font
    if context.strikethrough { run.strikethroughStyle = .single }
    if let link = context.link { run.link = link }
    return run
}

/// Only web and mail links open; anything else stays plain text, also an
/// address with a user name.
private func safeURL(_ destination: String) -> URL? {
    guard let url = URL(string: destination), (url.isWebLink && url.user() == nil) || url.scheme?.lowercased() == "mailto"
    else { return nil }
    return url
}

private struct ListView: View {
    let ordered: Bool
    let start: Int
    let items: [MarkdownListItem]
    let style: MarkdownStyle

    var body: some View {
        VStack(alignment: .leading, spacing: style.size * 0.35) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    marker(index: index, item: item)
                        .frame(minWidth: 16, alignment: .trailing)
                    BlockStack(blocks: item.blocks, style: style)
                }
            }
        }
    }

    @ViewBuilder
    private func marker(index: Int, item: MarkdownListItem) -> some View {
        if let checked = item.checkbox {
            // Task list items are read-only check marks
            // (`ChatElements/Response.tsx:221-229`).
            Image(systemName: checked ? "checkmark.square" : "square")
                .font(.system(size: style.size * 0.9))
                .foregroundStyle(checked ? CoderColor.success : CoderColor.contentSecondary)
                .accessibilityRepresentation {
                    Toggle(isOn: .constant(checked)) { EmptyView() }.disabled(true)
                }
        } else {
            Text(verbatim: ordered ? "\(item.number ?? start + index)." : "\u{2022}")
                .font(CoderTextStyle.body.font(size: style.size))
                .foregroundStyle(CoderColor.contentSecondary)
                .monospacedDigit()
        }
    }
}

/// A fenced code block as the web draws it (`ChatElements/Response.tsx:288-342`):
/// highlighted by shiki, no header, and a "Copy code" button over the top
/// right corner. The text shows plain at once and takes its colors when they
/// are ready. While a streaming block grows, it keeps the colors it has for
/// the text they cover and re-highlights at most every 150 ms.
struct CodeBlockView: View {
    let language: String?
    let text: String
    /// Off under a Mermaid error, whose box draws the frame
    /// (`Response.tsx:309-311`).
    var framed = true
    /// The last block of a streaming message, its fence still open.
    var isGrowing = false
    @Environment(\.colorScheme) private var colorScheme
    @State private var shown: CodeHighlight?
    @State private var lastRun: ContinuousClock.Instant?
    @State private var copied = false
    /// The web's `size-6` button, scaled with the code text.
    @ScaledMetric(relativeTo: .caption) private var copySize: CGFloat = 24
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isMessageCut) private var isMessageCut

    var body: some View {
        let long = LongText(text, limit: .code)
        VStack(alignment: .leading, spacing: 8) {
            code(long.shown)
            if long.isCut {
                RestTooLong(copiesAll: !isMessageCut).padding(framed ? [] : [.horizontal, .bottom], 12)
            }
        }
    }

    private func code(_ text: String) -> some View {
        let theme = CodeTheme(colorScheme)
        let request = CodeHighlight.Request(text: HiddenCharacters.shown(text), language: CodeHighlight.language(for: language), theme: theme)
        return ScrollView(.horizontal, showsIndicators: false) {
            Group {
                if isGrowing {
                    CodeChunksView(chunks: chunks(for: request))
                } else {
                    Text(content(for: request))
                }
            }
                .coderTextStyle(.markdownCode)
                .foregroundStyle(Color(theme.foreground))
                .fixedSize(horizontal: true, vertical: false)
                .textSelection(.enabled)
                .padding(.top, codeTop)
                .padding(.bottom, 8)
                .padding(.leading, 12)
                .padding(.trailing, dynamicTypeSize.isAccessibilitySize ? 12 : 40)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: framed ? 6 : 0, style: .continuous).fill(CoderColor.surfacePrimary))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(framed ? CoderColor.border : .clear))
        .overlay(alignment: .topTrailing) { copyButton }
        .task(id: request) { await highlight(request) }
    }

    /// At the accessibility sizes the copy button would cover most of the
    /// first line, so the code starts under it.
    private var codeTop: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? copySize + 12 : 8
    }

    private var copyButton: some View {
        Button {
            #if canImport(UIKit)
            UIPasteboard.general.string = text
            #endif
            copied = true
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: copySize / 2))
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(width: copySize, height: copySize)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(CoderColor.surfacePrimary))
                .padding(6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("markdown.code.copy", bundle: .module))
    }

    private func content(for request: CodeHighlight.Request) -> AttributedString {
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("code.content", span) }
        #endif
        if let shown, shown.request == request { return shown.text.whole }
        if let cached = CodeHighlightCache.shared[request] { return cached.whole }
        if let shown, request.extends(shown.request) {
            return shown.text.whole + AttributedString(request.text.dropFirst(shown.request.text.count))
        }
        return AttributedString(request.text)
    }

    /// `content(for:)` in runs of lines.
    private func chunks(for request: CodeHighlight.Request) -> CodeChunks {
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("code.content", span) }
        #endif
        if let shown, shown.request == request { return shown.text.chunks }
        if let cached = CodeHighlightCache.shared[request] { return cached.chunks }
        if let shown, request.extends(shown.request) {
            return shown.text.chunks.appending(plain: request.text.dropFirst(shown.request.text.count))
        }
        return CodeChunks().appending(plain: Substring(request.text))
    }

    private func highlight(_ request: CodeHighlight.Request) async {
        guard let language = request.language, shown?.request != request else { return }
        if let cached = CodeHighlightCache.shared[request] {
            shown = CodeHighlight(request: request, text: cached)
            return
        }
        // The deadline follows the last run, not the last change, so a block
        // that grows faster than every 150 ms still gets its colors.
        if let lastRun {
            try? await Task.sleep(until: lastRun + .milliseconds(150))
            if Task.isCancelled { return }
        }
        lastRun = .now
        guard let code = await CodeHighlighter.shared.highlight(request.text, language: language, theme: request.theme) else { return }
        let highlighted = await CodeHighlight.attributed(code, reusing: shown?.text.chunks)
        // A run that finished after a newer one must not take its colors back.
        if let shown, shown.request.extends(request), shown.request != request { return }
        CodeHighlightCache.store(highlighted, for: request, replacing: shown?.request)
        shown = CodeHighlight(request: request, text: highlighted)
    }
}

private struct CodeChunksView: View {
    let chunks: CodeChunks

    var body: some View {
        let lines = chunks.lineCounts.reduce(0, +)
        let probeLines = max(256, 1 << (Int.bitWidth - (lines - 1).leadingZeroBitCount))
        CodeChunkLayout(lineCounts: chunks.lineCounts, probeLines: probeLines) {
            // Blank lines, laid out once, that measure the line step. An
            // empty last line would not count.
            Text(verbatim: String(repeating: "\n", count: probeLines - 1) + " ").hidden()
            Text(verbatim: " ").hidden()
            ForEach(chunks.chunks.indices, id: \.self) { index in
                CodeChunkText(text: chunks.chunks[index], identity: chunks.identities[index]).equatable()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CodeChunkText: View, Equatable {
    let text: AttributedString
    let identity: CodeChunks.Identity

    var body: some View { Text(text) }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.identity === rhs.identity }
}

/// Places each run of lines where its first line sits in the whole text:
/// after the lines of the runs above it, one line step each. Stacking the
/// runs would round each run's height to the pixel and drift a pixel per
/// run. The step comes from the two hidden probes, `probeLines` lines and
/// one line, so their rounding spreads over many lines.
private struct CodeChunkLayout: Layout {
    let lineCounts: [Int]
    let probeLines: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let chunks = subviews.dropFirst(2)
        guard let last = chunks.last else { return .zero }
        let width = chunks.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let top = top(of: chunks.count - 1, step: lineStep(subviews))
        return CGSize(width: width, height: top + last.sizeThatFits(.unspecified).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let step = lineStep(subviews)
        for (offset, subview) in subviews.enumerated() {
            let index = offset - 2
            subview.place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + (index > 0 ? top(of: index, step: step) : 0)),
                anchor: .topLeading,
                proposal: .unspecified
            )
        }
    }

    private func top(of index: Int, step: CGFloat) -> CGFloat {
        CGFloat(lineCounts[..<index].reduce(0, +)) * step
    }

    private func lineStep(_ subviews: Subviews) -> CGFloat {
        guard subviews.count > 3 else { return 0 }
        let many = subviews[0].sizeThatFits(.unspecified).height
        let one = subviews[1].sizeThatFits(.unspecified).height
        return (many - one) / CGFloat(probeLines - 1)
    }
}

/// GFM tables scroll sideways and are not height limited.
private struct TableView: View {
    let table: MarkdownTable
    let style: MarkdownStyle

    var body: some View {
        let small = MarkdownStyle(size: style.size * 0.9, lineHeight: 1.35, color: style.color)
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    ForEach(Array(table.header.enumerated()), id: \.offset) { column, cell in
                        cellView(cell, column: column, style: small, header: true)
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                            cellView(cell, column: column, style: small, header: false)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func cellView(_ cell: [MarkdownInline], column: Int, style: MarkdownStyle, header: Bool) -> some View {
        InlineFlow(inlines: cell, style: style, weight: header ? .semibold : .regular)
            .fixedSize()
            .gridColumnAlignment(alignment(column))
    }

    private func alignment(_ column: Int) -> HorizontalAlignment {
        guard column < table.alignments.count else { return .leading }
        switch table.alignments[column] {
        case .center: return .center
        case .trailing: return .trailing
        case .leading, .none: return .leading
        }
    }
}

extension String {
    /// JavaScript's `trimEnd()`.
    var trimmingTrailingWhitespace: String {
        String(reversed().drop { $0.isWhitespace }.reversed())
    }
}
