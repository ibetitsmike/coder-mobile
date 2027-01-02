import CoderAPI
import CoderModels
import CoderRealtime
import CryptoKit
import Foundation
import Observation
import WebKit

/// The preview endpoints (`api/queries/previews.ts`).
public struct AppPreviewService: Sendable {
    /// Where a preview loads. It mints no key.
    public var address: @Sendable (_ workspaceID: String, AppPreviewSignInRequest) async throws -> AppPreviewSignInResponse
    /// A preview URL that signs the frame in to the preview's host.
    public var signIn: @Sendable (_ workspaceID: String, AppPreviewSignInRequest) async throws -> AppPreviewSignInResponse

    /// The preview's changes on disk. The stream ends with `.closed` when the
    /// server cannot watch it.
    public var watch: @Sendable (_ workspaceID: String, AppPreviewSignInRequest) -> AsyncStream<RealtimeEvent>

    public init(
        address: @escaping @Sendable (String, AppPreviewSignInRequest) async throws -> AppPreviewSignInResponse,
        signIn: @escaping @Sendable (String, AppPreviewSignInRequest) async throws -> AppPreviewSignInResponse,
        watch: @escaping @Sendable (String, AppPreviewSignInRequest) -> AsyncStream<RealtimeEvent> = { _, _ in AsyncStream { $0.finish() } }
    ) {
        self.address = address
        self.signIn = signIn
        self.watch = watch
    }

    public static func live(client: APIClient) -> AppPreviewService {
        AppPreviewService(
            address: { try await client.send(API.getPreviewAddress(workspaceID: $0, request: $1)) },
            signIn: { try await client.send(API.signInToPreview(workspaceID: $0, request: $1)) },
            watch: { workspaceID, request in
                ReconnectingSocket(
                    client: client,
                    makeRequest: {
                        API.watchAppPreview(workspaceID: workspaceID, agentName: request.agentName, previewSlug: request.previewSlug)
                    },
                    stopsOn: isPreviewWatchUnavailable
                ).events()
            }
        )
    }
}

/// The server cannot watch the preview, or has no such route: a deployment
/// from before the watch answers the handshake with 404.
@Sendable
func isPreviewWatchUnavailable(_ closed: SocketClosed) -> Bool {
    closed.closeCode == AppPreviewWatchEvent.unavailableCloseCode || closed.httpStatus == 404
}

/// The web view storage previews load with, one per account, so a preview
/// host's session cookie outlives the sheet but never passes to another
/// account on the device.
public enum AppPreviewDataStore {
    public static func identifier(deployment: String, userID: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("coder-preview\n\(deployment)\n\(userID)".utf8)).prefix(16))
        // RFC 9562 version 8 (custom), variant 10.
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    /// Every storage of an account on the phone.
    @MainActor
    public static func identifiers() async -> Set<UUID> {
        _ = WKWebsiteDataStore.default()
        return Set(await WKWebsiteDataStore.allDataStoreIdentifiers)
    }

    /// Deletes an account's storage. WebKit refuses while a web view still has it, so what is in
    /// it goes first. False when the storage itself is still there.
    @MainActor
    public static func remove(_ id: UUID) async -> Bool {
        // Removing a store crashes in WebKit unless something has started
        // WebKit in this process first, which `default()` does.
        guard await identifiers().contains(id) else { return true }
        await WKWebsiteDataStore(forIdentifier: id)
            .removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        do {
            try await WKWebsiteDataStore.remove(forIdentifier: id)
            return true
        } catch {
            return false
        }
    }
}

/// `PreviewFrame` (`RightPanel/PreviewFrame.tsx`): fetches where the preview
/// loads on every open, frames it with the preview session it already has,
/// and signs in only when the preview host says that session is missing.
@MainActor
@Observable
public final class AppPreviewModel: Identifiable {
    public enum Phase: Equatable {
        case loading
        case failed(ErrorAlertContent)
        /// The address to frame, from the address or the sign-in request.
        case frame(AppPreviewSignInResponse)
    }

