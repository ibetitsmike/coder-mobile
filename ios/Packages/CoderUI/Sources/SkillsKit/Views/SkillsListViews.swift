#if os(iOS)
import CoderModels
import DesignKit
import SwiftUI

/// The list rows of one owner's skills, for a `Form` or `List`: loading,
/// error, empty, the limit notice and the skill rows (`SkillsTableView.tsx`,
/// `ProjectSkillsDialog.tsx`).
/// `control` replaces a row's enabled switch (the organization skill
/// preference switches).
public struct SkillsListSection<Control: View>: View {
    let model: SkillsListModel
    let onOpen: (SkillEditorModel) -> Void
    let control: ((SkillMetadata) -> Control)?

    public init(
        model: SkillsListModel,
        onOpen: @escaping (SkillEditorModel) -> Void,
        @ViewBuilder control: @escaping (SkillMetadata) -> Control
    ) {
        self.model = model
        self.onOpen = onOpen
        self.control = control
    }

    public var body: some View {
        Section {
            switch model.state {
            case .loading:
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
            case .failed(let error):
                VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                    Text(verbatim: error.message).coderTextStyle(.rowTitle)
                    if let detail = error.detail {
                        Text(verbatim: detail).coderTextStyle(.callout).foregroundStyle(CoderColor.contentSecondary)
                    }
                    Button(L10n.string("list.retry")) { Task { await model.load() } }
                        .disabled(model.isRefreshing)
                }
            case .loaded:
                if model.skills.isEmpty {
                    empty
                } else {
                    ForEach(model.skills) { skill in
                        SkillRow(model: model, skill: skill, control: control) { onOpen(model.makeEditor(for: skill)) }
                    }
                }
            }
        } header: {
            if model.isAtLimit, model.canEdit {
                Text(L10n.string(model.kind == .personal ? "limit.personal" : "limit.project"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.warning)
                    .textCase(nil)
            }
        }
    }

