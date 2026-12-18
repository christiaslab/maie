import Foundation
import MaieCore

@main struct HookMain {
    static func run() -> HookClientResult {
        do {
            var timeout: TimeInterval = 1_800
            if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--timeout-seconds",
               let value = Double(CommandLine.arguments[2]), value > 0, value <= 1_800 { timeout = value }
            else if CommandLine.arguments.count != 1 { throw ProbeError.invalidRequest }
            let payload = FileHandle.standardInput.readData(ofLength: 65_537)
            return try HookBridgeClient.wait(payload: payload, timeout: timeout)
        } catch {
            return HookClientResult(
                output: unansweredOutput("Maie: unsupported or invalid request (one to four questions with two to four options are supported)."),
                id: nil,
                socketFD: nil
            )
        }
    }

    static func main() {
        if CommandLine.arguments.dropFirst() == ["--session"] {
            // Lifecycle events never enter the question bridge or write to Claude.
            let parent = getppid()
            let data = FileHandle.standardInput.readData(ofLength: 65_537)
            if getppid() == parent { try? SessionRegistry().receive(data, parent: parent) }
            return
        }
        let result = run()
        do {
            // Exactly one output attempt. An output failure must never append another decision.
            try FileHandle.standardOutput.write(contentsOf: encodeOutput(result.output))
        } catch {
            result.closeWithoutReceipt()
            exit(2)
        }
        let approved = (result.output["hookSpecificOutput"] as? [String: Any])?["permissionDecision"] as? String == "allow"
        result.sendReceipt(submitted: approved)
    }
}
