import CoderAPI
import CoderModels
import Foundation
import Synchronization

/// Measures a region's latency the way the web does
/// (`site/src/contexts/useProxyLatency.ts:133-214`): one
/// `GET <path_app_url>/latency-check?cache_bust=…` with
/// `X-LATENCY-CHECK: true` and no credentials, timed from the request's
/// start to the first byte of the response.
public struct LatencyProbe: Sendable {
    public var measure: @Sendable (Region) async -> ProxyLatency?

    public init(measure: @escaping @Sendable (Region) async -> ProxyLatency?) {
        self.measure = measure
    }

    static let timeout: TimeInterval = 5

    /// A cookie-less, credential-less session: the check goes to a proxy's
    /// host, which never gets the session token.
    /// `allowsHTTP` is for a deployment that itself has an `http` address.
    public static func live(allowsHTTP: Bool, now: @escaping @Sendable () -> Date = Date.init) -> LatencyProbe {
        let configuration = APIClient.sessionConfiguration()
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: configuration)
        return LatencyProbe { region in
            guard let request = checkRequest(region, allowsHTTP: allowsHTTP) else { return nil }
            let metrics = MetricsCollector()
            let started = ContinuousClock.now
            guard let (body, response) = try? await session.bytes(for: request, delegate: metrics), response is HTTPURLResponse,
                  await isShort(body) else { return nil }
            if let transaction = metrics.value?.transactionMetrics.last,
               let requestStart = transaction.requestStartDate,
               let responseStart = transaction.responseStartDate {
                return ProxyLatency(milliseconds: responseStart.timeIntervalSince(requestStart) * 1000, accurate: true, at: now())
            }
            let elapsed = ContinuousClock.now - started
            return ProxyLatency(milliseconds: elapsed / .milliseconds(1), accurate: false, at: now())
        }
    }

    /// Reads the body to its end, when the metrics are complete. A real one is "OK".
    static func isShort<Body: AsyncSequence>(_ body: Body) async -> Bool {
        var count = 0
        do {
            for try await _ in body {
                count += 1
                if count > ResponseLimit.signIn { return false }
            }
            return true
        } catch {
            return false
        }
    }

    /// The check's request, from the region's origin like the web's
    /// `new URL("/latency-check?…", path_app_url)`.
    static func checkRequest(_ region: Region, allowsHTTP: Bool = false, cacheBust: String = randomCacheBust()) -> URLRequest? {
        guard let base = WorkspaceProxySelection.address(of: region, allowsHTTP: allowsHTTP),
              var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        components.path = "/latency-check"
        components.queryItems = [URLQueryItem(name: "cache_bust", value: cacheBust)]
        components.fragment = nil
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("true", forHTTPHeaderField: "X-LATENCY-CHECK")
        request.httpShouldHandleCookies = false
        return request
    }

    /// `generateRandomBase64String(6)` (`site/src/utils/random.ts:41-43`).
    static func randomCacheBust() -> String {
        Data((0..<6).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString()
    }
}

private final class MetricsCollector: NSObject, URLSessionTaskDelegate, Sendable {
    private let metrics = Mutex<URLSessionTaskMetrics?>(nil)

    var value: URLSessionTaskMetrics? { metrics.withLock { $0 } }

    /// The check times the region's own address, so it does not follow an answer that leads elsewhere.
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        self.metrics.withLock { $0 = metrics }
    }
}
