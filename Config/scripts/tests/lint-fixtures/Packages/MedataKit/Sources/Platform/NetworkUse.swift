// Fails network_outside_clients once on each line marked `expect`.
import Foundation
import Network // expect
import WebKit // expect

func fetch(_ url: URL) async throws -> Data {
    try await URLSession.shared.data(from: url).0 // expect
}

func load() throws -> Data {
    try Data(contentsOf: URL(string: "https://example.com/a.json")!) // expect
}

let image = AsyncImage(url: nil) // expect
