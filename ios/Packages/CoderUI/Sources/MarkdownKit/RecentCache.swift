import Synchronization

/// The most recently used values, up to `capacity`, readable from any
/// thread.
final class RecentCache<Key: Hashable & Sendable, Value: Sendable>: Sendable {
    private struct Entries {
        var values: [Key: Value] = [:]
        var order: [Key] = []
    }

    private let capacity: Int
    private let entries = Mutex(Entries())

    init(capacity: Int) {
        self.capacity = capacity
    }

    subscript(key: Key) -> Value? {
        get {
            entries.withLock { entries in
                guard let value = entries.values[key] else { return nil }
                entries.order.removeAll { $0 == key }
                entries.order.append(key)
                return value
            }
        }
        set {
            entries.withLock { entries in
                entries.order.removeAll { $0 == key }
                entries.values[key] = newValue
                guard newValue != nil else { return }
                entries.order.append(key)
                while entries.order.count > capacity {
                    entries.values[entries.order.removeFirst()] = nil
                }
            }
        }
    }
}
