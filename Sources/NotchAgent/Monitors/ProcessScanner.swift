import Foundation

struct ScannedProcess {
    let pid: Int32
    let ppid: Int32
    let brand: AgentBrand
    let cpu: Double
    let tty: String?
    let cwd: String?
    let conversationId: String?
    let projectName: String
    let terminalApp: String
    let elapsedSeconds: Int
}

final class ProcessScanner {
    private struct ProcDetailsCache {
        let cwd: String?
        let conversationId: String?
        let fetchedAt: Date
    }

    private var detailsCache: [Int32: ProcDetailsCache] = [:]
    private let queue = DispatchQueue(label: "com.guangjun.notchagent.procscan", qos: .utility)

    func scan(completion: @escaping ([ScannedProcess]) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let results = self.performScan()
            completion(results)
        }
    }

    private func performScan() -> [ScannedProcess] {
        guard let output = runCommand("/bin/ps", ["-eo", "pid=,ppid=,pcpu=,etime=,tty=,comm=,args="]) else {
            return []
        }

        struct RawProc {
            let pid: Int32
            let ppid: Int32
            let cpu: Double
            let etime: String
            let tty: String
            let comm: String
            let args: String
        }

        var allProcs: [Int32: RawProc] = [:]
        var candidates: [RawProc] = []

        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 6, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count >= 6,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]) else { continue }
            let cpu = Double(parts[2]) ?? 0
            let etime = String(parts[3])
            let tty = String(parts[4])
            let comm = String(parts[5])
            let args = parts.count > 6 ? String(parts[6]) : comm
            let proc = RawProc(pid: pid, ppid: ppid, cpu: cpu, etime: etime, tty: tty, comm: comm, args: args)
            allProcs[pid] = proc
            candidates.append(proc)
        }

        var matched: [ScannedProcess] = []
        var activePIDs = Set<Int32>()

        for proc in candidates {
            guard let brand = classify(comm: proc.comm, args: proc.args, cpu: proc.cpu) else { continue }
            activePIDs.insert(proc.pid)

            let details = resolveProcessDetails(pid: proc.pid, needConvId: brand == .agy)
            let projectName: String
            if let cwd = details.cwd, !cwd.isEmpty {
                let name = URL(fileURLWithPath: cwd).lastPathComponent
                projectName = name.isEmpty || name == "/" ? brand.displayName : name
            } else {
                projectName = brand.displayName
            }

            let normalizedTTY: String? = (proc.tty == "??" || proc.tty == "-")
                ? nil
                : (proc.tty.hasPrefix("/dev/") ? proc.tty : "/dev/\(proc.tty)")

            let terminal = resolveParentTerminal(pid: proc.pid, lookup: { allProcs[$0].map { ($0.ppid, $0.comm, $0.args) } })
            let elapsed = parseElapsed(proc.etime)

            matched.append(ScannedProcess(
                pid: proc.pid,
                ppid: proc.ppid,
                brand: brand,
                cpu: proc.cpu,
                tty: normalizedTTY,
                cwd: details.cwd,
                conversationId: details.conversationId,
                projectName: projectName,
                terminalApp: terminal,
                elapsedSeconds: elapsed
            ))
        }

        detailsCache = detailsCache.filter { activePIDs.contains($0.key) }
        return matched
    }

    private func classify(comm: String, args: String, cpu: Double) -> AgentBrand? {
        let baseComm = URL(fileURLWithPath: comm).lastPathComponent.lowercased()
        let lowerArgs = args.lowercased()

        if lowerArgs.contains("notchagent") || lowerArgs.contains("crashpad") ||
            lowerArgs.contains("sparkle") || lowerArgs.contains("updater") ||
            lowerArgs.contains("--type=renderer") || lowerArgs.contains("--type=gpu") ||
            lowerArgs.contains("--type=utility") || lowerArgs.contains("mcp-server") ||
            lowerArgs.contains("extension-host") {
            return nil
        }

        if baseComm == "agy" || lowerArgs.hasPrefix("agy ") || lowerArgs.contains("/.local/bin/agy") {
            return .agy
        }

        if baseComm == "claude" || lowerArgs.hasPrefix("claude ") || lowerArgs == "claude" ||
            lowerArgs.contains("/.local/bin/claude") {
            return .claude
        }

        if (baseComm == "codex" || lowerArgs.hasPrefix("codex ") || lowerArgs.contains("/homebrew/bin/codex")) &&
            !lowerArgs.contains("chatgpt.app") && !lowerArgs.contains("codex-code-mode-host") {
            return .codex
        }

        if baseComm == "workbuddy" && cpu > 2.5 {
            return .workbuddy
        }

        return nil
    }

    private func resolveProcessDetails(pid: Int32, needConvId: Bool) -> (cwd: String?, conversationId: String?) {
        let now = Date()
        if let cached = detailsCache[pid], now.timeIntervalSince(cached.fetchedAt) < 10 {
            if !needConvId || cached.conversationId != nil {
                return (cached.cwd, cached.conversationId)
            }
        }

        // Single lightweight lsof call: fetch cwd + open brain/<uuid> folder for agy
        let args = needConvId
            ? ["-a", "-p", "\(pid)", "-Ffn"]
            : ["-a", "-p", "\(pid)", "-d", "cwd", "-Fn"]

        guard let output = runCommand("/usr/sbin/lsof", args) else {
            return (nil, nil)
        }

        var cwd: String? = nil
        var convId: String? = nil
        var currentFD = ""

        for line in output.split(separator: "\n") {
            if line.hasPrefix("f") {
                currentFD = String(line.dropFirst())
            } else if line.hasPrefix("n") {
                let path = String(line.dropFirst())
                if currentFD == "cwd" || (!needConvId && cwd == nil) {
                    cwd = path
                }
                if needConvId, convId == nil, let range = path.range(of: "/.gemini/antigravity-cli/brain/") {
                    let after = path[range.upperBound...]
                    let candidate = String(after.split(separator: "/").first ?? "")
                    // UUID format: 36 chars with dashes (e.g. fcaebcbc-db3b-4b3c-b5d1-1a59f6aa39eb)
                    if candidate.count == 36 && candidate.contains("-") {
                        convId = candidate
                    }
                }
            }
        }

        detailsCache[pid] = ProcDetailsCache(cwd: cwd, conversationId: convId, fetchedAt: now)
        return (cwd, convId)
    }

    private func resolveParentTerminal(
        pid: Int32,
        lookup: (Int32) -> (ppid: Int32, comm: String, args: String)?
    ) -> String {
        var current = pid
        for _ in 0..<8 {
            guard let info = lookup(current) else { break }
            let joined = (info.comm + " " + info.args).lowercased()
            if joined.contains("cursor.app") { return "Cursor" }
            if joined.contains("antigravity ide") { return "Antigravity IDE" }
            if joined.contains("visual studio code") || joined.contains("/code.app") { return "Visual Studio Code" }
            if joined.contains("iterm") { return "iTerm2" }
            if joined.contains("ghostty") { return "Ghostty" }
            if joined.contains("warp") { return "Warp" }
            if joined.contains("kitty") { return "kitty" }
            if joined.contains("workbuddy") { return "WorkBuddy" }
            if joined.contains("terminal.app") { return "Terminal" }
            if info.ppid <= 1 || info.ppid == current { break }
            current = info.ppid
        }
        return "Terminal"
    }

    private func parseElapsed(_ str: String) -> Int {
        var days = 0
        var timePart = str
        if let dashIdx = str.firstIndex(of: "-") {
            days = Int(str[..<dashIdx]) ?? 0
            timePart = String(str[str.index(after: dashIdx)...])
        }
        let comps = timePart.split(separator: ":").compactMap { Int($0) }
        switch comps.count {
        case 2: return days * 86400 + comps[0] * 60 + comps[1]
        case 3: return days * 86400 + comps[0] * 3600 + comps[1] * 60 + comps[2]
        default: return 0
        }
    }

    private func runCommand(_ path: String, _ args: [String]) -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}
