import Estimation
import Foundation
@testable import MedataTools
@testable import PhoneRun

/// A phone with the runner on it, as far as `devicectl` shows it: a script in place of `xcrun` over
/// a folder. A launch with `--run` leaves the lines and the output the test gave.
final class StandInPhone {
    private let folder: TemporaryFolder
    var phone: Devicectl { Devicectl(device: "a phone", app: PhoneRunner.app, xcrun: folder.url.appending(path: "xcrun")) }

    init() throws {
        folder = try TemporaryFolder()
        for name in ["Documents", "logs", "made", "ending", "failing", "unfinished"] {
            try FileManager.default.createDirectory(at: folder.url.appending(path: name), withIntermediateDirectories: true)
        }
        let script = folder.url.appending(path: "xcrun")
        try Data(#"""
            #!/bin/sh
            cd "$(dirname "$0")" || exit 1
            command="$3 $4"
            shift 6
            while [ $# -gt 0 ]; do
              case "$1" in
                --domain-type) [ "$2" = systemCrashLogs ] && root=logs || root=.; shift ;;
                --domain-identifier) [ "$2" = rtob.MeData.PhoneRunner ] || { echo "ERROR: $2" >&2; exit 1; }; shift ;;
                --source) source="$2"; shift ;;
                --destination) destination="$2"; shift ;;
                --subdirectory) subdirectory="$2"; shift ;;
                --) shift; break ;;
              esac
              shift
            done
            [ "$command" = "info files" ] && [ "$root" = logs ] && [ -f noLogs ] && { cat noLogs >&2; exit 1; }
            say="$command${source:+ $(basename "$source")}${1:+ $*}"
            echo "$say" >> calls
            for failing in failing/*; do
              [ -f "$failing" ] || continue
              case "$say" in "$(basename "$failing")"*) cat "$failing" >&2; exit 1 ;; esac
            done
            case "$command" in
              "info lockState") cat lockState 2>/dev/null || echo '{"result":{"passcodeRequired":false}}' ;;
              "info files")
                list="$(cd "$root/$subdirectory" && find . -mindepth 1 | sed 's|^\./\(.*\)|{"relativePath":"\1"}|' | paste -sd, -)"
                echo "{\"result\":{\"files\":[$list]}}" ;;
              "copy to") mkdir -p "$(dirname "$destination")" && cp -R "$source" "$destination" ;;
              "copy from")
                if [ -f "unfinished/$source" ]; then mv "unfinished/$source" "$destination"; [ -s "$destination" ]; else cp -R "$root/$source" "$destination"; fi ;;
              "process launch")
                case "$1" in
                  --run) cp made/* "Documents/$2/" 2>/dev/null; cp ending/* logs/ 2>/dev/null; [ ! -f killed ] ;;
                  --remove) rm -r "Documents/$2" ;;
                  --clear) rm -rf Documents/* ;;
                esac ;;
            esac
            """#.utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path())
    }

    /// What the next run leaves.
    func make(_ lines: [RunLine], _ output: RunOutput? = nil) throws {
        try make(lines, encoded: output?.encoded())
    }

    func make(_ lines: [RunLine], encoded output: Data?) throws {
        let made = folder.url.appending(path: "made")
        for file in try FileManager.default.contentsOfDirectory(at: made, includingPropertiesForKeys: nil) { try FileManager.default.removeItem(at: file) }
        try lines.reduce(Data()) { try $0 + JSONEncoder().encode($1) + Data("\n".utf8) }.write(to: made.appending(path: RunFile.lines))
        try output?.write(to: made.appending(path: RunFile.output))
    }

    /// A report that is there before the run, or one the next run leaves. The first copy of an
    /// `unfinished` one has that much of it, and with nothing of it fails.
    func report(_ name: String, _ content: String, isOld: Bool = false, unfinished: String? = nil) throws {
        try unfinished.map { try Data($0.utf8).write(to: folder.url.appending(path: "unfinished").appending(path: name)) }
        try Data(content.utf8).write(to: folder.url.appending(path: isOld ? "logs" : "ending").appending(path: name))
    }

    /// Has each call that starts so fail with what it says; nothing to say has it work again.
    func fail(_ call: String, saying error: String?) throws {
        let file = folder.url.appending(path: "failing").appending(path: call)
        if let error { try Data(error.utf8).write(to: file) } else { try file.removeIfThere() }
    }

    /// Has the list of the phone's reports fail, and that of the runner's files not.
    func failCrashLogs(saying error: String) throws {
        try Data(error.utf8).write(to: folder.url.appending(path: "noLogs"))
    }

    /// Has `devicectl` give 1 and say nothing after a run, as it does for an app ended with signal 9.
    func kill() throws {
        try Data().write(to: folder.url.appending(path: "killed"))
    }

    func lock() throws {
        try Data(#"{"result":{"passcodeRequired":true}}"#.utf8).write(to: folder.url.appending(path: "lockState"))
    }

    /// The calls since this was last asked: the command, the name of what is copied, and the app's arguments.
    func calls() throws -> [String] {
        let file = folder.url.appending(path: "calls")
        defer { try? file.removeIfThere() }
        return file.isThere ? try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init) : []
    }

    func documents() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.url.appending(path: "Documents").path()))
    }
}
