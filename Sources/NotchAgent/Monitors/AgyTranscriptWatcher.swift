import Foundation

struct AgyTranscriptSnapshot {
    let conversationId: String
    let projectTitle: String
    let stepDescription: String
    let replySummary: String?
    let mediaPaths: [String]
    let isActivelyWorking: Bool
    let justCompleted: Bool
    let justRequestedChoice: Bool
    let choiceQuestion: AgentChoiceQuestion?
    let stepCount: Int
    let modifiedAt: Date
}

final class AgyTranscriptWatcher {
    private let brainURL: URL
    private let queue = DispatchQueue(label: "com.guangjun.notchagent.agywatch", qos: .utility)
    private var previousWorkingState: [String: Bool] = [:]
    private var lastCompletedStep: [String: Int] = [:]
    private var lastChoiceStep: [String: Int] = [:]
    private var topicCache: [String: String] = [:]

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.brainURL = home.appendingPathComponent(".gemini/antigravity-cli/brain")
    }

    func poll(completion: @escaping ([AgyTranscriptSnapshot]) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            completion(self.scanRecentTranscripts())
        }
    }

    private func scanRecentTranscripts() -> [AgyTranscriptSnapshot] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(
            at: brainURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let now = Date()
        var snapshots: [AgyTranscriptSnapshot] = []

        for dir in dirs {
            let logURL = dir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
            guard let attrs = try? fm.attributesOfItem(atPath: logURL.path),
                  let modDate = attrs[.modificationDate] as? Date else {
                continue
            }

            // Only track conversations touched within the last 12 minutes
            let age = now.timeIntervalSince(modDate)
            guard age < 720 else { continue }

            let convId = dir.lastPathComponent
            if let snap = parseTail(logURL: logURL, convId: convId, modDate: modDate, age: age) {
                snapshots.append(snap)
            }
        }

        return snapshots.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private func parseTail(logURL: URL, convId: String, modDate: Date, age: TimeInterval) -> AgyTranscriptSnapshot? {
        guard let handle = try? FileHandle(forReadingFrom: logURL) else { return nil }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        let readBytes: UInt64 = min(fileSize, 49152)
        try? handle.seek(toOffset: fileSize - readBytes)
        guard let data = try? handle.readToEnd(),
              let text = String(data: data, encoding: .utf8) else { return nil }

        let lines = text.split(separator: "\n").suffix(24)
        var latestStepIndex = 0
        var latestType = ""
        var latestStatus = ""
        var latestToolHint = ""
        var hasToolCalls = false
        var latestPlannerReply: String? = nil
        var latestMediaPaths: [String] = []
        var latestUserTopic: String? = nil
        var pendingAskQuestion: AgentChoiceQuestion? = nil
        var pendingAskStepIndex = -1

        for rawLine in lines {
            guard let lineData = rawLine.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            let stepIdx = (obj["step_index"] as? Int) ?? latestStepIndex
            if let idx = obj["step_index"] as? Int { latestStepIndex = max(latestStepIndex, idx) }
            if let type = obj["type"] as? String { latestType = type }
            if let status = obj["status"] as? String { latestStatus = status }

            if latestType == "USER_INPUT", let rawUser = obj["content"] as? String {
                let topic = Self.extractUserTopic(rawUser)
                if !topic.isEmpty { latestUserTopic = topic }
                pendingAskQuestion = nil
            }

            if let calls = obj["tool_calls"] as? [[String: Any]], !calls.isEmpty {
                hasToolCalls = true
                if let name = calls.last?["name"] as? String {
                    latestToolHint = humanizeToolName(name)
                }
                if let askCall = calls.first(where: { ($0["name"] as? String) == "ask_question" }),
                   let q = Self.parseAgyAskQuestion(askCall["args"] ?? askCall["arguments"]) {
                    pendingAskQuestion = q
                    pendingAskStepIndex = stepIdx
                }
            } else if latestType == "PLANNER_RESPONSE" {
                hasToolCalls = false
                pendingAskQuestion = nil
                if let reply = obj["content"] as? String {
                    let extracted = Self.extractMediaPaths(from: reply, cwd: nil)
                    if !extracted.isEmpty {
                        latestMediaPaths = extracted
                    }
                    let cleaned = Self.cleanSummary(reply, maxLen: 1800)
                    if !cleaned.isEmpty {
                        latestPlannerReply = cleaned
                    }
                }
            }

            if let content = obj["content"] as? String, latestType == "GENERIC" {
                pendingAskQuestion = nil
                if content.contains("Command exited") {
                    latestToolHint = "执行终端命令"
                } else if content.contains("Created file") || content.contains("Updated") {
                    latestToolHint = "写入项目代码"
                }
            }
        }

        // Determine if actively working right now vs waiting for user choice vs just finished a turn
        let isWaitingChoice = pendingAskQuestion != nil && age < 240
        let recentlyActive = age < 22
        let isWorking = !isWaitingChoice && recentlyActive && (
            latestStatus != "DONE" ||
            latestType == "USER_INPUT" ||
            latestType == "GENERIC" ||
            hasToolCalls
        )

        let wasWorking = previousWorkingState[convId] ?? false
        let prevDoneStep = lastCompletedStep[convId] ?? -1
        let justFinished = wasWorking && !isWorking && !isWaitingChoice && latestType == "PLANNER_RESPONSE" && latestStatus == "DONE" && latestStepIndex > prevDoneStep

        let prevChoiceStep = lastChoiceStep[convId] ?? -1
        let justRequestedChoice = isWaitingChoice && pendingAskStepIndex > prevChoiceStep && age < 60
        if justRequestedChoice {
            lastChoiceStep[convId] = pendingAskStepIndex
        }

        previousWorkingState[convId] = isWorking
        if justFinished {
            lastCompletedStep[convId] = latestStepIndex
        }

        let stepDesc: String
        if let q = pendingAskQuestion, isWaitingChoice {
            stepDesc = "等待选择：\(String(q.title.prefix(28)))"
        } else if isWorking {
            stepDesc = latestToolHint.isEmpty ? "正在规划与执行（第 \(latestStepIndex) 步）" : "\(latestToolHint) · Step \(latestStepIndex)"
        } else {
            stepDesc = "本轮已完成 · 共 \(latestStepIndex) 步"
        }

        let shortId = String(convId.prefix(6))
        if topicCache[convId] == nil {
            topicCache[convId] = Self.readInitialTopic(from: logURL)
        }
        if let latestUserTopic, latestUserTopic.count > 4, topicCache[convId] == nil {
            topicCache[convId] = latestUserTopic
        }
        let cachedTopic = topicCache[convId]
        let displayTitle = (cachedTopic?.isEmpty == false) ? cachedTopic! : "AGY #\(shortId)"
        return AgyTranscriptSnapshot(
            conversationId: convId,
            projectTitle: displayTitle,
            stepDescription: stepDesc,
            replySummary: latestPlannerReply,
            mediaPaths: latestMediaPaths,
            isActivelyWorking: isWorking,
            justCompleted: justFinished,
            justRequestedChoice: justRequestedChoice,
            choiceQuestion: isWaitingChoice ? pendingAskQuestion : nil,
            stepCount: latestStepIndex,
            modifiedAt: modDate
        )
    }

    private static func parseAgyAskQuestion(_ rawArgs: Any?) -> AgentChoiceQuestion? {
        var dict: [String: Any]? = rawArgs as? [String: Any]
        if dict == nil, let str = rawArgs as? String, let data = str.data(using: .utf8) {
            dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        guard let dict, let questions = dict["questions"] as? [[String: Any]], let first = questions.first else {
            return nil
        }
        let title = (first["question"] as? String) ?? (first["title"] as? String) ?? "请选择执行方案"
        var opts: [String] = []
        if let arr = first["options"] as? [String] {
            opts = arr.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        } else if let objArr = first["options"] as? [[String: Any]] {
            opts = objArr.compactMap { ($0["label"] as? String) ?? ($0["text"] as? String) }
        }
        guard !opts.isEmpty else { return nil }
        return AgentChoiceQuestion(title: title, options: Array(opts.prefix(6)))
    }

    static let supportedMediaExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "mp4", "mov", "m4v"]

    static func extractMediaPaths(from raw: String, cwd: String?) -> [String] {
        guard !raw.isEmpty else { return [] }
        var found: [String] = []
        var seen = Set<String>()
        let fm = FileManager.default

        func tryAdd(_ candidate: String) {
            var c = candidate.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r`'\"()[]<>.,;:"))
            guard !c.isEmpty else { return }
            if c.hasPrefix("file://") {
                c = String(c.dropFirst("file://".count))
            }
            if let decoded = c.removingPercentEncoding {
                c = decoded
            }
            if c.hasPrefix("~") {
                c = (c as NSString).expandingTildeInPath
            } else if !c.hasPrefix("/"), let cwd, !cwd.isEmpty {
                c = URL(fileURLWithPath: cwd).appendingPathComponent(c).standardized.path
            }
            let ext = URL(fileURLWithPath: c).pathExtension.lowercased()
            guard supportedMediaExtensions.contains(ext) else { return }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: c, isDirectory: &isDir), !isDir.boolValue {
                let std = URL(fileURLWithPath: c).standardizedFileURL.path
                if !seen.contains(std) {
                    seen.insert(std)
                    found.append(std)
                }
            }
        }

        let patterns = [
            "\\[[^\\]]*\\]\\(([^)\\n]+)\\)",
            "[`'\"]([^`'\"\\n]+\\.(?:png|jpg|jpeg|webp|gif|mp4|mov|m4v))[`'\"]",
            "((?:file:///|/|~/|\\./)[^\\s`'\"()<>]+\\.(?:png|jpg|jpeg|webp|gif|mp4|mov|m4v))"
        ]

        let nsRange = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        for pat in patterns {
            guard let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) else { continue }
            for match in regex.matches(in: raw, range: nsRange) where match.numberOfRanges >= 2 {
                if let r = Range(match.range(at: 1), in: raw) {
                    tryAdd(String(raw[r]))
                }
            }
        }

        return Array(found.prefix(8))
    }

    private static func readInitialTopic(from logURL: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: logURL) else { return nil }
        defer { try? handle.close() }
        guard let headData = try? handle.read(upToCount: 8192),
              let headText = String(data: headData, encoding: .utf8) else { return nil }
        for rawLine in headText.split(separator: "\n").prefix(12) {
            guard let d = rawLine.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  (obj["type"] as? String) == "USER_INPUT",
                  let content = obj["content"] as? String else { continue }
            let t = extractUserTopic(content)
            if !t.isEmpty { return t }
        }
        return nil
    }

    private static func extractUserTopic(_ raw: String) -> String {
        var text = raw
        if let start = text.range(of: "<USER_REQUEST>"),
           let end = text.range(of: "</USER_REQUEST>") {
            text = String(text[start.upperBound..<end.lowerBound])
        }
        let firstLine = text
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        if firstLine.isEmpty { return "" }
        if firstLine.count <= 20 { return firstLine }
        return String(firstLine.prefix(20)) + "…"
    }

    static func cleanSummary(_ raw: String, maxLen: Int) -> String {
        var text = raw
        // Collapse fenced code blocks
        if let regex = try? NSRegularExpression(pattern: "```[\\s\\S]*?```") {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "[代码块]")
        }
        // Collapse markdown links [label](url) -> label
        if let linkRegex = try? NSRegularExpression(pattern: "\\[([^\\]]+)\\]\\([^)]+\\)") {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = linkRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1")
        }
        text = text.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
        let lines = text.split(separator: "\n").compactMap { line -> String? in
            var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
            while s.hasPrefix("#") { s.removeFirst() }
            s = s.trimmingCharacters(in: .whitespaces)
            return (s.isEmpty || s == "---") ? nil : s
        }
        let joined = lines.joined(separator: "\n")
        if joined.count <= maxLen { return joined }
        return String(joined.prefix(maxLen)) + "…"
    }

    private func humanizeToolName(_ name: String) -> String {
        switch name {
        case "run_command": return "执行终端命令"
        case "write_file": return "创建并写入文件"
        case "edit_file": return "编辑源码文件"
        case "read_file": return "阅读代码上下文"
        case "search_web": return "检索在线资料"
        default: return "调用工具 \(name)"
        }
    }
}
