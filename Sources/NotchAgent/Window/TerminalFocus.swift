import AppKit

enum TerminalFocus {
    static func focus(
        appName: String,
        tty: String? = nil,
        projectName: String? = nil,
        workingDirectory: String? = nil
    ) {
        let lower = appName.lowercased()

        // 1. Precision Terminal.app tab/window focus by exact TTY (e.g. /dev/ttys003)
        if lower.contains("terminal"), let tty, !tty.isEmpty {
            let escaped = escapeAS(tty)
            let script = """
            tell application "Terminal"
                activate
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is "\(escaped)" then
                            set selected tab of w to t
                            set index of w to 1
                            return "OK"
                        end if
                    end repeat
                end repeat
            end tell
            """
            runAppleScriptAsync(script)
            return
        }

        // 2. Precision iTerm2 session/tab/window focus by exact TTY
        if lower.contains("iterm"), let tty, !tty.isEmpty {
            let escaped = escapeAS(tty)
            let script = """
            tell application "iTerm2"
                activate
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is "\(escaped)" then
                                select t
                                select w
                                return "OK"
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
            """
            runAppleScriptAsync(script)
            return
        }

        // 3. Precision VS Code / Cursor / Antigravity IDE workspace window focus
        if lower.contains("visual studio code") || lower.contains("cursor") || lower.contains("antigravity ide") {
            activateApp(appName: appName)
            let processName: String
            if lower.contains("cursor") { processName = "Cursor" }
            else if lower.contains("antigravity") { processName = "Antigravity IDE" }
            else { processName = "Code" }

            if let proj = projectName, !proj.isEmpty {
                let escapedProj = escapeAS(proj)
                let raiseScript = """
                tell application "System Events"
                    if exists process "\(processName)" then
                        tell process "\(processName)"
                            repeat with w in windows
                                if name of w contains "\(escapedProj)" then
                                    perform action "AXRaise" of w
                                    set frontmost to true
                                    return "OK"
                                end if
                            end repeat
                        end tell
                    end if
                end tell
                """
                runAppleScriptAsync(raiseScript)
            }

            // Also ask VS Code / Cursor directly to focus the exact workspace folder if we have cwd
            if let cwd = workingDirectory, !cwd.isEmpty {
                let appBundleName = lower.contains("cursor") ? "Cursor" : (lower.contains("antigravity") ? "Antigravity IDE" : "Visual Studio Code")
                DispatchQueue.global(qos: .userInitiated).async {
                    let task = Process()
                    task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                    task.arguments = ["-a", appBundleName, cwd]
                    try? task.run()
                }
            }
            return
        }

        // 4. General App Activation (Codex Desktop / WorkBuddy / Ghostty / Warp / Claude)
        activateApp(appName: appName)
    }

    private static func activateApp(appName: String) {
        let targets = candidateNames(for: appName)
        for name in targets {
            if let running = NSWorkspace.shared.runningApplications.first(where: {
                ($0.localizedName?.localizedCaseInsensitiveCompare(name) == .orderedSame) ||
                ($0.bundleURL?.deletingPathExtension().lastPathComponent.localizedCaseInsensitiveCompare(name) == .orderedSame)
            }) {
                running.activate(options: [.activateAllWindows])
                return
            }
        }

        if let first = targets.first,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdHint(for: first)) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private static func runAppleScriptAsync(_ source: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            task.arguments = ["-e", source]
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            try? task.run()
        }
    }

    private static func escapeAS(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func candidateNames(for appName: String) -> [String] {
        let lower = appName.lowercased()
        if lower.contains("codex") || lower.contains("chatgpt") { return ["ChatGPT", "Codex++", "Codex"] }
        if lower.contains("cursor") { return ["Cursor"] }
        if lower.contains("iterm") { return ["iTerm2", "iTerm"] }
        if lower.contains("ghostty") { return ["Ghostty"] }
        if lower.contains("warp") { return ["Warp"] }
        if lower.contains("code") { return ["Visual Studio Code", "Code"] }
        if lower.contains("workbuddy") { return ["WorkBuddy"] }
        if lower.contains("antigravity") { return ["Antigravity IDE", "Antigravity"] }
        if lower.contains("claude") { return ["Claude"] }
        return [appName, "Terminal"]
    }

    private static func bundleIdHint(for name: String) -> String {
        switch name.lowercased() {
        case "chatgpt", "codex", "codex++": return "com.openai.codex"
        case "cursor": return "com.todesktop.230313mzl4w4u92"
        case "iterm2", "iterm": return "com.googlecode.iterm2"
        case "terminal": return "com.apple.Terminal"
        case "ghostty": return "com.mitchellh.ghostty"
        default: return "com.apple.Terminal"
        }
    }
}
