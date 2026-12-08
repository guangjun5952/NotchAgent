import Foundation

struct AgyTranscriptSnapshot {
    let conversationId: String
    let projectTitle: String
    let stepDescription: String
    let isActivelyWorking: Bool
    let justCompleted: Bool
    let stepCount: Int
    let modifiedAt: Date
}

final class AgyTranscriptWatcher {
    private let brainURL: URL
    private let queue = DispatchQueue(label: "com.guangjun.notchagent.agywatch", qos: .utility)
    private var previousWorkingState: [String: Bool] = [:]
    private var lastCompletedStep: [String: Int] = [:]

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
        let readBytes: UInt64 = min(fileSize, 16384)
        try? handle.seek(toOffset: fileSize - readBytes)
        guard let data = try? handle.readToEnd(),
              let text = String(data: data, encoding: .utf8) else { return nil }

        let lines = text.split(separator: "\n").suffix(12)
        var latestStepIndex = 0
        var latestType = ""
        var latestStatus = ""
        var latestToolHint = ""
        var hasToolCalls = false

        for rawLine in lines {
            guard let lineData = rawLine.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            if let idx = obj["step_index"] as? Int { latestStepIndex = max(latestStepIndex, idx) }
            if let type = obj["type"] as? String { latestType = type }
            if let status = obj["status"] as? String { latestStatus = status }

            if let calls = obj["tool_calls"] as? [[String: Any]], !calls.isEmpty {
                hasToolCalls = true
                if let name = calls.last?["name"] as? String {
                    latestToolHint = humanizeToolName(name)
                }
            } else if latestType == "PLANNER_RESPONSE" {
                hasToolCalls = false
            }

            if let content = obj["content"] as? String, latestType == "GENERIC" {
                if content.contains("Command exited") {
                    latestToolHint = "执行终端命令"
                } else if content.contains("Created file") || content.contains("Updated") {
                    latestToolHint = "写入项目代码"
                }
            }
        }

        // Determine if actively working right now vs just finished a turn
        let recentlyActive = age < 22
        let isWorking = recentlyActive && (
            latestStatus != "DONE" ||
            latestType == "USER_INPUT" ||
            latestType == "GENERIC" ||
            hasToolCalls
        )

        let wasWorking = previousWorkingState[convId] ?? false
        let prevDoneStep = lastCompletedStep[convId] ?? -1
        let justFinished = wasWorking && !isWorking && latestType == "PLANNER_RESPONSE" && latestStatus == "DONE" && latestStepIndex > prevDoneStep

        previousWorkingState[convId] = isWorking
        if justFinished {
            lastCompletedStep[convId] = latestStepIndex
        }

        let stepDesc: String
        if isWorking {
            stepDesc = latestToolHint.isEmpty ? "正在规划与执行（第 \(latestStepIndex) 步）" : "\(latestToolHint) · Step \(latestStepIndex)"
        } else {
            stepDesc = "本轮已完成 · 共 \(latestStepIndex) 步"
        }

        let shortId = String(convId.prefix(6))
        return AgyTranscriptSnapshot(
            conversationId: convId,
            projectTitle: "Antigravity · #\(shortId)",
            stepDescription: stepDesc,
            isActivelyWorking: isWorking,
            justCompleted: justFinished,
            stepCount: latestStepIndex,
            modifiedAt: modDate
        )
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
