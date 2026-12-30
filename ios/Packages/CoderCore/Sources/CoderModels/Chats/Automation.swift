import Foundation

public enum AutomationKind: WireEnum {
    case schedule
    case event
    case unknown(String)

    public static let knownCases: [AutomationKind] = [.schedule, .event]

    public var rawValue: String {
        switch self {
        case .schedule: "schedule"
        case .event: "mcp_event"
        case .unknown(let value): value
        }
    }
}

public enum AutomationOutcome: WireEnum {
    case accepted
    case skipped
    case refused
    case unknown(String)

    public static let knownCases: [AutomationOutcome] = [.accepted, .skipped, .refused]

    public var rawValue: String {
        switch self {
        case .accepted: "accepted"
        case .skipped: "skipped"
        case .refused: "refused"
        case .unknown(let value): value
        }
    }
}

public struct AutomationRun: Decodable, Hashable, Sendable {
    public let at: Timestamp?
    public let outcome: AutomationOutcome
    public let reason: String?
    public let chatID: String?

    enum CodingKeys: String, CodingKey {
        case at, outcome, reason
        case chatID = "chat_id"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = tolerantDecode(Timestamp.self, forKey: .at, from: c)
        outcome = tolerantDecode(AutomationOutcome.self, forKey: .outcome, from: c) ?? .unknown("")
        let reason = tolerantDecode(String.self, forKey: .reason, from: c)
        self.reason = reason?.isEmpty == false ? reason : nil
        chatID = tolerantDecode(String.self, forKey: .chatID, from: c)
    }
}

public enum AutomationTarget: Hashable, Sendable {
    case newChat(modelID: String?, projectID: String?)
    case existingChat(id: String?, title: String, isArchived: Bool, isReadable: Bool)
    case unknown
}

public struct Automation: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let organizationID: String
    public let ownerID: String
    public let ownerName: String?
    public let ownerUsername: String?
    public let name: String
    public let prompt: String
    public let kind: AutomationKind
    public let isEnabled: Bool
    public let target: AutomationTarget
    public let cron: String?
    public let timeZone: String?
    public let eventName: String?
    public let eventEnded: Bool
    public let nextRun: Timestamp?
    public let nextRuns: [Timestamp]
    public let lastRun: AutomationRun?

    enum CodingKeys: String, CodingKey {
        case id
        case organizationID = "organization_id"
        case ownerID = "owner_id"
        case owner, name, prompt, kind, event
        case isEnabled = "enabled"
        case targetMode = "target_mode"
        case newChatModelConfigID = "new_chat_model_config_id"
        case projectID = "project_id"
        case targetChatID = "target_chat_id"
        case targetChat = "target_chat"
        case cron = "schedule_cron"
        case timeZone = "schedule_time_zone"
        case nextRun = "schedule_next_run_at"
        case nextRuns = "next_run_times"
        case lastRun = "last_run"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)

        func requiredID(_ key: CodingKeys) throws -> String {
            guard let value = tolerantDecode(String.self, forKey: key, from: c), UUID(uuidString: value) != nil else {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: c.codingPath + [key],
                    debugDescription: "Expected a UUID for \(key.stringValue)"
                ))
            }
            return value
        }

        let id = try requiredID(.id)
        let organizationID = try requiredID(.organizationID)
        let ownerID = try requiredID(.ownerID)
        let owner = tolerantDecode(AutomationOwner.self, forKey: .owner, from: c)
        let ownerUsername = owner?.username
        let ownerName: String?
        if let name = owner?.name, !name.isEmpty {
            ownerName = name
        } else if let username = owner?.username, !username.isEmpty {
            ownerName = username
        } else {
            ownerName = nil
        }
        let targetMode = tolerantDecode(String.self, forKey: .targetMode, from: c)
        let target: AutomationTarget
        switch targetMode {
        case "new_chat":
            target = .newChat(
                modelID: tolerantDecode(String.self, forKey: .newChatModelConfigID, from: c),
                projectID: tolerantDecode(String.self, forKey: .projectID, from: c)
            )
        case "existing_chat":
            let chat = tolerantDecode(AutomationTargetChat.self, forKey: .targetChat, from: c)
            target = .existingChat(
                id: tolerantDecode(String.self, forKey: .targetChatID, from: c),
                title: chat?.title ?? "",
                isArchived: chat?.isArchived ?? false,
                isReadable: chat != nil
            )
        default:
            target = .unknown
        }
        let event = tolerantDecode(AutomationEvent.self, forKey: .event, from: c)
        let nextRuns = tolerantDecode([Lossy<Timestamp>].self, forKey: .nextRuns, from: c)?
            .compactMap { $0.value } ?? []

        self.id = id
        self.organizationID = organizationID
        self.ownerID = ownerID
        self.ownerName = ownerName
        self.ownerUsername = ownerUsername?.isEmpty == false ? ownerUsername : nil
        name = tolerantDecode(String.self, forKey: .name, from: c) ?? ""
        prompt = tolerantDecode(String.self, forKey: .prompt, from: c) ?? ""
        kind = tolerantDecode(AutomationKind.self, forKey: .kind, from: c) ?? .unknown("")
        isEnabled = tolerantDecode(Bool.self, forKey: .isEnabled, from: c) ?? false
        self.target = target
        cron = tolerantDecode(String.self, forKey: .cron, from: c)
        timeZone = tolerantDecode(String.self, forKey: .timeZone, from: c)
        eventName = event?.eventName
        eventEnded = event?.state == "terminated"
        nextRun = tolerantDecode(Timestamp.self, forKey: .nextRun, from: c)
        self.nextRuns = nextRuns
        lastRun = tolerantDecode(AutomationRun.self, forKey: .lastRun, from: c)
    }
}

