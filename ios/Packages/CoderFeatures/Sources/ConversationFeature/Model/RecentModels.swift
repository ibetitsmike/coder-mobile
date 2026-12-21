import Foundation

/// The models this user last sent a message with on this device, newest
/// first: the model picker's "Recent" (DECISIONS D89-2). It has no web
/// equivalent, so it is kept per user on the device only. Model config IDs
/// are UUIDs, so another deployment's IDs match no option and drop out.
public enum RecentModels {
    static let limit = 3

    public static func key(userID: String?) -> String { "coder.recent-models.\(userID ?? "")" }

    static func read(_ storage: DraftStorage, userID: String?) -> [String] {
        guard let stored = storage.read(key(userID: userID)) else { return [] }
        return stored.split(separator: "\n").map(String.init)
    }

    /// Call only once a message went out with the model.
    static func record(_ modelID: String, in storage: DraftStorage, userID: String?) {
        guard !modelID.isEmpty else { return }
        let ids = [modelID] + read(storage, userID: userID).filter { $0 != modelID }
        storage.write(key(userID: userID), ids.prefix(limit).joined(separator: "\n"))
    }
}
