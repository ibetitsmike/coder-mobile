import DesignKit
import SwiftUI

/// The "Preview" segment: a capsule per preview tab, then the active
/// preview (`RightPanel/PreviewPanel.tsx`).
struct PreviewPanelView: View {
    let model: ChatPanelModel
    var isInline = false
    /// Only the page shows. The column has the buttons.
    var isFull = false
    /// The software keyboard takes the address bar's room.
    var isTyping = false
    @Environment(\.scenePhase) private var scenePhase

    var showsBar: Bool { isInline && !isFull && !isTyping }

    private var pageShape: UnevenRoundedRectangle {
        let radius: CGFloat = isInline && !isFull ? 16 : 0
        let bottom = isTyping ? 0 : radius
        return UnevenRoundedRectangle(
            topLeadingRadius: radius, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: radius, style: .continuous
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isInline || (!isFull && model.previews.count > 1) { capsules }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(pageShape)
                .padding(.horizontal, isInline && !isFull ? CoderMetrics.space8 : 0)
            if showsBar, let tab = model.activePreview {
                PreviewAddressBar(model: model, tab: tab)
            }
        }
    }

    private var capsules: some View {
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
            AppPreviewPane(model: preview, isAgentConnected: isConnected, showsHeader: !isInline)
                .id(ObjectIdentifier(preview))
                // Outside the identity: a reopened preview keeps its watch.
                .task(id: isWatching ? ObjectIdentifier(preview.autoRefresh) : nil) {
                    if isWatching { await preview.autoRefresh.run() }
                }
        }
    }
}

/// The address under the page, whose menu has what belongs to the preview, with full size and Reload.
private struct PreviewAddressBar: View {
    let model: ChatPanelModel
    let tab: PanelPreviewTab

    private var preview: AppPreviewModel? {
        model.isPreviewAgentConnected(tab) ? model.previewModel(for: tab) : nil
    }

    var body: some View {
        VStack(spacing: CoderMetrics.space4) {
            if let autoRefresh = preview?.autoRefresh, autoRefresh.isLimited {
                Text(autoRefresh.label)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .multilineTextAlignment(.center)
                    .help(autoRefresh.help ?? "")
                    .accessibilityHint(autoRefresh.help ?? "")
            }
            HStack(spacing: 0) {
                Menu { menu } label: { address }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .accessibilityLabel([tab.label, preview?.host].compactMap(\.self).joined(separator: ", "))
                PanelSizeButton()
                    .disabled(model.previewNeedsAddress)
                if let preview {
                    Button { preview.reload() } label: { PanelRoundIcon(systemImage: "arrow.clockwise") }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                        .help(L10n.string("preview.reload"))
                        .accessibilityLabel(L10n.string("preview.reload"))
                }
            }
            .padding(.trailing, CoderMetrics.space4)
            .background(CoderColor.surfacePrimary, in: Capsule())
            .overlay { Capsule().strokeBorder(CoderColor.border) }
        }
        .padding(.horizontal, CoderMetrics.space12)
        .padding(.top, CoderMetrics.space8)
        .padding(.bottom, CoderMetrics.space12)
    }

    private var address: some View {
        HStack(spacing: CoderMetrics.space8) {
            if preview?.isSecure == true {
                Image(systemName: "lock")
                    .font(.system(size: 13, weight: .medium))
            }
            Text(verbatim: preview?.host ?? tab.label)
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .semibold))
            Spacer(minLength: 0)
        }
        .foregroundStyle(CoderColor.contentSecondary)
        .padding(.leading, CoderMetrics.space16)
        .frame(minHeight: 48)
        .contentShape([.interaction, .hoverEffect], Capsule())
    }

    private var menu: some View {
        Section(tab.label) {
            if let autoRefresh = preview?.autoRefresh, autoRefresh.isOffered {
                @Bindable var autoRefresh = autoRefresh
                Toggle(L10n.string("preview.autoRefresh"), isOn: $autoRefresh.isOn)
            }
            Button { model.closePreview(tab.id) } label: {
                Label(L10n.format("panel.closeTab", tab.label), systemImage: "xmark")
            }
        }
    }
}

/// What the column has while a preview is at full size.
public struct PreviewColumnControls: View {
    let model: ChatPanelModel
    /// The unread count of the list, which full size hides.
    let badge: String?
    let collapse: () -> Void

    public init(model: ChatPanelModel, badge: String?, collapse: @escaping () -> Void) {
        self.model = model
        self.badge = badge
        self.collapse = collapse
    }

    private var preview: AppPreviewModel? {
        guard let tab = model.activePreview, model.isPreviewAgentConnected(tab) else { return nil }
        return model.previewModel(for: tab)
    }

    public var body: some View {
        VStack(spacing: 0) {
            button("panel.collapse", systemImage: PanelSizeButton.systemImage(isExpanded: true), action: collapse)
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        UnreadBadge(label: badge).dynamicTypeSize(.large).offset(x: 2, y: -2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel(PanelSizeButton.label(L10n.string("panel.collapse"), badge: badge))
            if let preview {
                let autoRefresh = preview.autoRefresh
                button("preview.reload", systemImage: "arrow.clockwise") { preview.reload() }
                    .overlay(alignment: .topTrailing) {
                        if autoRefresh.isLimited {
                            Circle().fill(CoderColor.warning)
                                .frame(width: 8, height: 8)
                                .padding(8)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityValue(autoRefresh.isLimited ? autoRefresh.label : "")
                    .accessibilityHint(autoRefresh.isLimited ? autoRefresh.help ?? "" : "")
            }
        }
        .background { Capsule().strokeBorder(CoderColor.border) }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, collapse)
    }

    private func button(_ key: String, systemImage: String, action: @escaping () -> Void) -> some View {
        let title = L10n.string(key)
        return Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                .contentShape([.interaction, .hoverEffect], Circle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: systemImage) }
    }
}
