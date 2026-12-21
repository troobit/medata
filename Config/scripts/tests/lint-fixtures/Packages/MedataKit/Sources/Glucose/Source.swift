// Fails network_outside_clients: Glucose reads the sensor and Apple Health, and makes no network request.
import Foundation

func fetch(_ url: URL) async throws -> Data {
    try await URLSession.shared.data(from: url).0 // expect
}
