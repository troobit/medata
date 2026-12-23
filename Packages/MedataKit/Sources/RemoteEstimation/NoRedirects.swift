import Foundation

/// Follows no redirect, so a request's photo and key reach only the address it was made for (12.1,
/// 15.4). The redirect itself is then the response.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
