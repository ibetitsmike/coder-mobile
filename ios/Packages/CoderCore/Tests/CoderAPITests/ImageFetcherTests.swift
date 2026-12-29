import CoderModels
import Foundation
import Testing
@testable import CoderAPI

/// Serves scripted responses by URL and records every request it sees.
private final class ImageStub: URLProtocol, @unchecked Sendable {
    enum Reply {
        case body(status: Int, Data, length: Int? = nil)
        case redirect(to: String)
    }

    nonisolated(unsafe) static var replies: [String: Reply] = [:]
    nonisolated(unsafe) static var seen: [URLRequest] = []
    static let lock = NSLock()

    static func serve(_ url: String, _ reply: Reply) { lock.withLock { replies[url] = reply } }
    static func requests(to host: String) -> [URLRequest] { lock.withLock { seen.filter { $0.url?.host() == host } } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let reply = Self.lock.withLock {
            Self.seen.append(request)
            return Self.replies[url.absoluteString]
        }
        switch reply {
        case .redirect(let target)?:
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": target])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: target)!), redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case .body(let status, let data, let length)?:
            var headers = ["Content-Type": "image/png"]
            if let length { headers["Content-Length"] = String(length) }
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case nil:
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
        }
    }

    override func stopLoading() {}
}

@Suite("Markdown image fetches")
struct ImageFetcherTests {
    private func fetcher(_ origin: String, limit: Int = 1024) -> ImageFetcher {
        let configuration = APIClient.sessionConfiguration()
        configuration.protocolClasses = [ImageStub.self]
        return ImageFetcher(origin: URL(string: origin)!, token: { "secret" }, configuration: configuration, byteLimit: limit)
    }

    private static let file = "/api/v2/chats/files/4f7d1c1e-6a53-4b3a-9f0e-0d6a4c0f2b11"

    @Test("A chat file carries the token, also after a redirect to another chat file")
    func chatFile() async throws {
        let next = "/api/v2/chats/files/00000000-0000-4000-8000-000000000002"
        ImageStub.serve("https://a1.example.com" + Self.file, .redirect(to: "https://a1.example.com" + next))
        ImageStub.serve("https://a1.example.com" + next, .body(status: 200, Data([1, 2, 3])))
        let data = try await fetcher("https://a1.example.com").fetchSameOrigin(URL(string: "https://a1.example.com" + Self.file)!)
        #expect(data == Data([1, 2, 3]))
        let requests = ImageStub.requests(to: "a1.example.com")
        #expect(requests.count == 2)
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer secret" })
    }

    @Test("Everything else on the deployment is fetched without the token", arguments: [
        "/icon/docker.svg",
        "/@jordan/dev.main/apps/web/x.png",
        "/api/v2/users/me",
        "/api/v2/chats/files/../../../../@jordan/dev.main/apps/web/x.png",
        "/api/v2/chats/files/%2e%2e%2f%2e%2e%2f@jordan/dev.main/apps/web/x.png",
        file + "/../x.png",
        file + "%2f..%2fx.png",
    ])
    func noToken(path: String) async throws {
        let host = "a\(UUID().uuidString.lowercased()).example.com"
        let url = try #require(URL(string: "https://\(host)\(path)"))
        ImageStub.serve(url.absoluteString, .body(status: 200, Data([1])))
        _ = try? await fetcher("https://\(host)").fetchSameOrigin(url)
        let requests = ImageStub.requests(to: host)
        #expect(!requests.isEmpty)
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
    }