    public let target: AppPreviewTarget
    /// The wrapper page's base URL. The preview host posts its sign-in
    /// message to the dashboard origin, so the wrapper must have it.
    public let deploymentURL: URL
    public let dataStoreID: UUID
    public private(set) var address: AppPreviewSignInResponse?
    private var addressError: ErrorAlertContent?
    private var isFetchingAddress = false
    /// One mount of the web's `SignInOnRequestFrame`: a reload starts a new
    /// one, which loads the frame again and may sign in again.
    public private(set) var mount = 0
    private var signInRequested = false
    private var isSigningIn = false
    private var signedIn: AppPreviewSignInResponse?
    private var signInError: ErrorAlertContent?
    /// A panel tab's web view, kept while the model lives so switching tabs
    /// keeps the preview's page; nil for the sheet, whose web view goes
    /// with it.
    @ObservationIgnored let webViewSlot: AppPreviewWebViewSlot?
    /// A panel tab hands it to the next model of the same preview.
    var autoRefresh: PreviewAutoRefresh
    @ObservationIgnored private let service: AppPreviewService
    @ObservationIgnored private let fallbackMessage: String

    public init(target: AppPreviewTarget, service: AppPreviewService, deploymentURL: URL, dataStoreID: UUID, keepsWebView: Bool = false) {
        self.target = target
        self.service = service
        self.deploymentURL = deploymentURL
        self.dataStoreID = dataStoreID
        autoRefresh = PreviewAutoRefresh { [watch = service.watch] in watch(target.workspaceID, target.request) }
        webViewSlot = keepsWebView ? AppPreviewWebViewSlot() : nil
        fallbackMessage = L10n.string("error.generic")
    }

    public var phase: Phase {
        guard let address else { return addressError.map(Phase.failed) ?? .loading }
        if let signInError { return .failed(signInError) }
        if isSigningIn { return .loading }
        return .frame(signedIn ?? address)
    }

    /// `new URL(address.origin).host`: the host and any port.
    public var host: String? {
        guard let address, let url = URL(string: address.origin), let host = url.host(percentEncoded: false) else { return nil }
        return url.port.map { "\(host):\($0)" } ?? host
    }

    var isSecure: Bool { address.flatMap { URL(string: $0.origin) }?.scheme == "https" }

    /// The preview asked for its sign-in, which still runs or failed.
    var isAtSignIn: Bool { isSigningIn || signInError != nil }

    public func load() async {
        guard address == nil, !isFetchingAddress else { return }
        isFetchingAddress = true
        defer { isFetchingAddress = false }
        do {
            address = try await service.address(target.workspaceID, target.request)
            addressError = nil
        } catch is CancellationError {
            return
        } catch {
            addressError = ErrorAlertContent(error, fallback: fallbackMessage)
        }
    }

    /// The header's Reload: frames the preview again and, after an address
    /// error, fetches the address again.
    public func reload() {
        mount += 1
        signInRequested = false
        isSigningIn = false
        signedIn = nil
        signInError = nil
        if addressError != nil {
            addressError = nil
            Task { await load() }
        }
    }

    /// The preview host's `coder-preview-sign-in-needed` message from the
    /// framed preview. Script in the preview can post it too, so a mount
    /// signs in at most once, and only for the address's own origin.
    public func signInNeeded(origin: String, mount: Int) {
        guard mount == self.mount, !signInRequested, let address, origin == address.origin else { return }
        signInRequested = true
        isSigningIn = true
        Task {
            do {
                let response = try await service.signIn(target.workspaceID, target.request)
                guard mount == self.mount else { return }
                signedIn = response
            } catch {
                guard mount == self.mount else { return }
                signInError = ErrorAlertContent(error, fallback: fallbackMessage)
            }
            isSigningIn = false
        }
    }
}

/// The web view a panel tab keeps across view rebuilds, with the
/// coordinator its handlers point at.
@MainActor
final class AppPreviewWebViewSlot {
    var webView: WKWebView?
    var coordinator: AppPreviewWebView.Coordinator?
}
