import CoderAPI
import Foundation

/// A request cancelled before the server answered, which the server logs as
/// "canceling statement due to user request".
func isCancellation(_ error: any Error) -> Bool {
    if error is CancellationError { return true }
    if case APIError.transport(let code, _) = error { return code == NSURLErrorCancelled }
    return (error as? URLError)?.code == .cancelled
}
