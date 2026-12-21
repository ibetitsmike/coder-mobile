import CoderModels
import DesignKit
import SwiftUI

struct WorkspaceBatchDeleteSheet: View {
    let batch: WorkspaceBatchModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            if let review = batch.deleteReview {
                List {
                    Section {
                        Text(verbatim: review.title)
                            .coderTextStyle(.heading)
                            .foregroundStyle(CoderColor.contentPrimary)
                            .accessibilityAddTraits(.isHeader)
                            .listRowBackground(Color.clear)
                    }
                    .listSectionSpacing(0)
                    if batch.isCurrent(review) {
                        switch review.step {
                        case .consequences: consequences
                        case .workspaces: workspaces(review)
                        case .resources: resources(review)
                        }
                        Section {
                            proceed(review)
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                        }
                    } else {
                        Text(L10n.string("batch.delete.changed"))
                            .coderTextStyle(.body)
                            .foregroundStyle(CoderColor.warning)
                            .surfaceListRow()
                    }
                }
                .id(review.step)
                .scrollEdgeEffectStyle(.hard, for: .top)
                .contentMargins(.top, CoderMetrics.space8, for: .scrollContent)
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 0)
                .background(CoderColor.surfacePrimary.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L10n.string("dialog.cancel"), action: batch.cancelDelete)
                    }
                }
            }
        }
    }

    private var consequences: some View {
        Section {
            Label(L10n.string("batch.delete.warning"), systemImage: "exclamationmark.triangle")
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.destructive)
                .surfaceListRow()
            Text(L10n.string("batch.delete.terraform"))
                .coderTextStyle(.body)
                .foregroundStyle(CoderColor.contentPrimary)
                .surfaceListRow()
            Text(L10n.string("batch.delete.data"))
                .coderTextStyle(.body)
                .foregroundStyle(CoderColor.contentPrimary)
                .surfaceListRow()
        }
    }

    private func workspaces(_ review: WorkspaceBatchDeleteReview) -> some View {
        let now = Date.now
        let metadata = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space4))
            : AnyLayout(HStackLayout(spacing: CoderMetrics.space16))
        return Section {
            ForEach(review.targets) { workspace in
                VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                    Text(verbatim: workspace.name)
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                    metadata {
                        Label(workspace.ownerName, systemImage: "person")
                            .fixedSize(horizontal: false, vertical: true)
                        Label(RelativeTime.fromNow(workspace.lastUsedAt.date, now: now), systemImage: "clock")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityElement(children: .combine)
                .surfaceListRow()
            }
        } footer: {
            VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                Text(L10n.plural("batch.delete.owners", review.ownerCount))
                if let lastUsed = review.lastUsed {
                    Text(L10n.format("batch.delete.lastUsed", RelativeTime.fromNow(lastUsed, now: now)))
                }
            }
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentSecondary)
        }
    }

    private func resources(_ review: WorkspaceBatchDeleteReview) -> some View {
        Section {
            Text(L10n.string(review.targets.count == 1 ? "batch.delete.destroy.one" : "batch.delete.destroy.other"))
                .coderTextStyle(.body)
                .foregroundStyle(CoderColor.contentPrimary)
                .surfaceListRow()
            ForEach(review.groups) { group in
                HStack(alignment: .firstTextBaseline, spacing: CoderMetrics.space12) {
                    Text(group.count, format: .number)
                        .coderTextStyle(.rowTitle)
                        .fixedSize()
                    BreakingText(group.type, at: .identifier, breaks: dynamicTypeSize.isAccessibilitySize)
                        .coderTextStyle(.code, size: 14)
                }
                .foregroundStyle(CoderColor.contentPrimary)
                .accessibilityElement(children: .combine)
                .surfaceListRow()
            }
        }
    }

    @ViewBuilder
    private func proceed(_ review: WorkspaceBatchDeleteReview) -> some View {
        if review.step == .resources {
            Button(role: .destructive) { batch.proceedDelete(review) } label: {
                ActionLabel(title: review.buttonTitle)
            }
            .destructiveActionStyle(controlSize: dynamicTypeSize.isAccessibilitySize ? .regular : .extraLarge)
        } else {
            Button { batch.proceedDelete(review) } label: {
                ActionLabel(title: review.buttonTitle)
            }
            .primaryActionStyle(controlSize: dynamicTypeSize.isAccessibilitySize ? .regular : .extraLarge)
        }
    }
}
