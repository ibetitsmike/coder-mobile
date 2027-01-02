#if os(iOS)
import DesignKit
import SwiftUI

/// A pushed screen with one owner's skills: the description, the list, a
/// "New" button and, for personal skills, "Export all". `extra` adds
/// sections below the list (the organization skills on the settings page).
public struct SkillsListScreen<Extra: View>: View {
    let model: SkillsListModel
    let extra: Extra
    @State private var editor: SkillEditorModel?
    @Environment(\.shellLayout) private var layout

    public init(model: SkillsListModel, @ViewBuilder extra: () -> Extra) {
        self.model = model
        self.extra = extra()
    }

    public var body: some View {
        List {
            Section {} footer: {
                Text(inlineCode(L10n.string(model.kind == .personal ? "list.personal.description" : "list.project.description")))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            SkillsListSection(model: model) { editor = $0 }
            extra
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string(model.kind == .personal ? "list.personal.title" : "list.project.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.kind == .personal, !model.skills.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await model.exportAll() }
                    } label: {
                        Image(systemName: "square.and.arrow.up").foregroundStyle(CoderColor.contentPrimary)
                    }
                    .accessibilityLabel(L10n.string("list.exportAll"))
                    .disabled(model.isExporting)
                }
                .staysInHorizontalBar(layout == .regular)
            }
            if model.canEdit {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editor = model.makeCreateEditor()
                    } label: {
                        Image(systemName: "plus").foregroundStyle(CoderColor.contentPrimary)
                    }
                    .accessibilityLabel(L10n.string("list.new"))
                    .disabled(!model.canCreate)
                }
                .staysInHorizontalBar(layout == .regular)
            }
        }
        .refreshable { await model.load() }
        .task { await model.load() }
        .sheet(item: $editor) { editor in
            SkillEditorView(model: editor)
        }
        .skillsListPresentations(model)
    }
}

extension SkillsListScreen where Extra == EmptyView {
    public init(model: SkillsListModel) {
        self.init(model: model) { EmptyView() }
    }
}
#endif

/// The web's copy marks paths with backticks; they show as code here.
func inlineCode(_ text: String) -> AttributedString {
    (try? AttributedString(markdown: text)) ?? AttributedString(text)
}
