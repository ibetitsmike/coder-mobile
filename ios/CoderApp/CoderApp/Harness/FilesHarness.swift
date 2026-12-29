#if DEBUG
import CoderModels
import CoderRealtime
import Foundation
import QueryCache
import SwiftUI
import Synchronization
import UIKit
import WorkspacesFeature

private enum FilesFixture: Sendable { case normal, empty, failing, windows, blocked }

@MainActor
enum FilesHarness {
    nonisolated static let screenIDs = [
        "Debug-Files", "Debug-Files-Empty", "Debug-Files-Failing",
        "Debug-Files-Windows", "Debug-Files-Blocked",
    ]
    private nonisolated static let fixtures: [String: FilesFixture] = [
        "Debug-Files": .normal, "Debug-Files-Empty": .empty,
        "Debug-Files-Failing": .failing, "Debug-Files-Windows": .windows,
        "Debug-Files-Blocked": .blocked,
    ]

    nonisolated static let sampleConnector: @Sendable () -> FileConnector = {
        FakeFiles(fixture: .normal).connector
    }

    static func screen(_ id: String) -> AnyView {
        AnyView(FilesHarnessView(fixture: fixtures[id]!))
    }
}

@MainActor
private struct FilesHarnessView: View {
    let workspace: Workspace
    let agent: WorkspaceAgent
    @State private var actions: WorkspaceActionsModel
    @State private var fileTransfers: FileTransfers

    init(fixture: FilesFixture) {
        let now = Date()
        let workspace = AgentsHarness.decode(
            Workspace.self, WorkspacesHarness.sampleWorkspaces(now: now)[0]
        )
        var agent = workspace.latestBuild.resources[0].agents![0]
        if fixture == .windows { agent.operatingSystem = "windows" }
        self.workspace = workspace
        self.agent = agent
        let fake = FakeFiles(fixture: fixture)
        let cache = QueryCache()
        let fileTransfers = FileTransfers()
        _fileTransfers = State(initialValue: fileTransfers)
        var service = WorkspacesHarness.service(now: now)
        service.entitlements = { .unlicensed }
        _actions = State(initialValue: WorkspaceActionsModel(
            cache: cache,
            service: service,
            deploymentURL: URL(string: "https://coder.example.com")!,
            isOwner: false,
            currentUserID: AgentsHarness.userID,
            fileConnector: { fake.connector },
            fileTransfers: fileTransfers
        ))
    }

    var body: some View {
        Color.clear
            .workspaceActionsPresentations(actions)
            .onAppear { actions.openFiles(workspace, agent: agent) }
    }
}

private struct FakeEntry: Sendable {
    let path: String
    let kind: String
    let size: Int64
    let modified: Int64
    let data: Data?
    let target: String?

    var name: String { path.split(separator: "/").last.map(String.init) ?? path }
}

private final class FakeFiles: Sendable {
    private struct Upload: Sendable {
        var folder: String
        var data: Data
    }

    private struct State: Sendable {
        var entries: [String: FakeEntry]
        var upload: Upload?
    }

    private final class Connection: Sendable {
        struct Part: Sendable {
            let id: String
            var remaining: Int
            var text: String
        }

        struct State: Sendable {
            var continuation: AsyncStream<RealtimeEvent>.Continuation? = nil
            var waiting = 0
            var part: Part? = nil
        }

        let state = Mutex(State())
    }

    private static let root = "/home/coder/project"
    private let state: Mutex<State>
    private let fixture: FilesFixture

