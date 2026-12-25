#if canImport(UIKit)
import DesignKit
import DiagramKit
import SwiftUI
import UIKit
import WebKit

/// A fenced `mermaid` block as the web draws it
/// (`ChatElements/MermaidDiagram.tsx:96-207`): a box with a spinner while
/// the fence is open or the diagram renders, the diagram once it is ready,
/// or the error over the source. A new source keeps the old diagram on
/// screen until its own is ready (`:108-109`).
struct MermaidBlockView: View {
    let source: String
    let isIncomplete: Bool
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @State private var outcome: MermaidOutcome?
    @State private var isShowingPreview = false

    private struct RenderKey: Equatable {
        var source: String
        var isIncomplete: Bool
        var scale: CGFloat
        var isDark: Bool
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let shown = isIncomplete ? outcome : MermaidRenderer.shared.cached(source, scale: displayScale, isDark: isDark) ?? outcome
        Group {
            switch shown {
            case nil:
                MermaidPendingView(announces: isIncomplete)
            case .rendered(let diagram):
                renderedView(diagram)
            case .failed(let message):
                MermaidErrorView(message: message, source: source)
            case .stopped:
                MermaidErrorView(message: String(localized: "markdown.mermaid.stopped", bundle: .module), source: source)
            }
        }
        .task(id: RenderKey(source: source, isIncomplete: isIncomplete, scale: displayScale, isDark: isDark)) {
            guard !isIncomplete else { return }
            let result = await MermaidRenderer.shared.render(source, scale: displayScale, isDark: isDark)
            if !Task.isCancelled { outcome = result }
        }
    }

    private func renderedView(_ diagram: MermaidDiagram) -> some View {
        Button {
            isShowingPreview = true
        } label: {
            Image(uiImage: diagram.image)
                .resizable()
                .aspectRatio(diagram.size, contentMode: .fit)
                .frame(maxWidth: diagram.size.width)
                .frame(maxWidth: .infinity)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(CoderColor.surfacePrimary))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CoderColor.border))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel(diagram))
        .accessibilityValue(diagram.summary)
        .accessibilityHint(Text("markdown.mermaid.previewHint", bundle: .module))
        .fullScreenCover(isPresented: $isShowingPreview) {
            MermaidPreview(diagram: diagram)
        }
    }

    /// The diagram's `accTitle`, else "Diagram" and its type.
    private func accessibilityLabel(_ diagram: MermaidDiagram) -> String {
        if !diagram.title.isEmpty { return diagram.title }
        let type = diagram.type.replacing(/-v\d+$/, with: "")
        guard !type.isEmpty else { return String(localized: "markdown.mermaid.diagram", bundle: .module) }
        return String(format: String(localized: "markdown.mermaid.diagramOfType", bundle: .module), type)
    }
}

/// `role="status"` box, `min-h-40`, with "Rendering diagram" (`:151-160`).
private struct MermaidPendingView: View {
    /// A streaming fence announces itself once, as the web's live region does
    /// when it appears; a box scrolled back into view stays quiet.
    let announces: Bool
    @State private var announced = false

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("markdown.mermaid.rendering", bundle: .module)
                .font(.custom(CoderFonts.Face.uiRegular.name, size: 12, relativeTo: .caption))
                .foregroundStyle(CoderColor.contentSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 160)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(CoderColor.surfacePrimary))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CoderColor.border))
        .accessibilityElement(children: .combine)
        .onAppear {
            guard announces, !announced else { return }
            announced = true
            AccessibilityNotification.Announcement(String(localized: "markdown.mermaid.rendering", bundle: .module)).post()
        }
    }
}

/// The orange alert over the source as a plain code block (`:131-148`).
private struct MermaidErrorView: View {
    let message: String
    let source: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.caption)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("markdown.mermaid.failed", bundle: .module)
                        .font(.custom(CoderFonts.Face.uiMedium.name, size: 12, relativeTo: .caption))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(message.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.custom(CoderFonts.Face.codeRegular.name, size: 11, relativeTo: .caption2))
                        .lineSpacing(1)
                        .opacity(0.9)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(CoderColor.warning)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(CoderColor.surfaceOrange)
            .accessibilityElement(children: .combine)
            Rectangle().fill(CoderColor.border).frame(height: 1)
            CodeBlockView(language: "mermaid", text: source, framed: false)
                .fixedSize(horizontal: false, vertical: true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CoderColor.border))
    }
}

/// The lightbox, "Diagram preview" (`:165-186`): the sanitized SVG in a web
/// view that runs no script and loads nothing, fitted to the screen, with
/// pinch zoom for small text.
private struct MermaidPreview: View {
    let diagram: MermaidDiagram
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MermaidSVGView(svg: diagram.svg, size: diagram.size)
                .ignoresSafeArea(edges: .bottom)
                .background(CoderColor.surfacePrimary)
                .navigationTitle(Text("markdown.mermaid.preview", bundle: .module))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(role: .close) { dismiss() }
                    }
                }
        }
    }
}

private struct MermaidSVGView: UIViewRepresentable {
    let svg: String
    let size: CGSize

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.navigationDelegate = context.coordinator
        context.coordinator.load(svg: svg, size: size, into: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private var loadedOnce = false

        func load(svg: String, size: CGSize, into webView: WKWebView) {
            Task { @MainActor in
                // The rule list blocks every load, so the page cannot reach the
                // network even if the sanitized SVG still named a URL.
                if let rules = try? await MermaidRenderer.ruleList() {
                    webView.configuration.userContentController.add(rules)
                }
                webView.loadHTMLString(MermaidRenderer.previewPage(svg: svg, size: size), baseURL: nil)
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            // The one page load; never a link.
            guard !loadedOnce, navigationAction.navigationType == .other else { return .cancel }
            loadedOnce = true
            return .allow
        }
    }
}
#endif
