import Foundation
import Synchronization

/// Answers every request of a session made with `StubProtocol.configuration`, and keeps them.
final class StubProtocol: URLProtocol {
    /// What one session's requests meet.
    final class Server: Sendable {
        struct Request: Sendable {
            var url: URL
            var method: String
            var headers: [String: String]
            var body: Data
        }

        let answer: @Sendable (Request) async -> (status: Int, headers: [String: String], body: Data)?
        private let kept = Mutex<[Request]>([])

        /// An answer of nothing is a network failure.
        init(_ answer: @escaping @Sendable (Request) async -> (status: Int, headers: [String: String], body: Data)?) {
            self.answer = answer
        }

        convenience init(status: Int, _ body: String) {
            self.init { _ in (status, [:], Data(body.utf8)) }
        }

        var requests: [Request] { kept.withLock { $0 } }
        fileprivate func keep(_ request: Request) { kept.withLock { $0.append(request) } }

        /// A session configuration whose requests this server meets.
        var configuration: URLSessionConfiguration {
            let id = UUID().uuidString
            StubProtocol.servers.withLock { $0[id] = self }
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [StubProtocol.self]
            configuration.httpAdditionalHeaders = [StubProtocol.header: id]
            return configuration
        }
    }

    private static let header = "X-Stub-Server"
    private static let servers = Mutex<[String: Server]>([:])
    private let answering = Mutex<Task<Void, Never>?>(nil)

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /// The protocol's client and itself are used from the answering task alone.
    private struct Handle: @unchecked Sendable {
        let stub: StubProtocol
    }

    override func startLoading() {
        var headers = request.allHTTPHeaderFields ?? [:]
        guard let id = headers.removeValue(forKey: Self.header), let server = Self.servers.withLock({ $0[id] }), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        let sent = Server.Request(url: url, method: request.httpMethod ?? "", headers: headers, body: Self.body(of: request))
        server.keep(sent)
        let handle = Handle(stub: self)
        let task = Task {
            let answer = await server.answer(sent)
            guard !Task.isCancelled else { return }
            let stub = handle.stub
            guard let answer, let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers) else {
                stub.client?.urlProtocol(stub, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            // As the system reports a redirect. The new request keeps the stub's header, so one that is
            // followed reaches the same server.
            if (300..<400).contains(answer.status), let target = response.value(forHTTPHeaderField: "Location").flatMap(URL.init(string:)) {
                var next = stub.request
                next.url = target
                stub.client?.urlProtocol(stub, wasRedirectedTo: next, redirectResponse: response)
            }
            stub.client?.urlProtocol(stub, didReceive: response, cacheStoragePolicy: .notAllowed)
            stub.client?.urlProtocol(stub, didLoad: answer.body)
            stub.client?.urlProtocolDidFinishLoading(stub)
        }
        answering.withLock { $0 = task }
    }

    override func stopLoading() {
        answering.withLock { $0?.cancel() }
    }

    /// The loading system hands a body over as a stream.
    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var body = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return body }
            body.append(buffer, count: count)
        }
    }
}
