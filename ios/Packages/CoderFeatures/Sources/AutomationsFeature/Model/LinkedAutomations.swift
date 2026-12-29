import CoderAPI
import CoderModels
import Foundation
import Observation

/// The automations that send to a chat, and the one that created it.
@MainActor
@Observable
public final class LinkedAutomations {
    @ObservationIgnored private let service: AutomationsService
    @ObservationIgnored private var loadNumber = 0
    @ObservationIgnored private var loadedChatID: String?
    @ObservationIgnored private var loadedOrganizationID: String?
    @ObservationIgnored private var loadedAutomationID: String?

    public private(set) var rows: [Automation]?
    public private(set) var failed = false
    public private(set) var isLoading = false

    public init(service: AutomationsService) {
        self.service = service
    }

    public func load(chatID: String, organizationID: String, automationID: String?) async {
        loadNumber += 1
        let number = loadNumber
        if loadedChatID != chatID || loadedOrganizationID != organizationID || loadedAutomationID != automationID {
            loadedChatID = chatID
            loadedOrganizationID = organizationID
            loadedAutomationID = automationID
            rows = nil
            failed = false
        }
        isLoading = true
        defer {
            if number == loadNumber { isLoading = false }
        }

        do {
            let list = try await service.list(organizationID, AutomationFilter())
            guard number == loadNumber, !Task.isCancelled else { return }
            rows = list.filter { row in
                if row.id == automationID { return true }
                guard case .existingChat(let id, _, _, _) = row.target else { return false }
                return id == chatID
            }
            failed = false
        } catch {
            guard number == loadNumber, !Task.isCancelled else { return }
            if isAutomationCancellation(error) { return }
            if (error as? APIError)?.status == 404 {
                rows = []
                failed = false
            } else {
                failed = true
            }
        }
    }
}
