import CoderModels
import Foundation
@testable import WorkspacesFeature

/// The workspace on the stub server; each build request becomes its latest
/// build, as the restart's check before the start reads it.
final class ServerWorkspace: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Workspace

    init(_ workspace: Workspace) { value = workspace }

    var workspace: Workspace { lock.withLock { value } }

    @discardableResult
    func record(_ build: WorkspaceBuild) -> WorkspaceBuild {
        lock.withLock { value.latestBuild = build }
        return build
    }
}

/// A server for the action sequences: stop and start record their builds,
/// and polls answer from the script.
func stubService(_ workspace: Workspace, log: CallLog, script: BuildScript = BuildScript([:]), server: ServerWorkspace? = nil) -> WorkspacesService {
    let server = server ?? ServerWorkspace(workspace)
    var service = WorkspacesService(
        workspaces: { _, _, _ in WorkspacesResponse(workspaces: [server.workspace], count: 1) },
        workspace: { _, _ in server.workspace }
    )
    service.build = { owner, name, number in
        log.append("poll \(number)")
        return build(from: workspace, number: number, transition: .stop, job: script.next(number))
    }
    service.stop = { id in
        log.append("stop \(id)")
        return server.record(build(from: workspace, number: workspace.latestBuild.buildNumber + 1, transition: .stop))
    }
    service.start = { id, version in
        log.append("start \(version)")
        return server.record(build(from: workspace, number: workspace.latestBuild.buildNumber + 2, transition: .start))
    }
    service.changeVersion = { id, version in
        log.append("change \(version)")
        return server.record(build(from: workspace, number: workspace.latestBuild.buildNumber + 2, transition: .start))
    }
    service.delete = { id, orphan in
        log.append("delete \(id)" + (orphan.map { " orphan=\($0)" } ?? ""))
        return build(from: workspace, number: workspace.latestBuild.buildNumber + 1, transition: .delete)
    }
    service.template = { id in
        log.append("template \(id)")
        return Template(id: id, organizationID: "o", organizationName: "coder", name: "t", activeVersionID: "active-version")
    }
    service.cancel = { id, expect in log.append("cancel \(id) \(expect ?? "nil")") }
    return service
}
