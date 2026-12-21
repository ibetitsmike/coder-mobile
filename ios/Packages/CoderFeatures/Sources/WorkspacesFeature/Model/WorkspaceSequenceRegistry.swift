import Foundation
import Observation

/// The restart and update sequences of one deployment. Every
/// `WorkspaceActionsModel` of the deployment shares it: switching away and
/// back builds a new model while the old one's sequence still runs.
@MainActor
@Observable
public final class WorkspaceSequenceRegistry {
    /// Sequences running in this process, by workspace ID.
    public internal(set) var running: [String: PendingWorkspaceSequence.Kind] = [:]
    @ObservationIgnored let store: WorkspaceSequenceStore
    /// The newest model, which the current session shows. An older model
    /// whose sequence stops early hands the entry to it.
    @ObservationIgnored weak var owner: WorkspaceActionsModel?

    public init(store: WorkspaceSequenceStore = .memory()) {
        self.store = store
    }
}
