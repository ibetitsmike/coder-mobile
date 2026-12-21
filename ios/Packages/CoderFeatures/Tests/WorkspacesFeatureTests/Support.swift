import CoderModels
import CoderTestSupport
import Foundation
import Testing

extension Fixture {
    static func decode<T: Decodable>(_ type: T.Type, _ endpoint: String, _ name: String) throws -> T {
        let data = try Data(contentsOf: root.appendingPathComponent(endpoint).appendingPathComponent("\(name).json"))
        return try WireJSON.decoder.decode(T.self, from: data)
    }

    /// The captured running workspace with test overrides applied.
    static func workspace(_ overrides: (inout Workspace) -> Void = { _ in }) throws -> Workspace {
        var workspace = try decode(Workspace.self, "workspace-detail", "captured-local")
        overrides(&workspace)
        return workspace
    }
}

func decodeJSON<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
    try WireJSON.decoder.decode(T.self, from: JSONSerialization.data(withJSONObject: object))
}

func timestamp(_ date: Date) -> Timestamp {
    Timestamp(date: date)
}

let referenceNow = Date(timeIntervalSince1970: 1_795_000_000)

/// Records the requests a stub service received.
final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []

    func append(_ entry: String) { lock.withLock { entries.append(entry) } }
    var calls: [String] { lock.withLock { entries } }
}

/// Answers build polls from a script, repeating the last status.
final class BuildScript: @unchecked Sendable {
    private let lock = NSLock()
    private var statuses: [Int: [ProvisionerJobStatus]]

    init(_ statuses: [Int: [ProvisionerJobStatus]]) { self.statuses = statuses }

    func next(_ number: Int) -> ProvisionerJobStatus {
        lock.withLock {
            guard var queue = statuses[number], !queue.isEmpty else { return .succeeded }
            let status = queue.count > 1 ? queue.removeFirst() : queue[0]
            statuses[number] = queue
            return status
        }
    }
}

func build(from workspace: Workspace, number: Int, transition: WorkspaceTransition, job: ProvisionerJobStatus = .pending, offset: TimeInterval = 60) -> WorkspaceBuild {
    var build = workspace.latestBuild
    build.id = "build-\(number)"
    build.buildNumber = number
    build.transition = transition
    build.job.status = job
    build.updatedAt = Timestamp(date: workspace.latestBuild.updatedAt.date.addingTimeInterval(offset))
    return build
}

/// Waits for a condition the model reaches through its own tasks.
@MainActor
func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<1000 {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(2))
    }
    Issue.record("condition not reached", sourceLocation: sourceLocation)
}
