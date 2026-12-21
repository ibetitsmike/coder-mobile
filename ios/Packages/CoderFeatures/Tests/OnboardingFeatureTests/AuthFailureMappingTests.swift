import CoderAuth
import CoderModels
import Foundation
import OnboardingFeature
import Testing

@Suite("Failure mapping (docs/10 screens 04 and 05)")
struct AuthFailureMappingTests {
    let host = "127.0.0.1:3000"

    @Test func everyAuthFailureMapsToItsScreenState() {
        #expect(ConnectFailure(.network(code: -1004, description: "Could not connect to the server."), host: host)
            == .network(host: host, reason: "Could not connect to the server."))
        #expect(ConnectFailure(.notCoder, host: host) == .notCoder(host: host))
        #expect(ConnectFailure(.providerDisabled, host: host) == .oauthDisabled(host: host))
        #expect(ConnectFailure(.registrationDisabled, host: host) == .registrationDisabled(host: host))
        #expect(ConnectFailure(.versionUnsupported(version: "v2.34.0", minimum: "v2.40.0"), host: host)
            == .versionTooOld(host: host, version: "v2.34.0", minimum: "v2.40.0"))
        #expect(ConnectFailure(.rateLimited, host: host) == .rateLimited(host: host))
        #expect(ConnectFailure(.oauth(status: 400, error: OAuth2Error(error: .invalidGrant, errorDescription: "The authorization grant is invalid")), host: host)
            == .unexpected(host: host, detail: "The authorization grant is invalid"))
        #expect(ConnectFailure(.oauth(status: 400, error: OAuth2Error(error: .invalidScope)), host: host)
            == .unexpected(host: host, detail: "invalid_scope"))
        #expect(ConnectFailure(.unexpectedResponse(status: 500, body: "boom"), host: host)
            == .unexpected(host: host, detail: "HTTP 500"))
    }

    @Test func signInMessages() {
        // The user closed the sheet: screen 03 shows nothing.
        #expect(SignInFailureMessage.message(for: .cancelled, host: host) == nil)
        #expect(SignInFailureMessage.message(for: .denied, host: host)?.isEmpty == false)

        let grant = SignInFailureMessage.message(
            for: .oauth(status: 400, error: OAuth2Error(error: .invalidGrant, errorDescription: "Grant rejected")),
            host: host
        )
        let scope = SignInFailureMessage.message(
            for: .oauth(status: 400, error: OAuth2Error(error: .invalidScope, errorDescription: "The requested scope is invalid")),
            host: host
        )
        #expect(grant != scope)
        #expect(scope?.contains("The requested scope is invalid") == true)
    }

    @Test func adviceLeadsWithTheRightRowAndNeverRepeatsOne() {
        #expect(ConnectFailure.rateLimited(host: host).advice.first == .administrator(.general))
        #expect(ConnectFailure.unexpected(host: host, detail: "HTTP 500").advice.first == .administrator(.general))

        let failures: [ConnectFailure] = [
            .network(host: host, reason: "offline"),
            .notCoder(host: host),
            .oauthDisabled(host: host),
            .registrationDisabled(host: host),
            .versionTooOld(host: host, version: "v2.34.0", minimum: "v2.40.0"),
            .rateLimited(host: host),
            .unexpected(host: host, detail: "HTTP 500"),
        ]
        for failure in failures {
            let kinds = failure.advice.map(kind(of:))
            #expect(Set(kinds).count == kinds.count)
        }
    }

    /// Both administrator topics are one "ask your administrator" row.
    private func kind(of advice: ConnectFailure.Advice) -> String {
        switch advice {
        case .vpn: "vpn"
        case .address: "address"
        case .administrator: "administrator"
        }
    }
}