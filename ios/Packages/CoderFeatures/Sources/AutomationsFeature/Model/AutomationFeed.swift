import CoderAPI
import CoderModels
import Foundation
import Observation

private func isAutomationCancellation(_ error: any Error) -> Bool {
    if error is CancellationError { return true }
    if case APIError.transport(let code, _) = error { return code == NSURLErrorCancelled }
    return (error as? URLError)?.code == .cancelled
}

@MainActor
@Observable
public final class AutomationFeed {
    @ObservationIgnored private let service: AutomationsService
    @ObservationIgnored private var generation = 0
    private var hasReadOrganizations = false

    public private(set) var organizations: [Organization] = []
    public private(set) var organizationsFailed = false
    public var filter = AutomationFilter() {
        didSet {
            if filter != oldValue { generation += 1 }
        }
    }
    public var organizationID: String? {
        didSet {
            if organizationID != oldValue { generation += 1 }
        }
    }

    private var results: [String: Result] = [:]
    private var access: [String: AutomationAccess] = [:]
    public private(set) var accessFailed = false

    public init(service: AutomationsService) {
        self.service = service
    }

    private struct Result {
        var filter: AutomationFilter
        var rows: [Automation]
        var failed: Bool
        var isMissing: Bool
    }

    public var shownOrganizations: [Organization] {
        guard let organizationID else { return organizations }
        return organizations.filter { $0.id == organizationID }
    }

    public func rows(of organizationID: String) -> [Automation] {
        guard let result = results[organizationID] else { return [] }
        if result.filter == filter { return result.rows }
        guard !results.values.contains(where: { $0.filter == filter }) else { return [] }
        return result.rows
    }

    public var rows: [Automation] {
        shownOrganizations.flatMap { rows(of: $0.id) }
    }

    public var failedOrganizations: [Organization] {
        shownOrganizations.filter { organization in
            guard let result = results[organization.id] else { return false }
            return result.filter == filter && result.failed
        }
    }

    public var isLoaded: Bool {
        guard hasReadOrganizations, !organizationsFailed else { return false }
        return shownOrganizations.allSatisfy { organization in
            guard let result = results[organization.id] else { return false }
            return result.filter == filter
        }
    }

    public var isUnavailable: Bool {
        let shown = shownOrganizations
        guard !shown.isEmpty else { return false }
        return shown.allSatisfy { organization in
            guard let result = results[organization.id] else { return false }
            return result.filter == filter && result.isMissing
        }
    }

    public func access(for automation: Automation) -> AutomationAccess? {
        access[Self.accessKey(automation)]
    }

    public func refresh() async {
        let start = generation
        let requestedFilter = filter
        let service = service

        do {
            let loaded = try await service.organizations()
            guard generation == start, !Task.isCancelled else { return }
            organizations = Self.sortedOrganizations(loaded)
            hasReadOrganizations = true
            organizationsFailed = false
        } catch {
            guard generation == start, !Task.isCancelled else { return }
            if isAutomationCancellation(error) { return }
            if !hasReadOrganizations {
                organizationsFailed = true
                return
            }
        }

        let requestedOrganizations = shownOrganizations
        await withTaskGroup(of: (String, Swift.Result<[Automation], any Error>).self) { group in
            for organization in requestedOrganizations {
                group.addTask {
                    do {
                        let rows = try await service.list(organization.id, requestedFilter)
                        guard !Task.isCancelled else { return (organization.id, .failure(CancellationError())) }
                        return (organization.id, .success(rows))
                    } catch {
                        if Task.isCancelled { return (organization.id, .failure(CancellationError())) }
                        return (organization.id, .failure(error))
                    }
                }
            }
            for await (id, result) in group {
                guard generation == start, !Task.isCancelled else { return }
                switch result {
                case .success(let rows):
                    results[id] = Result(filter: requestedFilter, rows: rows, failed: false, isMissing: false)
                case .failure(let error):
                    if isAutomationCancellation(error) { continue }
                    if (error as? APIError)?.status == 404 {
                        results[id] = Result(filter: requestedFilter, rows: [], failed: false, isMissing: true)
                    } else {
                        let previous = results[id]
                        let rows = previous?.filter == requestedFilter ? previous?.rows ?? [] : []
                        results[id] = Result(filter: requestedFilter, rows: rows, failed: true, isMissing: false)
                    }
                }
            }
        }
        guard generation == start, !Task.isCancelled else { return }

        let missing = missingAccessRows(rows)
        guard !missing.isEmpty else {
            accessFailed = false
            return
        }
        do {
            let response = try await service.authorize(AuthorizationRequest.automationPermissions(missing))
            guard generation == start, !Task.isCancelled else { return }
            for automation in missing {
                access[Self.accessKey(automation)] = AutomationAccess(
                    response,
                    ownerID: automation.ownerID,
                    organizationID: automation.organizationID
                )
            }
            accessFailed = false
        } catch {
            guard generation == start, !Task.isCancelled else { return }
            if isAutomationCancellation(error) { return }
            accessFailed = true
        }
    }

    public func poll() async {
        await refresh()
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await refresh()
        }
    }

    private static func sortedOrganizations(_ value: [Organization]) -> [Organization] {
        value.sorted { left, right in
            if left.isDefault != right.isDefault { return left.isDefault }
            return Self.label(left).localizedCaseInsensitiveCompare(Self.label(right)) == .orderedAscending
        }
    }

    private static func label(_ organization: Organization) -> String {
        organization.displayName.isEmpty ? organization.name : organization.displayName
    }

    private static func accessKey(_ automation: Automation) -> String {
        "\(automation.ownerID):\(automation.organizationID)"
    }

    private func missingAccessRows(_ rows: [Automation]) -> [Automation] {
        var missing: [Automation] = []
        var keys: Set<String> = []
        for automation in rows {
            let key = Self.accessKey(automation)
            guard access[key] == nil, !keys.contains(key) else { continue }
            keys.insert(key)
            missing.append(automation)
        }
        return missing
    }
}
