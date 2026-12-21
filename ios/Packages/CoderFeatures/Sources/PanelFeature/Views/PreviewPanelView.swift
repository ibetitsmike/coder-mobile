import DesignKit
import SwiftUI

/// The "Preview" segment: a capsule per preview tab, then the active
/// preview (`RightPanel/PreviewPanel.tsx`).
struct PreviewPanelView: View {
    let model: ChatPanelModel

    var body: some View {
        VStack(spacing: 0) {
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
            .padding(.bottom, 12)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let tab = model.activePreview, let preview = model.previewModel(for: tab) {
            AppPreviewPane(model: preview, isAgentConnected: model.isPreviewAgentConnected(tab))
                .id(ObjectIdentifier(preview))
        }
    }
}
