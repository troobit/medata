// Claims the request gate once, for `RequestGateTests`: two of these run at once against one
// directory to show that the lock gives one grant.
//
// Arguments: the gate's directory; the wall-clock moment to claim at, in seconds since 1970; the
// `now` to claim with, in seconds since the reference date. Prints `granted` or `refused`.
import Foundation
import LibreLinkUp

let arguments = CommandLine.arguments
let directory = URL(filePath: arguments[1], directoryHint: .isDirectory)
Thread.sleep(until: Date(timeIntervalSince1970: Double(arguments[2])!))
let granted = RequestGate(directory: directory).claim(now: Date(timeIntervalSinceReferenceDate: Double(arguments[3])!))
print(granted ? "granted" : "refused")
