import CoderModels
import Foundation

/// What the panel needs to show previews: whether the deployment has the
/// `open-preview` experiment, and a preview model for a tab.
public struct PanelPreviewSupport {
    public var isEnabled: @MainActor () -> Bool
    public var makeModel: @MainActor (AppPreviewTarget) -> AppPreviewModel?

    public init(
        isEnabled: @escaping @MainActor () -> Bool,
        makeModel: @escaping @MainActor (AppPreviewTarget) -> AppPreviewModel?
    ) {
        self.isEnabled = isEnabled
        self.makeModel = makeModel
    }
}

// MARK: Previews

extension ChatPanelModel {
    /// At most this many previews keep a live web view per chat; showing
    /// another tears down the least recently shown one, which loads again
    /// when shown.
    static let livePreviewLimit = 3

    /// The saved preview tabs this chat shows: `validateUserRightPanelTabs`
    /// (`rightPanelTabs.ts:165-171`) keeps one only with the experiment on,
    /// for the chat's workspace, while that workspace has its agent.
    public var previews: [PanelPreviewTab] {
        guard previewSupport?.isEnabled() == true, let current = workspace.workspace, current.id == workspaceID else { return [] }
        let names = Set(Self.agents(of: current).map(\.name))
        return previewTabs.filter { $0.workspaceId == current.id && names.contains($0.agentName) }
    }

    public var activePreview: PanelPreviewTab? {
        let previews = previews
        return previews.first { $0.id == activePreviewID } ?? previews.first
    }

    public func selectPreview(_ id: String) {
        activePreviewID = id
        tab = .preview
    }

    /// `openPreviewTab` (`rightPanelTabs.ts`): the same preview again takes
    /// the call's title and loads again; a new one is added. The panel shows
    /// it, unless it opens in the background.
    public func openPreview(_ target: AppPreviewTarget, inBackground: Bool = false) {
        let id: String
        if let existing = previews.first(where: { $0.opens(target) }),
           let index = previewTabs.firstIndex(where: { $0.id == existing.id }) {
            id = existing.id
            // The user is in this preview, so it stays as it is.
            if inBackground, effectiveTab == .preview, activePreview?.id == id { return }
            previewTabs[index].label = target.title
            dropPreviewHost(id)
            previewAutoRefresh[id]?.previewReopened()
            previewReloads[id, default: 0] += 1
        } else {
            let tab = PanelPreviewTab.make(target)
            previewTabs.append(tab)
            id = tab.id
        }
        guard !inBackground else { return }
        focusRequest += 1
        selectPreview(id)
    }

    /// Opens previews the agent just published (`openLivePreviews`,
    /// coder/coder#33450). Never where the panel would cover the chat, and
    /// without taking the panel from a user who types in it.
    public func openLivePreviews(_ targets: [AppPreviewTarget]) {
        guard let host, host.isBesideChat else { return }
        for target in targets { openPreview(target, inBackground: host.panelHasFocus) }
    }

    /// The neighbor to the left, else to the right, becomes active; closing
    /// the last preview returns to Summary.
    public func closePreview(_ id: String) {
        let previews = previews
        let wasActive = activePreview?.id == id
        dropPreviewHost(id)
        previewReloads[id] = nil
        previewAutoRefresh[id] = nil
        previewTabs.removeAll { $0.id == id }
        guard wasActive, let index = previews.firstIndex(where: { $0.id == id }) else { return }
        let neighbor = index > 0 ? previews[index - 1] : previews.dropFirst(index + 1).first
        activePreviewID = neighbor?.id
        if tab == .preview {
            if neighbor == nil { tab = .summary } else { saveActiveTab() }
        }
    }

    /// The tab's preview, built the first time the tab is shown, as the
    /// web loads a restored tab only once it is active (`PreviewPanel.tsx:21-26`).
    public func previewModel(for tab: PanelPreviewTab) -> AppPreviewModel? {
        // Read so a view showing the tab rebuilds when `openPreview` loads
        // it again; the hosts themselves are not observed.
        _ = previewReloads[tab.id]
        if let host = previewHosts[tab.id] {
            previewRecency.removeAll { $0 == tab.id }
            previewRecency.append(tab.id)
            return host
        }
        guard let host = previewSupport?.makeModel(tab.target(id: tab.id)) else { return nil }
        if let autoRefresh = previewAutoRefresh[tab.id] {
            host.autoRefresh = autoRefresh
        } else {
            previewAutoRefresh[tab.id] = host.autoRefresh
        }
        previewHosts[tab.id] = host
        previewRecency.append(tab.id)
        while previewRecency.count > Self.livePreviewLimit {
            previewHosts.removeValue(forKey: previewRecency.removeFirst())
        }
        return host
    }

    /// The agent the preview runs on is connected (`PreviewPanel.tsx:28-34`).
    public func isPreviewAgentConnected(_ tab: PanelPreviewTab) -> Bool {
        guard let current = workspace.workspace else { return false }
        return Self.agents(of: current).first { $0.name == tab.agentName }?.status == .connected
    }

    private func dropPreviewHost(_ id: String) {
        previewHosts.removeValue(forKey: id)
        previewRecency.removeAll { $0 == id }
    }

    static func agents(of workspace: Workspace) -> [WorkspaceAgent] {
        workspace.latestBuild.resources.flatMap { $0.agents ?? [] }
    }
}
