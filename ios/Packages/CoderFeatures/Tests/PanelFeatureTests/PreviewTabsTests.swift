import CoderAPI
import CoderModels
import Foundation
import Observation
import SwiftUI
import Testing
import WebKit
@testable import PanelFeature

private let docs = AppPreviewTarget(id: "call-1", title: "Docs site", workspaceID: "ws-1", agentName: "main", slug: "preview--docs", urlPath: "/guide")
private let api = AppPreviewTarget(id: "call-2", title: "API reference", workspaceID: "ws-1", agentName: "main", slug: "preview--docs", urlPath: "/api")
private let framed = AppPreviewSignInResponse(url: "https://preview.example.com/guide", origin: "https://preview.example.com", sandbox: "allow-scripts")

/// The preview models the panel asked for, in order.
@MainActor
private final class PreviewFactory {
    var enabled = true
    private(set) var made: [AppPreviewTarget] = []

    var support: PanelPreviewSupport {
        PanelPreviewSupport(isEnabled: { [unowned self] in enabled }) { [unowned self] target in
            made.append(target)
            return previewModel(target, keepsWebView: true)
        }
    }
}

@MainActor
private final class FakeHost: ChatPanelHosting {
    var isBesideChat = false
    var panelHasFocus = false
}

private final class Changed: @unchecked Sendable {
    var value = false
}

@MainActor
private func previewModel(_ target: AppPreviewTarget, keepsWebView: Bool) -> AppPreviewModel {
    AppPreviewModel(
        target: target,
        service: AppPreviewService(address: { _, _ in framed }, signIn: { _, _ in framed }),
        deploymentURL: URL(string: "https://coder.example.com")!,
        dataStoreID: UUID(),
        keepsWebView: keepsWebView
    )
}

@MainActor
private func previewPanel(
    _ factory: PreviewFactory,
    preferences: PanelPreferences = .inMemory(),
    agentStatus: String = "connected"
) async -> (ChatPanelModel, PanelPreferences) {
    let (model, preferences) = makePanel(preferences: preferences, agentStatus: agentStatus)
    model.previewSupport = factory.support
    await until { model.workspace.workspace != nil }
    return (model, preferences)
}

@MainActor
struct PreviewTabsTests {
    @Test func openAddsTabAndSelectsPreview() async throws {
        let factory = PreviewFactory()
        let (model, preferences) = await previewPanel(factory)
        #expect(!model.tabs.contains(.preview))

        model.openPreview(docs)
        #expect(model.tabs == [.summary, .git, .terminal, .preview])
        #expect(model.tab == .preview)
        #expect(model.focusRequest == 1)
        let tab = try #require(model.activePreview)
        #expect(tab.label == "Docs site")
        #expect(tab.id.hasPrefix("preview-"))
        #expect(preferences.read("agents.last-active-tab.chat-1") == tab.id)
        // Nothing loads until the tab is shown.
        #expect(factory.made.isEmpty)
    }

    @Test func reopenSameRenamesAndReloads() async throws {
        let factory = PreviewFactory()
        let (model, _) = await previewPanel(factory)
        model.openPreview(docs)
        let tab = try #require(model.activePreview)
        let first = try #require(model.previewModel(for: tab))

        model.tab = .summary
        var renamed = docs
        renamed.title = "Docs (dark)"
        model.openPreview(renamed)
        #expect(model.previews.map(\.label) == ["Docs (dark)"])
        #expect(model.tab == .preview)
        #expect(model.focusRequest == 2)
        let reopened = try #require(model.activePreview)
        let again = try #require(model.previewModel(for: reopened))
        #expect(again !== first)
        #expect(factory.made.map(\.title) == ["Docs site", "Docs (dark)"])
    }

    @Test func livePreviewWaitsInATabBesideTheChat() async throws {
        let factory = PreviewFactory()
        let (model, _) = await previewPanel(factory)
        let host = FakeHost()
        model.host = host
        model.openLivePreviews([docs])
        #expect(model.previews.isEmpty)

        host.isBesideChat = true
        model.tab = .git
        model.openLivePreviews([docs])
        model.openLivePreviews([docs])
        #expect(model.previews.count == 1)
        #expect(model.tab == .git)
        #expect(model.focusRequest == 0)
        let waiting = try #require(model.activePreview)
        #expect(model.previewModel(for: waiting) == nil)
        let saved = PanelUserTabs.decode(PanelUserTabs.encode(terminals: [], previews: [waiting]))
        #expect(saved.previews == [waiting])

        model.selectPreview(waiting.id)
        let opened = try #require(model.activePreview)
        #expect(model.previewModel(for: opened) != nil)
        #expect(factory.made.count == 1)
    }

