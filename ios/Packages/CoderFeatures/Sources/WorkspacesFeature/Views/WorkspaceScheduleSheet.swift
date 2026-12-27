import CoderAPI
import CoderModels
import DesignKit
import Foundation
import SwiftUI

struct WorkspaceScheduleSheet: View {
    @Bindable var model: WorkspaceScheduleModel
    let canEdit: Bool
    let onSaved: (WorkspaceScheduleModel.Saved) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var isEditingHours: Bool

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    static func date(from time: ClockTime) -> Date { calendar.date(from: DateComponents(hour: time.hour, minute: time.minute))! }

    static func clockTime(from date: Date) -> ClockTime {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return ClockTime(hour: components.hour!, minute: components.minute!)
    }

    static func zones(matching query: String) -> [String] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "_")
        return term.isEmpty ? WorkspaceScheduleModel.timeZones : WorkspaceScheduleModel.timeZones.filter { $0.range(of: term, options: .caseInsensitive) != nil }
    }

    private static func duration(_ ms: Int64) -> String { Duration.milliseconds(ms).formatted(.units(allowed: [.days, .hours, .minutes], width: .wide)) }

    private static func problemText(_ problem: ScheduleProblem) -> String {
        switch problem {
        case .time: L10n.string("schedule.form.needTime")
        case .days: L10n.string("schedule.form.needDay")
        case .hours: L10n.string("schedule.form.needHours")
        case .tooManyHours: L10n.string("schedule.form.tooManyHours")
        }
    }

    private var autostartEnabled: Bool { canEdit && !model.isSaving && model.template?.allowUserAutostart == true }

    private var autostopEnabled: Bool { canEdit && !model.isSaving && model.template?.allowUserAutostop == true }

    var body: some View {
        NavigationStack {
            List {
                if model.isPrebuild { Section { Text(L10n.string("schedule.form.prebuild")) } }
                else if model.template == nil {
                    Section {
                        if let error = model.loadError { WorkspaceLoadErrorView(error: error) { Task { await model.load() } } }
                        else { ProgressView().frame(maxWidth: .infinity) }
                    }
                } else {
                    if !canEdit { Section { Text(L10n.string("schedule.form.noPermission")) } }
                    if let error = model.saveError {
                        let content = ErrorAlertContent(error, fallback: L10n.string("schedule.form.failed"))
                        Section {
                            VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                                Text(verbatim: content.message).foregroundStyle(CoderColor.destructive)
                                if let detail = content.detail { Text(verbatim: detail).foregroundStyle(CoderColor.contentSecondary) }
                            }
                        }
                    }
                    autostartSection
                    autostopSection
                }
            }
            .navigationTitle(L10n.string("schedule.form.title"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { ScheduleTimeZonePicker(model: model, zone: $0) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() }.disabled(model.isSaving) }
                if canEdit, let template = model.template, template.allowUserAutostart == true || template.allowUserAutostop == true {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(action: { Task { if let saved = await model.save() { onSaved(saved) } } }) {
                            if model.isSaving { ProgressView() } else { Text(L10n.string("schedule.form.save")) }
                        }
                        .disabled(!model.canSave)
                    }
                }
            }
            .task { if model.template == nil && !model.isPrebuild { await model.load() } }
            .onChange(of: model.startProblem) { _, problem in if let problem { AccessibilityNotification.Announcement(Self.problemText(problem)).post() } }
            .onChange(of: model.stopProblem) { _, problem in if let problem { AccessibilityNotification.Announcement(Self.problemText(problem)).post() } }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(model.isSaving)
    }

    private var autostartSection: some View {
        Section {
            Toggle(isOn: Binding(get: { model.autostart.isOn }, set: { model.setAutostart(on: $0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string("schedule.form.autostart.enable"))
                    if model.template?.allowUserAutostart != true {
                        Text(L10n.string("schedule.form.autostart.blocked")).coderTextStyle(.caption).foregroundStyle(CoderColor.contentSecondary)
                    }
                }
            }
            .toggleStyle(.coderSwitch)
            if model.autostart.isOn {
                if let time = model.autostart.time {
                    DatePicker(L10n.string("schedule.form.time"), selection: Binding(
                        get: { Self.date(from: time) }, set: { model.autostart.time = Self.clockTime(from: $0) }
                    ), displayedComponents: .hourAndMinute)
                    .environment(\.timeZone, Self.calendar.timeZone).environment(\.calendar, Self.calendar)
                } else {
                    Button(action: { model.autostart.time = ClockTime(hour: 9, minute: 30) }) {
                        LabeledContent(L10n.string("schedule.form.time")) {
                            Text(L10n.string("schedule.form.notSet")).foregroundStyle(CoderColor.contentPrimary)
                        }
                    }
                }
                NavigationLink(value: model.autostart.timeZone) {
                    LabeledContent(L10n.string("schedule.form.zone")) {
                        Text(model.autostart.timeZone).foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                days
            }
        } header: { Text(L10n.string("schedule.form.autostart")) } footer: {
            if let problem = model.startProblem { Text(verbatim: Self.problemText(problem)).foregroundStyle(CoderColor.destructive) }
            else { Text(L10n.string("schedule.form.autostart.detail")) }
        }
        .disabled(!autostartEnabled)
    }

    private var days: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return VStack(alignment: .leading, spacing: 4) {
            Text(L10n.string("schedule.form.days")).coderTextStyle(.caption)
            layout {
                ForEach(Weekday.allCases, id: \.self) { day in
                    let picked = model.autostart.days.contains(day)
                    let allowed = model.template?.autostartDays.contains(day) == true
                    Button(action: {
                        var days = model.autostart.days
                        if picked { days.remove(day) } else { days.insert(day) }
                        model.autostart.days = days
                    }) {
                        Text(dynamicTypeSize.isAccessibilitySize ? Calendar.current.weekdaySymbols[day.cronNumber] : Calendar.current.shortWeekdaySymbols[day.cronNumber])
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(picked ? CoderColor.contentPrimary : CoderColor.contentSecondary).frame(maxWidth: .infinity, minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: 8).fill(picked ? CoderColor.surfaceTertiary : CoderColor.surfaceSecondary))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(picked ? CoderColor.contentLink : .clear))
                    }
                    .buttonStyle(.plain).disabled(!autostartEnabled || !allowed).opacity(allowed ? 1 : 0.4)
                    .accessibilityLabel(Calendar.current.weekdaySymbols[day.cronNumber]).accessibilityAddTraits(picked ? .isSelected : [])
                }
            }
        }
    }

    private var autostopSection: some View {
        Section {
            Toggle(isOn: Binding(get: { model.autostop.isOn }, set: { model.setAutostop(on: $0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string("schedule.form.autostop.enable"))
                    if model.template?.allowUserAutostop != true {
                        Text(L10n.string("schedule.form.autostop.blocked")).coderTextStyle(.caption).foregroundStyle(CoderColor.contentSecondary)
                    }
                }
            }
            .toggleStyle(.coderSwitch)
            if model.autostop.isOn {
                LabeledContent(L10n.string("schedule.form.hours")) {
                    TextField("", text: $model.autostop.hours).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    .frame(maxWidth: 72)
                    .focused($isEditingHours)
                }
                .contentShape(Rectangle())
                .onTapGesture { isEditingHours = true }
                if model.stopProblem == nil, let ttl = model.autostop.ttl {
                    Text(L10n.format("schedule.form.stopAfter", Self.duration(ttl))).coderTextStyle(.caption).foregroundStyle(CoderColor.contentSecondary)
                }
            } else { Text(L10n.string("schedule.form.neverStops")) }
        } header: { Text(L10n.string("schedule.form.autostop")) } footer: {
            if let problem = model.stopProblem { Text(verbatim: Self.problemText(problem)).foregroundStyle(CoderColor.destructive) }
            else if let bump = model.template?.activityBumpMs, bump >= 60_000 {
                Text(verbatim: L10n.string("schedule.form.autostop.detail") + " " + L10n.format("schedule.form.autostop.bump", Self.duration(bump)))
            } else { Text(L10n.string("schedule.form.autostop.detail")) }
        }
        .disabled(!autostopEnabled)
    }
}

private struct ScheduleTimeZonePicker: View {
    let model: WorkspaceScheduleModel
    let zone: String
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss
    private var shown: [String] { WorkspaceScheduleSheet.zones(matching: query) }
    var body: some View {
        List {
            if shown.isEmpty { Text(L10n.string("schedule.form.zoneNone")) }
            ForEach(shown, id: \.self) { zone in
                Button(action: {
                    model.autostart.timeZone = zone
                    dismiss()
                }) {
                    HStack {
                        Text(zone).foregroundStyle(CoderColor.contentPrimary)
                        Spacer()
                        if zone == self.zone { Image(systemName: "checkmark").foregroundStyle(CoderColor.contentLink) }
                    }
                }
                .accessibilityAddTraits(zone == self.zone ? .isSelected : [])
            }
        }
        .searchable(text: $query, prompt: L10n.string("schedule.form.zoneSearch"))
        .navigationTitle(L10n.string("schedule.form.zone"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
