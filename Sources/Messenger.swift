import Foundation

/// Sends iMessages through the Messages app (AppleScript via osascript), one at a time.
final class Messenger {
    /// Called after each send with nil on success, or a readable error.
    var onResult: ((String?) -> Void)?

    private let queue = DispatchQueue(label: "app.vigie.messenger")

    // Arguments: recipient, "text" | "file", payload. Passed as argv, never pasted into the script.
    private static let script = [
        "on run argv",
        "set theRecipient to item 1 of argv",
        "set theKind to item 2 of argv",
        "set thePayload to item 3 of argv",
        "if theKind is \"file\" then set theFile to POSIX file thePayload",
        "tell application \"Messages\"",
        "set theAccount to 1st account whose service type = iMessage",
        "set theTarget to participant theRecipient of theAccount",
        "if theKind is \"file\" then",
        "send theFile to theTarget",
        "else",
        "send thePayload to theTarget",
        "end if",
        "end tell",
        "end run",
    ]

    func send(text: String?, files: [URL] = []) {
        let recipient = Settings.recipient
        queue.async {
            guard !recipient.isEmpty else {
                self.onResult?("no phone number or email is set in Settings")
                return
            }
            var items: [(kind: String, payload: String)] = []
            if let text, !text.isEmpty { items.append(("text", text)) }
            items += files.map { ("file", $0.path) }

            var lastError: String?
            for item in items {
                var error = self.run(recipient, item.kind, item.payload)
                if error != nil {
                    // Messages may still be launching or signing in: wait and try once more.
                    Thread.sleep(forTimeInterval: 15)
                    error = self.run(recipient, item.kind, item.payload)
                }
                if let error {
                    lastError = error
                    NSLog("Vigie: could not send %@: %@", item.kind, error)
                }
            }
            self.onResult?(lastError)
        }
    }

    private func run(_ recipient: String, _ kind: String, _ payload: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = Self.script.flatMap { ["-e", $0] } + [recipient, kind, payload]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do {
            try process.run()
        } catch {
            return "could not run osascript: \(error.localizedDescription)"
        }
        if done.wait(timeout: .now() + 90) == .timedOut {
            process.terminate()
            return "Messages did not answer"
        }
        guard process.terminationStatus != 0 else { return nil }
        let text = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if text.contains("-1743") || text.localizedCaseInsensitiveContains("not authorized") {
            return "Vigie may not control Messages. Allow it in System Settings > Privacy & Security > Automation"
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Messages refused the message" : text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
