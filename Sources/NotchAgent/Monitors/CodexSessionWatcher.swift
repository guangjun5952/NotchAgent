import Foundation

struct CodexSessionSnapshot {
    let sessionId: String
    let codexUUID: String?
    let projectTitle: String
    let stepDescription: String
    let replySummary: String?
    let mediaPaths: [String]
    let progress: Double
    let isRunning: Bool
    let justCompleted: Bool
    let justReportedProgress: Bool
    let progressReportText: String?
    let justRequestedChoice: Bool
    let choiceQuestion: AgentChoiceQuestion?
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
    private var lastSeenCommentaryOrdinal: [String: Int] = [:]
    private var lastProgressPushAt: [String: Date] = [:]
    private var lastSeenChoiceCallId: [String: String] = [:]
    private var metaCache: [String: (title: String, cwd: String?, isDesktop: Bool, isSubagent: Bool)] = [:]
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
        for item in candidateFiles.sorted(by: { $0.modDate > $1.modDate }).prefix(10) {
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

    private func parseMeta(url: URL) -> (title: String, cwd: String?, isDesktop: Bool, isSubagent: Bool) {
        let path = url.path
        if let cached = metaCache[path] {
            if !cached.isSubagent, let dbInfo = titleDBCache[path] {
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
                    displayTitle = cached.title
                }
                return (displayTitle, dbInfo.cwd, cached.isDesktop, false)
            }
            return cached
        }

        var cwd: String? = nil
        var isDesktop = true
        var isSubagent = false
        var title = "Codex 会话"

        for lineData in Self.readHeaderLines(from: url, maxLines: 6, maxBytes: 524_288) {
            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any] else { continue }

            // Detect internal Codex child subagents & guardian review threads so they never trigger fake top-level completion cards
            if let parentId = payload["parent_thread_id"] as? String, !parentId.isEmpty {
                isSubagent = true
            }
            if let threadSource = (payload["thread_source"] as? String)?.lowercased(),
               threadSource == "guardian_review" || threadSource.contains("guardian") || threadSource.contains("subagent") {
                isSubagent = true
            }
            if let sourceDict = payload["source"] as? [String: Any], sourceDict["subagent"] != nil {
                isSubagent = true
            } else if let sourceStr = (payload["source"] as? String)?.lowercased(),
                      sourceStr.contains("subagent") || sourceStr.contains("guardian") {
                isSubagent = true
            }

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

        if let dbInfo = titleDBCache[path] {
            let folder = URL(fileURLWithPath: dbInfo.cwd).lastPathComponent
            let cleanTitle = sanitizeHeadline(dbInfo.title, maxLen: 24)
            if !cleanTitle.isEmpty && folder == "new-chat" {
                title = cleanTitle
            } else if !folder.isEmpty && folder != "new-chat" {
                title = folder
            } else if !cleanTitle.isEmpty {
                title = cleanTitle
            }
            if cwd == nil { cwd = dbInfo.cwd }
        }

        let entry = (title, cwd, isDesktop, isSubagent)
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
        if meta.cwd == "/" || meta.isSubagent {
            return nil // Ignore root suggestion probes and internal child/guardian subagents
        }

        var lastActivityIndex = -1
        var lastTaskStartedIndex = -1
        var lastTaskCompleteIndex = -1
        var lastTaskCompleteOrdinal = -1
        var lastTaskCompleteDate: Date? = nil
        var lastAbortedIndex = -1
        var taskStartDate: Date? = nil
        var stepsSinceComplete = 0
        var latestStepText = ""

        // Distinguish mid-task commentary vs true final answer
        var lastFinalAnswerIndex = -1
        var latestFinalAnswer: String? = nil
        var latestCommentaryText: String? = nil
        var latestCommentaryOrdinal = -1
        var latestCommentaryDate: Date? = nil
        var latestMediaPaths: [String] = []
        var lastCompleteWasStatusOnly = false

        // Track unanswered request_user_input / request_user_input_async choices
        var pendingChoiceByCallId: [String: (question: AgentChoiceQuestion, index: Int, date: Date?)] = [:]
        var answeredCallIds = Set<String>()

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
                    lastCompleteWasStatusOnly = false
                    latestStepText = "开始思考与规划任务..."
                    if let lineDate { taskStartDate = lineDate }

                case "turn_aborted":
                    // Aborted turns stop execution cleanly WITHOUT triggering a false "任务已完成" card
                    lastAbortedIndex = idx
                    stepsSinceComplete = 0

                case "task_complete", "turn_complete":
                    lastTaskCompleteIndex = idx
                    lastTaskCompleteOrdinal = ordinal
                    lastTaskCompleteDate = lineDate ?? modDate
                    stepsSinceComplete = 0
                    if let msg = payload?["last_agent_message"] as? String {
                        let trimmed = msg.trimmingCharacters(in: .whitespacesAndNewlines)
                        if Self.isGuardianReviewJSON(trimmed) {
                            return nil
                        }
                        let m = AgyTranscriptWatcher.extractMediaPaths(from: msg, cwd: meta.cwd)
                        if !m.isEmpty { latestMediaPaths = m }
                        let cleaned = AgyTranscriptWatcher.cleanSummary(msg, maxLen: 1800)
                        if trimmed.hasPrefix("[STATUS]") {
                            lastCompleteWasStatusOnly = true
                            if !cleaned.isEmpty {
                                latestCommentaryText = cleaned.replacingOccurrences(of: "[STATUS]", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                                latestCommentaryOrdinal = ordinal
                                latestCommentaryDate = lineDate ?? modDate
                            }
                        } else {
                            lastCompleteWasStatusOnly = false
                            if !cleaned.isEmpty {
                                latestFinalAnswer = cleaned
                                lastFinalAnswerIndex = idx
                            }
                        }
                    }

                case "item_completed", "raw_response_completed":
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
                    let name = payload?["name"] as? String ?? ""
                    let callId = (payload?["call_id"] as? String) ?? (payload?["id"] as? String) ?? "call-\(idx)"
                    if name == "request_user_input" || name == "request_user_input_async" || name == "ask_user" {
                        if let parsedQ = Self.parseChoiceQuestion(fromArguments: payload?["arguments"]) {
                            pendingChoiceByCallId[callId] = (parsedQ, idx, lineDate)
                            latestStepText = "等待你的选择：\(sanitizeHeadline(parsedQ.title, maxLen: 26))"
                        }
                    } else if !name.isEmpty {
                        latestStepText = "正在调用 \(humanizeTool(name))..."
                    }
                } else if pType == "function_call_output" || pType == "custom_tool_call_output" {
                    lastActivityIndex = idx
                    if let callId = payload?["call_id"] as? String {
                        answeredCallIds.insert(callId)
                    }
                } else if pType == "message", (payload?["role"] as? String) == "user" {
                    lastActivityIndex = idx
                    // A new user message implicitly answers any earlier pending choice prompt
                    pendingChoiceByCallId.removeAll()
                } else if pType == "message", (payload?["role"] as? String) == "assistant" {
                    let phase = (payload?["phase"] as? String ?? "").lowercased()
                    if let contentArr = payload?["content"] as? [[String: Any]] {
                        let parts = contentArr.compactMap { item -> String? in
                            guard let t = item["type"] as? String,
                                  (t == "output_text" || t == "text"),
                                  let txt = item["text"] as? String,
                                  !txt.isEmpty else { return nil }
                            return txt
                        }
                        if !parts.isEmpty {
                            let rawJoined = parts.joined(separator: "\n")
                            if Self.isGuardianReviewJSON(rawJoined) {
                                return nil
                            }
                            let m = AgyTranscriptWatcher.extractMediaPaths(from: rawJoined, cwd: meta.cwd)
                            if !m.isEmpty { latestMediaPaths = m }
                            let cleaned = AgyTranscriptWatcher.cleanSummary(rawJoined, maxLen: 1800)

                            if phase == "commentary" || rawJoined.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[STATUS]") {
                                // Mid-task progress update: task is STILL running! Never treat as completed!
                                lastActivityIndex = idx
                                stepsSinceComplete += 1
                                let stripped = cleaned.replacingOccurrences(of: "[STATUS]", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                                if !stripped.isEmpty {
                                    latestCommentaryText = stripped
                                    latestCommentaryOrdinal = ordinal
                                    latestCommentaryDate = lineDate ?? modDate
                                    latestStepText = sanitizeHeadline(stripped, maxLen: 40)
                                }
                            } else {
                                if !cleaned.isEmpty {
                                    latestFinalAnswer = cleaned
                                    lastFinalAnswerIndex = idx
                                }
                            }
                        }
                    }
                }
            }
        }

        let age = now.timeIntervalSince(modDate)
        let lastStopIndex = max(lastTaskCompleteIndex, lastAbortedIndex)
        let hasOpenTurn = lastActivityIndex > lastStopIndex && (lastTaskStartedIndex > lastStopIndex || age < 120)
        let isRunning = hasOpenTurn && age < 240

        // Check for an unanswered interactive user choice question
        let unansweredChoice = pendingChoiceByCallId
            .filter { !answeredCallIds.contains($0.key) }
            .sorted { $0.value.index > $1.value.index }
            .first

        var activeChoice: AgentChoiceQuestion? = nil
        var justRequestedChoice = false
        if let (callId, info) = unansweredChoice {
            let choiceAge = now.timeIntervalSince(info.date ?? modDate)
            if choiceAge < 300 {
                activeChoice = info.question
                if hasCompletedInitialBaseline && lastSeenChoiceCallId[sessionId] != callId && choiceAge < 90 {
                    justRequestedChoice = true
                }
                lastSeenChoiceCallId[sessionId] = callId
            }
        }

        let wasRunning = previousRunningState[sessionId] ?? false
        let prevKnownOrd = lastSeenCompleteOrdinal[sessionId]
        let prevCommentaryOrd = lastSeenCommentaryOrdinal[sessionId]

        // 1. Check mid-task commentary progress report (distinct from completion!)
        var justReportedProgress = false
        var progressReportText: String? = nil
        if let commentary = latestCommentaryText, !commentary.isEmpty, latestCommentaryOrdinal >= 0 {
            let commentaryAge = now.timeIntervalSince(latestCommentaryDate ?? modDate)
            let isTurnProgressOnly = (lastTaskCompleteIndex > lastAbortedIndex && lastCompleteWasStatusOnly)
            let shouldConsiderProgress = (isRunning || isTurnProgressOnly) && activeChoice == nil

            if hasCompletedInitialBaseline && shouldConsiderProgress && commentaryAge < 45 {
                let isBrandNew = (prevCommentaryOrd == nil) || (latestCommentaryOrdinal > prevCommentaryOrd!)
                let lastPush = lastProgressPushAt[sessionId] ?? .distantPast
                let cooldownOk = now.timeIntervalSince(lastPush) >= 18 || isTurnProgressOnly
                if isBrandNew && cooldownOk && commentary.count >= 10 {
                    justReportedProgress = true
                    progressReportText = commentary
                    lastProgressPushAt[sessionId] = now
                }
            }
            lastSeenCommentaryOrdinal[sessionId] = max(prevCommentaryOrd ?? -1, latestCommentaryOrdinal)
        }

        // 2. Check genuine task_complete (must NOT be an aborted turn, status-only commentary, or unanswered choice!)
        var justCompleted = false
        if lastTaskCompleteIndex >= 0 && lastTaskCompleteIndex > lastAbortedIndex && !isRunning && activeChoice == nil {
            let completeAge = now.timeIntervalSince(lastTaskCompleteDate ?? modDate)
            let hasCurrentTurnFinal = (lastTaskStartedIndex >= 0)
                ? (lastFinalAnswerIndex >= lastTaskStartedIndex)
                : (latestFinalAnswer != nil)
            let hasGenuineFinal = !lastCompleteWasStatusOnly && hasCurrentTurnFinal

            if hasCompletedInitialBaseline && hasGenuineFinal {
                if let prevKnownOrd {
                    if lastTaskCompleteOrdinal > prevKnownOrd && completeAge < 45 {
                        justCompleted = true
                    }
                } else if wasRunning || completeAge < 25 {
                    justCompleted = true
                }
            }
            lastSeenCompleteOrdinal[sessionId] = max(prevKnownOrd ?? -1, lastTaskCompleteOrdinal)
        }
        previousRunningState[sessionId] = isRunning

        guard isRunning || justCompleted || justReportedProgress || activeChoice != nil || age < 75 else {
            return nil
        }

        let progress: Double = (isRunning || activeChoice != nil)
            ? min(94.0, 22.0 + Double(stepsSinceComplete) * 7.0)
            : 100.0

        let stepDesc: String
        if let q = activeChoice {
            stepDesc = "等待选择：\(sanitizeHeadline(q.title, maxLen: 28))"
        } else if isRunning {
            stepDesc = latestStepText.isEmpty ? "Codex 正在执行中..." : latestStepText
        } else if lastCompleteWasStatusOnly {
            stepDesc = latestStepText.isEmpty ? "阶段进展已回报" : latestStepText
        } else {
            stepDesc = "本轮任务已完成"
        }

        let extractedUUID = Self.extractTrailingUUID(from: sessionId)
        return CodexSessionSnapshot(
            sessionId: sessionId,
            codexUUID: extractedUUID,
            projectTitle: meta.title,
            stepDescription: stepDesc,
            replySummary: latestFinalAnswer ?? latestCommentaryText,
            mediaPaths: latestMediaPaths,
            progress: progress,
            isRunning: isRunning,
            justCompleted: justCompleted,
            justReportedProgress: justReportedProgress,
            progressReportText: progressReportText,
            justRequestedChoice: justRequestedChoice,
            choiceQuestion: activeChoice,
            startedAt: taskStartDate ?? modDate.addingTimeInterval(-25),
            modifiedAt: modDate,
            cwd: meta.cwd,
            isDesktopApp: meta.isDesktop
        )
    }

    private static func parseChoiceQuestion(fromArguments rawArgs: Any?) -> AgentChoiceQuestion? {
        var dict: [String: Any]? = rawArgs as? [String: Any]
        if dict == nil, let str = rawArgs as? String, let data = str.data(using: .utf8) {
            dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        guard let dict else { return nil }

        if let questions = dict["questions"] as? [[String: Any]], let first = questions.first {
            let title = (first["title"] as? String)
                ?? (first["question"] as? String)
                ?? (first["prompt"] as? String)
                ?? "请选择接下来的处理方式"
            var opts: [String] = []
            if let strArr = first["options"] as? [String] {
                opts = strArr.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            } else if let objArr = first["options"] as? [[String: Any]] {
                opts = objArr.compactMap { o in
                    let lbl = (o["label"] as? String) ?? (o["title"] as? String) ?? (o["text"] as? String) ?? ""
                    let desc = (o["description"] as? String) ?? ""
                    if lbl.isEmpty { return nil }
                    return desc.isEmpty ? lbl : "\(lbl)（\(desc)）"
                }
            }
            if !opts.isEmpty {
                return AgentChoiceQuestion(title: title, options: Array(opts.prefix(6)))
            }
        }
        return nil
    }

    private static func readHeaderLines(from url: URL, maxLines: Int, maxBytes: Int) -> [Data] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }

        var buffer = Data()
        var lines: [Data] = []
        let chunkSize = 32_768

        while lines.count < maxLines && buffer.count < maxBytes {
            let remaining = maxBytes - buffer.count
            guard let chunk = try? handle.read(upToCount: min(chunkSize, remaining)), !chunk.isEmpty else {
                break
            }
            buffer.append(chunk)
            while lines.count < maxLines, let nl = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[..<nl])
                buffer.removeSubrange(...nl)
                if !line.isEmpty { lines.append(line) }
            }
        }
        if lines.count < maxLines && !buffer.isEmpty {
            lines.append(buffer)
        }
        return lines
    }

    private static func isGuardianReviewJSON(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") else { return false }
        return trimmed.contains("\"risk_level\"")
            && trimmed.contains("\"user_authorization\"")
            && trimmed.contains("\"outcome\"")
    }

    private static func extractTrailingUUID(from name: String) -> String? {
        guard name.count >= 36 else { return nil }
        let suffix = String(name.suffix(36))
        return UUID(uuidString: suffix) != nil ? suffix : nil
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
