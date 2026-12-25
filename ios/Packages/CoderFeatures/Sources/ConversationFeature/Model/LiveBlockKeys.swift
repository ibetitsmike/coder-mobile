import CoderModels
import Foundation

/// Keeps the item keys of blocks that rendered live once they complete or
/// paging re-keys them, so an open block keeps its cell and its expansion
/// (`AP/components/ChatConversation/liveBlockItemKeys.ts`).
struct LiveBlockKeys: Hashable, Sendable {
    struct Identity: Hashable, Sendable {
        var itemKey: String
        var firstPieceKey: String?
        var liveWorkOrdinal: Int?
        var startedAt: Date?
        var streamStartedAt: Timestamp?
    }

    var itemKeys: [String: String] = [:]
    var identity: Identity?

    func itemKey(for block: WorkingBlock) -> String { itemKeys[block.key] ?? block.key }

    /// Reconciles until nothing changes. The web sets the result during
    /// render, so React renders again with the same blocks until the keys
    /// settle (`ConversationTimeline.tsx:491-497`), up to its limit of 25
    /// renders.
    func settled(with blocks: [WorkingBlock], streamStartedAt: Timestamp?) -> LiveBlockKeys {
        var keys = self
        for _ in 0..<25 {
            let next = keys.reconciled(with: blocks, streamStartedAt: streamStartedAt)
            if next == keys { break }
            keys = next
        }
        return keys
    }

    /// `reconcileLiveBlockKeys`, except that no two blocks share an item key.
    /// React only warns about that; a collection view aborts the app.
    func reconciled(with blocks: [WorkingBlock], streamStartedAt: Timestamp?) -> LiveBlockKeys {
        var next = self
        // Head ordinals shift when an older page reveals an earlier block of
        // the turn, so a live key passes by name only once nothing continues
        // the live block.
        let liveBlockContinues = identity.map { identity in
            blocks.contains { Self.continues($0, identity, streamStartedAt: streamStartedAt) }
        } ?? false

        // Ordinals shift as history loads and reloads, so a live key can name
        // another block than it did. The first block to hold an item key
        // keeps it.
        var holders: [String: String] = [:]
        for block in blocks {
            guard let itemKey = next.itemKeys[block.key] else { continue }
            if holders[itemKey] == nil { holders[itemKey] = block.key } else { next.itemKeys[block.key] = nil }
        }

        for block in blocks {
            var itemKey = next.itemKeys[block.key]
            if itemKey == nil {
                if let identity = next.identity, Self.continues(block, identity, streamStartedAt: streamStartedAt) {
                    itemKey = identity.itemKey
                } else if block.isLive {
                    itemKey = block.liveKey
                } else if !liveBlockContinues {
                    itemKey = next.itemKeys[block.liveKey]
                }
                if let key = itemKey, holders[key] != nil { itemKey = block.isLive ? Self.unusedKey(block.liveKey, holders) : nil }
                guard let itemKey else { continue }
                next.itemKeys[block.key] = itemKey
                holders[itemKey] = block.key
            }
            guard let itemKey else { continue }

            let firstPieceKey = block.pieceKeys.first
            if block.isLive,
               next.identity?.itemKey != itemKey
                || next.identity?.firstPieceKey != firstPieceKey
                || next.identity?.liveWorkOrdinal != block.liveWorkOrdinal
                || next.identity?.startedAt != block.startedAt
                || next.identity?.streamStartedAt != streamStartedAt {
                next.identity = Identity(
                    itemKey: itemKey,
                    firstPieceKey: firstPieceKey,
                    liveWorkOrdinal: block.liveWorkOrdinal,
                    startedAt: block.startedAt,
                    streamStartedAt: streamStartedAt
                )
            }
        }
        return next
    }

    private static func unusedKey(_ key: String, _ holders: [String: String]) -> String {
        var candidate = key
        var count = 1
        while holders[candidate] != nil {
            count += 1
            candidate = "\(key):\(count)"
        }
        return candidate
    }

    private static func continues(_ block: WorkingBlock, _ identity: Identity, streamStartedAt: Timestamp?) -> Bool {
        // A block keeps its persisted pieces, so once it has one no other
        // block continues it, even a new live block of the same stream.
        if let firstPieceKey = identity.firstPieceKey {
            return block.pieceKeys.contains(firstPieceKey)
        }
        guard let identityStream = identity.streamStartedAt else { return false }
        // Output can close a live-only block mid-stream while the next work
        // opens another, so blocks of one stream match by their work ordinal.
        if identityStream == streamStartedAt {
            return identity.liveWorkOrdinal != nil && block.liveWorkOrdinal == identity.liveWorkOrdinal
        }
        // A live-only block's first persisted step keeps its streamed part
        // timestamps, even when the stream clears in the same render.
        return block.isLive && identity.startedAt != nil && block.startedAt == identity.startedAt
    }
}
