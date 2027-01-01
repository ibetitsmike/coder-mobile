import CoderModels
import DesignKit
import SwiftUI

/// Screen 20: the web's workspace filter fields as a form (docs/10, docs/08
/// section 1.1). Every control edits the list's query at once; the sheet
/// keeps no state of its own.
public struct WorkspaceFilterSheet: View {
    let model: WorkspacesListModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(model: WorkspacesListModel) {
        self.model = model
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(L10n.string("filter.owner"), selection: binding(\.owner)) {
                        Text(L10n.string("filter.owner.me")).tag(String?.some("me"))
                        Text(L10n.string("filter.owner.everyone")).tag(String?.none)
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } header: {
                    SectionLabel(L10n.string("filter.owner")).padding(.horizontal, -16)
                }
                .listSectionSpacing(10)
                if model.canSearchOwners {
                    Section {
                        NavigationLink {
                            WorkspaceOwnerPicker(model: model)
                        } label: {
                            LabeledContent(L10n.string("filter.owner.user")) {
                                Text(verbatim: model.chosenOwner ?? L10n.string("filter.owner.choose")).lineLimit(1)
                            }
                        }
                        .listRowInsets(Self.rowInsets)
                    }
                    .listSectionSpacing(10)
                }
                if model.filter.owner != nil {
                    Section {
                        Toggle(L10n.string("filter.includeShared"), isOn: binding(\.includeShared))
                            .toggleStyle(.coderSwitch)
                            .listRowInsets(Self.toggleRowInsets)
                    }
                }
                Section {
                    ForEach(WorkspaceFilterQuery.statusOptions, id: \.self) { status in
                        statusRow(status)
                    }
                } header: {
                    SectionLabel(L10n.string("filter.status")).padding(.horizontal, -16)
                }
                Section {
                    Picker(selection: chip("template")) {
                        ForEach(Self.menuOptions(model.templates.map(\.name), current: model.filter.value("template")), id: \.self) { option in
                            Text(verbatim: {
                                guard let name = option else { return L10n.string("filter.any") }
                                guard let template = model.templates.first(where: { $0.name == name }) else { return name }
                                return template.displayName.isEmpty ? template.name : template.displayName
                            }()).tag(option)
                        }
                    } label: {
                        Text(L10n.string("filter.template"))
                    }
                    .pickerStyle(.menu)
                    .listRowInsets(Self.rowInsets)
                    // Hidden with a single organization (docs/10 screen 20).
                    if organizations.count > 1 {
                        Picker(selection: chip("organization")) {
                            ForEach(Self.menuOptions(organizations.map(\.name), current: model.filter.value("organization")), id: \.self) { option in
                                Text(verbatim: {
                                    guard let name = option else { return L10n.string("filter.any") }
                                    return organizations.first(where: { $0.name == name })?.label ?? name
                                }()).tag(option)
                            }
                        } label: {
                            Text(L10n.string("filter.organization"))
                        }
                        .pickerStyle(.menu)
                        .listRowInsets(Self.rowInsets)
                    }
                    Toggle(L10n.string("filter.outdated"), isOn: attribute(.outdated))
                        .toggleStyle(.coderSwitch)
                        .listRowInsets(Self.toggleRowInsets)
                    Toggle(L10n.string("filter.dormant"), isOn: attribute(.dormant))
                        .toggleStyle(.coderSwitch)
                        .listRowInsets(Self.toggleRowInsets)
                } header: {
                    SectionLabel(L10n.string("filter.more")).padding(.horizontal, -16)
                }
                // Pinned, the footer took half the screen at accessibility
                // sizes and left about one status row; there it scrolls
                // with the filters.
                if dynamicTypeSize.isAccessibilitySize {
                    Section {
                        footer
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }
            }
            // Screen 20 rows are 46pt with 10pt padding and its sections
            // sit closer than the form default, which pushed the last
            // filters below the fold.
            .listSectionSpacing(0)
            .environment(\.defaultMinListRowHeight, 46)
            .scrollContentBackground(.hidden)
            .background(CoderColor.surfaceSecondary)
            .navigationTitle(L10n.string("filter.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.string("filter.reset"), action: model.resetFilter)
                        .disabled(model.query == WorkspaceFilterQuery.fallback)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !dynamicTypeSize.isAccessibilitySize { footer }
            }
        }
        .presentationDetents([.large])
        .task { await model.checkOwnerSearch() }
    }

