import CoderTestSupport
import Foundation
import Testing
@testable import CoderModels

@Suite("Auth decoding")
struct AuthDecodingTests {
    @Test("Captured build info decodes")
    func buildInfo() throws {
        let info = try Fixture.decode(BuildInfoResponse.self, "buildinfo", "captured-local")
        #expect(info.version.hasPrefix("v2."))
        #expect(info.oauth2Provider)
        #expect(!info.deploymentID.isEmpty)
    }

    @Test("Captured authenticated user decodes")
    func user() throws {
        let user = try Fixture.decode(User.self, "users-me", "captured-local")
        #expect(user.username == "jordan")
        #expect(user.status == .active)
        #expect(user.loginType == .password)
        #expect(user.hasAISeat)
        #expect(user.roles.first?.name == "owner")
    }

    @Test("Captured organizations decode")
    func organizations() throws {
        let organizations = try Fixture.decode([Organization].self, "organizations", "captured-local")
        #expect(!organizations.isEmpty)
        #expect(organizations.contains { $0.isDefault && $0.name == "coder" })
    }

    @Test("Captured experiments decode, including values this build does not know")
    func experiments() throws {
        let experiments = try Fixture.decode([Experiment].self, "experiments", "captured-local")
        #expect(experiments.contains(.chatVirtualDesktop))
        #expect(experiments.contains { !$0.isKnown })
    }

    @Test("Captured entitlements decode and show aibridge and multiple organizations")
    func entitlements() throws {
        let entitlements = try Fixture.decode(Entitlements.self, "entitlements", "captured-local")
        #expect(entitlements.hasLicense)
        #expect(entitlements.isVisible(.aibridge))
        #expect(entitlements.isVisible(.multipleOrganizations))
        #expect(!Entitlements.unlicensed.isVisible(.aibridge))
    }

    @Test("getFeatureVisibility needs a licence, an entitlement, a kept limit and enabled (entitlements.ts:8-24)")
    func featureVisibility() {
        func visible(_ feature: Feature, hasLicense: Bool = true) -> Bool {
            Entitlements(features: ["aibridge": feature], hasLicense: hasLicense).isVisible(.aibridge)
        }
        #expect(visible(Feature(entitlement: .entitled, enabled: true)))
        #expect(visible(Feature(entitlement: .gracePeriod, enabled: true)))
        #expect(!visible(Feature(entitlement: .entitled, enabled: true), hasLicense: false))
        #expect(!visible(Feature(entitlement: .notEntitled, enabled: true)))
        #expect(!visible(Feature(entitlement: .unknown("other"), enabled: true)))
        #expect(!visible(Feature(entitlement: .entitled, enabled: false)))
        #expect(!visible(Feature(entitlement: .entitled, enabled: true, limit: 5, actual: 6)))
        #expect(visible(Feature(entitlement: .entitled, enabled: true, limit: 6, actual: 6)))
        #expect(visible(Feature(entitlement: .entitled, enabled: true, limit: 0, actual: 6)))
        #expect(!Entitlements(features: [:], hasLicense: true).isVisible(.aibridge))
    }

    @Test("Feature decodes hard_limit, and the Agent Hours hard limit counts once reached (QueuedForCapacityCallout.tsx:17-24)")
    func agentHoursHardLimit() throws {
        let json = #"{"features":{"agent_runtime_hours":{"entitlement":"entitled","enabled":true,"actual":40,"hard_limit":40,"soft_limit":30}},"has_license":true}"#
        let decoded = try JSONDecoder().decode(Entitlements.self, from: Data(json.utf8))
        #expect(decoded.features["agent_runtime_hours"]?.hardLimit == 40)
        #expect(decoded.reachedAgentHoursHardLimit == 40)

        func reached(_ feature: Feature) -> Int64? {
            Entitlements(features: ["agent_runtime_hours": feature], hasLicense: true).reachedAgentHoursHardLimit
        }
        #expect(reached(Feature(entitlement: .entitled, enabled: true, actual: 41, hardLimit: 40)) == 40)
        #expect(reached(Feature(entitlement: .entitled, enabled: true, actual: 39, hardLimit: 40)) == nil)
        #expect(reached(Feature(entitlement: .entitled, enabled: false, actual: 41, hardLimit: 40)) == nil)
        #expect(reached(Feature(entitlement: .entitled, enabled: true, actual: 41)) == nil)
        #expect(reached(Feature(entitlement: .entitled, enabled: true, hardLimit: 40)) == nil)
        #expect(try Fixture.decode(Entitlements.self, "entitlements", "captured-local").reachedAgentHoursHardLimit == nil)
    }

    @Test("Captured authcheck response decodes with createChat allowed")
    func authcheck() throws {
        let response = try Fixture.decode(AuthorizationResponse.self, "authcheck-createChat", "captured-local")
        #expect(response["createChat"] == true)
    }

    @Test("Captured OAuth2 authorization server metadata decodes")
    func authorizationServerMetadata() throws {
        let metadata = try Fixture.decode(
            OAuth2AuthorizationServerMetadata.self,
            "well-known-oauth-authorization-server",
            "captured-local"
        )
        #expect(metadata.tokenEndpointAuthMethodsSupported?.contains(.none) == true)
        #expect(metadata.codeChallengeMethodsSupported == [.s256])
    }

    @Test("Captured OAuth2 client registration decodes without a secret")
    func clientRegistration() throws {
        let registration = try Fixture.decode(
            OAuth2ClientRegistrationResponse.self,
            "oauth2-register",
            "captured-local"
        )
        #expect(registration.clientSecret == nil)
        #expect(registration.tokenEndpointAuthMethod == .none)
        #expect(registration.grantTypes == [.authorizationCode, .refreshToken])
    }
}