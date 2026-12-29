import Foundation

public struct AutomationScheduleEntry: Codable, Hashable, Sendable {
    public var isCustom: Bool
    public var days: Set<Weekday>
    public var time: ClockTime
    public var text: String

    public init(isCustom: Bool, days: Set<Weekday>, time: ClockTime, text: String) {
        self.isCustom = isCustom
        self.days = days
        self.time = time
        self.text = text
    }

    public init(cron: String?) {
        if let cron, let schedule = AutomationSchedule(cron: cron), case .days(let days, let time) = schedule {
            self.init(isCustom: false, days: days, time: time, text: "")
            return
        }
        self.init(isCustom: true, days: [], time: ClockTime(hour: 0, minute: 0), text: cron ?? "")
    }

    public var cron: String {
        if isCustom { return normalizedCron(text) }
        return "\(time.minute) \(time.hour) * * \(AutostartForm.dayField(days))"
    }
}

public struct AutomationForm: Codable, Hashable, Sendable {
    public enum Mode: String, Codable, Sendable {
        case newChat = "new_chat"
        case existingChat = "existing_chat"
    }

    public var organizationID: String
    public var name: String
    public var prompt: String
    public var schedule: AutomationScheduleEntry
    public var timeZone: String
    public var mode: Mode
    public var modelID: String?
    public var projectID: String?
    public var chatID: String?
    public var chatTitle: String?
    public var isTargetKnown: Bool

    public init(
        organizationID: String, name: String = "", prompt: String = "",
        schedule: AutomationScheduleEntry = AutomationScheduleEntry(cron: nil), timeZone: String = "",
        mode: Mode = .newChat, modelID: String? = nil, projectID: String? = nil,
        chatID: String? = nil, chatTitle: String? = nil, isTargetKnown: Bool = true
    ) {
        self.organizationID = organizationID
        self.name = name
        self.prompt = prompt
        self.schedule = schedule
        self.timeZone = timeZone
        self.mode = mode
        self.modelID = modelID
        self.projectID = projectID
        self.chatID = chatID
        self.chatTitle = chatTitle
        self.isTargetKnown = isTargetKnown
    }

    public static func new(organizationID: String, timeZone: String) -> AutomationForm {
        AutomationForm(
            organizationID: organizationID,
            schedule: AutomationScheduleEntry(
                isCustom: false, days: Weekday.workweek, time: ClockTime(hour: 9, minute: 0), text: ""
            ),
            timeZone: timeZone
        )
    }

    public init(_ automation: Automation) {
        self.init(
            organizationID: automation.organizationID, name: automation.name, prompt: automation.prompt,
            schedule: AutomationScheduleEntry(cron: automation.cron), timeZone: automation.timeZone ?? ""
        )
        switch automation.target {
        case .newChat(let model, let project):
            modelID = model
            projectID = project
        case .existingChat(let id, let title, _, let isReadable):
            mode = .existingChat
            chatID = id
            chatTitle = isReadable ? title : nil
        case .unknown:
            isTargetKnown = false
        }
    }

    public mutating func setOrganization(_ id: String) {
        guard id != organizationID else { return }
        organizationID = id
        modelID = nil
        projectID = nil
        chatID = nil
        chatTitle = nil
    }

    public func hasSameValues(as other: AutomationForm) -> Bool {
        var current = self
        var previous = other
        current.chatTitle = nil
        previous.chatTitle = nil
        return current == previous
    }

