import CoderAPI
@testable import CoderAuth
import CoderModels
import CoderTestSupport
import Foundation
import Testing

@Suite("OAuth2 request builders (docs/03 section 2)")
struct OAuth2RequestTests {
    // Expected challenge computed independently with Python hashlib:
    // base64url(sha256(verifier)) without padding.
    let pkce = PKCE(verifier: "dBjftJeZ4CVP-mJ92IqoEdaZwgS5fGpP5SFTjCTpZSA")

    @Test func pkceChallengeIsUnpaddedBase64URLSHA256() {
        #expect(pkce.challenge == "jmD_BtqSpeesGzRvJRlMMRwnjdIAS8lXJGgXaqPTKfY")
    }

    @Test func generatedVerifierHasTheLengthAndAlphabetTheServerRequires() {
        let verifier = PKCE.generate().verifier
        #expect((43...128).contains(verifier.count))
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        #expect(verifier.unicodeScalars.allSatisfy(unreserved.contains))
    }

    @Test func discoveryIsAnUnauthenticatedGET() {
        let request = OAuth2Requests.discovery(baseURL: localBase)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "http://127.0.0.1:3000/.well-known/oauth-authorization-server")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func registrationAsksForAPublicClientWithTheAppCallback() throws {
        let request = OAuth2Requests.register(endpoint: localEndpoints.registration!)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try JSONDecoder().decode(JSONValue.self, from: request.httpBody ?? Data())
        let expected = try JSONDecoder().decode(JSONValue.self, from: Data("""
        {
          "client_name": "Coder for iOS",
          "redirect_uris": ["coder-ios://oauth2/callback"],
          "token_endpoint_auth_method": "none",
          "grant_types": ["authorization_code", "refresh_token"],
          "response_types": ["code"]
        }
        """.utf8))
        #expect(body == expected)
    }

    @Test func authorizationURLCarriesPKCEStateAndTheFullScope() {
        let url = OAuth2Requests.authorizationURL(
            endpoint: localEndpoints.authorization,
            clientID: "client-1",
            redirectURI: OAuth2ClientIdentity.redirectURI,
            state: "state-1",
            pkce: pkce
        )
        #expect(url.absoluteString == "http://127.0.0.1:3000/oauth2/authorize?response_type=code&client_id=client-1&redirect_uri=coder-ios%3A%2F%2Foauth2%2Fcallback&state=state-1&code_challenge=jmD_BtqSpeesGzRvJRlMMRwnjdIAS8lXJGgXaqPTKfY&code_challenge_method=S256&scope=coder%3Aall")
    }

    @Test func codeExchangeIsAFormPostWithoutASecret() {
        let request = OAuth2Requests.codeExchange(
            endpoint: localEndpoints.token, clientID: "client-1", code: "coder_abc_def",
            verifier: pkce.verifier, redirectURI: OAuth2ClientIdentity.redirectURI
        )
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "http://127.0.0.1:3000/oauth2/tokens")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(request.bodyString == "grant_type=authorization_code&client_id=client-1&code=coder_abc_def&code_verifier=dBjftJeZ4CVP-mJ92IqoEdaZwgS5fGpP5SFTjCTpZSA&redirect_uri=coder-ios%3A%2F%2Foauth2%2Fcallback")
        #expect(request.formFields["client_secret"] == nil)
    }

    @Test func refreshSendsOnlyTheClientIDAndRefreshToken() {
        let request = OAuth2Requests.refresh(endpoint: localEndpoints.token, clientID: "client-1", refreshToken: "coder_r_s")
        #expect(request.bodyString == "grant_type=refresh_token&client_id=client-1&refresh_token=coder_r_s")
    }

    @Test func revokeSendsTheTokenAndClientID() {
        let request = OAuth2Requests.revoke(endpoint: localEndpoints.revocation!, clientID: "client-1", token: "coder_r_s")
        #expect(request.url?.absoluteString == "http://127.0.0.1:3000/oauth2/revoke")
        #expect(request.bodyString == "token=coder_r_s&client_id=client-1")
    }

    @Test func clientConfigurationUsesTheRegistrationAccessToken() {
        let request = OAuth2Requests.clientConfiguration(sampleRegistration)
        #expect(request.url == sampleRegistration.registrationClientURI)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer reg-token")
    }
}

@Suite("Authorization callback (docs/03 section 2.5)")
struct CallbackTests {
    let pending = PendingAuthorization(registration: sampleRegistration, pkce: PKCE(verifier: String(repeating: "a", count: 43)), state: "s1")

    @Test func successReturnsTheCode() throws {
        let code = try pending.code(from: URL(string: "coder-ios://oauth2/callback?code=coder_x_y&state=s1")!)
        #expect(code == "coder_x_y")
    }

    @Test func aForeignStateIsRejected() {
        #expect(throws: AuthFailure.invalidCallback) {
            try pending.code(from: URL(string: "coder-ios://oauth2/callback?code=coder_x_y&state=other")!)
        }
    }

    @Test func cancelOnTheConsentPageIsDenied() {
        #expect(throws: AuthFailure.denied) {
            try pending.code(from: URL(string: "coder-ios://oauth2/callback?error=access_denied&error_description=The+resource+owner+or+authorization+server+denied+the+request&state=s1")!)
        }
    }

    @Test func otherErrorsKeepTheServerDescription() {
        #expect(throws: AuthFailure.oauth(status: nil, error: OAuth2Error(error: .invalidScope, errorDescription: "'x': unknown or unsupported scope"))) {
            try pending.code(from: URL(string: "coder-ios://oauth2/callback?error=invalid_scope&error_description=%27x%27%3A%20unknown%20or%20unsupported%20scope&state=s1")!)
        }
    }

    @Test func aMissingCodeIsRejected() {
        #expect(throws: AuthFailure.invalidCallback) {
            try pending.code(from: URL(string: "coder-ios://oauth2/callback?state=s1")!)
        }
    }
}

@Suite("Server version and deployment identity")
struct VersionTests {
    @Test func parsesCoderVersions() {
        let version = ServerVersion("v2.39.4-devel+c631d81a83")
        #expect(version == ServerVersion(major: 2, minor: 39, patch: 4, preRelease: "devel"))
        #expect(version?.isDevelopmentBuild == true)
        #expect(ServerVersion("not a version") == nil)
    }

    @Test func minimumIsEnforcedExceptForDevelopmentBuilds() {
        #expect(ServerVersion.isSupported("v2.40.0"))
        #expect(ServerVersion.isSupported("v2.41.2"))
        #expect(!ServerVersion.isSupported("v2.39.6"))
        #expect(!ServerVersion.isSupported("v2.34.0"))
        #expect(ServerVersion.isSupported("v2.39.4-devel+c631d81a83"))
        #expect(!ServerVersion.isSupported("garbage"))
    }

    @Test func deploymentIDNormalizesSchemeHostAndDefaultPort() {
        #expect(DeploymentID(baseURL: URL(string: "https://Coder.Example.com:443/")!)?.rawValue == "https://coder.example.com")
        #expect(DeploymentID(baseURL: URL(string: "http://127.0.0.1:3000")!)?.rawValue == "http://127.0.0.1:3000")
        #expect(DeploymentID(baseURL: URL(string: "ftp://x")!) == nil)
    }
}
