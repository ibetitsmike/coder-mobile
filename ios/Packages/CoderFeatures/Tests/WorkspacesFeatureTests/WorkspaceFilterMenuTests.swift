import CoderModels
import Foundation
import QueryCache
import Testing
@testable import WorkspacesFeature

@Suite struct WorkspaceFilterMenuTests {
    @Test func menuOptionsIncludeUniqueNamesAndCurrentValue() {
        let names = ["b", "a", "b"]
        #expect(WorkspaceFilterSheet.menuOptions(names, current: nil) == [nil, "b", "a"])
        #expect(WorkspaceFilterSheet.menuOptions(names, current: "a") == [nil, "b", "a"])
        #expect(WorkspaceFilterSheet.menuOptions(names, current: "c") == [nil, "b", "a", "c"])
        #expect(WorkspaceFilterSheet.menuOptions([], current: "c") == [nil, "c"])
    }

    @MainActor @Test func ownersAreSearchedOnlyWithTheRightToReadUsers() async throws {
        var service = WorkspacesService(
            workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) },
            workspace: { _, _ in throw URLError(.unsupportedURL) }
        )
        let refused = WorkspacesListModel(cache: QueryCache(), service: service, canUseAgents: false)
        await refused.checkOwnerSearch()
        #expect(!refused.canSearchOwners)

        service.canViewUsers = { true }
        service.users = { [MinimalUser(id: "u-1", username: $0)] }
        let model = WorkspacesListModel(cache: QueryCache(), service: service, canUseAgents: false)
        await model.checkOwnerSearch()
        #expect(model.canSearchOwners)
        #expect(try await model.searchOwners(" alex ").map(\.username) == ["alex"])
        #expect(model.chosenOwner == nil)
        model.chooseOwner("alex")
        #expect(model.query == "owner:alex")
        #expect(model.chosenOwner == "alex")
        // With shared workspaces the key is `user`, and stays it.
        model.setQuery("user:alex")
        #expect(model.chosenOwner == "alex")
        model.chooseOwner("morgan")
        #expect(model.query == "user:morgan")
    }
}
