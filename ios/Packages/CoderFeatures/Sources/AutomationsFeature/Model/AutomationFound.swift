import CoderAPI
import CoderModels

enum AutomationFound: Equatable, Sendable {
    case row(Automation), deleted, unavailable
}

extension AutomationsService {
    func find(_ ref: AutomationRef) async throws -> AutomationFound {
        do {
            return .row(try await automation(ref))
        } catch {
            guard (error as? APIError)?.status == 404 else { throw error }
        }

        do {
            let rows = try await list(ref.organizationID, AutomationFilter())
            if let row = rows.first(where: { $0.id == ref.id }) {
                return .row(row)
            }
            return .deleted
        } catch {
            guard (error as? APIError)?.status == 404 else { throw error }
            return .unavailable
        }
    }
}
