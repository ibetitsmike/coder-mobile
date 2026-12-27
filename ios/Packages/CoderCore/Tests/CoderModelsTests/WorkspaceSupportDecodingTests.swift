import Foundation
import Testing
@testable import CoderModels

@Suite("Workspace support types decode")
struct WorkspaceSupportDecodingTests {
    @Test("Template keeps build time stats per transition, null P50 included, and its widest port share level")
    func template() throws {
        let json = #"""
        {"id":"t-1","created_at":"2026-01-01T00:00:00Z","organization_id":"o-1","organization_name":"coder",
         "organization_display_name":"Coder","organization_icon":"","name":"docker","display_name":"Docker",
         "provisioner":"terraform","active_version_id":"tv-2","active_user_count":3,
         "build_time_stats":{"start":{"P50":42000,"P95":90000},"stop":{"P50":null,"P95":null},"delete":{"P50":1000,"P95":2000}},
         "description":"","deprecated":false,"deprecation_message":"","deleted":false,"icon":"/icon/docker.svg",
         "require_active_version":true,"allow_user_cancel_workspace_jobs":false,"max_port_share_level":"organization","future_field":1}
        """#
        let template = try WireJSON.decoder.decode(Template.self, from: Data(json.utf8))
        #expect(template.activeVersionID == "tv-2")
        #expect(template.buildTimeStats(for: .start) == TransitionStats(p50: 42000, p95: 90000))
        #expect(template.buildTimeStats(for: .stop) == TransitionStats(p50: nil, p95: nil))
        #expect(template.requireActiveVersion)
        #expect(template.maxPortShareLevel == .organization)

        let older = json.replacingOccurrences(of: #""max_port_share_level":"organization","#, with: "")
        #expect(try WireJSON.decoder.decode(Template.self, from: Data(older.utf8)).maxPortShareLevel == nil)
    }

    @Test("Template schedule limits decode and derive autostart days")
    func templateScheduleLimits() throws {
        let json = #"""
        {"id":"t-1","organization_id":"o-1","organization_name":"coder","organization_display_name":"Coder",
         "name":"docker","display_name":"Docker","icon":"","active_version_id":"tv-2","build_time_stats":{},
         "deprecated":false,"deprecation_message":"","require_active_version":false,"allow_user_cancel_workspace_jobs":false,
         "allow_user_autostart":true,"allow_user_autostop":false,
         "autostart_requirement":{"days_of_week":["monday","Friday"]},"default_ttl_ms":7200000,"activity_bump_ms":3600000}
        """#
        let template = try WireJSON.decoder.decode(Template.self, from: Data(json.utf8))
        #expect(template.allowUserAutostart == true)
        #expect(template.allowUserAutostop == false)
        #expect(template.autostartRequirement?.daysOfWeek == ["monday", "Friday"])
        #expect(template.defaultTTLMs == 7_200_000)
        #expect(template.activityBumpMs == 3_600_000)
        #expect(template.autostartDays == [.monday, .friday])

        let olderJSON = json
            .replacingOccurrences(of: #""allow_user_autostart":true,"#, with: "")
            .replacingOccurrences(of: #""autostart_requirement":{"days_of_week":["monday","Friday"]},"#, with: "")
        let older = try WireJSON.decoder.decode(Template.self, from: Data(olderJSON.utf8))
        #expect(older.autostartDays == Set(Weekday.allCases))
        #expect(older.allowUserAutostart == nil)
    }

    @Test("A preview parameter keeps the read-only screen's fields and defaults the ones an older server omits")
    func previewParameterFullDecode() throws {
        let json = #"""
        {"name":"region","display_name":"Region","description":"Where it runs","type":"string","form_type":"dropdown",
         "styling":{"placeholder":"","mask_input":true},"mutable":false,"default_value":{"value":"us","valid":true},"icon":"",
         "options":[{"name":"Europe","description":"Frankfurt","value":{"value":"eu","valid":true},"icon":"/emojis/1f1ea.png"}],
         "validations":[],"required":true,"order":3,"ephemeral":false,"value":{"value":"eu","valid":true},"diagnostics":[]}
        """#
        let parameter = try WireJSON.decoder.decode(PreviewParameter.self, from: Data(json.utf8))
        #expect(parameter.value == NullHCLString(value: "eu", valid: true))
        #expect(parameter.options == [PreviewParameterOption(
            name: "Europe", description: "Frankfurt", value: NullHCLString(value: "eu", valid: true), icon: "/emojis/1f1ea.png"
        )])
        #expect(!parameter.mutable)
        #expect(parameter.required)
        #expect(parameter.order == 3)
        #expect(parameter.formType == "dropdown")
        #expect(parameter.styling.maskInput == true)

        let minimal = try WireJSON.decoder.decode(PreviewParameter.self, from: Data(#"{"name":"size","ephemeral":true}"#.utf8))
        #expect(minimal == PreviewParameter(name: "size", ephemeral: true))
    }

    @Test("Build timings decode stages, including init")
    func timings() throws {
        let json = #"""
        {"provisioner_timings":[{"job_id":"j","started_at":"2026-01-01T00:00:00Z","ended_at":"2026-01-01T00:00:02Z",
          "stage":"init","source":"terraform","action":"create","resource":"docker_volume.home"}],
         "agent_script_timings":[{"started_at":"2026-01-01T00:00:05Z","ended_at":"2026-01-01T00:00:09Z","exit_code":0,
          "stage":"start","status":"ok","display_name":"Startup","workspace_agent_id":"a","workspace_agent_name":"main"}],
         "agent_connection_timings":[{"started_at":"2026-01-01T00:00:03Z","ended_at":"2026-01-01T00:00:04Z",
          "stage":"connect","workspace_agent_id":"a","workspace_agent_name":"main"}]}
        """#
        let timings = try WireJSON.decoder.decode(WorkspaceBuildTimings.self, from: Data(json.utf8))
        #expect(timings.provisionerTimings.first?.stage == .initialize)
        #expect(timings.agentScriptTimings.first?.status == .ok)
        #expect(timings.agentConnectionTimings.first?.stage == .connect)
    }

    @Test("Regions and template versions")
    func regions() throws {
        let regions = try WireJSON.decoder.decode(RegionsResponse.self, from: Data(#"""
        {"regions":[{"id":"r","name":"primary","display_name":"Default","icon_url":"/emojis/1f3e1.png","healthy":true,
          "path_app_url":"https://coder.example.com","wildcard_hostname":"*.apps.example.com"}]}
        """#.utf8))
        #expect(regions.regions.first?.wildcardHostname == "*.apps.example.com")
        let version = try WireJSON.decoder.decode(TemplateVersion.self, from: Data(#"""
        {"id":"tv-2","template_id":"t-1","name":"v2","message":"Adds **GPU** support","archived":false,"readme":""}
        """#.utf8))
        #expect(version.message == "Adds **GPU** support")
    }
}