    public func problems(kind: AutomationKind) -> [AutomationField: AutomationFormProblem] {
        var result: [AutomationField: AutomationFormProblem] = [:]
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty {
            result[.name] = .nameMissing
        } else if trimmedName.unicodeScalars.count > 128 {
            result[.name] = .nameLong
        } else if name.contains("\0") {
            result[.name] = .zeroCharacter
        }
        if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result[.prompt] = .promptMissing
        } else if prompt.contains("\0") {
            result[.prompt] = .zeroCharacter
        } else if prompt.utf8.count > 131_072 {
            result[.prompt] = .promptLong
        }
        guard kind == .schedule else { return result }
        if organizationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result[.organization] = .organizationMissing
        }
        if schedule.isCustom {
            if schedule.cron.split(whereSeparator: \.isWhitespace).count != 5 { result[.schedule] = .fiveFields }
        } else if schedule.days.isEmpty {
            result[.schedule] = .daysMissing
        }
        if timeZone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result[.timeZone] = .zoneMissing }
        guard isTargetKnown else { return result }
        switch mode {
        case .newChat:
            if modelID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false { result[.model] = .modelMissing }
        case .existingChat:
            if chatID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false { result[.chat] = .chatMissing }
        }
        return result
    }

    private var targetBody: [String: JSONValue] {
        guard isTargetKnown else { return [:] }
        var body: [String: JSONValue] = ["target_mode": .string(mode.rawValue)]
        switch mode {
        case .newChat:
            body["new_chat_model_config_id"] = modelID.map(JSONValue.string) ?? .null
            body["project_id"] = projectID.map(JSONValue.string) ?? .null
        case .existingChat:
            body["target_chat_id"] = chatID.map(JSONValue.string) ?? .null
        }
        return body
    }

    public func createBody() -> [String: JSONValue] {
        var body: [String: JSONValue] = [
            "name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines)), "prompt": .string(prompt),
            "schedule_cron": .string(schedule.cron), "schedule_time_zone": .string(timeZone),
        ]
        body.merge(targetBody) { _, new in new }
        return body
    }

    public func changes(from original: AutomationForm, kind: AutomationKind) -> [String: JSONValue] {
        var body: [String: JSONValue] = [:]
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName != original.name.trimmingCharacters(in: .whitespacesAndNewlines) { body["name"] = .string(trimmedName) }
        if prompt != original.prompt { body["prompt"] = .string(prompt) }
        guard kind == .schedule else { return body }
        if schedule.cron != original.schedule.cron { body["schedule_cron"] = .string(schedule.cron) }
        if timeZone != original.timeZone { body["schedule_time_zone"] = .string(timeZone) }
        if isTargetKnown && original.isTargetKnown {
            let targetChanged: Bool
            switch mode {
            case .newChat:
                targetChanged = mode != original.mode || modelID != original.modelID || projectID != original.projectID
            case .existingChat:
                targetChanged = mode != original.mode || chatID != original.chatID
            }
            if targetChanged { body.merge(targetBody) { _, new in new } }
        }
        return body
    }

    public static func missingSettings(sent: [String: JSONValue], answer: Automation) -> Set<AutomationField> {
        var answerModel: String?
        var answerProject: String?
        var answerChat: String?
        switch answer.target {
        case .newChat(let model, let project):
            answerModel = model
            answerProject = project
        case .existingChat(let id, _, _, _):
            answerChat = id
        case .unknown:
            break
        }
        var missing: Set<AutomationField> = []
        for (key, value) in sent {
            let sentValue = value.stringValue ?? ""
            switch key {
            case AutomationField.name.rawValue:
                if sentValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    != answer.name.trimmingCharacters(in: .whitespacesAndNewlines) { missing.insert(.name) }
            case AutomationField.prompt.rawValue:
                if sentValue != answer.prompt { missing.insert(.prompt) }
            case AutomationField.schedule.rawValue:
                if normalizedCron(sentValue) != normalizedCron(answer.cron) { missing.insert(.schedule) }
            case AutomationField.timeZone.rawValue:
                if sentValue != (answer.timeZone ?? "") { missing.insert(.timeZone) }
            case AutomationField.model.rawValue:
                if sentValue != (answerModel ?? "") { missing.insert(.model) }
            case AutomationField.project.rawValue:
                if sentValue != (answerProject ?? "") { missing.insert(.project) }
            case AutomationField.chat.rawValue:
                if sentValue != (answerChat ?? "") { missing.insert(.chat) }
            default:
                break
            }
        }
        return missing
    }
}

public enum AutomationField: String, CaseIterable, Hashable, Sendable {
    case organization = "organization_id"
    case name = "name"
    case prompt = "prompt"
    case schedule = "schedule_cron"
    case timeZone = "schedule_time_zone"
    case model = "new_chat_model_config_id"
    case project = "project_id"
    case chat = "target_chat_id"
}

public enum AutomationFormProblem: Hashable, Sendable {
    case nameMissing, nameLong, promptMissing, promptLong, zeroCharacter
    case daysMissing, fiveFields, zoneMissing, modelMissing, chatMissing, organizationMissing
}

private func normalizedCron(_ value: String?) -> String {
    (value ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
}
