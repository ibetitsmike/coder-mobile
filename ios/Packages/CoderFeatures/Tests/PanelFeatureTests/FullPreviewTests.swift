import CoderAPI
import CoderModels
import CoderRealtime
import Foundation
import Testing
@testable import PanelFeature

@MainActor
@Suite("A preview at full size")
struct FullPreviewTests {
    private nonisolated static let address = AppPreviewSignInResponse(
        url: "https://preview.example.com/guide", origin: "https://preview.example.com", sandbox: "allow-scripts"
    )
    private static let target = AppPreviewTarget(
        id: "call-1", title: "Docs site", workspaceID: "ws-1", agentName: "main", slug: "preview--docs", urlPath: "/guide"
    )

    private final class Host: ChatPanelHosting {
        let isBesideChat = true
        let panelHasFocus = false
    }

    private func panel(signIn: @escaping @Sendable () async throws -> AppPreviewSignInResponse = { address }) async -> ChatPanelModel {
        let (model, _) = makePanel(preferences: .inMemory(), agentStatus: "connected")
        model.previewSupport = PanelPreviewSupport(isEnabled: { true }) { target in
            AppPreviewModel(
                target: target, service: AppPreviewService(address: { _, _ in Self.address }, signIn: { _, _ in try await signIn() }),
                deploymentURL: URL(string: "https://coder.example.com")!, dataStoreID: UUID(), keepsWebView: true
            )
        }
        await until { model.workspace.workspace != nil }
        return model
    }

    private func openPreview(in panel: ChatPanelModel) async throws -> AppPreviewModel {
        panel.openPreview(Self.target)
        let preview = try #require(panel.activePreview.flatMap(panel.previewModel))
        await preview.load()
        return preview
    }

    @Test func onlyAnExpandedPreviewIsFull() async throws {
        let panel = await panel()
        _ = try await openPreview(in: panel)
        #expect(panel.showsFullPreview(isExpanded: true))
        #expect(!panel.showsFullPreview(isExpanded: false))
        panel.tab = .git
        #expect(!panel.showsFullPreview(isExpanded: true))
        #expect(!panel.previewNeedsAddress)
    }

    @Test func aSignInEndsIt() async throws {
        let (finish, finished) = AsyncStream<Void>.makeStream()
        let panel = await panel {
            for await _ in finish { break }
            return Self.address
        }
        let preview = try await openPreview(in: panel)
        preview.signInNeeded(origin: Self.address.origin, mount: 0)
        #expect(panel.previewNeedsAddress)
        #expect(!panel.showsFullPreview(isExpanded: true))
        finished.yield()
        await until { !panel.previewNeedsAddress }
        #expect(panel.showsFullPreview(isExpanded: true))
    }

    @Test func aFailedSignInKeepsTheAddressUntilTheReload() async throws {
        let panel = await panel { throw URLError(.timedOut) }
        let preview = try await openPreview(in: panel)
        preview.signInNeeded(origin: Self.address.origin, mount: 0)
        await until { if case .failed = preview.phase { true } else { false } }
        #expect(!panel.showsFullPreview(isExpanded: true))
        preview.reload()
        #expect(panel.showsFullPreview(isExpanded: true))
    }

    @Test func aPreviewThatWaitsIsNeverFull() async {
        let panel = await panel()
        let host = Host()
        panel.host = host
        panel.openLivePreviews([Self.target])
        panel.tab = .preview
        #expect(panel.previewNeedsAddress)
        #expect(!panel.showsFullPreview(isExpanded: true))
    }

    @Test func theKeyboardAndFullSizeTakeTheBarAway() async {
        let panel = await panel()
        #expect(PreviewPanelView(model: panel, isInline: true).showsBar)
        #expect(!PreviewPanelView(model: panel, isInline: true, isTyping: true).showsBar)
        #expect(!PreviewPanelView(model: panel, isInline: true, isFull: true).showsBar)
        #expect(!PreviewPanelView(model: panel).showsBar)
    }

    @Test func theDotShowsWhileChangesMayNotReload() {
        let autoRefresh = PreviewAutoRefresh { AsyncStream { $0.finish() } }
        #expect(!autoRefresh.isLimited)
        autoRefresh.handle(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1000, retryingAt: Date())))
        #expect(autoRefresh.isLimited)
        autoRefresh.isOn = false
        #expect(!autoRefresh.isLimited)
        autoRefresh.isOn = true
        autoRefresh.handle(.frame(.text(#"{"revision":"a","truncated":true}"#)))
        #expect(autoRefresh.isLimited)
        autoRefresh.handle(.frame(.text(#"{"revision":"a"}"#)))
        #expect(!autoRefresh.isLimited)
    }
}
