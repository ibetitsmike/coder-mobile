import CoderModels
import DesignKit
import Foundation
import SwiftUI

public struct AutomationFormView: View {
    @Bindable var editor: AutomationEditor
    @Bindable var choices: AutomationChoices
    let automation: Automation?
    let isOffline: Bool
    let onClose: () -> Void
    @State private var showsDiscard = false
    @State private var showsAgain = false
    @State private var showsProblems = false
    @FocusState private var isTyping: Bool
    @ScaledMetric(relativeTo: .caption) private var daySize: CGFloat = 30
    private let texts = AutomationTexts()
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .current
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()
    private static let fieldOrder: [AutomationField] = [
        .name, .prompt, .organization, .schedule, .timeZone, .model, .project, .chat
    ]
    private static let timeZones = Array(Set(TimeZone.knownTimeZoneIdentifiers + ["UTC"])).sorted()

    public init(
        editor: AutomationEditor, choices: AutomationChoices, automation: Automation?,
        isOffline: Bool, onClose: @escaping () -> Void
    ) {
        self.editor = editor
        self.choices = choices
        self.automation = automation
        self.isOffline = isOffline
        self.onClose = onClose
    }

    public var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    topRows
                    if editor.isCreating {
                        switch choices.organizations {
                        case .loading:
                            ProgressView().frame(maxWidth: .infinity).surfaceListRow()
                        case .failed:
                            AutomationFailureRow(text: L10n.string("form.loadFailed")) {
                                Task { await choices.loadOrganizations() }
                            }
                        case .loaded(let organizations):
                            if organizations.isEmpty {
                                Text(L10n.string("form.noPermission")).surfaceListRow()
                            } else { fields() }
                        }
                    } else { fields() }
                }
                .listStyle(.insetGrouped)
                .scrollDismissesKeyboard(.interactively)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 0)
                .background(CoderColor.surfacePrimary.ignoresSafeArea())
                .disabled(editor.isSaving)
                .navigationTitle(L10n.string(editor.isCreating ? "form.new" : "form.edit"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L10n.string("action.cancel"), role: .cancel) { cancel() }
                            .disabled(editor.isSaving)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if editor.isSaving { ProgressView() } else {
                            Button { submit(proxy) } label: {
                                Text(L10n.string(editor.isCreating ? "form.create" : "form.save"))
                                    .font(.headline.weight(.bold))
                            }
                            .disabled(!canSave)
                        }
                    }
                }
                .task(id: isOffline) {
                    if editor.isCreating { await choices.loadOrganizations() }
                }
                .task(id: "\(editor.form.organizationID):\(isOffline)") {
                    if editor.kind == .schedule, editor.form.isTargetKnown {
                        await choices.loadTarget(organizationID: editor.form.organizationID)
                    }
                }
                .onChange(of: choices.organizations.items?.map(\.id), initial: true) { _, _ in
                    ensureOrganization()
                }
                .onChange(of: editor.result) { _, result in
                    if case .some(.saved) = result { onClose(); return }
                    if let text = texts.saveResult(
                        result, isCreating: editor.isCreating, name: editor.form.name
                    ) {
                        AccessibilityNotification.Announcement(text).post()
                        withAnimation { proxy.scrollTo("result", anchor: .top) }
                    }
                }
                .onChange(of: editor.isSaving) { _, isSaving in
                    guard !isSaving, editor.result == nil,
                          let field = Self.fieldOrder.first(where: { editor.fieldErrors[$0] != nil })
                    else { return }
                    withAnimation { proxy.scrollTo(field, anchor: .center) }
                }
            }
        }
        .interactiveDismissDisabled(editor.isChanged || editor.isSaving)
        .confirmationDialog(
            L10n.string("form.discard.title"), isPresented: $showsDiscard, titleVisibility: .visible
        ) {
            Button(L10n.string("form.discard"), role: .destructive, action: onClose)
            Button(L10n.string("form.keep"), role: .cancel) {}
        }
        .alert(L10n.format("form.again", editor.form.name), isPresented: $showsAgain) {
            Button(L10n.string("action.cancel"), role: .cancel) {}
            Button(L10n.string(editor.isCreating ? "form.create" : "form.save")) { editor.save() }
        } message: { Text(L10n.string("form.again.message")) }
    }

    private var canSave: Bool {
        !isOffline && editor.isChanged && !editor.isSaving
            && (!editor.isCreating || choices.organizations.items?.isEmpty == false)
    }
    private var resultText: String? {
        texts.saveResult(editor.result, isCreating: editor.isCreating, name: editor.form.name)
    }
    private var resultColor: Color {
        switch editor.result {
        case .some(.notYet), .some(.mayExist), .some(.lost): return CoderColor.warning
        default: return CoderColor.destructive
        }
    }

    @ViewBuilder private var topRows: some View {
        if editor.isCreating { captionRow("form.new.detail") }
        if isOffline { captionRow("list.offline") }
        if let resultText {
            Text(verbatim: resultText).coderTextStyle(.caption)
                .foregroundStyle(resultColor).surfaceListRow().id("result")
        }
    }
    private func captionRow(_ key: String) -> some View {
        Text(L10n.string(key)).coderTextStyle(.caption)
            .foregroundStyle(CoderColor.contentSecondary)
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
    private func cancel() {
        if editor.isChanged || editor.isUnsure { showsDiscard = true } else { onClose() }
    }
    private func submit(_ proxy: ScrollViewProxy) {
        isTyping = false
        let problems = editor.problems
        guard problems.isEmpty else {
            showsProblems = true
            if let field = Self.fieldOrder.first(where: { problems[$0] != nil }) {
                withAnimation { proxy.scrollTo(field, anchor: .center) }
            }
            return
        }
        if editor.isUnsure { showsAgain = true } else { editor.save() }
    }
    private func ensureOrganization() {
        guard editor.isCreating, case .loaded(let organizations) = choices.organizations,
              !organizations.contains(where: { $0.id == editor.form.organizationID }),
              let first = organizations.first else { return }
        editor.pickOrganization(first.id)
    }

    @ViewBuilder private func fields() -> some View {
        Section {
            TextField(
                L10n.string("form.name"),
                text: Binding(get: { editor.form.name }, set: { editor.form.name = $0 }),
                prompt: Text(L10n.string("form.name.placeholder"))
            ).focused($isTyping).surfaceListRow()
            fieldError(.name)
        } header: {
            SectionLabel(L10n.string("form.name"))
        }
        .id(AutomationField.name)
        Section {
            TextField(
                L10n.string("form.prompt"),
                text: Binding(get: { editor.form.prompt }, set: { editor.form.prompt = $0 }),
                prompt: Text(L10n.string("form.prompt.placeholder")), axis: .vertical
            ).lineLimit(5...12).focused($isTyping).surfaceListRow()
            fieldError(.prompt)
        } header: {
            SectionLabel(L10n.string("form.prompt"))
        }
        .id(AutomationField.prompt)
        if editor.isCreating, case .loaded(let organizations) = choices.organizations,
           organizations.count > 1 {
            choiceRow(
                .organization, "form.organization",
                value: organizations.first { $0.id == editor.form.organizationID }.map(AutomationFeed.label)
            ) { organizationList(organizations) }
            fieldError(.organization)
        }
        if editor.kind == .schedule {
            scheduleSection
            if editor.form.isTargetKnown {
                targetSection
            } else { lockedRows }
        } else if editor.kind == .event { lockedRows }
    }

    private var scheduleSection: some View {
        Section {
            Picker(
                selection: Binding(
                    get: { editor.form.schedule.isCustom }, set: { setScheduleCustom($0) }
                )
            ) {
                Text(L10n.string("form.days")).tag(false)
                Text(L10n.string("form.custom")).tag(true)
            } label: { Text(L10n.string("form.schedule")) }
            .pickerStyle(.segmented).surfaceListRow()
            if editor.form.schedule.isCustom {
                TextField(
                    L10n.string("form.expression"),
                    text: Binding(
                        get: { editor.form.schedule.text }, set: { editor.form.schedule.text = $0 }
                    ),
                    prompt: Text(verbatim: "0 9 * * 1-5")
                )
                .coderTextStyle(.code).autocorrectionDisabled().focused($isTyping).surfaceListRow()
            } else {
                FlowRow(spacing: CoderMetrics.space4) {
                    ForEach(Weekday.allCases, id: \.self) { dayToggle($0) }
                }.surfaceListRow()
                DatePicker(
                    selection: Binding(
                        get: { Self.date(from: editor.form.schedule.time) },
                        set: { editor.form.schedule.time = Self.clockTime(from: $0) }
                    ), displayedComponents: .hourAndMinute,
                    label: {
                        Text(L10n.string("form.time")).coderTextStyle(.callout)
                    }
                )
                .environment(\.timeZone, Self.calendar.timeZone)
                .environment(\.calendar, Self.calendar).surfaceListRow()
            }
            fieldError(.schedule)
            choiceRow(
                .timeZone, "form.timeZone",
                value: editor.form.timeZone.isEmpty
                    ? L10n.string("form.chooseZone") : editor.form.timeZone
            ) { timeZoneList }
            fieldError(.timeZone)
        } header: {
            SectionLabel(L10n.string("form.schedule"))
        } footer: {
            if editor.form.schedule.isCustom {
                Text(L10n.string("form.expression.help")).coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .id(AutomationField.schedule)
    }
    private func setScheduleCustom(_ custom: Bool) {
        let old = editor.form.schedule
        if custom {
            editor.form.schedule = AutomationScheduleEntry(
                isCustom: true, days: old.days, time: old.time, text: old.cron
            )
            return
        }
        var entry = AutomationScheduleEntry(cron: old.text)
        if entry.isCustom {
            entry.isCustom = false
            entry.days = old.days
            entry.time = old.time
        }
        editor.form.schedule = entry
    }
    private func dayToggle(_ day: Weekday) -> some View {
        let selected = editor.form.schedule.days.contains(day)
        return Toggle(isOn: Binding(get: { selected }, set: { on in
            var days = editor.form.schedule.days
            if on { days.insert(day) } else { days.remove(day) }
            editor.form.schedule.days = days
        })) {
            Text(verbatim: Self.calendar.shortStandaloneWeekdaySymbols[day.cronNumber])
        }
        .toggleStyle(.button).buttonStyle(.plain)
        .foregroundStyle(selected ? CoderColor.contentInvert : CoderColor.contentPrimary)
        .frame(minWidth: daySize, minHeight: daySize).padding(4)
        .background(selected ? CoderColor.surfaceInvertPrimary : CoderColor.surfaceTertiary, in: Circle())
        .accessibilityLabel(Self.calendar.standaloneWeekdaySymbols[day.cronNumber])
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private static func date(from time: ClockTime) -> Date {
        calendar.date(from: DateComponents(hour: time.hour, minute: time.minute))!
    }
    private static func clockTime(from date: Date) -> ClockTime {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return ClockTime(hour: components.hour!, minute: components.minute!)
    }

    private var targetSection: some View {
        Section {
            Picker(
                selection: Binding(get: { editor.form.mode }, set: { editor.form.mode = $0 })
            ) {
                Text(L10n.string("form.newChat")).tag(AutomationForm.Mode.newChat)
                Text(L10n.string("form.existingChat")).tag(AutomationForm.Mode.existingChat)
            } label: { Text(L10n.string("form.target")) }
            .pickerStyle(.segmented).surfaceListRow()
            switch editor.form.mode {
            case .newChat:
                choiceRow(
                    .model, "page.model", value: modelTitle(choices.models.items),
                    failed: modelsFailed
                ) { modelList }
                fieldError(.model)
                choiceRow(
                    .project, "page.project", value: projectTitle(choices.projects.items),
                    failed: projectsFailed
                ) { projectList }
                fieldError(.project)
            case .existingChat:
                choiceRow(.chat, "form.chat", value: chatTitle()) { chatList }
                fieldError(.chat)
            }
        } header: {
            SectionLabel(L10n.string("form.target"))
        }
    }
    private var modelsFailed: Bool {
        if case .failed = choices.models { return true }
        return false
    }
    private var projectsFailed: Bool {
        if case .failed = choices.projects { return true }
        return false
    }
    private var modelList: some View {
        choiceList(
            "page.model", items: choices.models.items, selectedID: editor.form.modelID,
            id: \.id, titleFor: \.displayName, onSelect: { editor.form.modelID = $0 }
        )
    }
    private func modelTitle(_ items: [ModelSelectorOption]?) -> String? {
        guard let items else { return nil }
        guard let id = editor.form.modelID else { return L10n.string("form.chooseModel") }
        return items.first { $0.id == id }?.displayName ?? L10n.string("page.notAvailable")
    }
    private var projectList: some View {
        choiceList(
            "page.project", items: choices.projects.items, selectedID: editor.form.projectID,
            noneTitle: L10n.string("page.none"), id: \.id, titleFor: \.name,
            onSelect: { editor.form.projectID = $0 }
        )
    }
    private func projectTitle(_ items: [ChatProject]?) -> String? {
        guard let items else { return nil }
        guard let id = editor.form.projectID else { return L10n.string("page.none") }
        return items.first { $0.id == id }?.name ?? L10n.string("page.notAvailable")
    }
    private var chatList: some View {
        AutomationChatList(
            choices: choices, organizationID: editor.form.organizationID,
            selectedID: editor.form.chatID,
            onSelect: { id, title in
                editor.form.chatID = id
                editor.form.chatTitle = title
            }
        )
    }
    private func chatTitle() -> String {
        if let title = editor.form.chatTitle {
            return title.isEmpty ? L10n.string("form.untitledChat") : title
        }
        guard editor.form.chatID != nil else { return L10n.string("form.chooseChat") }
        return L10n.string("page.notAvailable")
    }
    private var timeZoneList: some View {
        choiceList(
            "form.timeZone", items: Self.timeZones,
            selectedID: editor.form.timeZone.isEmpty ? nil : editor.form.timeZone,
            id: { $0 }, titleFor: { $0 },
            onSelect: { zone in if let zone { editor.form.timeZone = zone } }
        )
    }
    private func organizationList(_ organizations: [Organization]) -> some View {
        choiceList(
            "form.organization", items: organizations, selectedID: editor.form.organizationID,
            id: \.id, titleFor: AutomationFeed.label,
            onSelect: { id in if let id { editor.form.setOrganization(id) } }
        )
    }
    private func choiceList<Item>(
        _ key: String, items: [Item]?, selectedID: String?, noneTitle: String? = nil,
        id: (Item) -> String, titleFor: (Item) -> String,
        onSelect: @escaping (String?) -> Void
    ) -> some View {
        AutomationChoiceList(
            title: L10n.string(key),
            items: (items ?? []).map { AutomationChoiceItem(id: id($0), title: titleFor($0)) },
            selectedID: selectedID, noneTitle: noneTitle,
            prompt: L10n.string("form.search"), onSelect: onSelect
        )
    }
    @ViewBuilder private func choiceRow(
        _ field: AutomationField, _ key: String, value: String?, failed: Bool = false,
        destination: @escaping () -> some View
    ) -> some View {
        if failed {
            AutomationFailureRow(text: L10n.string("form.loadFailed")) {
                Task { await choices.loadTarget(organizationID: editor.form.organizationID) }
            }
            .id(field)
        } else {
            NavigationLink { destination() } label: { labeledRow(key, value) }
                .surfaceListRow()
                .id(field)
        }
    }

    @ViewBuilder private var lockedRows: some View {
        if editor.kind == .event {
            labeledRow("page.event", automation?.eventName ?? "").surfaceListRow()
            lockedCaption("form.eventLocked")
        } else {
            labeledRow("form.target", L10n.string("page.unknownTarget")).surfaceListRow()
            lockedCaption("form.targetLocked")
        }
    }
    private func lockedCaption(_ key: String) -> some View {
        Text(L10n.string(key)).coderTextStyle(.caption)
            .foregroundStyle(CoderColor.contentSecondary)
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
    private func labeledRow(_ key: String, _ value: String?) -> some View {
        LabeledContent {
            if let value {
                Text(verbatim: value).coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
            } else { ProgressView() }
        } label: {
            Text(L10n.string(key)).coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentPrimary)
        }
    }
    @ViewBuilder private func fieldError(_ field: AutomationField) -> some View {
        if let error = editor.fieldErrors[field] { errorText(error) }
        else if showsProblems, let problem = editor.problems[field] {
            errorText(texts.problem(problem))
        }
    }
    private func errorText(_ text: String) -> some View {
        Text(verbatim: text).coderTextStyle(.caption).foregroundStyle(CoderColor.destructive)
            .surfaceListRow()
    }
}