    init(fixture: FilesFixture) {
        self.fixture = fixture
        let root = Self.root
        func make(
            _ path: String, _ kind: String = "f", _ modified: Int64,
            _ data: Data? = nil, size: Int64? = nil, target: String? = nil
        ) -> FakeEntry {
            FakeEntry(
                path: path.isEmpty ? root : "\(root)/\(path)", kind: kind,
                size: size ?? Int64(data?.count ?? 0), modified: modified,
                data: data, target: target.map { "\(root)/\($0)" }
            )
        }
        let jan = Int64(1_767_225_600), feb = Int64(1_769_904_000)
        let mar = Int64(1_772_323_200), apr = Int64(1_775_001_600)
        let may = Int64(1_777_593_600), jun = Int64(1_780_272_000)
        let jul = Int64(1_782_864_000), aug = Int64(1_785_542_400)
        let sep = Int64(1_788_220_800), oct = Int64(1_790_812_800)
        let nov = Int64(1_793_491_200), dec = Int64(1_796_083_200)
        let readme = Data(String(repeating: "# Coder Files\n\nSample Markdown for the Files debug screen.\n", count: 10).utf8)
        let main = Data(String(repeating: "package main\n\nfunc main() {\n\tprintln(\"hello\")\n}\n", count: 8).utf8)
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { context in
            for x in 0..<8 {
                UIColor(red: CGFloat(x) / 7, green: 0.25, blue: 1 - CGFloat(x) / 7, alpha: 1).setFill()
                context.fill(CGRect(x: CGFloat(x), y: 0, width: 1, height: 8))
            }
        }
        let longName = String(repeating: "x", count: 120)
        let items = [
            make("", "d", jan, size: 4096), make(".git", "d", jan, size: 4096),
            make("docs", "d", feb, size: 4096), make("src", "d", mar, size: 4096),
            make("node_modules", "d", apr, size: 4096),
            make("current", "D", may, size: 3, target: "src"),
            make("README.md", "f", jun, readme), make("main.go", "f", jul, main),
            make("Dockerfile", "f", aug, Data("FROM swift:6\nWORKDIR /project\nCOPY . .\nRUN swift build\n".utf8)),
            make("data.bin", "f", sep, Data((0..<2048).map { $0 % 4 == 0 ? UInt8(0) : UInt8(1) })), make("photo.png", "f", oct, photo),
            make(longName, "f", nov, Data("long\n".utf8)),
            make("日本語 メモ.txt", "f", dec, Data("日本語\n".utf8)),
            make("big.log", "f", jan, size: 52 * 1024 * 1024), make("queue", "o", feb),
            make("src/app.go", "f", mar, Data("package app\n".utf8)),
            make("src/util.go", "f", apr, Data("package util\n".utf8)),
            make("docs/guide.md", "f", may, Data("# Guide\n".utf8)),
            make("docs/index.md", "f", jun, Data("# Index\n".utf8)),
        ]
        var entries: [String: FakeEntry] = [:]
        for item in items { entries[item.path] = item }
        if fixture == .empty { entries = entries.filter { key, _ in key == root } }
        self.state = Mutex(State(entries: entries, upload: nil))
    }

    var connector: FileConnector {
        FileConnector(connect: { _, command, outbox in
            let fields = command.split(separator: " ")
            let nonceIndex = fields.firstIndex(of: "coder-mobile-files")!
            let nonce = String(fields[nonceIndex + 1])
            let length = Int(fields[nonceIndex + 2])!
            let connection = Connection()
            return AsyncStream { continuation in
                connection.state.withLock {
                    $0.continuation = continuation
                    $0.waiting = length
                }
                outbox.install { [self] frame in receive(frame, nonce: nonce, connection: connection) }
                continuation.yield(.open)
                continuation.yield(.frame(.binary(Data("\(nonce) load\n".utf8))))
            }
        })
    }

    private func receive(_ frame: SocketFrame, nonce: String, connection: Connection) {
        guard case .binary(let data) = frame,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let text = object["data"] else { return }
        let (continuation, ready, part) = connection.state.withLock { state ->
            (AsyncStream<RealtimeEvent>.Continuation?, Bool, Connection.Part?) in
            if state.waiting > 0 {
                state.waiting -= text.utf8.count
                if state.waiting > 0 { return (nil, false, nil) }
                return (state.continuation, true, nil)
            }
            if var part = state.part {
                part.text += text
                part.remaining -= text.utf8.count
                if part.remaining > 0 {
                    state.part = part
                    return (nil, false, nil)
                }
                state.part = nil
                return (state.continuation, false, part)
            }
            return (state.continuation, false, nil)
        }
        if ready {
            let blocked = fixture == .blocked ? "true" : "false"
            let line = "\(nonce) ready \(Self.encode("/home/coder")) \(Self.encode(Self.root)) \(Self.encode(blocked))\n"
            continuation?.yield(.frame(.binary(Data(line.utf8))))
            return
        }
        if let part {
            guard let decoded = Data(base64Encoded: part.text) else {
                continuation?.yield(.frame(.binary(Data("\(part.id) end failed \n".utf8))))
                return
            }
            state.withLock { state in
                if var upload = state.upload {
                    upload.data.append(decoded)
                    state.upload = upload
                }
            }
            continuation?.yield(.frame(.binary(Data("\(part.id) end ok \n".utf8))))
            return
        }
        guard let continuation else { return }
        let fields = text.dropLast().split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 3 else { return }
        for line in answer(fields, connection: connection) {
            continuation.yield(.frame(.binary(Data((line + "\n").utf8))))
        }
    }