public struct AutomationList: Decodable, Sendable {
    public let automations: [Automation]

    public init(from decoder: any Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var values: [Automation] = []
        while !c.isAtEnd {
            let row = try c.decode(Lossy<Automation>.self)
            if let value = row.value {
                values.append(value)
            }
        }
        automations = values
    }
}

public enum AutomationDetail: Hashable, Sendable {
    case nextRun(Timestamp)
    case firstRun(Timestamp)
    case noUpcomingRun
    case paused
    case ended
}

public extension Automation {
    var detail: AutomationDetail? {
        guard kind == .schedule || kind == .event else { return nil }
        if !isEnabled { return .paused }
        if kind == .event { return eventEnded ? .ended : nil }
        guard let nextRun else { return .noUpcomingRun }
        return lastRun == nil ? .firstRun(nextRun) : .nextRun(nextRun)
    }
}

private struct AutomationOwner: Decodable {
    let name: String?
    let username: String?

    enum CodingKeys: String, CodingKey { case name, username }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = tolerantDecode(String.self, forKey: .name, from: c)
        username = tolerantDecode(String.self, forKey: .username, from: c)
    }
}

private struct AutomationEvent: Decodable {
    let eventName: String?
    let state: String?

    enum CodingKeys: String, CodingKey {
        case eventName = "event_name"
        case state
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eventName = tolerantDecode(String.self, forKey: .eventName, from: c)
        state = tolerantDecode(String.self, forKey: .state, from: c)
    }
}

private struct AutomationTargetChat: Decodable {
    let title: String
    let isArchived: Bool

    enum CodingKeys: String, CodingKey {
        case title
        case isArchived = "archived"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = tolerantDecode(String.self, forKey: .title, from: c) ?? ""
        isArchived = tolerantDecode(Bool.self, forKey: .isArchived, from: c) ?? false
    }
}

private func tolerantDecode<T: Decodable, K: CodingKey>(
    _ type: T.Type, forKey key: K, from c: KeyedDecodingContainer<K>
) -> T? {
    (try? c.decodeIfPresent(type, forKey: key)) ?? nil
}

private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}
