import Foundation
import Platform
import Synchronization

/// Answers requests in place of the network, by host, and keeps each request with its body. A
/// suite that sets a host's handler runs its tests one at a time; suites use hosts of their own.
final class StubProtocol: URLProtocol {
    /// Gives a status and a body for a request and its body, or throws as the network would.
    typealias Handler = @Sendable (URLRequest, Data) throws -> (status: Int, body: Data)

    private static let state = Mutex((
        handlers: [String: Handler](), headers: [String: [String: String]](), seen: [(request: URLRequest, body: Data)]()
    ))

    /// Answers requests to `host` with `handler`, each response carrying `headers`.
    static func handle(_ host: String, headers: [String: String] = [:], _ handler: @escaping Handler) {
        state.withLock { state in
            state.handlers[host] = handler
            state.headers[host] = headers
        }
    }

    /// The requests sent to `host`, in order, each with its body.
    static func seen(_ host: String) -> [(request: URLRequest, body: Data)] {
        state.withLock { $0.seen.filter { $0.request.url?.host == host } }
    }

    static func reset(_ host: String) {
        state.withLock { state in
            state.handlers[host] = nil
            state.headers[host] = nil
            state.seen.removeAll { $0.request.url?.host == host }
        }
    }

    /// A session whose requests this answers, set up as `configuration` is.
    static func session(like configuration: URLSessionConfiguration = .ephemeral) -> URLSession {
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = request.httpBody ?? Self.read(request.httpBodyStream)
        let host = request.url?.host ?? ""
        let (handler, headers) = Self.state.withLock { state in
            state.seen.append((request, body))
            return (state.handlers[host], state.headers[host])
        }
        do {
            guard let handler else { throw URLError(.cannotFindHost) }
            let (status, data) = try handler(request, body)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            if (300..<400).contains(status), let target = response.value(forHTTPHeaderField: "Location").flatMap(URL.init) {
                var next = request
                next.url = target
                client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    /// A body URLSession hands over as a stream.
    private static func read(_ stream: InputStream?) -> Data {
        guard let stream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// The lines written through `log`, in order.
final class LogLines: Sendable {
    private let recorded = Mutex<[String]>([])

    var log: Log {
        Log(category: "Remote") { _, line in
            self.recorded.withLock { $0.append(line) }
        }
    }

    var all: [String] {
        recorded.withLock { $0 }
    }
}

extension Data {
    /// The JSON object this holds.
    var object: [String: Any]? {
        (try? JSONSerialization.jsonObject(with: self)) as? [String: Any]
    }
}

/// JSON text as data.
func json(_ object: [String: Any]) -> Data {
    (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
}