    private func answer(_ fields: [String], connection: Connection) -> [String] {
        let id = fields[0], operation = fields[1]
        if fixture == .failing {
            switch operation {
            case "ls", "count", "rm", "mkdir", "new": return ["\(id) end denied "]
            default: break
            }
        }
        let (entries, upload) = state.withLock { ($0.entries, $0.upload) }
        guard let path = Self.decode(fields[2]) else { return ["\(id) end failed "] }
        switch operation {
        case "part":
            let length = Int(fields[3])!
            connection.state.withLock {
                $0.part = Connection.Part(id: id, remaining: length, text: "")
            }
            return ["\(id) go"]
        case "check":
            guard let upload else { return ["\(id) end failed "] }
            var checksum = Checksum()
            checksum.update(upload.data)
            return ["\(id) sum \(checksum.result())", "\(id) end ok "]
        case "save":
            guard let name = Self.decode(fields[3]) else { return ["\(id) end failed "] }
            return save(id, name: name, mode: fields[4], entries: entries, upload: upload)
        default: break
        }
        guard let entry = entries[path] else { return ["\(id) end gone "] }
        let folder = entry.target ?? path
        switch operation {
        case "ls":
            let limit = Int(fields[3])!
            let selected = Array(children(folder, entries: entries).prefix(limit))
            return listing(id, selected.map { "./\($0.name)" }, selected, pwd: folder)
        case "find":
            let pattern = String(decoding: Data(base64Encoded: fields[4])!, as: UTF8.self)
            let found = descendants(folder, entries: entries).filter { matches($0, pattern: pattern) }
            let limit = Int(fields[3])!
            let selected = Array(found.prefix(limit))
            return listing(id, selected.map { "./\($0.path.dropFirst(folder.count + 1))" }, selected)
        case "at":
            let target = entry.target.flatMap { entries[$0] }
            return listing(id, [entry.path], [entry], target: target)
        case "read":
            let file = entries[entry.target ?? entry.path]!
            guard file.kind == "f" || file.kind == "F" else { return ["\(id) end failed "] }
            let blockSize = Int(fields[3])!, block = Int(fields[4])!
            let offset = block * blockSize
            let count = max(0, min(blockSize, Int(file.size) - offset))
            return ["\(id) data \(contents(file, offset: offset, count: count).base64EncodedString())", "\(id) end ok "]
        case "sum":
            let file = entries[entry.target ?? entry.path]!
            guard file.kind == "f" || file.kind == "F" else { return ["\(id) end failed "] }
            var checksum = Checksum()
            var offset = 0
            while offset < Int(file.size) {
                let data = contents(file, offset: offset, count: min(262_144, Int(file.size) - offset))
                checksum.update(data)
                offset += data.count
            }
            return ["\(id) sum \(checksum.result())", "\(id) end ok "]
        case "count":
            guard let name = Self.decode(fields[3]) else { return ["\(id) end failed "] }
            let target = "\(folder)/\(name)"
            guard entries[target] != nil else { return ["\(id) end gone "] }
            let limit = Int(fields[4])!
            let count = min(limit - 1, descendants(target, entries: entries).count)
            return ["\(id) count \(count)", "\(id) end ok "]
        case "rm":
            guard let name = Self.decode(fields[3]) else { return ["\(id) end failed "] }
            let target = "\(folder)/\(name)"
            guard let removed = entries[target] else { return ["\(id) end gone "] }
            let all = fields.last == "folder"
            if removed.kind == "d" && !all { return ["\(id) end failed "] }
            state.withLock { state in
                if removed.kind == "d" && all {
                    state.entries = state.entries.filter { key, value in
                        key != target && !value.path.hasPrefix(target + "/")
                    }
                } else {
                    state.entries.removeValue(forKey: target)
                }
            }
            return ["\(id) end ok "]
        case "mkdir":
            guard let name = Self.decode(fields[3]) else { return ["\(id) end failed "] }
            let target = "\(folder)/\(name)"
            if entries[target] != nil { return ["\(id) end exists "] }
            let entry = FakeEntry(
                path: target, kind: "d", size: 4096,
                modified: Int64(Date().timeIntervalSince1970), data: nil, target: nil
            )
            state.withLock { $0.entries[target] = entry }
            return ["\(id) end ok "]
        case "new":
            guard Self.decode(fields[3]) != nil else { return ["\(id) end failed "] }
            state.withLock { $0.upload = Upload(folder: folder, data: Data()) }
            return ["\(id) end ok "]
        default:
            return ["\(id) end failed "]
        }
    }

