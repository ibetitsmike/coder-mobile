import LocalAuthentication

/// The device's biometric sensor, for the app lock, "Require Face ID" or
/// "Require Touch ID" (docs/02, Authentication and secrets; docs/10 screens
/// 06 and 17).
public enum Biometry: Sendable, Equatable, CaseIterable {
    case faceID
    case touchID
    case opticID

    public init?(_ type: LABiometryType) {
        switch type {
        case .faceID: self = .faceID
        case .touchID: self = .touchID
        case .opticID: self = .opticID
        default: return nil
        }
    }

    public var name: String {
        switch self {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        }
    }

    public var systemImage: String {
        switch self {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        }
    }
}

/// What opens the app lock: the device's biometry, or its passcode.
public enum UnlockMethod: Sendable, Equatable {
    case biometry(Biometry)
    case passcode

    public var name: String {
        switch self {
        case .biometry(let biometry): biometry.name
        case .passcode: "Passcode"
        }
    }

    public var systemImage: String {
        switch self {
        case .biometry(let biometry): biometry.systemImage
        case .passcode: "lock"
        }
    }
}

/// The device's sensor and whether it can unlock right now.
public struct BiometryStatus: Sendable, Equatable {
    /// Nil on a device without a sensor.
    public var biometry: Biometry?
    /// False while nothing is enrolled or the sensor is locked out.
    public var isUsable: Bool

    public init(biometry: Biometry?, isUsable: Bool) {
        self.biometry = biometry
        self.isUsable = isUsable
    }

    @MainActor
    public static var current: BiometryStatus {
        let context = LAContext()
        let isUsable = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        // biometryType is set whatever canEvaluatePolicy returns, so an
        // unenrolled or locked-out sensor still has its name.
        return BiometryStatus(biometry: Biometry(context.biometryType), isUsable: isUsable)
    }

    /// The method the lock's toggle names, or nil to hide it. A lock that
    /// is on stays listed after its sensor stops working, so it can still
    /// be turned off.
    public func toggleMethod(isOn: Bool) -> UnlockMethod? {
        if isUsable, let biometry { return .biometry(biometry) }
        guard isOn else { return nil }
        return biometry.map(UnlockMethod.biometry) ?? .passcode
    }

    /// What the lock screen's Unlock asks for: the passcode stands in for
    /// a sensor that cannot be used.
    public var unlockMethod: UnlockMethod {
        if isUsable, let biometry { .biometry(biometry) } else { .passcode }
    }
}
