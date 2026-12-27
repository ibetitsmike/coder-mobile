import CoderModels
import DesignKit
import SwiftUI

/// Another owner's chat: the composer's metadata without an editor or its
/// actions (`ReadOnlyChatComposer.tsx:96-194`).
struct ReadOnlyComposerView: View {
    @Bindable var model: ComposerModel
    let notice: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: -ComposerView.setupNoticeOverlap) {
            if let setupNotice = model.setupNotice {
                AgentSetupNoticeView(
                    notice: setupNotice,
                    setup: model.setup,
                    organizationName: model.organizationName,
                    overlap: ComposerView.setupNoticeOverlap
                )
            }
            card
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
        .background(CoderColor.surfacePrimary.ignoresSafeArea(edges: .bottom))
        .task { await model.setup.observe() }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            // QueuedMessagesView offers no actions to a viewer who is not
            // the owner (`ReadOnlyChatComposer.tsx:106-114`).
            if !model.queuedMessages.isEmpty {
                QueuedMessagesView(model: model)
            }
            Label {
                Text(verbatim: notice)
                    .font(CoderTextStyle.body.font(size: 13))
                    .foregroundStyle(CoderColor.contentPrimary)
            } icon: {
                Image(systemName: "info.circle")
                    .foregroundStyle(CoderColor.contentLink)
            }
            .accessibilityElement(children: .combine)
            // At accessibility sizes the model chip takes its own line: on
            // one row with Planning the chip's minimum and the fixed
            // capsule made the card, and the transcript above it, wider
            // than the screen.
            if typeSize.isAccessibilitySize {
                modelChip
                HStack(spacing: ComposerMetrics.spacing) { trailingControls }
            } else {
                HStack(spacing: ComposerMetrics.spacing) {
                    modelChip.layoutPriority(-1)
                    trailingControls
                }
            }
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 8, trailing: 10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .composerSurface(shape: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private var modelChip: some View {
        ComposerModelChip(
            options: model.modelOptions,
            selectedID: model.selectedModelID,
            reasoningEffort: model.reasoningEffort,
            placeholder: model.modelPlaceholder,
            isLoading: model.isModelCatalogLoading,
            isDisabled: true,
            onSelect: { _ in },
            onSelectEffort: { _ in },
            isReadOnly: true,
            isOffline: model.isOffline
        )
    }

    @ViewBuilder private var trailingControls: some View {
        if model.isPlanModeEnabled {
            Text(L10n.string("composer.planning"))
                .font(CoderTextStyle.meta.font(size: 12))
                .foregroundStyle(CoderColor.contentPrimary)
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .background(Capsule().fill(CoderColor.surfaceTertiary))
                .fixedSize()
        }
        Spacer(minLength: 0)
        ContextUsageButton(model: model, allowsManagingServers: false)
    }
}
