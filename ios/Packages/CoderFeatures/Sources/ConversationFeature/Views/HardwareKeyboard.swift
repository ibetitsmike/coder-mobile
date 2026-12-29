import Foundation
import GameController
import Observation

/// Whether a hardware keyboard is connected. The simulator always reports one.
@MainActor
@Observable
final class HardwareKeyboard {
    static let shared = HardwareKeyboard()

    private(set) var isConnected = GCKeyboard.coalesced != nil
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isConnected = GCKeyboard.coalesced != nil
                }
            },
            center.addObserver(forName: .GCKeyboardDidDisconnect, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isConnected = GCKeyboard.coalesced != nil
                }
            },
        ]
    }
}