    private func save(
        _ id: String, name: String, mode: String,
        entries: [String: FakeEntry], upload: Upload?
    ) -> [String] {
        guard let upload else { return ["\(id) end failed "] }
        let target = "\(upload.folder)/\(name)"
        if mode == "new", entries[target] != nil { return ["\(id) end exists "] }
        if mode == "replace", let existing = entries[target], existing.kind.first?.isUppercase == true {
            return ["\(id) end link "]
        }
        let data = upload.data
        let entry = FakeEntry(
            path: target, kind: "f", size: Int64(data.count),
            modified: Int64(Date().timeIntervalSince1970), data: data, target: nil
        )
        state.withLock {
            $0.entries[target] = entry
            $0.upload = nil
        }
        return ["\(id) end ok "]
    }

    private func listing(
        _ id: String, _ names: some Sequence<String>, _ entries: [FakeEntry],
        pwd: String? = nil, target: FakeEntry? = nil
    ) -> [String] {
        var lines: [String] = []
        if let pwd { lines.append("\(id) pwd \(Self.encode(pwd))") }
        let nameData = Data(names.flatMap { Array($0.utf8) + [0] })
        let stats = entries.map(stat).joined(separator: "\n") + (entries.isEmpty ? "" : "\n")
        lines.append("\(id) names \(nameData.base64EncodedString())")
        lines.append("\(id) kinds \(entries.map(\.kind).joined())")
        lines.append("\(id) stats \(Data(stats.utf8).base64EncodedString())")
        if let target { lines.append("\(id) target \(Data((stat(target) + "\n").utf8).base64EncodedString())") }
        lines.append("\(id) end ok ")
        return lines
    }

    private func children(_ folder: String, entries: [String: FakeEntry]) -> [FakeEntry] {
        let prefix = folder + "/"
        return entries.values.filter {
            $0.path.hasPrefix(prefix) && !$0.path.dropFirst(prefix.count).contains("/")
        }.sorted { $0.path < $1.path }
    }

    private func descendants(_ folder: String, entries: [String: FakeEntry]) -> [FakeEntry] {
        let prefix = folder + "/"
        return entries.values.filter { $0.path.hasPrefix(prefix) }.sorted { $0.path < $1.path }
    }

    private func matches(_ entry: FakeEntry, pattern: String) -> Bool {
        var needle = "", escaped = false
        for character in pattern {
            if escaped { needle.append(character); escaped = false }
            else if character == "\\" { escaped = true }
            else if character != "*" { needle.append(character) }
        }
        return entry.name.range(of: needle, options: .caseInsensitive) != nil
    }

    private func contents(_ entry: FakeEntry, offset: Int, count: Int) -> Data {
        guard count > 0 else { return Data() }
        if let data = entry.data { return Data(data.dropFirst(offset).prefix(count)) }
        return Data(repeating: 0, count: count)
    }

    private func stat(_ entry: FakeEntry) -> String {
        let mode = entry.kind == "d" || entry.kind == "D" ? "41ed" : entry.kind == "o" || entry.kind == "O" ? "1ff" : "81a4"
        return "\(mode) \(entry.size) \(entry.modified)"
    }

    private static func encode(_ text: String) -> String { Data(text.utf8).base64EncodedString() }
    private static func decode(_ text: String) -> String? {
        guard let data = Data(base64Encoded: text) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

private struct Checksum: Sendable {
    private var crc: UInt32 = 0
    private var length: UInt64 = 0

    mutating func update(_ bytes: Data) {
        bytes.withUnsafeBytes { buffer in
            for byte in buffer { crc = Self.updateByte(crc, byte: byte) }
        }
        length += UInt64(bytes.count)
    }

    func result() -> String {
        var final = crc
        var remaining = length
        while remaining > 0 {
            final = Self.updateByte(final, byte: UInt8(truncatingIfNeeded: remaining))
            remaining >>= 8
        }
        return "\(~final) \(length)"
    }

    private static let table: [UInt32] = (0...255).map { value in
        var crc = UInt32(value) &<< 24
        for _ in 0..<8 { crc = (crc & 0x8000_0000 != 0) ? (crc &<< 1) ^ 0x04C1_1DB7 : crc &<< 1 }
        return crc
    }

    private static func updateByte(_ crc: UInt32, byte: UInt8) -> UInt32 {
        let index = Int(((crc >> 24) ^ UInt32(byte)) & 0xff)
        return (crc &<< 8) ^ table[index]
    }
}
#endif
