import CoderAuth
import CoderModels
import Foundation

struct PlainCopyKeyStore: CopyKeyStore {
    func wrap(_ dataKey: Data, folder: String) throws -> Data { dataKey }
    func unwrap(_ wrapped: Data, folder: String) throws -> Data { wrapped }
    func delete(folder: String) throws {}
    func folders() throws -> [String] { [] }
}

func makeCopies(opens: Bool = true) throws -> (SavedCopies, URL) {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("saved-list-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let copies = SavedCopies(
        directory: folder, keyStore: PlainCopyKeyStore(), build: "1", isLocked: { false }
    )
    if opens { copies.open() }
    return (copies, folder)
}

func readChats(_ copies: SavedCopies, _ name: String) async throws -> [Chat]? {
    guard let copy = await copies.read(name) else { return nil }
    return try WireJSON.decoder.decode([Chat].self, from: copy.data)
}