    @Test("A chat file's redirect to a workspace app loses the token")
    func redirectToAnApp() async throws {
        let app = "https://a8.example.com/@jordan/dev.main/apps/web/x.png"
        ImageStub.serve("https://a8.example.com" + Self.file, .redirect(to: app))
        ImageStub.serve(app, .body(status: 200, Data([1])))
        _ = try await fetcher("https://a8.example.com").fetchSameOrigin(URL(string: "https://a8.example.com" + Self.file)!)
        let followed = try #require(ImageStub.requests(to: "a8.example.com").first { $0.url?.absoluteString == app })
        #expect(followed.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("A deployment image refuses a redirect off the deployment, so the token never leaves it")
    func crossOriginRedirect() async throws {
        ImageStub.serve("https://a2.example.com/img.png", .redirect(to: "https://evil-a2.example.net/steal.png"))
        ImageStub.serve("https://evil-a2.example.net/steal.png", .body(status: 200, Data([9])))
        await #expect(throws: ImageFetcher.Failure.redirectRefused) {
            try await fetcher("https://a2.example.com").fetchSameOrigin(URL(string: "https://a2.example.com/img.png")!)
        }
        #expect(ImageStub.requests(to: "evil-a2.example.net").allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
        #expect(ImageStub.requests(to: "evil-a2.example.net").isEmpty)
    }

    @Test("A deployment fetch refuses another origin, including another port or scheme")
    func notSameOrigin() async throws {
        let fetcher = fetcher("https://a3.example.com")
        for url in ["https://other.example.com/x.png", "https://a3.example.com:8443/x.png", "http://a3.example.com/x.png"] {
            await #expect(throws: ImageFetcher.Failure.notAllowed) { try await fetcher.fetchSameOrigin(URL(string: url)!) }
        }
        #expect(ImageStub.requests(to: "other.example.com").isEmpty)
    }

    @Test("An external image carries no token and may follow redirects anywhere")
    func external() async throws {
        ImageStub.serve("https://img-a4.example.org/a.png", .redirect(to: "https://cdn-a4.example.org/a.png"))
        ImageStub.serve("https://cdn-a4.example.org/a.png", .body(status: 200, Data([4])))
        let data = try await fetcher("https://a4.example.com").fetchExternal(URL(string: "https://img-a4.example.org/a.png")!)
        #expect(data == Data([4]))
        let requests = ImageStub.requests(to: "img-a4.example.org") + ImageStub.requests(to: "cdn-a4.example.org")
        #expect(requests.count == 2)
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil && $0.value(forHTTPHeaderField: "Cookie") == nil })
    }

    @Test("Reading stops past the byte limit, whether or not the length is announced")
    func byteLimit() async throws {
        ImageStub.serve("https://a5.example.org/announced.png", .body(status: 200, Data(count: 10), length: 2048))
        ImageStub.serve("https://a5.example.org/big.png", .body(status: 200, Data(count: 1025)))
        ImageStub.serve("https://a5.example.org/fits.png", .body(status: 200, Data(count: 1024)))
        let fetcher = fetcher("https://a5.example.com")
        await #expect(throws: ImageFetcher.Failure.tooLarge) { try await fetcher.fetchExternal(URL(string: "https://a5.example.org/announced.png")!) }
        await #expect(throws: ImageFetcher.Failure.tooLarge) { try await fetcher.fetchExternal(URL(string: "https://a5.example.org/big.png")!) }
        #expect(try await fetcher.fetchExternal(URL(string: "https://a5.example.org/fits.png")!).count == 1024)
    }

    @Test("An error status and a non-web scheme fail")
    func failures() async throws {
        ImageStub.serve("https://a6.example.org/missing.png", .body(status: 404, Data()))
        let fetcher = fetcher("https://a6.example.com")
        await #expect(throws: ImageFetcher.Failure.status(404)) { try await fetcher.fetchExternal(URL(string: "https://a6.example.org/missing.png")!) }
        await #expect(throws: ImageFetcher.Failure.notAllowed) { try await fetcher.fetchExternal(URL(string: "file:///etc/passwd")!) }
    }
}

@Suite("Web origins")
struct WebOriginTests {
    @Test("Default ports and case do not change the origin; scheme, host and port do")
    func origins() {
        func origin(_ string: String) -> WebOrigin? { WebOrigin(URL(string: string)!) }
        #expect(origin("https://Coder.Example.com/a") == origin("https://coder.example.com:443/b"))
        #expect(origin("http://coder.example.com") == origin("http://coder.example.com:80"))
        #expect(origin("https://coder.example.com") != origin("http://coder.example.com"))
        #expect(origin("https://coder.example.com") != origin("https://coder.example.com:8443"))
        #expect(origin("data:image/png;base64,AA") == nil)
    }
}
