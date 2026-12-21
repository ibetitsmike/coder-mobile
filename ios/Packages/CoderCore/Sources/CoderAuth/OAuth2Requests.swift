import CoderAPI
import CoderModels
import Foundation

/// The app's registration identity (DECISIONS.md Q2, docs/03 section 2.2).
public enum OAuth2ClientIdentity {
    public static let clientName = "Coder for iOS"
    public static let callbackScheme = "coder-ios"
    /// `scheme://host/path` form: the bare `scheme:path` form is rejected
    /// (`oauth2_validation.go:148-150`).
    public static let redirectURI = "coder-ios://oauth2/callback"
    /// No narrower scope reaches chats, so the app asks for everything
    /// (docs/03 section 7 item 4, DECISIONS.md Q4).
    public static let scope = "coder:all"
}

/// Request builders for the OAuth2 routes in docs/03 section 2. Pure
/// functions so golden tests can pin every byte.
public enum OAuth2Requests {
    /// `GET /.well-known/oauth-authorization-server` (docs/03 section 2.1).
    public static func discovery(baseURL: URL) -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: ".well-known/oauth-authorization-server"))
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// The registration body for a public native client (docs/03 section 2.2).
    public static var registrationBody: OAuth2ClientRegistrationRequest {
        OAuth2ClientRegistrationRequest(
            redirectURIs: [OAuth2ClientIdentity.redirectURI],
            clientName: OAuth2ClientIdentity.clientName,
            grantTypes: [.authorizationCode, .refreshToken],
            responseTypes: [.code],
            tokenEndpointAuthMethod: OAuth2TokenEndpointAuthMethod.none
        )
    }

    /// `POST {registration_endpoint}` (RFC 7591).
    public static func register(endpoint: URL, body: OAuth2ClientRegistrationRequest = registrationBody) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try? WireJSON.encoder.encode(body)
        return request
    }

    /// `GET {registration_client_uri}` (RFC 7592), used to confirm a stored
    /// client still exists before sending the user to the browser, because an
    /// unknown `client_id` fails on the server's own error page and never
    /// reaches the callback (docs/03 section 2.5).
    public static func clientConfiguration(_ registration: ClientRegistration) -> URLRequest {
        var request = URLRequest(url: registration.registrationClientURI)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(registration.registrationAccessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// The URL the authentication session opens (docs/03 section 2.3).
    /// `redirect_uri` is sent, so the token exchange must send the same value.
    public static func authorizationURL(
        endpoint: URL,
        clientID: String,
        redirectURI: String,
        state: String,
        pkce: PKCE,
        scope: String = OAuth2ClientIdentity.scope
    ) -> URL {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        var items = components.queryItems ?? []
        items += [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "scope", value: scope),
        ]
        components.percentEncodedQuery = FormURLEncoding.encode(items)
        return components.url!
    }

    /// `grant_type=authorization_code` (docs/03 section 2.6). A public client
    /// sends no secret; PKCE is its proof.
    public static func codeExchange(
        endpoint: URL,
        clientID: String,
        code: String,
        verifier: String,
        redirectURI: String
    ) -> URLRequest {
        form(endpoint, [
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "code_verifier", value: verifier),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
        ])
    }

    /// `grant_type=refresh_token` (docs/03 section 2.7).
    public static func refresh(endpoint: URL, clientID: String, refreshToken: String) -> URLRequest {
        form(endpoint, [
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "refresh_token", value: refreshToken),
        ])
    }

    /// `POST {revocation_endpoint}` (docs/03 section 2.8). Revoking the
    /// refresh token deletes the API key too.
    public static func revoke(endpoint: URL, clientID: String, token: String) -> URLRequest {
        form(endpoint, [
            URLQueryItem(name: "token", value: token),
            URLQueryItem(name: "client_id", value: clientID),
        ])
    }

    private static func form(_ endpoint: URL, _ items: [URLQueryItem]) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(FormURLEncoding.encode(items).utf8)
        return request
    }
}
