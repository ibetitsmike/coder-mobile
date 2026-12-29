import DesignKit
import SwiftUI

struct FileDeleteSheet: View {
    @Bindable var model: FilesModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack {
            if let question = model.editing.question {
                List {
                    Section {
                        Text(verbatim: L10n.format(
                            "files.deleteTitle",
                            fileNameText(String(decoding: question.name, as: UTF8.self))
                        ))
                        .coderTextStyle(.heading)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 4)
                        .accessibilityAddTraits(.isHeader)
                        .surfaceListRow()

                        if let workspace = model.otherWorkspaceName {
                            Text(verbatim: L10n.format(
                                "files.deleteWorkspace", fileNameText(workspace)
                            ))
                            .coderTextStyle(.callout)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .surfaceListRow()
                        }
                    }
                    Section {
                        if case .counting = question.content {
                            HStack(spacing: CoderMetrics.space8) {
                                ProgressView()
                                Text(verbatim: deleteText(question))
                                    .foregroundStyle(CoderColor.contentPrimary)
                            }
                            .surfaceListRow()
                        } else {
                            let color = if case .failed = question.content {
                                CoderColor.destructive
                            } else {
                                CoderColor.contentPrimary
                            }
                            Text(verbatim: deleteText(question))
                                .foregroundStyle(color)
                                .surfaceListRow()
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 0)
                .background(CoderColor.surfacePrimary.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L10n.string("files.cancel"), role: .cancel) {
                            model.editing.dismiss()
                        }
                        .disabled(model.editing.isDeleting)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if model.editing.isDeleting {
                            ProgressView()
                        } else {
                            Button(L10n.string("files.delete"), role: .destructive) {
                                model.editing.delete()
                            }
                            .disabled(!canDelete(question))
                        }
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .interactiveDismissDisabled(model.editing.isDeleting)
    }

    private func canDelete(_ question: FileEditing.DeleteQuestion) -> Bool {
        switch question.content {
        case .none, .counted: return true
        case .counting, .failed: return false
        }
    }
}
