import CoderAPI
import CoderModels
import Foundation
import Testing
@testable import WorkspacesFeature

@Suite("Transfer block")
struct TransferBlockTests {
    private func block(
        agentBlocked: Bool = false,
        entitlementStatus: Int = 200,
        entitlementEnabled: Bool = false,
        templateStatus: Int = 200,
        templateEnabled: Bool? = nil,
        requests: CallLog = CallLog()
    ) async throws -> TransferBlock? {
        try await TransferBlock.find(
            host: FileHost(home: Data(), folder: Data(), isBlocked: agentBlocked),
            templateID: "template",
            entitlements: {
                requests.append("entitlements")
                if entitlementStatus != 200 {
                    throw APIError.http(status: entitlementStatus, response: nil, body: nil)
                }
                return Entitlements(features: [
                    "browser_only": Feature(entitlement: .entitled, enabled: entitlementEnabled)
                ], hasLicense: true)
            },
            template: { id in
                requests.append("template")
                if templateStatus != 200 {
                    throw APIError.http(status: templateStatus, response: nil, body: nil)
                }
                return Template(
                    id: id, organizationID: "o", organizationName: "coder", name: "linux",
                    activeVersionID: "v", browserOnly: templateEnabled
                )
            }
        )
    }

    @Test func agentDeploymentAndTemplateReasonsHavePriorityOrder() async throws {
        let requests = CallLog()
        #expect(try await block(
            agentBlocked: true, entitlementEnabled: true, templateEnabled: true, requests: requests
        ) == .agent)
        #expect(requests.calls.isEmpty)
        #expect(try await block(
            entitlementEnabled: true, templateEnabled: true, requests: requests
        ) == .deployment)
        #expect(Set(requests.calls) == ["entitlements", "template"])
        #expect(try await block(templateEnabled: true) == .template)
        #expect(try await block() == nil)
    }

    @Test func unreadableOrFieldlessTemplatesDoNotBlock() async throws {
        for status in [403, 404] {
            #expect(try await block(templateStatus: status, templateEnabled: true) == nil)
        }
        #expect(try await block(templateEnabled: false) == nil)
    }

    @Test func missingEntitlementsDoNotBlockAndTemplateIsStillChecked() async throws {
        let requests = CallLog()
        #expect(try await block(entitlementStatus: 404, requests: requests) == nil)
        #expect(requests.calls.contains("template"))
        #expect(try await block(entitlementStatus: 404, templateEnabled: true) == .template)
    }

    @Test func otherHTTPFailuresAreThrown() async throws {
        do {
            _ = try await block(templateStatus: 500)
            Issue.record("Expected the template request to fail")
        } catch let error as APIError {
            #expect(error.status == 500)
        }
        do {
            _ = try await block(entitlementStatus: 500)
            Issue.record("Expected the entitlements request to fail")
        } catch let error as APIError {
            #expect(error.status == 500)
        }
    }

    @Test func templateBrowserOnlyDecodesAndDefaultsToNil() throws {
        let json = #"{"id":"t","organization_id":"o","organization_name":"coder","organization_display_name":"Coder","name":"linux","display_name":"Linux","icon":"","active_version_id":"v","build_time_stats":{},"deprecated":false,"deprecation_message":"","require_active_version":false,"allow_user_cancel_workspace_jobs":false,"browser_only":true}"#
        let current = try JSONDecoder().decode(Template.self, from: Data(json.utf8))
        #expect(current.browserOnly == true)
        let olderJSON = json.replacingOccurrences(of: #","browser_only":true"#, with: "")
        let older = try JSONDecoder().decode(Template.self, from: Data(olderJSON.utf8))
        #expect(older.browserOnly == nil)
    }
}
