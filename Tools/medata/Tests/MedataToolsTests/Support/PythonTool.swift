import Foundation
import Testing
@testable import MedataTools

/// The Python tools that read what `medata` writes, or write what it reads, run by this Mac's own `uv`.
enum PythonTool {
    /// Runs a tool by its path under `Tools/` and gives what it says. `data` takes the place of `MEDATA_DATA`.
    static func run(_ tool: String, _ arguments: [String], data: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/env")
        let tools = Datasets.tools
        process.arguments = ["uv", "run", "--project", tools.path(), "python", tools.appending(path: tool).path()] + arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["MEDATA_DATA": data.path()]) { $1 }
        let output = Pipe()
        (process.standardOutput, process.standardError) = (output, output)
        try process.run()
        let said = String(decoding: try output.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "\(said)")
        return said
    }
}
