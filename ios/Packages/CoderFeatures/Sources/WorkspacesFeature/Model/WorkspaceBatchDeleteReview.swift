import CoderModels
import Foundation

/// The three steps of `BatchDeleteConfirmation.tsx:23-60`. A button carries
/// the review and step it showed, not whatever is current when the tap lands.
public struct WorkspaceBatchDeleteReview {
    enum Step { case consequences, workspaces, resources }

    struct ResourceGroup: Identifiable {
        let type: String
        let count: Int
        var id: String { type }
    }

    let id = UUID()
    let targets: [Workspace]
    let selection: Set<String>
    let query: String
    var step: Step = .consequences

    var ownerCount: Int { Set(targets.map(\.ownerID)).count }
    var lastUsed: Date? { targets.map(\.lastUsedAt.date).max() }
    var resourceCount: Int { targets.reduce(0) { $0 + $1.latestBuild.resources.count } }

    /// Count every resource, even hidden ones, in first-seen type order
    /// (`BatchDeleteConfirmation.tsx:185-217`).
    var groups: [ResourceGroup] {
        var types: [String] = []
        var counts: [String: Int] = [:]
        for workspace in targets {
            for resource in workspace.latestBuild.resources {
                if counts[resource.type] == nil { types.append(resource.type) }
                counts[resource.type, default: 0] += 1
            }
        }
        return types.map { ResourceGroup(type: $0, count: counts[$0, default: 0]) }
    }

    var title: String { L10n.plural("batch.delete.title", targets.count) }
    var buttonTitle: String {
        switch step {
        case .consequences: L10n.string("batch.delete.review")
        case .workspaces: L10n.plural("batch.delete.confirm", targets.count)
        case .resources: L10n.format("batch.delete.submit", title, L10n.plural("batch.delete.resources", resourceCount))
        }
    }

    /// A renamed or replaced resource resets the review. Agent telemetry
    /// and row order do not: `workspaceresources.sql:9-23` has no ORDER BY.
    static func matches(_ reviewed: Workspace, _ current: Workspace) -> Bool {
        reviewed.id == current.id && reviewed.name == current.name && reviewed.ownerID == current.ownerID
            && reviewed.ownerName == current.ownerName && reviewed.latestBuild.id == current.latestBuild.id
            && resources(of: reviewed) == resources(of: current)
    }

    private struct Resource: Hashable {
        let id: String
        let type: String
        let name: String
    }

    private static func resources(of workspace: Workspace) -> [Resource: Int] {
        var counts: [Resource: Int] = [:]
        for resource in workspace.latestBuild.resources {
            counts[Resource(id: resource.id, type: resource.type, name: resource.name), default: 0] += 1
        }
        return counts
    }
}
