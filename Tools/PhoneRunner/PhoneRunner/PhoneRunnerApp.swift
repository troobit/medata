import PhoneRun
import SwiftUI

/// The phone runner (training 18): a shell over `PhoneRun` that `medata phone-run` starts with what
/// to do, and that exits when it is done. It keeps its files in `Documents/`.
@main struct PhoneRunnerApp: App {
    @State private var shown = ["Started by medata phone-run"]

    var body: some Scene {
        WindowGroup {
            ScrollView {
                Text(shown.joined(separator: "\n")).font(.footnote.monospaced()).frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            .defaultScrollAnchor(.bottom)
            .task {
                do {
                    if try await start(Array(CommandLine.arguments.dropFirst())) { end(0) }
                } catch {
                    Self.write("\(error)")
                    end(1)
                }
            }
        }
    }

    /// False where the app was opened by hand.
    private func start(_ arguments: [String]) async throws -> Bool {
        let runner = PhoneRun(folder: .documentsDirectory)
        let run = arguments.count == 2 ? UUID(uuidString: arguments[1]) : nil
        switch (arguments.first, run) {
        case ("--run", let run?):
            UIApplication.shared.isIdleTimerDisabled = true
            let request = try runner.request(run)
            await runner.run(request) { line in
                let text = (try? JSONEncoder().encode(line)).map { String(decoding: $0, as: UTF8.self) } ?? line.stage.rawValue
                Self.write(text)
                Task { @MainActor in shown.append(text) }
            }
        case ("--remove", let run?): try runner.remove(run)
        case ("--clear", nil): try runner.clear()
        default: return false
        }
        return true
    }

    /// To the Mac, which has started the app with its console.
    private nonisolated static func write(_ text: String) {
        try? FileHandle.standardOutput.write(contentsOf: Data((text + "\n").utf8))
    }

    /// At once, as a model past its limit still runs.
    private func end(_ status: Int32) {
        _exit(status)
    }
}
