import Foundation

// Mirrors the OAuth2 wire types in reference/types/auth.ts (codersdk/oauth2.go).
// Numbers stay Int64 where the TypeScript type is `number` so large Unix
// timestamps survive exactly.

/// `OAuth2AuthorizationServerMetadata`: RFC 8414 authorization server metadata.
public struct OAuth2AuthorizationServerMetadata: Codable, Hashable, Sendable {
    public var issuer: String
    public var authorizationEndpoint: String
    public var tokenEndpoint: String
    public var registrationEndpoint: String?
    public var revocationEndpoint: String?
    public var responseTypesSupported: [OAuth2ProviderResponseType]
    public var grantTypesSupported: [OAuth2ProviderGrantType]?
    public var codeChallengeMethodsSupported: [OAuth2PKCECodeChallengeMethod]?
    public var scopesSupported: [String]?
    public var tokenEndpointAuthMethodsSupported: [OAuth2TokenEndpointAuthMethod]?

    enum CodingKeys: String, CodingKey {
        case issuer
        case authorizationEndpoint = "authorization_endpoint"
        case tokenEndpoint = "token_endpoint"
        case registrationEndpoint = "registration_endpoint"
        case revocationEndpoint = "revocation_endpoint"
        case responseTypesSupported = "response_types_supported"
        case grantTypesSupported = "grant_types_supported"
        case codeChallengeMethodsSupported = "code_challenge_methods_supported"
        case scopesSupported = "scopes_supported"
        case tokenEndpointAuthMethodsSupported = "token_endpoint_auth_methods_supported"
    }
}

/// `OAuth2ClientRegistrationRequest`: RFC 7591 dynamic client registration
/// request body.
public struct OAuth2ClientRegistrationRequest: Codable, Hashable, Sendable {
    public var redirectURIs: [String]?
    public var clientName: String?
    public var clientURI: String?
    public var logoURI: String?
    public var tosURI: String?
    public var policyURI: String?
    public var jwksURI: String?
    public var jwks: [String: String]?
    public var softwareID: String?
    public var softwareVersion: String?
    public var softwareStatement: String?
    public var grantTypes: [OAuth2ProviderGrantType]?
    public var responseTypes: [OAuth2ProviderResponseType]?
    public var tokenEndpointAuthMethod: OAuth2TokenEndpointAuthMethod?
    public var scope: String?
    public var contacts: [String]?

    enum CodingKeys: String, CodingKey {
        case redirectURIs = "redirect_uris"
        case clientName = "client_name"
        case clientURI = "client_uri"
        case logoURI = "logo_uri"
        case tosURI = "tos_uri"
        case policyURI = "policy_uri"
        case jwksURI = "jwks_uri"
        case jwks
        case softwareID = "software_id"
        case softwareVersion = "software_version"
        case softwareStatement = "software_statement"
        case grantTypes = "grant_types"
        case responseTypes = "response_types"
        case tokenEndpointAuthMethod = "token_endpoint_auth_method"
        case scope, contacts
    }

    public init(
        redirectURIs: [String]? = nil,
        clientName: String? = nil,
        clientURI: String? = nil,
        logoURI: String? = nil,
        tosURI: String? = nil,
        policyURI: String? = nil,
        jwksURI: String? = nil,
        jwks: [String: String]? = nil,
        softwareID: String? = nil,
        softwareVersion: String? = nil,
        softwareStatement: String? = nil,
        grantTypes: [OAuth2ProviderGrantType]? = nil,
        responseTypes: [OAuth2ProviderResponseType]? = nil,
        tokenEndpointAuthMethod: OAuth2TokenEndpointAuthMethod? = nil,
        scope: String? = nil,
        contacts: [String]? = nil
    ) {
        self.redirectURIs = redirectURIs
        self.clientName = clientName
        self.clientURI = clientURI
        self.logoURI = logoURI
        self.tosURI = tosURI
        self.policyURI = policyURI
        self.jwksURI = jwksURI
        self.jwks = jwks
        self.softwareID = softwareID
        self.softwareVersion = softwareVersion
        self.softwareStatement = softwareStatement
        self.grantTypes = grantTypes
        self.responseTypes = responseTypes
        self.tokenEndpointAuthMethod = tokenEndpointAuthMethod
        self.scope = scope
        self.contacts = contacts
    }
}

/// `OAuth2ClientRegistrationResponse`: RFC 7591 dynamic client registration
/// response.
public struct OAuth2ClientRegistrationResponse: Codable, Hashable, Sendable {
    public var clientID: String
    public var clientSecret: String?
    public var clientIDIssuedAt: Int64?
    public var clientSecretExpiresAt: Int64?
    public var redirectURIs: [String]?
    public var clientName: String?
    public var clientURI: String?
    public var logoURI: String?
    public var tosURI: String?
    public var policyURI: String?
    public var jwksURI: String?
    public var jwks: [String: String]?
    public var softwareID: String?
    public var softwareVersion: String?
    public var grantTypes: [OAuth2ProviderGrantType]
    public var responseTypes: [OAuth2ProviderResponseType]
    public var tokenEndpointAuthMethod: OAuth2TokenEndpointAuthMethod
    public var scope: String?
    public var contacts: [String]?
    public var registrationAccessToken: String
    public var registrationClientURI: String

    enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
        case clientSecret = "client_secret"
        case clientIDIssuedAt = "client_id_issued_at"
        case clientSecretExpiresAt = "client_secret_expires_at"
        case redirectURIs = "redirect_uris"
        case clientName = "client_name"
        case clientURI = "client_uri"
        case logoURI = "logo_uri"
        case tosURI = "tos_uri"
        case policyURI = "policy_uri"
        case jwksURI = "jwks_uri"
        case jwks
        case softwareID = "software_id"
        case softwareVersion = "software_version"
        case grantTypes = "grant_types"
        case responseTypes = "response_types"
        case tokenEndpointAuthMethod = "token_endpoint_auth_method"
        case scope, contacts
        case registrationAccessToken = "registration_access_token"
        case registrationClientURI = "registration_client_uri"
    }
}

/// `OAuth2TokenResponse`: a successful token response per RFC 6749.
public struct OAuth2TokenResponse: Codable, Hashable, Sendable {
    public var accessToken: String
    public var tokenType: OAuth2TokenType
    public var expiresIn: Int64?
    public var refreshToken: String?
    public var scope: String?
    public var expiry: Timestamp?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case tokenType = "token_type"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
        case scope
        case expiry
    }
}

/// `OAuth2Error`: an OAuth2-compliant error response per RFC 6749.
public struct OAuth2Error: Codable, Hashable, Sendable {
    public var error: OAuth2ErrorCode
    public var errorDescription: String?
    public var errorURI: String?

    public init(error: OAuth2ErrorCode, errorDescription: String? = nil, errorURI: String? = nil) {
        self.error = error
        self.errorDescription = errorDescription
        self.errorURI = errorURI
    }

    enum CodingKeys: String, CodingKey {
        case error
        case errorDescription = "error_description"
        case errorURI = "error_uri"
    }
}

/// `OAuth2ErrorCode`.
public enum OAuth2ErrorCode: WireEnum {
    case accessDenied
    case invalidClient
    case invalidGrant
    case invalidRequest
    case invalidScope
    case invalidTarget
    case serverError
    case temporarilyUnavailable
    case unauthorizedClient
    case unsupportedGrantType
    case unsupportedResponseType
    case unsupportedTokenType
    case unknown(String)

    public static let knownCases: [OAuth2ErrorCode] = [
        .accessDenied, .invalidClient, .invalidGrant, .invalidRequest, .invalidScope,
        .invalidTarget, .serverError, .temporarilyUnavailable, .unauthorizedClient,
        .unsupportedGrantType, .unsupportedResponseType, .unsupportedTokenType,
    ]

    public var rawValue: String {
        switch self {
        case .accessDenied: "access_denied"
        case .invalidClient: "invalid_client"
        case .invalidGrant: "invalid_grant"
        case .invalidRequest: "invalid_request"
        case .invalidScope: "invalid_scope"
        case .invalidTarget: "invalid_target"
        case .serverError: "server_error"
        case .temporarilyUnavailable: "temporarily_unavailable"
        case .unauthorizedClient: "unauthorized_client"
        case .unsupportedGrantType: "unsupported_grant_type"
        case .unsupportedResponseType: "unsupported_response_type"
        case .unsupportedTokenType: "unsupported_token_type"
        case .unknown(let value): value
        }
    }
}

/// `OAuth2TokenEndpointAuthMethod`.
public enum OAuth2TokenEndpointAuthMethod: WireEnum {
    case clientSecretBasic
    case clientSecretPost
    case none
    case unknown(String)

    public static let knownCases: [OAuth2TokenEndpointAuthMethod] = [
        .clientSecretBasic, .clientSecretPost, .none,
    ]

    public var rawValue: String {
        switch self {
        case .clientSecretBasic: "client_secret_basic"
        case .clientSecretPost: "client_secret_post"
        case .none: "none"
        case .unknown(let value): value
        }
    }
}

/// `OAuth2ProviderGrantType`.
public enum OAuth2ProviderGrantType: WireEnum {
    case authorizationCode
    case clientCredentials
    case implicit
    case password
    case refreshToken
    case unknown(String)

    public static let knownCases: [OAuth2ProviderGrantType] = [
        .authorizationCode, .clientCredentials, .implicit, .password, .refreshToken,
    ]

    public var rawValue: String {
        switch self {
        case .authorizationCode: "authorization_code"
        case .clientCredentials: "client_credentials"
        case .implicit: "implicit"
        case .password: "password"
        case .refreshToken: "refresh_token"
        case .unknown(let value): value
        }
    }
}

/// `OAuth2ProviderResponseType`.
public enum OAuth2ProviderResponseType: WireEnum {
    case code
    case token
    case unknown(String)

    public static let knownCases: [OAuth2ProviderResponseType] = [.code, .token]

    public var rawValue: String {
        switch self {
        case .code: "code"
        case .token: "token"
        case .unknown(let value): value
        }
    }
}

/// `OAuth2TokenType`.
public enum OAuth2TokenType: WireEnum {
    case bearer
    case dpop
    case unknown(String)

    public static let knownCases: [OAuth2TokenType] = [.bearer, .dpop]

    public var rawValue: String {
        switch self {
        case .bearer: "Bearer"
        case .dpop: "DPoP"
        case .unknown(let value): value
        }
    }
}

/// `OAuth2PKCECodeChallengeMethod`, referenced by the authorization server
/// metadata's `code_challenge_methods_supported`.
public enum OAuth2PKCECodeChallengeMethod: WireEnum {
    case plain
    case s256
    case unknown(String)

    public static let knownCases: [OAuth2PKCECodeChallengeMethod] = [.plain, .s256]

    public var rawValue: String {
        switch self {
        case .plain: "plain"
        case .s256: "S256"
        case .unknown(let value): value
        }
    }
}