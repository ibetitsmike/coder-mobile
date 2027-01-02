public struct ChatOverviewProject {
    let name: String
    let open: () -> Void

    public init(name: String, open: @escaping () -> Void) {
        self.name = name
        self.open = open
    }
}

public struct ChatOverviewAutomations {
    public struct Row: Identifiable, Hashable, Sendable {
        public var id: String
        public var name: String
        public var isScheduled: Bool
        public var isPaused: Bool
        public var createdChat: Bool

        public init(id: String, name: String, isScheduled: Bool, isPaused: Bool, createdChat: Bool) {
            self.id = id
            self.name = name
            self.isScheduled = isScheduled
            self.isPaused = isPaused
            self.createdChat = createdChat
        }
    }

    public var rows: [Row]
    public var failed: Bool
    public var isLoading: Bool
    public var retry: () -> Void
    public var open: (String) -> Void

    public init(
        rows: [Row], failed: Bool, isLoading: Bool, retry: @escaping () -> Void, open: @escaping (String) -> Void
    ) {
        self.rows = rows
        self.failed = failed
        self.isLoading = isLoading
        self.retry = retry
        self.open = open
    }
}