    /// The query exactly as the web's filter box shows it, and the result count.
    private var footer: some View {
        VStack(spacing: CoderMetrics.space12) {
            Text(verbatim: model.query)
                .coderTextStyle(.code, size: 13)
                .foregroundStyle(CoderColor.contentSecondary)
                .lineLimit(2, atAccessibilitySizes: nil)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
            Button { dismiss() } label: {
                Text(showLabel).frame(maxWidth: .infinity)
            }
            .primaryActionStyle()
        }
        // In the form at accessibility sizes the section already insets it.
        .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? 0 : CoderMetrics.listMargin)
        .padding(.top, CoderMetrics.space12)
        .padding(.bottom, CoderMetrics.space8)
        .background(CoderColor.surfaceSecondary)
        .overlay(alignment: .top) {
            if !dynamicTypeSize.isAccessibilitySize { Divider() }
        }
    }

    private var showLabel: String {
        guard let count = model.totalCount else { return L10n.string("filter.show.loading") }
        return count == 1 ? L10n.string("filter.show.one") : L10n.format("filter.show.many", count)
    }

    private func statusRow(_ status: WorkspaceStatus) -> some View {
        let isOn = model.filter.status == status
        let display = WorkspaceStatusDisplay(status: status, job: nil)
        return Button {
            update { $0.status = isOn ? nil : status }
        } label: {
            HStack(spacing: CoderMetrics.space12) {
                Circle()
                    .fill(display.variant.dotColor)
                    .frame(width: 10, height: 10)
                    .padding(3)
                    .background(Circle().fill(display.variant.fillColor))
                    .accessibilityHidden(true)
                Text(display.label).foregroundStyle(CoderColor.contentPrimary)
                Spacer()
                if isOn {
                    Image(systemName: "checkmark").foregroundStyle(CoderColor.contentPrimary)
                }
            }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .listRowInsets(Self.rowInsets)
    }

    /// "Any", each name once, and the current value when the list does not have it: the system's menu shows nothing for an unknown value.
    nonisolated static func menuOptions(_ names: [String], current: String?) -> [String?] {
        var options: [String?] = [nil]
        var seen: Set<String> = []
        for name in names where seen.insert(name).inserted {
            options.append(name)
        }
        if let current, !seen.contains(current) {
            options.append(current)
        }
        return options
    }

    private static let rowInsets = EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
    /// The switch already fills a 44pt touch target, so 3pt makes the
    /// design's 50pt switch row.
    private static let toggleRowInsets = EdgeInsets(top: 3, leading: 16, bottom: 3, trailing: 16)

    /// The organizations of the visible templates, by name.
    private var organizations: [(name: String, label: String)] {
        var seen: Set<String> = []
        return model.templates.compactMap { template in
            guard seen.insert(template.organizationName).inserted else { return nil }
            let label = template.organizationDisplayName.isEmpty ? template.organizationName : template.organizationDisplayName
            return (template.organizationName, label)
        }
    }

    private func update(_ change: (inout WorkspaceFilterQuery) -> Void) {
        var filter = model.filter
        change(&filter)
        model.setQuery(filter.query)
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<WorkspaceFilterQuery, Value>) -> Binding<Value> {
        Binding(get: { model.filter[keyPath: keyPath] }, set: { value in update { $0[keyPath: keyPath] = value } })
    }

    private func chip(_ key: String) -> Binding<String?> {
        Binding(get: { model.filter.value(key) }, set: { value in update { $0.set(key, value) } })
    }

    private func attribute(_ attribute: WorkspaceFilterQuery.Attribute) -> Binding<Bool> {
        Binding(
            get: { model.filter.attribute == attribute },
            set: { isOn in update { $0.attribute = isOn ? attribute : nil } }
        )
    }
}