    @ViewBuilder private var empty: some View {
        VStack(spacing: CoderMetrics.space12) {
            switch (model.kind, model.canEdit) {
            case (.personal, _):
                Text(L10n.string("list.personal.empty.title")).coderTextStyle(.rowTitle)
                Text(L10n.string("list.personal.empty.message"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .multilineTextAlignment(.center)
                addButton(L10n.string("list.addSkill"))
            case (.project, true):
                Text(L10n.string("list.project.empty.editor"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .multilineTextAlignment(.center)
                addButton(L10n.string("list.newSkill"))
            case (.project, false):
                Text(L10n.string("list.project.empty.readOnly"))
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
            case (.organization, _):
                Text(L10n.string("list.organization.empty.title")).coderTextStyle(.rowTitle)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, CoderMetrics.space12)
    }

    private func addButton(_ title: String) -> some View {
        Button {
            if let editor = model.makeCreateEditor() { onOpen(editor) }
        } label: {
            Label(title, systemImage: "plus")
        }
        .buttonStyle(.bordered)
        .disabled(!model.canCreate)
    }
}

/// One skill: name, badges, description, enabled switch, update time and
/// the row menu. At accessibility sizes the name wraps, the badges and the
/// switch take their own lines: beside them the name shrank to "fla…".
struct SkillRow<Control: View>: View {
    let model: SkillsListModel
    let skill: SkillMetadata
    let control: ((SkillMetadata) -> Control)?
    let onOpen: () -> Void
    @State private var confirmsDelete = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let stacks = dynamicTypeSize.isAccessibilitySize
        let layout = stacks
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: CoderMetrics.space12))
        layout {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 4) {
                    if stacks {
                        name.fixedSize(horizontal: false, vertical: true)
                        if hasBadges {
                            FlowRow(spacing: CoderMetrics.space8) { badges }
                        }
                    } else {
                        HStack(spacing: CoderMetrics.space8) {
                            name.lineLimit(1)
                            badges
                        }
                    }
                    Text(verbatim: skill.description.isEmpty ? L10n.string("row.noDescription") : skill.description)
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(stacks ? nil : 2)
                    Text(verbatim: updatedText)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            enabledControl
        }
        .contextMenu { menu }
        .swipeActions(edge: .trailing) {
            if model.canEdit {
                // No destructive role: with it the list takes the row away
                // at once, and the confirmation it would present with it.
                Button(L10n.string("menu.delete")) { confirmsDelete = true }
                    .tint(CoderColor.destructive)
            }
        }
        .confirmationDialog(
            L10n.string("delete.title"),
            isPresented: $confirmsDelete,
            titleVisibility: .visible
        ) {
            Button(L10n.string("delete.confirm"), role: .destructive) {
                Task { _ = await model.delete(skill) }
            }
            Button(L10n.string("dialog.cancel"), role: .cancel) {}
        } message: {
            Text(L10n.format("delete.message", skill.name))
        }
    }

    private var name: some View {
        Text(verbatim: skill.name)
            .coderTextStyle(.rowTitle)
            .foregroundStyle(CoderColor.contentPrimary)
    }

    private var hasBadges: Bool { (model.kind == .project && skill.action) || !skill.modelInvocable }

    @ViewBuilder private var badges: some View {
        if model.kind == .project, skill.action {
            CapsuleBadge(L10n.string("row.action"))
        }
        if !skill.modelInvocable {
            CapsuleBadge(L10n.string("row.manualOnly"))
        }
    }

    private var updatedText: String {
        switch model.kind {
        case .personal, .organization:
            // `formatUpdatedAt` (`SkillsTableView.tsx`): "Nov 20, 2026, 3:04 PM".
            L10n.format("row.updated", skill.updatedAt.date.formatted(date: .abbreviated, time: .shortened))
        case .project:
            L10n.format("row.updated", skill.updatedAt.date.formatted(.relative(presentation: .numeric)))
        }
    }

    @ViewBuilder private var enabledControl: some View {
        if let control {
            control(skill)
        } else if model.canEdit {
            Toggle(
                L10n.format("row.enable", skill.name),
                isOn: Binding(
                    get: { model.isEnabled(skill) },
                    set: { enabled in Task { await model.setEnabled(skill, enabled) } }
                )
            )
            .labelsHidden()
            .toggleStyle(.coderSwitch)
            .disabled(model.pendingEnabled[skill.name] != nil)
        } else {
            Image(systemName: skill.enabled ? "checkmark" : "xmark")
                .foregroundStyle(skill.enabled ? CoderColor.success : CoderColor.contentSecondary)
                .accessibilityLabel(L10n.string(skill.enabled ? "row.enabled" : "row.disabled"))
        }
    }

    @ViewBuilder private var menu: some View {
        Button {
            Task { await model.download(skill) }
        } label: {
            Label(L10n.string("menu.download"), systemImage: "arrow.down.circle")
        }
        .disabled(model.downloadingName != nil)
        Button(action: onOpen) {
            Label(L10n.string(model.canEdit ? "menu.edit" : "menu.view"), systemImage: model.canEdit ? "pencil" : "eye")
        }
        if model.canEdit {
            Button(role: .destructive) {
                confirmsDelete = true
            } label: {
                Label(L10n.string("menu.delete"), systemImage: "trash")
            }
        }
    }
}

extension SkillsListSection where Control == EmptyView {
    public init(model: SkillsListModel, onOpen: @escaping (SkillEditorModel) -> Void) {
        self.model = model
        self.onOpen = onOpen
        self.control = nil
    }
}

extension View {
    /// The skill list's toast, share sheet and delete error.
    public func skillsListPresentations(_ model: SkillsListModel) -> some View {
        modifier(SkillsListPresentations(model: model))
    }
}

struct SkillsListPresentations: ViewModifier {
    @Bindable var model: SkillsListModel

    func body(content: Content) -> some View {
        content
            .exportSheet($model.exported)
            .alert(
                model.deleteError?.message ?? "",
                isPresented: Binding(get: { model.deleteError != nil }, set: { if !$0 { model.deleteError = nil } })
            ) {
                Button(L10n.string("dialog.cancel"), role: .cancel) {}
            } message: {
                if let detail = model.deleteError?.detail { Text(verbatim: detail) }
            }
            .overlay(alignment: .top) {
                CoderToastOverlay(toast: $model.toast)
            }
    }
}
#endif
