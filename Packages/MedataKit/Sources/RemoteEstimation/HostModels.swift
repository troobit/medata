import Estimation
import Foundation
import Platform

/// The models a Mac on the local network runs for one capture, with the bundled models behind them
/// (estimation 15.2 to 15.6). The host is asked once, before the estimate; each model it did not
/// answer validly is the bundled one, recorded as such.
public struct HostModels: ModelProvider {
    /// How long the host's answer is waited for.
    public static let limit = Duration.seconds(10)

    private let bundled: any ModelProvider
    private let answer: HostAnswer

    public func segmenter() throws -> any SegmenterModel {
        if let served = answer.segmenter { return served }
        return try bundled.segmenter()
    }

    public func depthCompletion() throws -> (any DepthCompletionModel)? {
        if let served = answer.completion { return served }
        return try bundled.depthCompletion()
    }

    public func reconstruction() throws -> (any ReconstructionModel)? {
        if let served = answer.reconstruction { return served }
        return try bundled.reconstruction()
    }

    /// Asks the host at `address` for the capture's models. What goes wrong is logged and never shown.
    public static func asked(
        for input: CaptureInput, at address: String, bundled: any ModelProvider, log: Log = Log(category: "Capture")
    ) async -> HostModels {
        await asked(for: input, at: address, bundled: bundled, log: log, configuration: .ephemeral, resolve: LocalAddress.system, limit: limit)
    }

    @concurrent
    static func asked(
        for input: CaptureInput, at address: String, bundled: any ModelProvider, log: Log, configuration: URLSessionConfiguration,
        resolve: @escaping LocalAddress.Resolver, limit: Duration
    ) async -> HostModels {
        let client = HostClient(configuration: configuration, resolve: resolve)
        let outcome = await Deadline.value(by: .now + limit) { await client.ask(input, at: address) } ?? .failure(.late)
        // A capture closed meanwhile is dropped by its caller, and nothing has failed.
        if Task.isCancelled { return HostModels(bundled: bundled, answer: HostAnswer()) }
        let id = LogField.id(input.attempt)
        switch outcome {
        case .success(let answer):
            for (role, reason) in answer.failures {
                log.error("host.failed", id, .code(reason.rawValue), .named("model", .code(role.rawValue)))
            }
            return HostModels(bundled: bundled, answer: answer)
        case .failure(.notLocal):
            log.error("host.refused", id, .code(HostFailure.notLocal.rawValue))
        case .failure(let failure):
            log.error("host.failed", id, .code(failure.rawValue))
        }
        return HostModels(bundled: bundled, answer: HostAnswer())
    }
}

/// Why the host gave nothing, or gave nothing for one model: the `code` of `host.failed`.
enum HostFailure: String, Error {
    /// The address is not on the local network, which is `host.refused`.
    case notLocal = "not_local"
    case late, unreachable, status, invalid, absent
}

/// The host's one request (estimation design, Model sources).
struct HostClient: Sendable {
    let configuration: URLSessionConfiguration
    let resolve: LocalAddress.Resolver

    func ask(_ input: CaptureInput, at address: String) async -> Result<HostAnswer, HostFailure> {
        guard let url = await LocalAddress.url(for: address, resolve: resolve) else { return .failure(.notLocal) }
        guard let parts = try? Self.parts(of: input) else { return .failure(.invalid) }
        let boundary = "medata-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = Multipart(parts).encoded(boundary: boundary)
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request), let response = response as? HTTPURLResponse else {
            return .failure(.unreachable)
        }
        guard response.statusCode == 200 else { return .failure(.status) }
        guard let body = Multipart(data, contentType: response.value(forHTTPHeaderField: "Content-Type") ?? ""),
              let answer = HostAnswer(body, for: input)
        else { return .failure(.invalid) }
        return .success(answer)
    }

    /// A redirect could lead off the local network, so none is followed.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
        ) async -> URLRequest? { nil }
    }

    /// The photos, the top-down photo's depth with its confidence where captured, and the lens
    /// parameters, and nothing else (15.3).
    static func parts(of input: CaptureInput) throws -> [Multipart.Part] {
        var lens = ["top": input.top.lens]
        var parts = [Multipart.Part(name: "top", type: "image/heic", body: input.top.photo)]
        if let oblique = input.oblique {
            lens["oblique"] = oblique.lens
            parts.append(Multipart.Part(name: "oblique", type: "image/heic", body: oblique.photo))
        }
        if let depth = input.top.depth {
            lens["depth"] = depth.lens
            let shape = [depth.size.height, depth.size.width]
            let file = TensorFile([
                .init("depth", shape: shape, float32: depth.distances.map { $0 / 1000 }), .init("confidence", shape: shape, uint8: depth.confidence),
            ])
            parts.append(Multipart.Part(name: "depth", type: "application/octet-stream", body: try file.encoded()))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        parts.append(Multipart.Part(name: "lens", type: "application/json", body: try encoder.encode(lens)))
        return parts
    }
}
