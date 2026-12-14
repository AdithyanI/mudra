import AppKit
import Carbon.HIToolbox

extension GestureAction {
    /// One line for the log.
    var summary: String {
        switch kind {
        // What it is, not what it says: commands and links can hold tokens, and logs get shared.
        case .url: return "open a URL"
        case .command: return "run a command"
        case .key: return "press a key"
        case .nothing: return "do nothing"
        }
    }

    /// What would stop the action, known without running it; nil when it can start.
    var blocker: String? {
        switch kind {
        case .url:
            let text = url.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { return "No URL is set." }
            if URL(string: text)?.scheme == nil { return "That is not a valid URL." }
        case .command:
            if command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "No command is set." }
        case .key:
            if key == nil { return "No key is set." }
            if !Self.mayPressKeys { return "Press Key needs Accessibility access. Allow it in Mudra's Settings." }
            // macOS switches this on while a password is being typed; a key sent then could land in it.
            if IsSecureEventInputEnabled() { return "A password field is active, so no key was pressed." }
        case .nothing:
            break
        }
        return nil
    }

    /// Carries the action out and calls back on the main queue with nil, or with what went wrong.
    func run(completion: @escaping (String?) -> Void) {
        func finish(_ problem: String?) {
            DispatchQueue.main.async { completion(problem) }
        }
        switch kind {
        case .url:
            let text = url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let target = URL(string: text), blocker == nil else { return finish(blocker) }
            // Whatever app is in front keeps the focus.
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            NSWorkspace.shared.open(target, configuration: config) { _, error in
                finish(error.map { _ in "No app can open that URL." })
            }
        case .command:
            let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard blocker == nil else { return finish(blocker) }
            DispatchQueue.global(qos: .userInitiated).async { finish(Self.shell(text)) }
        case .key:
            guard let key, blocker == nil else {
                // No system prompt from here: a gesture must not throw a dialog over someone's work.
                if key != nil { Log.write("key blocked: accessibility=\(AXIsProcessTrusted()) postEvent=\(CGPreflightPostEventAccess())") }
                return finish(blocker)
            }
            let source = CGEventSource(stateID: .hidSystemState)
            let pressed = NSEvent.ModifierFlags(rawValue: key.modifiers)
            var flags: CGEventFlags = []
            if pressed.contains(.command) { flags.insert(.maskCommand) }
            if pressed.contains(.option) { flags.insert(.maskAlternate) }
            if pressed.contains(.control) { flags.insert(.maskControl) }
            if pressed.contains(.shift) { flags.insert(.maskShift) }
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: key.keyCode, keyDown: down)
                event?.flags = flags
                event?.post(tap: .cghidEventTap)
            }
            finish(nil)
        case .nothing:
            finish(nil)
        }
    }

    /// macOS lets an app post key presses when it has either of these.
    static var mayPressKeys: Bool {
        AXIsProcessTrusted() || CGPreflightPostEventAccess()
    }

    /// Asks macOS for Accessibility access, which also lists Mudra in System Settings. Only ever called from Settings.
    static func requestKeyAccess() {
        guard !mayPressKeys else { return }
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    /// Runs in a login shell, from the home folder, so tools on the user's PATH are found.
    /// Waits a little so a quick failure can be reported; a command still going after that is left to finish.
    private static func shell(_ command: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do {
            try process.run()
        } catch {
            return "The command could not start."
        }
        // Read as it arrives rather than to the end: a command that leaves a job
        // running in the background keeps the pipe open long after zsh has gone.
        var output = Data()
        let reading = DispatchQueue(label: "mudra.command.errors")
        errors.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            reading.sync { output.append(chunk) }
        }
        // A gesture sets something off; it does not wait on it, and it does not cut it short either.
        guard done.wait(timeout: .now() + 10) == .success else {
            // Keep the pipe open and drained until it ends, or its next line of output would kill it.
            process.terminationHandler = { _ in errors.fileHandleForReading.readabilityHandler = nil }
            return nil
        }
        errors.fileHandleForReading.readabilityHandler = nil
        let collected = reading.sync { output }
        guard process.terminationStatus != 0 else { return nil }
        let detail = String(decoding: collected, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        Log.write("command exited \(process.terminationStatus): \(detail.suffix(300))")
        return "The command failed (exit \(process.terminationStatus)). The log in Settings has the details."
    }
}
