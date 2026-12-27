import CoderAPI
import CoderModels
import Foundation

/// `chatAuthorizationQuery` for one check: react-query keeps the last data
/// beside a later error.
struct QueuePermissionState {
    let request: AuthorizationRequest
    var canUpdate: Bool?
    var error: (any Error)?
    var isFetching = false
}

extension ComposerModel {
    /// The check while the queue is not empty (`ChatPageContent.tsx:398-412`);
    /// the view refetches whenever it turns non-nil or changes.
    public var queuePermissionRequest: AuthorizationRequest? {
        guard let chat, !queuedMessages.isEmpty else { return nil }
        return .updateChat(ownerID: chat.ownerID, organizationID: chat.organizationID)
    }

    /// The state of the current chat's check; another owner's or
    /// organization's result never applies.
    private var currentQueuePermission: QueuePermissionState? {
        guard let chat, let queuePermission,
              queuePermission.request == .updateChat(ownerID: chat.ownerID, organizationID: chat.organizationID) else { return nil }
        return queuePermission
    }

    /// `canUpdateChatQueue` (`ChatPageContent.tsx:413-416`): Delete and Send
    /// now are offered only once the check allows it.
    public var canUpdateQueue: Bool {
        !isOffline && !isViewerNotOwner && !isArchived && currentQueuePermission?.canUpdate == true
    }

    /// `queueAuthorizationError` (`ChatPageContent.tsx:933-934`).
    public var queuePermissionError: ErrorAlertContent? {
        guard !isOffline, !queuedMessages.isEmpty, let error = currentQueuePermission?.error else { return nil }
        return ErrorAlertContent(error)
    }

    public var isQueuePermissionFetching: Bool { currentQueuePermission?.isFetching ?? false }

    /// Runs the check, and is the alert's "Retry queue permissions".
    public func loadQueuePermission() async {
        guard let request = queuePermissionRequest else { return }
        if queuePermission?.request != request { queuePermission = QueuePermissionState(request: request) }
        guard queuePermission?.isFetching == false else { return }
        queuePermission?.isFetching = true
        let result: Result<Bool, any Error>
        do {
            result = .success(try await service.canUpdateChat(request))
        } catch {
            result = .failure(error)
        }
        guard queuePermission?.request == request else { return }
        queuePermission?.isFetching = false
        switch result {
        case .success(let allowed):
            queuePermission?.canUpdate = allowed
            queuePermission?.error = nil
        case .failure(let error) where Task.isCancelled || isCancellation(error):
            break
        case .failure(let error):
            queuePermission?.error = error
        }
    }
}

extension ErrorAlertContent {
    init(_ error: any Error) {
        self.init(error, fallback: L10n.string("error.generic"))
    }
}
