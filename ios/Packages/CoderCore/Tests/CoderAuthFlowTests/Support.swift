import CoderAPI
@testable import CoderAuth
import CoderModels
import CoderTestSupport
import Foundation

/// The endpoints in `shared/fixtures/well-known-oauth-authorization-server`.
let localEndpoints = OAuth2Endpoints(
    issuer: URL(string: "http://127.0.0.1:3000")!,
    authorization: URL(string: "http://127.0.0.1:3000/oauth2/authorize")!,
    token: URL(string: "http://127.0.0.1:3000/oauth2/tokens")!,
    revocation: URL(string: "http://127.0.0.1:3000/oauth2/revoke")!,
    registration: URL(string: "http://127.0.0.1:3000/oauth2/register")!
)

let sampleRegistration = ClientRegistration(
    clientID: "0b8f8c49-0d8e-4c0e-9d3a-6a1f3f9b2c11",
    registrationAccessToken: "reg-token",
    registrationClientURI: URL(string: "http://127.0.0.1:3000/oauth2/clients/0b8f8c49-0d8e-4c0e-9d3a-6a1f3f9b2c11")!,
    redirectURI: OAuth2ClientIdentity.redirectURI,
    endpoints: localEndpoints
)
