import CoderAPI
import CoderModels
import DesignKit
import Foundation
import SwiftUI

public struct DefaultScheduleView: View {
    @Bindable var model: DefaultScheduleModel

    public init(model: DefaultScheduleModel) { self.model = model }

    public var body: some View {
        List {
            Section {
                Text(L10n.string("schedule.default.description"))
                    .coderTextStyle(.caption).foregroundStyle(CoderColor.contentSecondary).listRowBackground(Color.clear)
                if model.changedElsewhere {
                    Text(L10n.string("schedule.default.changedElsewhere"))
                        .coderTextStyle(.caption).foregroundStyle(CoderColor.warning).listRowBackground(Color.clear)
                }
            }
            if let form = model.form, let saved = model.saved {
                Section {
                    Label(DefaultScheduleText.summary(saved.form), systemImage: "info.circle")
                    if let error = model.saveError {
                        let content = ErrorAlertContent(error, fallback: L10n.string("schedule.default.failed"))
                        VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                            Text(verbatim: content.message).foregroundStyle(CoderColor.destructive)
                            if let detail = content.detail { Text(verbatim: detail).foregroundStyle(CoderColor.contentSecondary) }
                        }
                        Button(L10n.string("action.retry")) { model.save() }
                    }
                }
                autostartSection(form)
                autostopSection(form)
                if saved.form.appliesToExisting || model.workspaces?.isEmpty == false { scopeSection(form) }
                if let error = model.workspacesError {
                    Section { WorkspaceLoadErrorView(error: error) { Task { await model.loadWorkspaces() } } }
                }
            } else {
                Section {
                    if let error = model.loadError { WorkspaceLoadErrorView(error: error) { model.refresh() } }
                    else { ProgressView().frame(maxWidth: .infinity) }
                }
            }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0).background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("schedule.default.title")).navigationBarTitleDisplayMode(.inline)
        .onAppear { model.isShown = true; model.refresh() }
        .task { await model.loadWorkspaces() }
        .onDisappear { model.isShown = false; model.flush() }
        .onChange(of: model.changedElsewhere) { _, changed in
            if changed { AccessibilityNotification.Announcement(L10n.string("schedule.default.changedElsewhere")).post() }
        }
        .onChange(of: model.startProblem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(WorkspaceScheduleSheet.problemText(problem)).post() }
        }
    }

    private func autostartSection(_ form: DefaultSchedule) -> some View {
        Section {
            Toggle(isOn: Binding(get: { form.autostart.isOn }, set: { on in model.edit { $0.autostart.isOn = on } })) { Text(L10n.string("schedule.form.autostart.enable")) }.toggleStyle(.coderSwitch)
            if form.autostart.isOn {
                if let time = form.autostart.time {
                    DatePicker(L10n.string("schedule.form.time"), selection: Binding(
                        get: { WorkspaceScheduleSheet.date(from: time) },
                        set: { date in model.edit { $0.autostart.time = WorkspaceScheduleSheet.clockTime(from: date) } }
                    ), displayedComponents: .hourAndMinute)
                    .environment(\.timeZone, WorkspaceScheduleSheet.calendar.timeZone).environment(\.calendar, WorkspaceScheduleSheet.calendar)
                } else {
                    Button(action: { model.edit { $0.autostart.time = ClockTime(hour: 9, minute: 0) } }) {
                        LabeledContent(L10n.string("schedule.form.time")) {
                            Text(L10n.string("schedule.default.severalTimes")).foregroundStyle(CoderColor.contentPrimary)
                        }
                    }
                }
                NavigationLink {
                    ScheduleTimeZonePicker(zone: Binding(
                        get: { model.form!.autostart.timeZone },
                        set: { zone in model.edit { $0.autostart.timeZone = zone } }
                    ))
                } label: {
                    LabeledContent(L10n.string("schedule.form.zone")) {
                        Text(form.autostart.timeZone).foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                NavigationLink {
                    ScheduleDaysPicker(
                        days: Binding(
                            get: { model.form!.autostart.days },
                            set: { days in model.edit { $0.autostart.days = days } }
                        ), allowed: Set(Weekday.allCases)
                    )
                } label: {
                    LabeledContent(L10n.string("schedule.form.days")) {
                        Text(WorkspaceScheduleSheet.daysText(form.autostart.days)).foregroundStyle(CoderColor.contentSecondary)
                    }
                }
            }
        } header: { Text(L10n.string("schedule.form.autostart")) } footer: {
            if let problem = model.startProblem { Text(verbatim: WorkspaceScheduleSheet.problemText(problem)).foregroundStyle(CoderColor.destructive) }
            else { Text(L10n.string("schedule.default.autostart.detail")) }
        }
    }

    private func autostopSection(_ form: DefaultSchedule) -> some View {
        Section {
            Toggle(isOn: Binding(get: { form.autostop.isOn }, set: { on in model.edit { $0.autostop.isOn = on } })) { Text(L10n.string("schedule.form.autostop.enable")) }.toggleStyle(.coderSwitch)
            if form.autostop.isOn {
                SelectPicker(
                    selection: Binding(
                        get: { form.autostop.hours },
                        set: { hours in model.edit { $0.autostop = AutostopForm(isOn: true, hours: hours) } }
                    ),
                    options: AutostopForm.stopAfterOptions(current: form.autostop.hours),
                    title: { option in WorkspaceScheduleSheet.duration(AutostopForm(isOn: true, hours: option).ttl!) }
                ) { Text(L10n.string("schedule.default.stopAfter")) }
            }
        } header: { Text(L10n.string("schedule.form.autostop")) } footer: {
            Text(L10n.string("schedule.default.autostop.detail"))
        }
    }

    private func scopeSection(_ form: DefaultSchedule) -> some View {
        Section {
            Toggle(isOn: Binding(get: { form.appliesToExisting }, set: { on in model.edit { $0.appliesToExisting = on } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string("schedule.default.apply"))
                    Text(L10n.string("schedule.default.apply.help")).coderTextStyle(.caption).foregroundStyle(CoderColor.contentSecondary)
                }
            }.toggleStyle(.coderSwitch)
            if let workspaces = model.workspaces {
                NavigationLink {
                    ExcludedWorkspacesPicker(model: model)
                } label: {
                    LabeledContent(L10n.string("schedule.default.exclude")) {
                        Text("\(workspaces.filter { form.excludedWorkspaceIDs.contains($0.id) }.count)").foregroundStyle(CoderColor.contentSecondary)
                    }
                }
            }
        } header: { Text(L10n.string("schedule.default.scope")) } footer: {
            if model.allExcluded { Text(L10n.string("schedule.default.allExcluded")).foregroundStyle(CoderColor.destructive) }
            else { Text(L10n.string("schedule.default.exclude.help")) }
        }
    }
}

private struct ExcludedWorkspacesPicker: View {
    @Bindable var model: DefaultScheduleModel
    @State private var query = ""

    private var shown: [Workspace] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty { return model.workspaces! }
        return model.workspaces!.filter { workspace in
            [workspace.name, workspace.templateName, workspace.templateDisplayName].contains {
                $0.range(of: term, options: .caseInsensitive) != nil
            }
        }
    }

    var body: some View {
        List {
            if shown.isEmpty { Text(L10n.string("schedule.default.noMatch")) }
            ForEach(shown) { workspace in
                let excluded = model.form!.excludedWorkspaceIDs.contains(workspace.id)
                Button(action: {
                    model.edit { form in
                        if excluded { form.excludedWorkspaceIDs.removeAll { $0 == workspace.id } }
                        else { form.excludedWorkspaceIDs.append(workspace.id) }
                    }
                }) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(workspace.name)
                            Text("\(templateDisplayName(workspace)) · \(DefaultScheduleText.rowLabel(workspace))")
                                .coderTextStyle(.caption).foregroundStyle(CoderColor.contentSecondary)
                        }
                        Spacer()
                        if excluded { Image(systemName: "checkmark").foregroundStyle(CoderColor.contentLink) }
                    }
                }
                .accessibilityAddTraits(excluded ? .isSelected : [])
            }
        }
        .searchable(text: $query, prompt: L10n.string("schedule.default.search"))
        .navigationTitle(L10n.string("schedule.default.exclude")).navigationBarTitleDisplayMode(.inline)
    }
}
