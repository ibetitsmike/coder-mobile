import DesignKit
import SwiftUI

/// The "Preview" segment: a capsule per preview tab, then the active
/// preview (`RightPanel/PreviewPanel.tsx`).
struct PreviewPanelView: View {
    let model: ChatPanelModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(model.previews) { tab in
                            PanelTabCapsule(label: tab.label, isActive: tab.id == model.activePreview?.id) {
                                model.selectPreview(tab.id)
                            } onClose: {
                                model.closePreview(tab.id)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L10n.string("panel.previews"))
                PanelSizeButton().padding(.trailing, CoderMetrics.space12)
            }
            .padding(.bottom, 12)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let tab = model.activePreview, tab.isWaiting == true {
            VStack(spacing: 4) {
                Text(L10n.string("preview.waiting"))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .multilineTextAlignment(.center)
                Button(L10n.string("preview.open")) { model.selectPreview(tab.id) }
                    .foregroundStyle(CoderColor.contentLink)
                    .frame(minHeight: CoderMetrics.touchTarget)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
            }
            .coderTextStyle(.caption)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(CoderColor.surfacePrimary)
        } else if let tab = model.activePreview, let preview = model.previewModel(for: tab) {
            let isConnected = model.isPreviewAgentConnected(tab)
            let isWatching = isConnected && scenePhase != .background && preview.autoRefresh.shouldWatch
            AppPreviewPane(model: preview, isAgentConnected: isConnected)
                .id(ObjectIdentifier(preview))
                // Outside the identity: a reopened preview keeps its watch.
                .task(id: isWatching ? ObjectIdentifier(preview.autoRefresh) : nil) {
                    if isWatching { await preview.autoRefresh.run() }
                }
        }
    }
}
