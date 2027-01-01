@testable import CoderAPI
import Foundation
import Testing

/// Answers `/<count>` with that many bytes in parts, and `/endless` until it is stopped.
private final class LongStub: URLProtocol, @unchecked Sendable {
    private static let part = Data(repeating: 32, count: 64 * 1024)
    private let isStopped = LockedValue(false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { isStopped.value = true }

    // Every stub shares the loading thread, which also has to hear of the end of a request.
    override func startLoading() {
        DispatchQueue.global().async { [self] in load() }
    }

    private func load() {
        let url = request.url!
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        var left = Int(url.lastPathComponent) ?? .max
        while left > 0, !isStopped.value {
            client?.urlProtocol(self, didLoad: Self.part.prefix(left))
            left -= min(left, Self.part.count)
            if url.lastPathComponent == "endless" { Thread.sleep(forTimeInterval: 0.001) }
        }
        if !isStopped.value { client?.urlProtocolDidFinishLoading(self) }
    }
}

@Suite("The longest body of an answer", .timeLimit(.minutes(1)))
struct ResponseLimitTests {
    private let transport: URLSessionTransport = {
        let configuration = APIClient.sessionConfiguration()
        configuration.protocolClasses = [LongStub.self]
        return URLSessionTransport(session: URLSession(configuration: configuration))
    }()

    private func request(_ path: String) -> URLRequest { URLRequest(url: URL(string: "https://one.test/\(path)")!) }

    private func code(_ task: Task<(Data, HTTPURLResponse), any Error>) async -> URLError.Code? {
        do { _ = try await task.value } catch { return (error as? URLError)?.code }
        return nil
    }

    @Test(arguments: [0, 1, 200_000])
    func aBodyAtTheLimitArrivesWhole(count: Int) async throws {
        let (data, response) = try await transport.send(request("\(count)"), limit: count, onBodySent: nil)
        #expect(data.count == count && response.statusCode == 200)
    }

    @Test(arguments: ["200001", "endless"])
    func aLongerBodyEndsTheRequest(path: String) async {
        await #expect(throws: URLError(.dataLengthExceedsMaximum)) {
            try await transport.send(request(path), limit: 200_000, onBodySent: nil)
        }
    }

    @Test func aPlainSendHasTheStandardLimit() async throws {
        #expect(try await transport.send(request("\(ResponseLimit.standard)")).0.count == ResponseLimit.standard)
        await #expect(throws: URLError(.dataLengthExceedsMaximum)) {
            try await transport.send(request("\(ResponseLimit.standard + 1)"))
        }
    }

    @Test func aCancelledRequestEnds() async {
        let waiting = Task { try await transport.send(request("endless"), limit: .max, onBodySent: nil) }
        try? await Task.sleep(for: .milliseconds(50))
        waiting.cancel()
        #expect(await code(waiting) == .cancelled)

        let early = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await transport.send(request("endless"), limit: .max, onBodySent: nil)
        }
        #expect(await code(early) == .cancelled)
    }

    @Test func aRequestForAPageFailsLikeABrokenAnswer() async throws {
        let client = APIClient(baseURL: URL(string: "https://one.test")!, credentials: nil, transport: transport)
        func request(_ limit: Int) -> APIRequest<Data> {
            APIRequest(method: .get, path: "/1000", decoding: .data, requiresAuth: false, responseLimit: limit)
        }
        #expect(try await client.send(request(1000)).count == 1000)
        await #expect(throws: APIError.decoding(description: "The answer is longer than 999 bytes.")) {
            try await client.send(request(999))
        }
        #expect(API.getChatFile(fileID: "a").responseLimit == ResponseLimit.chatFile)
    }
}
