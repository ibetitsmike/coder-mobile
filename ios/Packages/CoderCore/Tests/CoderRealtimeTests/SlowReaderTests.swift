import CryptoKit
import Foundation
import Network
import Synchronization
import Testing
@testable import CoderRealtime

@Suite("A reader that is slower than its socket", .timeLimit(.minutes(1)))
struct SlowReaderTests {
    private func connect(_ server: FloodServer) -> AsyncThrowingStream<SocketSignal, any Error> {
        URLSessionWebSocketConnector().connect(URLRequest(url: URL(string: "ws://127.0.0.1:\(server.port)/")!))
    }

    /// The close is there before the reader has taken the frames, and none of them is lost.
    @Test func getsEveryFrameBeforeTheClose() async throws {
        let close = Data([0x88, 0x03, 0x0F, 0xA0]) + Data("7".utf8)
        let server = try await FloodServer.start((0..<40).map { FloodServer.frame(Data("\($0)".utf8)) } + [close])
        defer { server.stop() }
        var frames: [Data] = []
        do {
            for try await signal in connect(server) {
                if case .frame(let frame) = signal { frames.append(frame.data) }
                try await Task.sleep(for: .milliseconds(5))
            }
            Issue.record("The stream ended without the close")
        } catch let closed as SocketClosed {
            #expect(closed == SocketClosed(closeCode: 4000, reason: "7"))
        }
        #expect(frames == (0..<40).map { Data("\($0)".utf8) })
    }

    @Test func makesTheServerWait() async throws {
        let size = 256 * 1024, count = 400
        let server = try await FloodServer.start(Array(repeating: FloodServer.frame(Data(count: size)), count: count))
        defer { server.stop() }
        var frames = 0
        for try await signal in connect(server) {
            guard case .frame(let frame) = signal else { continue }
            #expect(frame.data.count == size)
            frames += 1
            if frames == 1 {
                try await Task.sleep(for: .seconds(1))
                // What the system holds for both ends is a few MB of the 100.
                #expect(server.sent < 80)
            }
            if frames == count { break }
        }
        #expect(frames == count)
    }

    @Test func theQueueHoldsTheWriterBack() async throws {
        let queue = FrameQueue<Int>()
        let pushed = Mutex(0)
        let writer = Task {
            for number in 0..<10 {
                queue.push(number)
                pushed.withLock { $0 += 1 }
                await queue.room()
            }
            queue.finish()
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(pushed.withLock { $0 } == FrameQueue<Int>.capacity)
        var read: [Int] = []
        for await number in queue.stream() { read.append(number) }
        #expect(read == Array(0..<10))
        await writer.value
    }

    @Test(arguments: [false, true])
    func aReaderThatLeavesEndsTheWriter(byCancelling: Bool) async throws {
        let queue = FrameQueue<Int>()
        let ends = Mutex(0)
        queue.setOnEnd { ends.withLock { $0 += 1 } }
        let writer = Task {
            for number in 0..<10 {
                queue.push(number)
                await queue.room()
            }
        }
        var stream: AsyncStream<Int>? = queue.stream()
        if byCancelling {
            let reader = Task { [stream] in
                for await _ in stream! { try? await Task.sleep(for: .seconds(10)) }
            }
            try await Task.sleep(for: .milliseconds(50))
            reader.cancel()
            await reader.value
        }
        stream = nil
        await writer.value
        #expect(ends.withLock { $0 } == 1)
    }

    @Test func aCancelledWriterStopsWaiting() async {
        let queue = FrameQueue<Int>()
        for number in 0..<10 { queue.push(number) }
        let writer = Task { await queue.room() }
        writer.cancel()
        await writer.value
        queue.finish()
        withExtendedLifetime(queue) {}
    }
}

/// Answers the handshake and then sends `messages` as fast as the client takes them.
private final class FloodServer: Sendable {
    let port: UInt16
    private let listener: NWListener
    private let count: Mutex<Int>

    var sent: Int { count.withLock { $0 } }

    private init(port: UInt16, listener: NWListener, count: consuming sending Int) {
        self.port = port
        self.listener = listener
        self.count = Mutex(count)
    }

    static func frame(_ data: Data) -> Data {
        var head = Data([0x82])
        if data.count < 126 {
            head.append(UInt8(data.count))
        } else {
            head.append(127)
            head.append(contentsOf: withUnsafeBytes(of: UInt64(data.count).bigEndian) { Data($0) })
        }
        return head + data
    }

    static func start(_ messages: [Data]) async throws -> FloodServer {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        let server = Mutex<FloodServer?>(nil)
        listener.newConnectionHandler = { connection in
            @Sendable func send(_ index: Int) {
                guard index < messages.count else { return }
                connection.send(content: messages[index], completion: .contentProcessed { error in
                    guard error == nil else { return }
                    server.withLock { $0?.count.withLock { $0 += 1 } }
                    send(index + 1)
                })
            }
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let lines = String(decoding: data ?? Data(), as: UTF8.self).components(separatedBy: "\r\n")
                let key = lines.first { $0.lowercased().hasPrefix("sec-websocket-key: ") }?.dropFirst(19) ?? ""
                let accept = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
                let answer = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
                connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in send(0) })
            }
            connection.start(queue: .global())
        }
        let port: UInt16 = await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { state in
                guard case .ready = state else { return }
                listener.stateUpdateHandler = nil
                continuation.resume(returning: listener.port?.rawValue ?? 0)
            }
            listener.start(queue: .global())
        }
        let result = FloodServer(port: port, listener: listener, count: 0)
        server.withLock { $0 = result }
        return result
    }

    func stop() { listener.cancel() }
}
