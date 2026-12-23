#if DEBUG
import Estimation
import Foundation
import Platform
import Synchronization

/// A remote model a UI test scripts in place of the providers (estimation tasks, 27.1). Keys are kept
/// in memory, so no test leaves one in the Keychain for the next.
///
/// `MEDATA_REMOTE` is JSON: `keys`, the providers that start with a key stored; `wait`, the seconds
/// each send takes; and `replies`, one per send in order, each an `outcome` (`answered`, `invalid`,
/// `rate_limited`, `refused` or `network_error`) with the answer text as `body`, the provider's
/// words as `reason`, and a `wait` of its own in place of the script's. A send after the last reply is a network error. Each send adds a line to
/// `remote-sends` in the launch's `MEDATA_DIRECTORY`, so a test can count them.
nonisolated final class ScriptedRemote: RemoteEstimating {
    private struct Script: Decodable {
        struct Reply: Decodable {
            var outcome: RemoteOutcome
            var body: String?
            var reason: String?
            var wait: Double?
        }

        var keys: [RemoteProvider]?
        var wait: Double?
        var replies: [Reply]?
    }

    let credentials: any CredentialStore
    private let wait: Double
    private let replies: Mutex<[Script.Reply]>
    private let sends: URL?

    private init(_ script: Script, directory: String?) {
        let credentials = MemoryCredentials()
        for provider in script.keys ?? [] {
            try? credentials.set("scripted-key", for: provider.credentialKey)
        }
        self.credentials = credentials
        wait = script.wait ?? 0
        replies = Mutex(script.replies ?? [])
        sends = directory.map { URL(filePath: $0).appending(path: "remote-sends") }
    }

    static func fromEnvironment() -> ScriptedRemote? {
        let environment = ProcessInfo.processInfo.environment
        guard let json = environment["MEDATA_REMOTE"], let script = try? JSONDecoder().decode(Script.self, from: Data(json.utf8)) else {
            return nil
        }
        return ScriptedRemote(script, directory: environment["MEDATA_DIRECTORY"])
    }

    func send(_ request: RemoteRequest, to model: RemoteModel) async -> RemoteReply {
        recordSend(model)
        let reply = replies.withLock { $0.isEmpty ? nil : $0.removeFirst() }
        do {
            try await Task.sleep(for: .seconds(reply?.wait ?? wait))
        } catch {
            return RemoteReply(outcome: .networkError)
        }
        guard let reply else { return RemoteReply(outcome: .networkError) }
        return RemoteReply(
            outcome: reply.outcome, body: reply.body, reportedModel: model.modelIdentifier, inputTokens: 1200, outputTokens: 150,
            reason: reply.reason
        )
    }

    private func recordSend(_ model: RemoteModel) {
        guard let sends else { return }
        let line = Data("\(model.modelIdentifier)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: sends) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
            try? handle.close()
        } else {
            try? line.write(to: sends)
        }
    }
}

/// Keys held in memory for the scripted model.
private nonisolated final class MemoryCredentials: CredentialStore {
    private let secrets = Mutex<[CredentialKey: String]>([:])

    func set(_ secret: String, for key: CredentialKey) throws {
        secrets.withLock { $0[key] = secret }
    }

    func get(_ key: CredentialKey) throws -> String? {
        secrets.withLock { $0[key] }
    }

    func delete(_ key: CredentialKey) throws {
        _ = secrets.withLock { $0.removeValue(forKey: key) }
    }
}
#endif
