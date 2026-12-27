import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import WorkspacesFeature

@MainActor
@Suite struct WorkspacesListOfflineTests {
    private func model(
        response: @escaping @Sendable () async throws -> WorkspacesResponse,
        saved: SavedWorkspaceList
    ) -> WorkspacesListModel {
        let service = WorkspacesService(
            workspaces: { _, _, _ in try await response() },
            workspace: { _, _ in throw URLError(.unsupportedURL) }
        )
        let model = WorkspacesListModel(
            cache: QueryCache(), service: service, canUseAgents: false,
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) }
        )
        model.savedList = { saved }
        return model
    }

    private func waitFor(_ condition: @escaping () async -> Bool) async {
        for _ in 0..<1000 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("condition not reached")
    }

    @Test func theSavedListShowsWhileTheServerIsAway() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let workspace = try Fixture.workspace()
        let saved = SavedWorkspaceList(copies: copies)
        await saved.save(WorkspacesResponse(workspaces: [workspace], count: 1))
        let confirmedAt = try #require(await copies.read("workspaces")).confirmedAt
        let model = model(response: { throw APIError.transport(code: -1009, description: "") }, saved: saved)
        model.start()
        await until { model.workspaces?.map(\.name) == [workspace.name] }
        let shown = try #require(model.shownConfirmedAt)
        #expect(abs(shown.timeIntervalSince(confirmedAt)) < 1)
        #expect(model.listed(owner: workspace.ownerName, name: workspace.name)?.workspace.id == workspace.id)
        #expect(model.isStale)
    }

    @Test func theFirstPageIsSaved() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let workspace = try Fixture.workspace()
        let saved = SavedWorkspaceList(copies: copies)
        let response = WorkspacesResponse(workspaces: [workspace], count: 1)
        let model = model(response: { response }, saved: saved)
        model.start()
        await until { model.workspaces?.map(\.name) == [workspace.name] && model.shownConfirmedAt != nil }
        await waitFor { (await saved.load())?.response.workspaces.map(\.name) == [workspace.name] }
        #expect(model.shownConfirmedAt != nil)
        #expect(!model.isStale)
    }

    @Test func aFilteredListIsNotSaved() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let workspace = try Fixture.workspace()
        let saved = SavedWorkspaceList(copies: copies)
        let response = WorkspacesResponse(workspaces: [workspace], count: 1)
        let model = model(response: { response }, saved: saved)
        model.setQuery("owner:me status:running")
        model.start()
        await until { model.workspaces?.map(\.name) == [workspace.name] }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await saved.load() == nil)
    }

    @Test func theSavedListDoesNotReplaceLoadedRows() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = try Fixture.workspace { $0.name = "a" }
        let b = try Fixture.workspace { $0.name = "b" }
        let saved = SavedWorkspaceList(copies: copies)
        await saved.save(WorkspacesResponse(workspaces: [a], count: 1))
        let response = WorkspacesResponse(workspaces: [b], count: 1)
        let model = model(response: { response }, saved: saved)
        model.start()
        await until { model.workspaces?.map(\.name) == [b.name] && model.shownConfirmedAt != nil }
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.workspaces?.map(\.name) == [b.name])
    }
}
