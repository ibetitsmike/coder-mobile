import CoderAuth
import LocalAuthentication
import Testing

@Suite struct BiometryTests {
    @Test func eachSensorHasItsNameAndSymbol() {
        #expect(Biometry.allCases.map(\.name) == ["Face ID", "Touch ID", "Optic ID"])
        #expect(Biometry.allCases.map(\.systemImage) == ["faceid", "touchid", "opticid"])
        #expect(Biometry(.faceID) == .faceID)
        #expect(Biometry(.touchID) == .touchID)
        #expect(Biometry(.opticID) == .opticID)
        #expect(Biometry(.none) == nil)
        #expect(UnlockMethod.passcode.name == "Passcode")
        #expect(UnlockMethod.biometry(.touchID).systemImage == "touchid")
    }

    @Test func aWorkingSensorIsOfferedWhetherTheLockIsOnOrOff() {
        let touchID = BiometryStatus(biometry: .touchID, isUsable: true)
        #expect(touchID.toggleMethod(isOn: false) == .biometry(.touchID))
        #expect(touchID.toggleMethod(isOn: true) == .biometry(.touchID))
    }

    @Test func aLockThatIsOnStaysListedAfterItsSensorStopsWorking() {
        let lockedOut = BiometryStatus(biometry: .faceID, isUsable: false)
        #expect(lockedOut.toggleMethod(isOn: true) == .biometry(.faceID))
        let noSensor = BiometryStatus(biometry: nil, isUsable: false)
        #expect(noSensor.toggleMethod(isOn: true) == .passcode)
    }

    @Test func theLockIsNotOfferedWithoutAWorkingSensor() {
        #expect(BiometryStatus(biometry: .faceID, isUsable: false).toggleMethod(isOn: false) == nil)
        #expect(BiometryStatus(biometry: nil, isUsable: false).toggleMethod(isOn: false) == nil)
    }

    @Test func theLockScreenAsksForThePasscodeWhenTheSensorCannotBeUsed() {
        #expect(BiometryStatus(biometry: .touchID, isUsable: true).unlockMethod == .biometry(.touchID))
        #expect(BiometryStatus(biometry: .touchID, isUsable: false).unlockMethod == .passcode)
        #expect(BiometryStatus(biometry: nil, isUsable: false).unlockMethod == .passcode)
    }
}
