import Darwin
import Estimation
import Foundation
import Platform

/// The model host's client (15.2 to 15.6): one `POST http://<address>/v1/shape` per capture, sent
/// before the estimator runs, whose answer stands in for the bundled models' outputs and for nothing
/// else. Each served model whose output is valid replaces the bundled one and is recorded with source
/// `host`; every other model is the bundled one, recorded as the build's. In 2-view the bundled
/// segmenter runs, as the host segments only the top-down photo and both photos need the same one.
public struct HostModels: ModelProvider {
    public let segmenter: any SegmenterModel
    public let depthCompletion: any DepthCompletionModel
    public let reconstruction: (any ReconstructionModel)?

    /// How long the host has to answer (15.6).
    public static let deadline = Duration.seconds(10)

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 10
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.httpAdditionalHeaders = ["User-Agent": "Medata"]
        return URLSession(configuration: configuration)
    }()

    init(segmenter: any SegmenterModel, depthCompletion: any DepthCompletionModel, reconstruction: (any ReconstructionModel)?) {
        self.segmenter = segmenter
        self.depthCompletion = depthCompletion
        self.reconstruction = reconstruction
    }

    init(_ bundled: any ModelProvider) {
        self.init(segmenter: bundled.segmenter, depthCompletion: bundled.depthCompletion, reconstruction: bundled.reconstruction)
    }

    /// Asks the host at `address` for the capture's outputs. An address off the local network is
    /// refused and nothing is sent (15.4); a refusal, and a late, partial or invalid answer, is
    /// logged and leaves the bundled models in place (15.6). Looking the address up counts towards
    /// the deadline.
    public static func ask(_ input: CaptureInput, address: String, bundled: any ModelProvider, log: Log) async -> HostModels {
        await ask(input, address: address, bundled: bundled, log: log, session: session, deadline: deadline)
    }

    static func ask(
        _ input: CaptureInput, address: String, bundled: any ModelProvider, log: Log, session: URLSession, deadline: Duration
    ) async -> HostModels {
        let reply = await Deadline.value(within: deadline) { () async -> Result<Multipart, Failure> in
            guard let url = localURL(address) else { return .failure(Failure(reason: notLocal)) }
            return await send(request(input, to: url), session: session)
        }
        switch reply ?? .failure(Failure(reason: "late")) {
        case .failure(let failure) where failure.reason == notLocal:
            log.info("host.refused", .id(input.attempt), .code(notLocal))
        case .failure(let failure):
            if let status = failure.status {
                log.info("host.failed", .id(input.attempt), .code(failure.reason), .named("status", .count(status)))
            } else {
                log.info("host.failed", .id(input.attempt), .code(failure.reason))
            }
        case .success(let answer):
            return HostModels(answer, input: input, bundled: bundled, log: log)
        }
        return HostModels(bundled)
    }

    // MARK: The address (15.4)

    /// `host.refused`'s reason.
    private static let notLocal = "not_local"

    /// The request's URL where `address`, a host with an optional port, is on the local network: a
    /// `.local` name, or an address, or a name every one of whose addresses is private (10/8,
    /// 172.16/12, 192.168/16) or link-local (169.254/16, fe80::/10). Nil otherwise, and where the
    /// address carries anything besides a host and a port.
    static func localURL(_ address: String) -> URL? {
        guard var components = URLComponents(string: "http://\(address)"), components.path.isEmpty, components.query == nil,
              components.user == nil, components.fragment == nil, let host = components.host, !host.isEmpty
        else { return nil }
        let name = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if name.hasSuffix(".local") || name.hasSuffix(".local.") {
            guard !name.hasPrefix(".") else { return nil }
        } else {
            let addresses = literal(name).map { [$0] } ?? resolve(name)
            guard !addresses.isEmpty, addresses.allSatisfy(isLocal) else { return nil }
        }
        components.path = "/v1/shape"
        return components.url
    }

    /// An address's bytes, 4 for IPv4 and 16 for IPv6, in network order.
    typealias AddressBytes = [UInt8]

    static func isLocal(_ bytes: AddressBytes) -> Bool {
        switch bytes.count {
        case 4:
            bytes[0] == 10 || (bytes[0] == 172 && bytes[1] & 0xF0 == 16) || (bytes[0] == 192 && bytes[1] == 168)
                || (bytes[0] == 169 && bytes[1] == 254)
        case 16:
            bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80
        default:
            false
        }
    }

    private static func literal(_ name: String) -> AddressBytes? {
        var v4 = in_addr()
        if inet_pton(AF_INET, name, &v4) == 1 { return withUnsafeBytes(of: v4) { AddressBytes($0) } }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, name, &v6) == 1 { return withUnsafeBytes(of: v6) { AddressBytes($0) } }
        return nil
    }

    /// The addresses a name resolves to; none where it does not.
    private static func resolve(_ name: String) -> [AddressBytes] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &list) == 0, let first = list else { return [] }
        defer { freeaddrinfo(first) }
        var addresses: [AddressBytes] = []
        for info in sequence(first: first, next: { $0.pointee.ai_next }) {
            guard let address = info.pointee.ai_addr else { continue }
            switch Int32(address.pointee.sa_family) {
            case AF_INET:
                address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { addresses.append(withUnsafeBytes(of: $0.pointee.sin_addr) { AddressBytes($0) }) }
            case AF_INET6:
                address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { addresses.append(withUnsafeBytes(of: $0.pointee.sin6_addr) { AddressBytes($0) }) }
            default:
                continue
            }
        }
        return addresses
    }

    // MARK: The request (15.3)

    /// The photos, each photo's lens parameters, and the depth with its confidence where captured:
    /// `top.photo`, `top.lens`, `top.depth`, then `oblique.photo`, `oblique.lens` and `oblique.depth`
    /// in 2-view. A lens part is the lens parameters as JSON; a depth part is a tensor file holding
    /// `depth` (metres, float32, NaN where the sensor gave none) and `confidence` (uint8), each of the
    /// depth's height by width, whose lens is the photo's scaled to the depth's size.
    static func request(_ input: CaptureInput, to url: URL) -> URLRequest {
        var parts: [Multipart.Part] = []
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for (name, frame) in [("top", input.top)] + (input.oblique.map { [("oblique", $0)] } ?? []) {
            parts.append(Multipart.Part(name: "\(name).photo", type: "image/heic", body: frame.photo))
            parts.append(Multipart.Part(name: "\(name).lens", type: "application/json", body: (try? encoder.encode(frame.lens)) ?? Data()))
            if let depth = frame.depth {
                let shape = [depth.size.height, depth.size.width]
                let tensors = [
                    Tensor.float32("depth", shape: shape, depth.millimetres.map { $0 / Float(Self.millimetresPerMetre) }),
                    Tensor.uint8("confidence", shape: shape, Array(depth.confidence)),
                ]
                parts.append(Multipart.Part(name: "\(name).depth", type: "application/octet-stream", body: TensorFile.write(tensors)))
            }
        }
        let body = Multipart(boundary: "medata-\(UUID().uuidString)", parts: parts)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = body.encoded
        return request
    }

    static let millimetresPerMetre = 1000.0

    struct Failure: Error {
        var reason: String
        var status: Int?
    }

    private static func send(_ request: URLRequest, session: URLSession) async -> Result<Multipart, Failure> {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: NoRedirects())
        } catch {
            return .failure(Failure(reason: "network"))
        }
        guard let http = response as? HTTPURLResponse else { return .failure(Failure(reason: "network")) }
        guard http.statusCode == 200 else { return .failure(Failure(reason: "status", status: http.statusCode)) }
        guard let answer = Multipart.read(data, contentType: http.value(forHTTPHeaderField: "Content-Type") ?? "") else {
            return .failure(Failure(reason: "unparsable"))
        }
        return .success(answer)
    }
}
