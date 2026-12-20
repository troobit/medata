// Fails network_outside_clients on the line marked `expect`: Glucose reaches the network only
// through LibreLinkUp (glucose design, Modules).
import Foundation

func fetch(_ url: URL) async throws -> Data {
    try await URLSession.shared.data(from: url).0 // expect
}
