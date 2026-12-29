import CoderAPI
import CoderModels
import Observation

public enum AutomationAct: Hashable, Sendable {
    case run, pause, resume, delete
}

public enum AutomationActResult: Hashable, Sendable {
    case ran(AutomationRun), seenRun(AutomationRun), mayHaveRun
    case did(AutomationAct)
    case notDone(AutomationAct, message: String?, detail: String?)
    case savedWithout(missing: Set<AutomationField>, isPaused: Bool)
    case stillAs(AutomationAct), lost(AutomationAct), gone, unavailable
}

public struct AutomationReport: Hashable, Sendable {
    public let name: String
    public let result: AutomationActResult
}

@MainActor
@Observable
public final class AutomationActs {
    @ObservationIgnored private let feed: AutomationFeed

    public private(set) var running: [AutomationRef: AutomationAct] = [:]
    public private(set) var reports: [AutomationRef: AutomationReport] = [:]
    public private(set) var unsureRuns: Set<AutomationRef> = []

    public init(feed: AutomationFeed) {
        self.feed = feed
    }

    public func dismiss(_ ref: AutomationRef) {
        reports[ref] = nil
    }

    public func reportSaved(
        _ automation: Automation, missing: Set<AutomationField>, isPaused: Bool
    ) {
        let ref = automation.ref
        if missing.isEmpty && !isPaused {
            reports[ref] = nil
        } else {
            reports[ref] = AutomationReport(
                name: automation.name,
                result: .savedWithout(missing: missing, isPaused: isPaused)
            )
        }
    }

    public func start(_ automation: Automation, _ act: AutomationAct) {
        let ref = automation.ref
        guard feed.begin(ref) else { return }
        running[ref] = act
        reports[ref] = nil
        Task {
            await perform(automation, act)
            running[ref] = nil
            feed.end(ref)
            await feed.refresh()
        }
    }

    func perform(_ automation: Automation, _ act: AutomationAct) async {
        let ref = automation.ref
        var result: AutomationActResult
        var published = false
        do {
            switch act {
            case .run:
                let run = try await feed.service.run(ref)
                result = .ran(run)
                publish(result, automation: automation)
                published = true
                if let found = try? await feed.service.find(ref), case .row(let row) = found {
                    feed.replace(row)
                }
            case .pause, .resume:
                let wanted = act == .resume
                let updated = try await feed.service.setEnabled(ref, wanted)
                feed.replace(updated)
                result = updated.isEnabled == wanted ? .did(act) : .notDone(act, message: nil, detail: nil)
            case .delete:
                try await feed.service.delete(ref)
                feed.remove(ref)
                result = .did(.delete)
            }
        } catch {
            if let error = error as? APIError, let status = error.status, (400...499).contains(status) {
                result = await rejected(automation, act, error, status: status)
            } else {
                result = await uncertain(automation, act)
            }
        }
        if !published { publish(result, automation: automation) }
    }

    private func rejected(
        _ automation: Automation, _ act: AutomationAct, _ error: APIError, status: Int
    ) async -> AutomationActResult {
        if status == 403 {
            feed.forgetAccess(ownerID: automation.ownerID, organizationID: automation.organizationID)
        }
        let notDone = AutomationActResult.notDone(act, message: error.message, detail: error.detail)
        guard let found = try? await feed.service.find(automation.ref) else {
            return status == 404 ? .lost(act) : notDone
        }
        switch found {
        case .row(let row):
            feed.replace(row)
            return notDone
        case .deleted:
            feed.remove(automation.ref)
            if status != 404 { return notDone }
            return act == .delete ? .did(.delete) : .gone
        case .unavailable:
            return status == 404 ? .unavailable : notDone
        }
    }

    private func uncertain(_ automation: Automation, _ act: AutomationAct) async -> AutomationActResult {
        switch act {
        case .run:
            if let found = try? await feed.service.find(automation.ref) {
                switch found {
                case .row(let row):
                    feed.replace(row)
                    if let lastRun = row.lastRun, isNewer(lastRun, than: automation.lastRun) {
                        return .seenRun(lastRun)
                    }
                case .deleted:
                    feed.remove(automation.ref)
                case .unavailable:
                    break
                }
            }
            return .mayHaveRun
        case .pause, .resume:
            guard let found = try? await feed.service.find(automation.ref) else { return .lost(act) }
            switch found {
            case .row(let row):
                feed.replace(row)
                let wanted = act == .resume
                return row.isEnabled == wanted ? .did(act) : .stillAs(act)
            case .deleted:
                feed.remove(automation.ref)
                return .gone
            case .unavailable:
                return .lost(act)
            }
        case .delete:
            guard let found = try? await feed.service.find(automation.ref) else { return .lost(.delete) }
            switch found {
            case .deleted:
                feed.remove(automation.ref)
                return .did(.delete)
            case .row(let row):
                feed.replace(row)
                return .stillAs(.delete)
            case .unavailable:
                return .lost(.delete)
            }
        }
    }

    private func isNewer(_ new: AutomationRun, than old: AutomationRun?) -> Bool {
        guard let old else { return true }
        if let newAt = new.at, let oldAt = old.at {
            return newAt > oldAt
        }
        return new.at != nil && old.at == nil
    }

    private func publish(_ result: AutomationActResult, automation: Automation) {
        let ref = automation.ref
        switch result {
        case .ran:
            unsureRuns.remove(ref)
        case .mayHaveRun, .seenRun:
            unsureRuns.insert(ref)
        default:
            break
        }
        switch result {
        case .did(.pause), .did(.resume):
            reports[ref] = nil
        default:
            reports[ref] = AutomationReport(name: automation.name, result: result)
        }
    }
}
