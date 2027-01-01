import CoderAPI
import CoderModels
import Foundation
import Network
import Testing
@testable import PortsFeature

@Suite("Region latency check", .serialized)
struct LatencyProbeTests {
    @Test func measuresServerDelay() async throws {
        let server = try await LatencyServer(delay: .milliseconds(300))
        let latency = try #require(await LatencyProbe.live(allowsHTTP: true).measure(server.region))

        #expect(latency.accurate)
        #expect(latency.milliseconds >= 250)
        #expect(latency.milliseconds < 5000)
    }

    @Test(arguments: [0, 1])
    func aLongAnswerHasNoLatency(over: Int) async {
        let body = AsyncStream<UInt8> { continuation in
            for _ in 0..<ResponseLimit.signIn + over { continuation.yield(0) }
            continuation.finish()
        }
        #expect(await LatencyProbe.isShort(body) == (over == 0))
    }

    @Test func sendsLatencyHeaderWithoutCredentials() async throws {
        let server = try await LatencyServer(delay: .zero)
        // A cookie the shared storage holds for the proxy's host must not go.
        let cookie = try #require(HTTPCookie(properties: [
            .name: "coder_session_token", .value: "secret", .domain: "127.0.0.1", .path: "/",
        ]))
        HTTPCookieStorage.shared.setCookie(cookie)
        defer { HTTPCookieStorage.shared.deleteCookie(cookie) }

        _ = await LatencyProbe.live(allowsHTTP: true).measure(server.region)

        let head = try #require(server.requests.first).lowercased()
        #expect(head.hasPrefix("get /latency-check?cache_bust="))
        #expect(head.contains("x-latency-check: true"))
        #expect(!head.contains("authorization:"))
        #expect(!head.contains("coder-session-token"))
        #expect(!head.contains("cookie:"))
        #expect(!head.contains("secret"))
    }

    @Test func checkURLUsesTheRegionOrigin() throws {
        let region = Region(
            id: "r", name: "sydney", displayName: "Sydney", healthy: true,
            pathAppURL: "https://sydney.example.com/some/path/", wildcardHostname: ""
        )
        let request = try #require(LatencyProbe.checkRequest(region, cacheBust: "AAAAAAAA"))
        #expect(request.url?.absoluteString == "https://sydney.example.com/latency-check?cache_bust=AAAAAAAA")
        #expect(request.value(forHTTPHeaderField: "X-LATENCY-CHECK") == "true")
        #expect(!request.httpShouldHandleCookies)
        #expect(LatencyProbe.checkRequest(Region(id: "p", name: "primary", displayName: "", healthy: true, pathAppURL: "", wildcardHostname: "")) == nil)
    }

    @Test(arguments: [
        ("https://a.example.com", true, true), ("http://192.168.1.1", false, true), ("http://printer.local", false, true),
        ("ftp://a.example.com", false, false), ("https://user:pw@a.example.com", false, false),
    ])
    func onlyAnAddressOfTheDeploymentsKindIsChecked(address: String, overHTTPS: Bool, overHTTP: Bool) {
        let region = Region(id: "r", name: "r", displayName: "", healthy: true, pathAppURL: address, wildcardHostname: "")
        #expect((LatencyProbe.checkRequest(region) != nil) == overHTTPS)
        #expect((LatencyProbe.checkRequest(region, allowsHTTP: true) != nil) == overHTTP)
    }

    @Test func aRedirectIsNotFollowed() async throws {
        let target = try await LatencyServer(delay: .zero)
        let server = try await LatencyServer(delay: .zero, redirect: "http://127.0.0.1:\(target.port)/")
        #expect(await LatencyProbe.live(allowsHTTP: true).measure(server.region) != nil)
        #expect(server.requests.count == 1)
        #expect(target.requests.isEmpty)
    }
}

/// A loopback HTTP server that answers every request after `delay` and
/// keeps each request's head.
final class LatencyServer: @unchecked Sendable {
    private let listener: NWListener
    private let recorded = LockedValue<[String]>([])
    let port: UInt16

    var requests: [String] { recorded.value }

    var region: Region {
        Region(id: "local", name: "local", displayName: "Local", healthy: true, pathAppURL: "http://127.0.0.1:\(port)", wildcardHostname: "")
    }

    init(delay: Duration, redirect: String? = nil) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let recorded = recorded
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                recorded.withLock { $0.append(String(decoding: data ?? Data(), as: UTF8.self)) }
                DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(Int(delay / .milliseconds(1)))) {
                    let status = redirect.map { "302 Found\r\nLocation: \($0)" } ?? "200 OK"
                    let response = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }
        let ready = AsyncStream<UInt16> { continuation in
            listener.stateUpdateHandler = { state in
                if case .ready = state, let port = listener.port?.rawValue { continuation.yield(port); continuation.finish() }
            }
        }
        listener.start(queue: .global())
        var iterator = ready.makeAsyncIterator()
        port = await iterator.next() ?? 0
        self.listener = listener
    }

    deinit { listener.cancel() }
}
