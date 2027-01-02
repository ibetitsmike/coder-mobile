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
        let names = Set(current.latestBuild.agents.map(\.name))
        return previewTabs.filter { $0.workspaceId == current.id && names.contains($0.agentName) }
    }

    public var activePreview: PanelPreviewTab? {
        let previews = previews
        return previews.first { $0.id == activePreviewID } ?? previews.first
    }

    /// The preview has to show its address: nothing may ask for a sign-in at full size.
    public var previewNeedsAddress: Bool {
        guard effectiveTab == .preview, let preview = activePreview else { return false }
        return preview.isWaiting == true || previewModel(for: preview)?.isAtSignIn == true
    }

    /// A preview at full size has the window to itself, beside two buttons in the column.
    public func showsFullPreview(isExpanded: Bool) -> Bool {
        isExpanded && effectiveTab == .preview && !previewNeedsAddress
    }

    public func selectPreview(_ id: String) {
        if let index = previewTabs.firstIndex(where: { $0.id == id && $0.isWaiting == true }) {
            previewTabs[index].isWaiting = nil
        }
        activePreviewID = id
        tab = .preview
    }

    /// `openPreviewTab` (`rightPanelTabs.ts`): the same preview again takes
    /// the call's title and loads again; a new one is added. The panel shows it.
    public func openPreview(_ target: AppPreviewTarget) {
        let id = addPreview(target, isWaiting: nil)
        focusRequest += 1
        selectPreview(id)
    }

    private func addPreview(_ target: AppPreviewTarget, isWaiting: Bool?) -> String {
        if let existing = previews.first(where: { $0.opens(target) }),
           let index = previewTabs.firstIndex(where: { $0.id == existing.id }) {
            let id = existing.id
            previewTabs[index].label = target.title
            dropPreviewHost(id)
            previewAutoRefresh[id]?.previewReopened()
            previewReloads[id, default: 0] += 1
            return id
        }
        var tab = PanelPreviewTab.make(target)
        tab.isWaiting = isWaiting
        previewTabs.append(tab)
        return tab.id
    }

    /// Adds tabs for previews the agent just published, where the panel sits
    /// beside the chat. A new one waits until the user opens it, unlike on the
    /// web (DECISIONS.md P100). One the user has opened loads again, unless
    /// they type in it.
    public func openLivePreviews(_ targets: [AppPreviewTarget]) {
        guard let host, host.isBesideChat else { return }
        for target in targets {
            if host.panelHasFocus, effectiveTab == .preview, activePreview?.opens(target) == true { continue }
            _ = addPreview(target, isWaiting: true)
        }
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
        guard tab.isWaiting != true else { return nil }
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
        return current.latestBuild.agents.first { $0.name == tab.agentName }?.status == .connected
    }

    private func dropPreviewHost(_ id: String) {
        previewHosts.removeValue(forKey: id)
        previewRecency.removeAll { $0 == id }
    }
}
