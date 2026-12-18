// Passes: LibreLinkUp is allowed to make network requests.
import Foundation

func fetch(_ url: URL) async throws -> Data {
    try await URLSession.shared.data(from: url).0
}
