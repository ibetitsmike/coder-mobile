import Foundation
import Testing
@testable import CoderAPI
import CoderModels

let goldenBaseURL = URL(string: "https://coder.example.com")!

/// Asserts that a builder produces exactly the request the web sends.
///
/// `url` is compared as a full string so query order and percent encoding are
/// checked. `body` is a JSON literal compared structurally (key order does not
/// matter, values and presence do). Pass `nil` for requests without a body.
func expectGolden<R>(
    _ request: APIRequest<R>,
    method: String,
    url: String,
    body: String? = nil,
    contentType: String? = nil,
    headers: [String: String] = [:],
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let urlRequest = request.urlRequest(baseURL: goldenBaseURL)
    #expect(urlRequest.httpMethod == method, sourceLocation: sourceLocation)
    #expect(urlRequest.url?.absoluteString == url, sourceLocation: sourceLocation)
    for (name, value) in headers {
        #expect(urlRequest.value(forHTTPHeaderField: name) == value, "header \(name)", sourceLocation: sourceLocation)
    }
    if let body {
        let expected = try? JSONDecoder().decode(JSONValue.self, from: Data(body.utf8))
        #expect(expected != nil, "golden body is not valid JSON", sourceLocation: sourceLocation)
        let actual = urlRequest.httpBody.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
        #expect(actual == expected, "body: \(urlRequest.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? "nil")", sourceLocation: sourceLocation)
        #expect(urlRequest.value(forHTTPHeaderField: "Content-Type") == (contentType ?? "application/json"), sourceLocation: sourceLocation)
    } else {
        #expect(urlRequest.httpBody == nil, "unexpected body", sourceLocation: sourceLocation)
    }
}
