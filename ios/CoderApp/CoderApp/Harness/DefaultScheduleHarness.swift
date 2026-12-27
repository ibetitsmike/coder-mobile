#if DEBUG
import CoderAPI
import CoderModels
import DesignKit
import Foundation
import SwiftUI
import WorkspacesFeature

private enum DefaultScheduleFixture: Sendable { case row, empty, both, severalTimes, failing, changed, error }

private actor DefaultScheduleStore {
    var body: [String: JSONValue]
    let fixture: DefaultScheduleFixture
    private var reads = 0

    init(body: [String: JSONValue], fixture: DefaultScheduleFixture) {
        self.body = body; self.fixture = fixture
    }

    func schedule() throws -> [String: JSONValue] {
        reads += 1
        if fixture == .error { throw APIError.http(status: 500, response: nil, body: nil) }
        let answer = body
        if reads == 1, fixture == .changed { body["ttl_ms"] = .number(43_200_000) }
        return answer
    }

    func save(_ body: [String: JSONValue]) throws -> [String: JSONValue] {
        if fixture == .failing { throw APIError.http(status: 500, response: nil, body: nil) }
        self.body = body
        return body
    }
}

@MainActor
enum DefaultScheduleHarness {
    nonisolated static let screenIDs = [
        "Debug-DefaultSchedule-Row", "Debug-DefaultSchedule", "Debug-DefaultSchedule-Both",
        "Debug-DefaultSchedule-SeveralTimes", "Debug-DefaultSchedule-Failing",
        "Debug-DefaultSchedule-Changed", "Debug-DefaultSchedule-Error",
    ]
    private nonisolated static let fixtures: [String: DefaultScheduleFixture] = [
        "Debug-DefaultSchedule-Row": .row, "Debug-DefaultSchedule": .empty,
        "Debug-DefaultSchedule-Both": .both, "Debug-DefaultSchedule-SeveralTimes": .severalTimes,
        "Debug-DefaultSchedule-Failing": .failing, "Debug-DefaultSchedule-Changed": .changed,
        "Debug-DefaultSchedule-Error": .error,
    ]

    static func screen(_ id: String) -> AnyView {
        let fixture = fixtures[id]!
        let rows = WorkspacesHarness.sampleWorkspaces(now: .now).prefix(3).map {
            AgentsHarness.decode(Workspace.self, $0)
        }
        var body: [String: JSONValue] = ["autostart_schedule": .string("")]
        if fixture == .both || fixture == .failing || fixture == .changed {
            body = [
                "autostart_schedule": .string("CRON_TZ=UTC 0 9 * * 1-5"),
                "ttl_ms": .number(28_800_000), "apply_to_existing_workspaces": .bool(true),
                "excluded_workspace_ids": .array([.string(rows[0].id)]),
            ]
        } else if fixture == .severalTimes {
            body["autostart_schedule"] = .string("CRON_TZ=UTC 0,30 9 * * 1-5")
        }
        let store = DefaultScheduleStore(body: body, fixture: fixture)
        let model = DefaultScheduleModel(service: DefaultScheduleService(
            schedule: { try await store.schedule() }, save: { try await store.save($0) }, workspaces: { rows }
        ), timeZone: WorkspaceScheduleModel.deviceTimeZone)
        let view = HarnessSettings(
            route: fixture == .row ? nil : .workspaceSchedule,
            workspaceSchedule: {
                AnyView(DefaultScheduleView(model: model).overlay(alignment: .top) {
                    CoderToastOverlay(toast: Binding(get: { model.toast }, set: { model.toast = $0 }))
                })
            }
        )
        return AnyView(view.onAppear {
            if fixture == .row { model.refresh() }
        })
    }
}
#endif
