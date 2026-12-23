import Foundation

/// The session delegate of every request made here (estimation 12.1, 15.4). No redirect is followed,
/// so the key and the photos go to no address but the one asked; the redirect itself is the answer.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
