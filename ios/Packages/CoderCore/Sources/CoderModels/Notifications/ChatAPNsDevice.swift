import Foundation

/// The APNs environment that issued a device token for a deployment with push support.
public enum ChatAPNsEnvironment: String, Encodable, Hashable, Sendable {
    case sandbox
    case production
}

/// `RegisterChatAPNsDeviceRequest`: registers this device for the
/// caller's chat pushes, or updates its choices.
public struct RegisterChatAPNsDeviceRequest: Encodable, Hashable, Sendable {
    /// The APNs device token in hex.
    public var deviceToken: String
    public var environment: ChatAPNsEnvironment
    public var finishedTurns: Bool
    public var questions: Bool
    public var agentErrors: Bool
    public var sound: Bool

    public init(
        deviceToken: String,
        environment: ChatAPNsEnvironment,
        finishedTurns: Bool,
        questions: Bool,
        agentErrors: Bool,
        sound: Bool
    ) {
        self.deviceToken = deviceToken
        self.environment = environment
        self.finishedTurns = finishedTurns
        self.questions = questions
        self.agentErrors = agentErrors
        self.sound = sound
    }

    enum CodingKeys: String, CodingKey {
        case deviceToken = "device_token"
        case environment
        case finishedTurns = "finished_turns"
        case questions
        case agentErrors = "agent_errors"
        case sound
    }
}

/// `ChatAPNsDeviceRequest`: names one device of the caller.
public struct ChatAPNsDeviceRequest: Encodable, Hashable, Sendable {
    public var deviceToken: String

    public init(deviceToken: String) {
        self.deviceToken = deviceToken
    }

    enum CodingKeys: String, CodingKey {
        case deviceToken = "device_token"
    }
}