    @Test func aPreviewShownAfterAnotherClosedStillWaits() async throws {
        let factory = PreviewFactory()
        let (model, _) = await previewPanel(factory)
        let host = FakeHost()
        host.isBesideChat = true
        model.host = host
        model.openPreview(docs)
        model.openLivePreviews([api])
        model.closePreview(try #require(model.activePreview).id)
        #expect(model.tab == .preview)
        #expect(model.activePreview?.isWaiting == true)
        model.openPreview(api)
        #expect(model.activePreview?.isWaiting == nil)
    }

    @Test func aPublishedPreviewLoadsAgainUnlessTheUserTypesInIt() async throws {
        let factory = PreviewFactory()
        let (model, _) = await previewPanel(factory)
        let host = FakeHost()
        host.isBesideChat = true
        model.host = host
        model.openPreview(docs)
        let tab = try #require(model.activePreview)
        let first = try #require(model.previewModel(for: tab))
        host.panelHasFocus = true
        model.openLivePreviews([docs])
        #expect(model.previewModel(for: tab) === first)
        host.panelHasFocus = false
        model.openLivePreviews([docs])
        let reopened = try #require(model.activePreview)
        let again = try #require(model.previewModel(for: reopened))
        #expect(again !== first)
    }

    @Test func reopenKeepsTheAutoRefreshSwitch() async throws {
        let factory = PreviewFactory()
        let (model, _) = await previewPanel(factory)
        model.openPreview(docs)
        let tab = try #require(model.activePreview)
        try #require(model.previewModel(for: tab)).autoRefresh.isOn = false
        model.openPreview(docs)
        #expect(try #require(model.previewModel(for: tab)).autoRefresh.isOn == false)
        model.closePreview(tab.id)
        model.openPreview(docs)
        #expect(try #require(model.activePreview.flatMap(model.previewModel)).autoRefresh.isOn)
    }

    @Test func differentPathAddsSecondTab() async {
        let factory = PreviewFactory()
        let (model, _) = await previewPanel(factory)
        model.openPreview(docs)
        model.openPreview(api)
        #expect(model.previews.map(\.label) == ["Docs site", "API reference"])
        #expect(model.activePreview?.label == "API reference")
    }

    @Test func closeLastFallsBackToSummary() async throws {
        let factory = PreviewFactory()
        let (model, preferences) = await previewPanel(factory)
        model.openPreview(docs)
        model.openPreview(api)
        let first = try #require(model.previews.first)
        model.selectPreview(first.id)

        model.closePreview(first.id)
        #expect(model.activePreview?.label == "API reference")
        #expect(model.tab == .preview)

        let last = try #require(model.activePreview)
        model.closePreview(last.id)
        #expect(model.previews.isEmpty)
        #expect(model.tab == .summary)
        #expect(!model.tabs.contains(.preview))
        #expect(preferences.read("agents.last-active-tab.chat-1") == "summary")
    }

    @Test func persistsWebFormatAlongsideTerminals() async throws {
        let factory = PreviewFactory()
        let (model, preferences) = await previewPanel(factory)
        await until { model.canCreateTerminal }
        model.newTerminal()
        model.openPreview(docs)

        let stored = try #require(preferences.read("agents.right-panel-tabs.chat-1"))
        let objects = try #require(try JSONSerialization.jsonObject(with: Data(stored.utf8)) as? [[String: Any]])
        #expect(objects.map { $0["kind"] as? String } == ["terminal", "preview"])
        let preview = objects[1]
        #expect(Set(preview.keys) == ["id", "kind", "label", "workspaceId", "agentName", "slug", "urlPath"])
        #expect(preview["workspaceId"] as? String == "ws-1")
        #expect(preview["slug"] as? String == "preview--docs")
        #expect(preview["urlPath"] as? String == "/guide")
    }

    @Test func restoredTabLoadsOnFirstShow() async throws {
        let factory = PreviewFactory()
        let (model, preferences) = await previewPanel(factory)
        model.openPreview(docs)
        model.openPreview(api)

        let restoredFactory = PreviewFactory()
        let (restored, _) = await previewPanel(restoredFactory, preferences: preferences)
        #expect(restored.tab == .preview)
        #expect(restored.previews.map(\.label) == ["Docs site", "API reference"])
        #expect(restored.activePreview?.label == "API reference")
        #expect(restoredFactory.made.isEmpty)

        let active = try #require(restored.activePreview)
        _ = restored.previewModel(for: active)
        #expect(restoredFactory.made.map(\.title) == ["API reference"])
    }

    @Test func decodeKeepsTerminalAndPreviewKinds() {
        let stored = """
        [{"id":"terminal-a","kind":"terminal","reconnectionToken":"r-a"},
         {"id":"preview-a","kind":"preview","label":"Docs","workspaceId":"ws-1","agentName":"main","slug":"preview--docs"},
         {"id":"preview-b","kind":"preview","label":"No agent","workspaceId":"ws-1","agentName":"","slug":"preview--docs"},
         {"id":"preview-c","kind":"preview","label":"No slug","workspaceId":"ws-1","agentName":"main"},
         {"id":"port-1","kind":"port","label":"Port 3000","agentId":"x","port":3000,"protocol":"http"},
         {"id":"preview-d","kind":"preview","label":"Path","workspaceId":"ws-1","agentName":"main","slug":"preview--api","urlPath":"/v2"}]
        """
        let tabs = PanelUserTabs.decode(stored)
        #expect(tabs.terminals.map(\.id) == ["terminal-a"])
        #expect(tabs.previews.map(\.id) == ["preview-a", "preview-d"])
        #expect(tabs.previews.first?.urlPath == nil)
        #expect(tabs.previews.last?.urlPath == "/v2")
        #expect(PanelUserTabs.decode("not json").previews.isEmpty)
    }

    @Test func dropsOtherWorkspaceMissingAgentOrExperimentOff() async {
        let preferences = PanelPreferences.inMemory()
        preferences.write("agents.right-panel-tabs.chat-1", """
        [{"id":"preview-a","kind":"preview","label":"Docs","workspaceId":"ws-1","agentName":"main","slug":"preview--docs"},
         {"id":"preview-b","kind":"preview","label":"Elsewhere","workspaceId":"ws-2","agentName":"main","slug":"preview--docs"},
         {"id":"preview-c","kind":"preview","label":"Gone","workspaceId":"ws-1","agentName":"old","slug":"preview--docs"}]
        """)
        let factory = PreviewFactory()
        let (model, _) = await previewPanel(factory, preferences: preferences)
        #expect(model.previews.map(\.label) == ["Docs"])

        factory.enabled = false
        #expect(model.previews.isEmpty)
        #expect(!model.tabs.contains(.preview))
        // Hidden tabs stay saved, as the web keeps them.
        #expect(PanelUserTabs.decode(preferences.read("agents.right-panel-tabs.chat-1")).previews.count == 3)
    }

    @Test func liveHostCapEvictsLeastRecent() async {
        let factory = PreviewFactory()
        let (model, _) = await previewPanel(factory)
        for path in ["/a", "/b", "/c", "/d"] {
            var target = docs
            target.urlPath = path
            target.title = path
            model.openPreview(target)
            _ = model.previewModel(for: model.activePreview!)
        }
        let ids = model.previews.map(\.id)
        #expect(model.previewRecency == Array(ids.dropFirst()))
    }

    @Test func evictedTabReloadsWhenShown() async throws {
        let factory = PreviewFactory()
        let (model, _) = await previewPanel(factory)
        for path in ["/a", "/b", "/c", "/d"] {
            var target = docs
            target.urlPath = path
            target.title = path
            model.openPreview(target)
            _ = model.previewModel(for: model.activePreview!)
        }
        let kept = try #require(model.previewModel(for: model.previews[3]))
        let reloaded = try #require(model.previewModel(for: model.previews[0]))
        #expect(factory.made.map(\.title) == ["/a", "/b", "/c", "/d", "/a"])
        #expect(model.previewModel(for: model.previews[3]) === kept)
        #expect(model.previewModel(for: model.previews[0]) === reloaded)
        #expect(!model.previewRecency.contains(model.previews[1].id))
    }

    @Test func disconnectedAgentKeepsTab() async throws {
        let factory = PreviewFactory()
        let (model, _) = await previewPanel(factory, agentStatus: "disconnected")
        model.openPreview(docs)
        let tab = try #require(model.activePreview)
        #expect(!model.isPreviewAgentConnected(tab))
        #expect(model.tabs.contains(.preview))
    }

    #if canImport(UIKit)
    @Test func keptWebViewSurvivesRebuild() async throws {
        let kept = previewModel(docs, keepsWebView: true)
        let first = try await hostedWebView(kept)
        let second = try await hostedWebView(kept)
        #expect(first === second)

        let sheet = previewModel(docs, keepsWebView: false)
        let one = try await hostedWebView(sheet)
        let other = try await hostedWebView(sheet)
        #expect(one !== other)
    }

    @Test func returningToAnUnchangedPreviewKeepsItsScrollPosition() async throws {
        let preview = previewModel(docs, keepsWebView: true)
        let pane = AnyView(AppPreviewPane(model: preview, isAgentConnected: true))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let host = UIHostingController(rootView: pane)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        let web = try await webView(in: host.view)
        // The preview scrolls inside the wrapper's frame.
        web.loadHTMLString("""
        <iframe style="position:fixed;inset:0;width:100%;height:100%;border:0" srcdoc="<div style='height:5000px'></div>"></iframe>
        """, baseURL: preview.deploymentURL)
        let scroll = "frames[0]?.document.body?.scrollHeight > 4000 ? (frames[0].scrollTo(0, 1200), frames[0].scrollY) : 0"
        var position = 0
        for _ in 0..<200 where position != 1200 {
            try await Task.sleep(for: .milliseconds(10))
            position = try await web.evaluateJavaScript(scroll) as? Int ?? 0
        }
        #expect(position == 1200)
        // WebKit loses a scripted scroll that it has not drawn yet.
        try await Task.sleep(for: .milliseconds(300))

        host.rootView = AnyView(EmptyView())
        for _ in 0..<200 where web.window != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(web.window == nil)
        host.rootView = pane
        #expect(try await webView(in: host.view) === web)
        try await Task.sleep(for: .milliseconds(100))
        #expect(try await web.evaluateJavaScript("frames[0].scrollY") as? Int == 1200)
    }

    /// SwiftUI does both during a fold.
    @Test func aViewThatGoesOrNeverShowsLeavesThePageAlone() {
        let web = AppPreviewWebView.makeWebView(dataStore: .nonPersistent(), coordinator: AppPreviewWebView.Coordinator())
        let window = UIWindow()
        let old = AppPreviewWebView.Container(web), new = AppPreviewWebView.Container(web)
        window.addSubview(old)
        #expect(web.superview === old)
        window.addSubview(new)
        autoreleasepool { _ = AppPreviewWebView.Container(web) }
        old.removeFromSuperview()
        #expect(web.superview === new)
        new.frame.size = CGSize(width: 300, height: 400)
        new.layoutIfNeeded()
        #expect(web.frame.size == new.frame.size)
    }

    @Test func reopeningTheShownPreviewIsObserved() async throws {
        let factory = PreviewFactory()
        let (model, _) = await previewPanel(factory)
        model.openPreview(docs)
        let tab = try #require(model.activePreview)
        let changed = Changed()
        withObservationTracking {
            _ = model.previewModel(for: tab)
        } onChange: {
            changed.value = true
        }
        model.openPreview(docs)
        #expect(changed.value)
    }

    @Test func reopeningTheShownPreviewLoadsANewPage() async throws {
        let factory = PreviewFactory()
        let (model, _) = await previewPanel(factory)
        model.openPreview(docs)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let host = UIHostingController(rootView: PreviewPanelView(model: model))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        let first = try await webView(in: host.view)
        // Let the first load and the workspace settle, so only the reopen
        // can rebuild the view.
        try await Task.sleep(for: .milliseconds(500))
        #expect(firstWebView(in: host.view) === first)

        // The same call again: same title, tab and segment.
        model.openPreview(docs)
        var second = first
        for _ in 0..<200 where second === first {
            try await Task.sleep(for: .milliseconds(10))
            second = try await webView(in: host.view)
        }
        #expect(second !== first)
        #expect(factory.made.count == 2)
    }

    @Test func contentProcessTerminationReloads() async throws {
        let preview = previewModel(docs, keepsWebView: true)
        let webView = try await hostedWebView(preview)
        let coordinator = try #require(webView.navigationDelegate as? AppPreviewWebView.Coordinator)
        coordinator.webViewWebContentProcessDidTerminate(webView)
        #expect(preview.mount == 1)
    }
    #endif
}

#if canImport(UIKit)
/// Shows the pane in a window until its web view appears, then takes the
/// pane down again, as a tab switch does.
@MainActor
private func hostedWebView(_ model: AppPreviewModel) async throws -> WKWebView {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
    let host = UIHostingController(rootView: AnyView(AppPreviewPane(model: model, isAgentConnected: true)))
    window.rootViewController = host
    window.isHidden = false
    var found: WKWebView?
    for _ in 0..<200 where found == nil {
        try await Task.sleep(for: .milliseconds(10))
        found = firstWebView(in: host.view)
    }
    host.rootView = AnyView(EmptyView())
    try await Task.sleep(for: .milliseconds(50))
    window.isHidden = true
    return try #require(found)
}

@MainActor
private func webView(in view: UIView) async throws -> WKWebView {
    var found: WKWebView?
    for _ in 0..<200 where found == nil {
        try await Task.sleep(for: .milliseconds(10))
        found = firstWebView(in: view)
    }
    return try #require(found)
}

@MainActor
private func firstWebView(in view: UIView) -> WKWebView? {
    if let webView = view as? WKWebView { return webView }
    for subview in view.subviews {
        if let webView = firstWebView(in: subview) { return webView }
    }
    return nil
}
#endif
