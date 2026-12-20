// Used by `RequestGateTests` alone: a second process that claims the request gate.
// Arguments: the gate's directory, the claim's time and the moment to claim at, both in seconds since 1970.
// Prints `granted` or `refused`.

import Foundation
import LibreLinkUp

let arguments = CommandLine.arguments
guard arguments.count == 4, let now = Double(arguments[2]), let start = Double(arguments[3]) else {
    FileHandle.standardError.write(Data("usage: GateClaimHelper <directory> <now> <start>\n".utf8))
    exit(2)
}
// Both processes wait for the same moment, so that their claims meet.
let wait = start - Date.now.timeIntervalSince1970
if wait > 0 { Thread.sleep(forTimeInterval: wait) }
let gate = RequestGate(directory: URL(filePath: arguments[1], directoryHint: .isDirectory))
print(gate.claim(now: Date(timeIntervalSince1970: now)) ? "granted" : "refused")
