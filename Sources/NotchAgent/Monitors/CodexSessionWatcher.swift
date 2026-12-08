import Foundation

struct CodexSessionSnapshot {
    let sessionId: String
    let projectTitle: String
    let stepDescription: String
    let progress: Double
    let isRunning: Bool
    let justCompleted: Bool
    let startedAt: Date
    let modifiedAt: Date
    let cwd: String?
    let isDesktopApp: Bool
}

final class CodexSessionWatcher {
    private let sessionsRoot: URL
    private let stateDBPath: String
    private let queue = DispatchQueue(label: "com.guangjun.notchagent.codexwatch", qos: .utility)

    private var hasCompletedInitialBaseline: Bool = false
    private var previousRunningState: [String: Bool] = [:]
    private var lastSeenCompleteOrdinal: [String: Int] = [:]
    private var metaCache: [String: (title: String, cwd: String?, isDesktop: Bool)] = [:]
    private var titleDBCache: [String: (title: String, cwd: String)] = [:]
    private var lastDBFetch: Date = .distantPast

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.sessionsRoot = home.appendingPathComponent(".codex/sessions")
        self.stateDBPath = home.appendingPathComponent(".codex/state_5.sqlite").path
    }

    func poll(completion: @escaping ([CodexSessionSnapshot]) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let snaps = self.scanRecentRollouts()
            self.hasCompletedInitialBaseline = true
            completion(snaps)
        }
    }

    private func scanRecentRollouts() -> [CodexSessionSnapshot] {
        let fm = FileManager.default
        let now = Date()
        let cal = Calendar.current

        var candidateFiles: [(url: URL, modDate: Date)] = []
        for dayOffset in [0, -1] {
            guard let date = cal.date(byAdding: .day, value: dayOffset, to: now) else { continue }
            let comps = cal.dateComponents([.year, .month, .day], from: date)
            guard let y = comps.year, let m = comps.month, let d = comps.day else { continue }
            let dir = sessionsRoot
                .appendingPathComponent(String(format: "%04d", y))
                .appendingPathComponent(String(format: "%02d", m))
                .appendingPathComponent(String(format: "%02d", d))

            guard let files = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for file in files where file.pathExtension == "jsonl" {
                guard let attrs = try? fm.attributesOfItem(atPath: file.path),
                      let mod = attrs[.modificationDate] as? Date else { continue }
                if now.timeIntervalSince(mod) < 900 {
                    candidateFiles.append((file, mod))
                }
            }
        }

        guard !candidateFiles.isEmpty else { return [] }
        refreshThreadTitlesIfNeeded()

        var results: [CodexSessionSnapshot] = []
        for item in candidateFiles.sorted(by: { $0.modDate > $1.modDate }).prefix(8) {
            if let snap = parseRollout(url: item.url, modDate: item.modDate, now: now) {
                results.append(snap)
            }
        }
        return results
    }

    private func refreshThreadTitlesIfNeeded() {
        let now = Date()
        guard now.timeIntervalSince(lastDBFetch) > 8 else { return }
        lastDBFetch = now
        guard FileManager.default.fileExists(atPath: stateDBPath) else { return }

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        task.arguments = [
            "-readonly",
            "-separator", "\u{1F}",
            stateDBPath,
            "SELECT rollout_path, replace(replace(title, char(10), ' '), char(13), ' '), cwd FROM threads ORDER BY updated_at DESC LIMIT 24;"
        ]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard let out = String(data: data, encoding: .utf8) else { return }
            var map: [String: (title: String, cwd: String)] = [:]
            for line in out.split(separator: "\n") {
                let parts = line.split(separator: "\u{1F}", omittingEmptySubsequences: false)
                if parts.count >= 3 {
                    let path = String(parts[0])
                    let rawTitle = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let cwd = String(parts[2])
                    map[path] = (rawTitle, cwd)
                }
            }
            if !map.isEmpty {
                titleDBCache = map
            }
        } catch {
            // Ignore transient sqlite read errors
        }
    }

    private func parseMeta(url: URL) -> (title: String, cwd: String?, isDesktop: Bool) {
        let path = url.path
        if let dbInfo = titleDBCache[path] {
            let folder = URL(fileURLWithPath: dbInfo.cwd).lastPathComponent
            let cleanTitle = sanitizeHeadline(dbInfo.title, maxLen: 24)
            let displayTitle: String
            if !cleanTitle.isEmpty && folder == "new-chat" {
                displayTitle = cleanTitle
            } else if !folder.isEmpty && folder != "new-chat" {
                displayTitle = folder
            } else if !cleanTitle.isEmpty {
                displayTitle = cleanTitle
            } else {
                displayTitle = "Codex 会话"
            }
            let isDesktop = dbInfo.cwd.contains("/Documents/Codex/") || metaCache[path]?.isDesktop == true
            return (displayTitle, dbInfo.cwd, isDesktop)
        }

        if let cached = metaCache[path] {
            return cached
        }

        var cwd: String? = nil
        var isDesktop = true
        var title = "Codex 会话"

        if let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            if let headData = try? handle.read(upToCount: 12288),
               let headText = String(data: headData, encoding: .utf8) {
                for line in headText.split(separator: "\n").prefix(8) {
                    guard let d = line.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                          let payload = obj["payload"] as? [String: Any] else { continue }
                    if let c = payload["cwd"] as? String {
                        cwd = c
                        let folder = URL(fileURLWithPath: c).lastPathComponent
                        if !folder.isEmpty && folder != "new-chat" {
                            title = folder
                        }
                    }
                    if let orig = payload["originator"] as? String {
                        isDesktop = orig.lowercased().contains("desktop") || orig.lowercased().contains("chatgpt") || orig.lowercased().contains("app")
                    }
                }
            }
        }

        let entry = (title, cwd, isDesktop)
        metaCache[path] = entry
        return entry
    }

    private func parseRollout(url: URL, modDate: Date, now: Date) -> CodexSessionSnapshot? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        // Read 256KB tail so long encrypted reasoning blocks never push task_started out of view
        let fileSize = (try? handle.seekToEnd()) ?? 0
        let readBytes: UInt64 = min(fileSize, 262_144)
        try? handle.seek(toOffset: fileSize - readBytes)
        guard let data = try? handle.readToEnd(),
              let text = String(data: data, encoding: .utf8) else { return nil }

        let lines = text.split(separator: "\n")
        let sessionId = url.deletingPathExtension().lastPathComponent
        let meta = parseMeta(url: url)

        var lastActivityIndex = -1
        var lastTaskStartedIndex = -1
        var lastTaskCompleteIndex = -1
        var lastTaskCompleteOrdinal = -1
        var lastTaskCompleteDate: Date? = nil
        var taskStartDate: Date? = nil
        var stepsSinceComplete = 0
        var latestStepText = ""

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        for (idx, rawLine) in lines.enumerated() {
            guard let lineData = rawLine.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }

            let outerType = obj["type"] as? String ?? ""
            let ordinal = obj["ordinal"] as? Int ?? idx
            let payload = obj["payload"] as? [String: Any]
            let pType = payload?["type"] as? String ?? ""
            let lineDate = (obj["timestamp"] as? String).flatMap { isoFormatter.date(from: $0) }

            if outerType == "event_msg" {
                switch pType {
                case "task_started", "turn_started":
                    lastTaskStartedIndex = idx
                    lastActivityIndex = idx
                    stepsSinceComplete = 1
                    latestStepText = "开始思考与规划任务..."
                    if let lineDate { taskStartDate = lineDate }
                case "task_complete", "turn_complete", "turn_aborted":
                    lastTaskCompleteIndex = idx
                    lastTaskCompleteOrdinal = ordinal
                    lastTaskCompleteDate = lineDate ?? modDate
                    stepsSinceComplete = 0
                case "item_completed":
                    lastActivityIndex = idx
                    stepsSinceComplete += 1
                default:
                    break
                }
            } else if outerType == "response_item" {
                if pType == "reasoning" {
                    lastActivityIndex = idx
                    stepsSinceComplete += 1
                    if let summary = payload?["summary"] as? [[String: Any]],
                       let firstText = summary.first?["text"] as? String {
                        let clean = sanitizeHeadline(firstText, maxLen: 36)
                        if !clean.isEmpty { latestStepText = clean }
                    } else if latestStepText.isEmpty {
                        latestStepText = "深度思考推理中..."
                    }
                } else if pType == "custom_tool_call" || pType == "function_call" {
                    lastActivityIndex = idx
                    stepsSinceComplete += 1
                    if let name = payload?["name"] as? String {
                        latestStepText = "正在调用 \(humanizeTool(name))..."
                    }
                } else if pType == "message", (payload?["role"] as? String) == "user" {
                    lastActivityIndex = idx
                }
            }
        }

        let age = now.timeIntervalSince(modDate)
        // Running if ANY active event occurred after the last task_complete (even if task_started was >256KB ago!)
        let hasOpenTurn = lastActivityIndex > lastTaskCompleteIndex && (lastTaskStartedIndex > lastTaskCompleteIndex || age < 120)
        let isRunning = hasOpenTurn && age < 240

        let wasRunning = previousRunningState[sessionId] ?? false
        let prevKnownOrd = lastSeenCompleteOrdinal[sessionId]

        var justCompleted = false
        if lastTaskCompleteIndex >= 0 && !isRunning {
            let completeAge = now.timeIntervalSince(lastTaskCompleteDate ?? modDate)
            if hasCompletedInitialBaseline {
                // Fire whenever we see a brand-new task_complete ordinal (covers both long turns & ultra-fast turns!)
                if let prevKnownOrd {
                    if lastTaskCompleteOrdinal > prevKnownOrd && completeAge < 45 {
                        justCompleted = true
                    }
                } else if (wasRunning || completeAge < 25) {
                    justCompleted = true
                }
            }
            lastSeenCompleteOrdinal[sessionId] = max(prevKnownOrd ?? -1, lastTaskCompleteOrdinal)
        }
        previousRunningState[sessionId] = isRunning

        // Show while running, when just completed, or briefly (75s) after completion so completed cards don't linger forever
        guard isRunning || justCompleted || age < 75 else {
            return nil
        }

        let progress: Double = isRunning
            ? min(94.0, 22.0 + Double(stepsSinceComplete) * 7.0)
            : 100.0

        let stepDesc: String = isRunning
            ? (latestStepText.isEmpty ? "Codex 正在执行中..." : latestStepText)
            : "本轮任务已完成"

        return CodexSessionSnapshot(
            sessionId: sessionId,
            projectTitle: meta.title,
            stepDescription: stepDesc,
            progress: progress,
            isRunning: isRunning,
            justCompleted: justCompleted,
            startedAt: taskStartDate ?? modDate.addingTimeInterval(-25),
            modifiedAt: modDate,
            cwd: meta.cwd,
            isDesktopApp: meta.isDesktop
        )
    }

    private func sanitizeHeadline(_ raw: String, maxLen: Int) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "&#x20;", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.count <= maxLen { return cleaned }
        return String(cleaned.prefix(maxLen)) + "…"
    }

    private func humanizeTool(_ name: String) -> String {
        switch name.lowercased() {
        case "exec", "shell", "shell_command": return "终端命令"
        case "apply_patch": return "代码修改"
        case "web_search": return "网页检索"
        case "view_image": return "图片分析"
        default: return name
        }
    }
}
