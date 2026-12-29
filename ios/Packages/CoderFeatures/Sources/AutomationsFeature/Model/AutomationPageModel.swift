import CoderAPI
import CoderModels
import Foundation
import Observation

@MainActor
@Observable
public final class AutomationPageModel {
    public enum ResolvedName: Hashable, Sendable {
        case name(String), missing
    }

    @ObservationIgnored private let ref: AutomationRef
    @ObservationIgnored private let service: AutomationsService
    @ObservationIgnored private var namesTarget: AutomationTarget?
    @ObservationIgnored private var refreshCount = 0
    @ObservationIgnored private var acceptedNumber = 0

    public private(set) var automation: Automation?
    public private(set) var failed = false
    public private(set) var isGone = false
    public private(set) var isUnavailable = false
    public private(set) var modelName: ResolvedName?
    public private(set) var projectName: ResolvedName?

    public init(ref: AutomationRef, known: Automation?, service: AutomationsService) {
        self.ref = ref
        self.service = service
        automation = known
    }

    public func refresh() async {
        refreshCount += 1
        let number = refreshCount
        guard !isGone else { return }
        do {
            let loaded = try await service.automation(ref)
            guard !Task.isCancelled else { return }
            await adopt(loaded, number: number)
        } catch {
            guard !Task.isCancelled, !isAutomationCancellation(error) else { return }
            guard (error as? APIError)?.status == 404 else {
                guard accept(number) else { return }
                failed = true
                return
            }
            await loadMissing(number: number)
        }
    }

    private func loadMissing(number: Int) async {
        do {
            let rows = try await service.list(ref.organizationID, AutomationFilter())
            guard !Task.isCancelled else { return }
            if let row = rows.first(where: { $0.id == ref.id }) {
                await adopt(row, number: number)
            } else {
                guard accept(number) else { return }
                isGone = true
                failed = false
            }
        } catch {
            guard !Task.isCancelled, !isAutomationCancellation(error) else { return }
            guard accept(number) else { return }
            if (error as? APIError)?.status == 404 {
                isUnavailable = true
                failed = false
            } else {
                failed = true
            }
        }
    }

    private func accept(_ number: Int) -> Bool {
        guard number > acceptedNumber else { return false }
        acceptedNumber = number
        return true
    }

    private func adopt(_ loaded: Automation, number: Int) async {
        guard accept(number) else { return }
        if namesTarget != loaded.target {
            modelName = nil
            projectName = nil
            namesTarget = loaded.target
        }
        automation = loaded
        failed = false
        isUnavailable = false

        guard case .newChat(let modelID, let projectID) = loaded.target else {
            modelName = nil
            projectName = nil
            return
        }
        if let modelID, modelName == nil {
            do {
                let name = try await service.modelName(ref.organizationID, modelID)
                guard !Task.isCancelled, namesTarget == loaded.target else { return }
                modelName = name.map(ResolvedName.name) ?? .missing
            } catch {
                guard !Task.isCancelled, !isAutomationCancellation(error) else { return }
            }
        } else if modelID == nil {
            modelName = .missing
        }
        guard !Task.isCancelled else { return }
        guard let projectID, projectName == nil else { return }
        do {
            let name = try await service.projectName(projectID)
            guard !Task.isCancelled, namesTarget == loaded.target else { return }
            projectName = name.map(ResolvedName.name) ?? .missing
        } catch {
            guard !Task.isCancelled, !isAutomationCancellation(error) else { return }
        }
    }

    public func poll() async {
        await refresh()
        while !Task.isCancelled, !isGone {
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                return
            }
            guard !Task.isCancelled, !isGone else { return }
            await refresh()
        }
    }
}
