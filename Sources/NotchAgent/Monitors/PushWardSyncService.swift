import Foundation

enum CompactIslandStyle: String, Codable, CaseIterable {
    case projectFirst = "project_first"
    case agentMatrix = "agent_matrix"

    var menuTitle: String {
        switch self {
        case .projectFirst:
            return "排法 1：项目简称优先（如 兰溪+1 | 2▶1✓）"
        case .agentMatrix:
            return "排法 2：AI 分布优先（如 C1X1 | 2▶1✓）"
        }
    }
}

struct PushWardConfig: Codable {
    var enabled: Bool
    var apiKey: String
    var activitySlug: String
    var notifyOnComplete: Bool
    var notifyOnWaiting: Bool
    var compactStyle: CompactIslandStyle
    var syncWidget: Bool

    enum CodingKeys: String, CodingKey {
        case enabled
        case apiKey = "api_key"
        case activitySlug = "activity_slug"
        case notifyOnComplete = "notify_on_complete"
        case notifyOnWaiting = "notify_on_waiting"
        case compactStyle = "compact_style"
        case syncWidget = "sync_widget"
    }

    init(
        enabled: Bool = true,
        apiKey: String = "",
        activitySlug: String = "notch-agent",
        notifyOnComplete: Bool = true,
        notifyOnWaiting: Bool = true,
        compactStyle: CompactIslandStyle = .projectFirst,
        syncWidget: Bool = true
    ) {
        self.enabled = enabled
        self.apiKey = apiKey
        self.activitySlug = activitySlug
        self.notifyOnComplete = notifyOnComplete
        self.notifyOnWaiting = notifyOnWaiting
        self.compactStyle = compactStyle
        self.syncWidget = syncWidget
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        self.activitySlug = try c.decodeIfPresent(String.self, forKey: .activitySlug) ?? "notch-agent"
        self.notifyOnComplete = try c.decodeIfPresent(Bool.self, forKey: .notifyOnComplete) ?? true
        self.notifyOnWaiting = try c.decodeIfPresent(Bool.self, forKey: .notifyOnWaiting) ?? true
        self.compactStyle = try c.decodeIfPresent(CompactIslandStyle.self, forKey: .compactStyle) ?? .projectFirst
        self.syncWidget = try c.decodeIfPresent(Bool.self, forKey: .syncWidget) ?? true
    }

    static let `default` = PushWardConfig()
}

@MainActor
final class PushWardSyncService: ObservableObject {
    @Published private(set) var config: PushWardConfig
    @Published private(set) var lastSyncNote: String = "未同步"

    private let configURL: URL
    private let baseURL = URL(string: "https://api.pushward.app")!
    private var isProvisioned = false
    private var isWidgetProvisioned = false
    private var islandCurrentlyLive = false
    private var lastStructuralSignature: String = ""
    private var lastPatchAt: Date = .distantPast
    private var lastWidgetPatchAt: Date = .distantPast
    private var latestFilteredSessions: [AgentSession] = []
    private var isPreviewActive: Bool = false

    private var debounceTask: Task<Void, Never>?
    private var idleEndTask: Task<Void, Never>?
    private var recentNotifications: [String: Date] = [:]
    private let idleEndGraceNanoseconds: UInt64 = 600_000_000_000 // 10 min grace to avoid iOS push-to-start rate limits

    // Track sustained active process-only sessions so brief 1.5s CPU spikes never spam PushWard
    private var processBusyFirstSeen: [String: Date] = [:]

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dir = home.appendingPathComponent(".config/notch-agent", isDirectory: true)
        self.configURL = dir.appendingPathComponent("pushward.json")
        self.config = Self.loadConfig(from: dir.appendingPathComponent("pushward.json"))
    }

    var isConfigured: Bool {
        !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Config Persistence

    private static func loadConfig(from url: URL) -> PushWardConfig {
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(PushWardConfig.self, from: data) {
            return decoded
        }
        return .default
    }

    private func saveConfig() {
        let fm = FileManager.default
        let dir = configURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config) {
            try? data.write(to: configURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
        }
    }

    func setEnabled(_ value: Bool) {
        config.enabled = value
        saveConfig()
        if !value && islandCurrentlyLive {
            Task { await endActivityImmediately() }
        }
    }

    func setNotifyEnabled(_ value: Bool) {
        config.notifyOnComplete = value
        config.notifyOnWaiting = value
        saveConfig()
    }

    func setWidgetSyncEnabled(_ value: Bool) {
        config.syncWidget = value
        saveConfig()
        if value {
            Task {
                let target = latestFilteredSessions.isEmpty ? Self.makePreviewSessions() : latestFilteredSessions
                await syncWidgetNow(sessions: target, force: true)
            }
        }
    }

    func setCompactStyle(_ style: CompactIslandStyle) {
        config.compactStyle = style
        lastStructuralSignature = ""
        saveConfig()

        // Immediately refresh the iPhone Dynamic Island so user sees the new compact layout live!
        guard config.enabled, isConfigured else { return }
        Task {
            let hasLive = latestFilteredSessions.contains { $0.status == .running || $0.status == .waiting }
            if hasLive {
                await performSync(with: latestFilteredSessions, force: true)
            } else if isPreviewActive || islandCurrentlyLive {
                await pushPreviewIslandOnly(notify: false)
            }
        }
    }

    func updateAPIKey(_ newKey: String) {
        let trimmed = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        config.apiKey = trimmed
        if !trimmed.isEmpty {
            config.enabled = true
        }
        isProvisioned = false
        isWidgetProvisioned = false
        lastStructuralSignature = ""
        saveConfig()
    }

    // MARK: - Session Sync Entry Points

    func scheduleSync(sessions: [AgentSession], hooksInstalled: Bool) {
        guard config.enabled, isConfigured else { return }

        let now = Date()
        let filtered = filterAuthoritativeSessions(sessions, hooksInstalled: hooksInstalled, now: now)
        latestFilteredSessions = filtered

        if filtered.contains(where: { $0.status == .running || $0.status == .waiting }) {
            isPreviewActive = false
        }

        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000) // 450ms coalesce window
            guard !Task.isCancelled, let self else { return }
            await self.performSync(with: filtered, force: false)
        }
    }

    func notifyTaskCompleted(_ session: AgentSession) {
        guard config.enabled, config.notifyOnComplete, isConfigured else { return }
        let dedupKey = "done:\(session.brand.rawValue):\(session.project)"
        let now = Date()
        if let prev = recentNotifications[dedupKey], now.timeIntervalSince(prev) < 12 {
            return
        }
        recentNotifications[dedupKey] = now

        let title = "✅ \(session.project) 已完成"
        let subtitle = "\(session.brand.displayName) · 用时 \(session.elapsedFormatted)"

        var bodyParts: [String] = []
        if let reply = session.replySummary?.trimmingCharacters(in: .whitespacesAndNewlines), !reply.isEmpty {
            bodyParts.append(reply)
        } else if !session.step.isEmpty && session.step != "本轮任务已完成" {
            bodyParts.append(session.step)
        } else {
            bodyParts.append("\(session.brand.displayName) 已完成本轮任务。")
        }

        if let files = session.filesSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !files.isEmpty {
            bodyParts.append(files)
        }

        let fullBody = String(bodyParts.joined(separator: "\n\n").prefix(3800))

        Task {
            await sendNotification(
                title: title,
                subtitle: subtitle,
                body: fullBody,
                level: "active",
                collapseId: nil
            )
        }
    }

    func notifyTaskWaiting(_ session: AgentSession, reason: String) {
        guard config.enabled, config.notifyOnWaiting, isConfigured else { return }
        let dedupKey = "wait:\(session.brand.rawValue):\(session.project):\(reason.prefix(24))"
        let now = Date()
        if let prev = recentNotifications[dedupKey], now.timeIntervalSince(prev) < 20 {
            return
        }
        recentNotifications[dedupKey] = now

        let title = "⚠️ \(session.project) 等待确认"
        let subtitle = "\(session.brand.displayName) · 卡在授权或追问"
        let body = reason.isEmpty ? "任务正在等待你的终端确认。" : String(reason.prefix(1500))

        Task {
            await sendNotification(
                title: title,
                subtitle: subtitle,
                body: body,
                level: "time-sensitive",
                collapseId: "wait-\(session.brand.rawValue)-\(session.project)"
            )
        }
    }

    // MARK: - One-Click iPhone Test & Preview

    func sendTestToPhone(styleOverride: CompactIslandStyle? = nil, notify: Bool = true) {
        if let styleOverride {
            config.compactStyle = styleOverride
            saveConfig()
        }
        guard isConfigured else {
            lastSyncNote = "未配置 API Key"
            return
        }
        Task {
            await pushPreviewIslandOnly(notify: notify)
        }
    }

    private static func makePreviewSessions() -> [AgentSession] {
        let now = Date()
        return [
            AgentSession(
                id: "preview-claude",
                brand: .claude,
                project: "兰溪宣传",
                step: "合成 V5 连续音轨与片尾字幕",
                progress: 74,
                startedAt: now.addingTimeInterval(-142),
                lastUpdatedAt: now,
                status: .running,
                terminalApp: "Cursor",
                tty: nil,
                conversationId: nil,
                workingDirectory: nil,
                pid: nil,
                source: "hook"
            ),
            AgentSession(
                id: "preview-codex",
                brand: .codex,
                project: "cover-studio",
                step: "渲染 3:4 代码封面与新穿搭",
                progress: 48,
                startedAt: now.addingTimeInterval(-86),
                lastUpdatedAt: now,
                status: .running,
                terminalApp: "Codex Desktop",
                tty: nil,
                conversationId: nil,
                workingDirectory: nil,
                pid: nil,
                source: "codex-rollout"
            ),
            AgentSession(
                id: "preview-done",
                brand: .agy,
                project: "NotchAgent",
                step: "灵动岛高密度双耳与小组件已上线",
                progress: 100,
                startedAt: now.addingTimeInterval(-78),
                lastUpdatedAt: now,
                status: .completed,
                terminalApp: "Terminal",
                tty: nil,
                conversationId: nil,
                workingDirectory: nil,
                pid: nil,
                source: "unread-done",
                isUnreadCompleted: true
            )
        ]
    }

    private func pushPreviewIslandOnly(notify: Bool) async {
        guard await ensureActivityProvisioned() else { return }
        isPreviewActive = true
        let sample = Self.makePreviewSessions()
        await performSync(with: sample, force: true)
        if config.syncWidget {
            await syncWidgetNow(sessions: sample, force: true)
        }

        if notify {
            let (lead, trail) = buildCompactEars(
                waiting: [],
                running: sample.filter { $0.status == .running },
                done: sample.filter { $0.status == .completed }
            )
            await sendNotification(
                title: "✅ 灵动岛高密度样式已更新 [\(lead) | \(trail)]",
                subtitle: config.compactStyle.menuTitle,
                body: "当前收起态左耳显示「\(lead)」，右耳显示「\(trail)」。\n可在 Mac 右上角 NotchAgent 菜单栏一键切换排法 1 / 排法 2 实时对比，也可在 iPhone 桌面添加 PushWard 小组件绑定「NotchAgent · AI 看板」。",
                level: "active",
                collapseId: "notch-style-preview"
            )
        }
    }

    // MARK: - Compact Dynamic Island 4+4 High-Density Ears

    private func buildCompactEars(
        waiting: [AgentSession],
        running: [AgentSession],
        done: [AgentSession]
    ) -> (leading: String, trailing: String) {
        switch config.compactStyle {
        case .projectFirst:
            if !waiting.isEmpty {
                let focusProj = Self.shortProjectLabel(waiting[0], maxChars: 4)
                let trail = waiting.count == 1 ? "⚠待确认" : "⚠\(min(9, waiting.count))待办"
                return (focusProj, trail)
            }
            if !running.isEmpty {
                // Prefer real project folder names over long conversational prompt titles for the 4-char ear
                let prioritizedRunning = running.sorted { a, b in
                    Self.isCleanProjectFolder(a) && !Self.isCleanProjectFolder(b)
                }
                let lead: String
                if prioritizedRunning.count == 1 {
                    lead = Self.shortProjectLabel(prioritizedRunning[0], maxChars: 4)
                } else {
                    let base = Self.shortProjectLabel(prioritizedRunning[0], maxChars: 2)
                    lead = "\(base)+\(min(9, prioritizedRunning.count - 1))"
                }

                let trail: String
                if running.count == 1 && done.isEmpty {
                    trail = "\(Self.shortBrandCode(running[0].brand, len: 3))▶"
                } else if !done.isEmpty {
                    trail = "\(min(9, running.count))▶\(min(9, done.count))✓"
                } else {
                    trail = "\(min(9, running.count))▶运行"
                }
                return (String(lead.prefix(4)), String(trail.prefix(4)))
            }
            if !done.isEmpty {
                let lead = Self.shortProjectLabel(done[0], maxChars: 4)
                let trail = done.count == 1 ? "✓已完成" : "✓\(min(9, done.count))完成"
                return (lead, trail)
            }
            return ("空闲", "✓完成")

        case .agentMatrix:
            let active = waiting + running
            let lead: String
            if !active.isEmpty {
                lead = Self.buildAgentMatrixCode(active)
            } else if !done.isEmpty {
                let codes = Array(Set(done.map { Self.shortBrandCode($0.brand, len: 1) })).sorted().joined()
                lead = String((codes.prefix(3) + "✓").prefix(4))
            } else {
                lead = "AI"
            }

            let trail: String
            if !waiting.isEmpty {
                if !running.isEmpty {
                    trail = "⚠\(min(9, waiting.count))▶\(min(9, running.count))"
                } else {
                    trail = "⚠\(min(9, waiting.count))待办"
                }
            } else if !running.isEmpty {
                if !done.isEmpty {
                    trail = "\(min(9, running.count))▶\(min(9, done.count))✓"
                } else {
                    trail = "\(min(9, running.count))▶运行"
                }
            } else {
                trail = done.count <= 1 ? "✓已完成" : "✓\(min(9, done.count))完成"
            }
            return (String(lead.prefix(4)), String(trail.prefix(4)))
        }
    }

    private static func shortBrandCode(_ brand: AgentBrand, len: Int) -> String {
        if len == 1 {
            switch brand {
            case .claude: return "C"
            case .codex: return "X"
            case .agy: return "A"
            case .workbuddy: return "B"
            case .cursor: return "U"
            case .generic: return "G"
            }
        }
        switch brand {
        case .claude: return "CLD"
        case .codex: return "CDX"
        case .agy: return "AGY"
        case .workbuddy: return "BDY"
        case .cursor: return "CUR"
        case .generic: return "AGT"
        }
    }

    private static func buildAgentMatrixCode(_ active: [AgentSession]) -> String {
        let order: [AgentBrand] = [.claude, .codex, .agy, .workbuddy, .cursor, .generic]
        var counts: [(AgentBrand, Int)] = []
        for b in order {
            let c = active.filter { $0.brand == b }.count
            if c > 0 { counts.append((b, c)) }
        }
        if counts.isEmpty { return "AI" }
        if counts.count == 1 {
            let (b, c) = counts[0]
            return "\(shortBrandCode(b, len: 3))\(min(9, c))" // e.g. CLD1, CDX2
        }
        if counts.count == 2 {
            let (b1, c1) = counts[0]
            let (b2, c2) = counts[1]
            return "\(shortBrandCode(b1, len: 1))\(min(9, c1))\(shortBrandCode(b2, len: 1))\(min(9, c2))" // e.g. C1X1
        }
        // 3+ distinct agent brands running at once: e.g. CXA3
        let letters = counts.prefix(3).map { shortBrandCode($0.0, len: 1) }.joined()
        return "\(letters)\(min(9, active.count))"
    }

    private static func isCleanProjectFolder(_ session: AgentSession) -> Bool {
        let p = session.project.trimmingCharacters(in: .whitespacesAndNewlines)
        if session.source == "agy-transcript" && (p.contains("…") || p.count > 12 || p.hasPrefix("AGY")) {
            return false
        }
        return !p.contains("…") && p != "new-chat"
    }

    private static func shortProjectLabel(_ session: AgentSession, maxChars: Int) -> String {
        if !isCleanProjectFolder(session) {
            return String(shortBrandCode(session.brand, len: 3).prefix(maxChars))
        }
        var s = session.project.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("AGY #") || s.hasPrefix("Antigravity") {
            return String("AGY".prefix(maxChars))
        }
        s = s.replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "-studio", with: "")
            .replacingOccurrences(of: "-cli", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return "AI" }
        return String(s.prefix(maxChars))
    }

    // MARK: - Filtering & Queue Payload Builder

    private func filterAuthoritativeSessions(_ sessions: [AgentSession], hooksInstalled: Bool, now: Date) -> [AgentSession] {
        var activeProcessKeys = Set<String>()
        var result: [AgentSession] = []

        for s in sessions {
            if s.source == "demo" { continue }

            if s.source == "hook" || s.source == "codex-rollout" || s.source == "agy-transcript" {
                result.append(s)
                continue
            }

            if s.source == "unread-done" {
                if now.timeIntervalSince(s.lastUpdatedAt) < 720 {
                    result.append(s)
                }
                continue
            }

            if s.source == "process" {
                if hooksInstalled && (s.brand == .claude || s.brand == .codex) {
                    continue
                }
                if s.brand == .agy {
                    continue
                }
                if s.status == .running || s.status == .waiting {
                    activeProcessKeys.insert(s.id)
                    let first = processBusyFirstSeen[s.id] ?? now
                    processBusyFirstSeen[s.id] = first
                    if now.timeIntervalSince(first) >= 6.0 {
                        result.append(s)
                    }
                }
            }
        }

        processBusyFirstSeen = processBusyFirstSeen.filter { activeProcessKeys.contains($0.key) }
        return result
    }

    private func performSync(with sessions: [AgentSession], force: Bool) async {
        let running = sessions.filter { $0.status == .running }
        let waiting = sessions.filter { $0.status == .waiting }
        let done = sessions.filter { $0.status == .completed }

        let hasLiveWork = !running.isEmpty || !waiting.isEmpty

        if !hasLiveWork {
            if isPreviewActive && !force {
                // Keep manual preview visible until real tasks run or grace timer ends
                return
            }
            guard islandCurrentlyLive else { return }

            if !done.isEmpty {
                let doneRows = Array(done.prefix(6)).map { makeQueueRow(for: $0) }
                let (compactLead, compactTrail) = buildCompactEars(waiting: [], running: [], done: done)
                let doneSignature = "IDLE_DONE:\(config.compactStyle.rawValue):" + done.prefix(6).map { $0.id }.joined(separator: "|")
                if force || lastStructuralSignature != doneSignature {
                    let payload: [String: Any] = [
                        "state": "ongoing",
                        "priority": 9,
                        "stale_ttl": 1200,
                        "dismissal_ttl": 600,
                        "content": [
                            "template": "queue",
                            "icon": "checkmark.circle.fill",
                            "accent_color": "#10B981",
                            "compact_label": compactLead,
                            "compact_trailing_label": compactTrail,
                            "subtitle": "全部任务已完成（共 \(doneRows.count) 项）",
                            "row_progress": "ring",
                            "order": "sender",
                            "auto_end": false,
                            "rows": doneRows
                        ]
                    ]
                    if await patchActivity(payload: payload) {
                        lastStructuralSignature = doneSignature
                        lastPatchAt = Date()
                    }
                    if config.syncWidget {
                        await syncWidgetNow(sessions: done, force: false)
                    }
                }
                scheduleIdleEndAfterGrace()
            } else {
                scheduleIdleEndAfterGrace()
            }
            return
        }

        idleEndTask?.cancel()
        idleEndTask = nil

        let ordered = Array((waiting + running + done).prefix(8))
        let signature = "\(config.compactStyle.rawValue)|" + ordered.map { "\($0.id):\($0.status.rawValue)" }.joined(separator: "|")
        let timeSinceLastPatch = Date().timeIntervalSince(lastPatchAt)

        if !force && islandCurrentlyLive && signature == lastStructuralSignature && timeSinceLastPatch < 1200 {
            return
        }

        guard await ensureActivityProvisioned() else { return }

        let (compactLead, compactTrail) = buildCompactEars(waiting: waiting, running: running, done: done)
        let iconName: String
        let accentHex: String
        let subtitle: String

        if !waiting.isEmpty {
            iconName = "exclamationmark.triangle.fill"
            accentHex = "#F59E0B"
            if !running.isEmpty {
                subtitle = "\(waiting.count) 个待确认 · \(running.count) 个运行中"
            } else {
                subtitle = "\(waiting.count) 个任务等待你确认"
            }
        } else {
            iconName = "sparkles"
            accentHex = running.first?.hexAccentColor ?? "#D97757"
            if !done.isEmpty {
                subtitle = "\(running.count) 个运行中 · \(done.count) 个已完成"
            } else if running.count > 1 {
                subtitle = "\(running.count) 个 AI 任务并行中"
            } else {
                subtitle = "\(running[0].brand.displayName) · \(running[0].project)"
            }
        }

        let rows = ordered.map { makeQueueRow(for: $0) }
        let payload: [String: Any] = [
            "state": "ongoing",
            "priority": 9,
            "stale_ttl": 3600,
            "dismissal_ttl": 600,
            "content": [
                "template": "queue",
                "icon": iconName,
                "accent_color": accentHex,
                "compact_label": compactLead,
                "compact_trailing_label": compactTrail,
                "subtitle": String(subtitle.prefix(240)),
                "row_progress": "ring",
                "order": "sender",
                "auto_end": false,
                "rows": rows
            ]
        ]

        if await patchActivity(payload: payload) {
            islandCurrentlyLive = true
            lastStructuralSignature = signature
            lastPatchAt = Date()
        }

        if config.syncWidget {
            await syncWidgetNow(sessions: ordered, force: force)
        }
    }

    private func makeQueueRow(for session: AgentSession) -> [String: Any] {
        let cleanProject = session.project.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanStep = session.step.trimmingCharacters(in: .whitespacesAndNewlines)

        let rawLabel: String
        switch session.status {
        case .waiting:
            rawLabel = cleanStep.isEmpty ? "\(cleanProject) · 等待确认" : "\(cleanProject) · \(cleanStep)"
        case .completed:
            rawLabel = "\(cleanProject) · 已完成"
        default:
            rawLabel = cleanStep.isEmpty ? cleanProject : "\(cleanProject) · \(cleanStep)"
        }

        let label = Self.truncate(rawLabel.isEmpty ? session.brand.displayName : rawLabel, maxChars: 39)

        switch session.status {
        case .waiting:
            return [
                "label": label,
                "status": "pending",
                "value": "⚠ 待确认"
            ]
        case .completed:
            return [
                "label": label,
                "status": "done",
                "value": Self.truncate("✓ \(session.elapsedFormatted)", maxChars: 16)
            ]
        default:
            let prog = min(0.95, max(0.08, session.progress / 100.0))
            return [
                "label": label,
                "status": "active",
                "progress": (prog * 100).rounded() / 100.0,
                "value": Self.truncate(session.brand.shortTag, maxChars: 16)
            ]
        }
    }

    // MARK: - PushWard Desktop Widget Sync (stat_list)

    private func syncWidgetNow(sessions: [AgentSession], force: Bool) async {
        let now = Date()
        // Respect 50/month free widget quota: auto-sync at most once per 90s unless user explicitly clicks preview/switch
        if !force && now.timeIntervalSince(lastWidgetPatchAt) < 90 {
            return
        }

        let running = sessions.filter { $0.status == .running }
        let waiting = sessions.filter { $0.status == .waiting }
        let done = sessions.filter { $0.status == .completed }

        let subtitle: String
        let accent: String
        if !waiting.isEmpty {
            subtitle = "\(waiting.count) 待确认 · \(running.count) 运行中"
            accent = "#F59E0B"
        } else if !running.isEmpty {
            subtitle = done.isEmpty ? "\(running.count) 个任务运行中" : "\(running.count) 运行中 · \(done.count) 已完成"
            accent = running.first?.hexAccentColor ?? "#D97757"
        } else if !done.isEmpty {
            subtitle = "全部完成（最近 \(done.count) 项）"
            accent = "#10B981"
        } else {
            subtitle = "当前无运行中任务"
            accent = "#6482FF"
        }

        var statRows: [[String: Any]] = Array(sessions.prefix(6)).map { s in
            let rowLabel = Self.truncate("\(s.project) · \(s.step)", maxChars: 31)
            switch s.status {
            case .waiting:
                return [
                    "label": rowLabel,
                    "value": "⚠ \(s.brand.shortTag) 待确认"
                ]
            case .completed:
                return [
                    "label": Self.truncate("\(s.project) · \(s.step)", maxChars: 31),
                    "value": "✓ \(s.elapsedFormatted)"
                ]
            default:
                let pct = Int(min(95, max(10, s.progress)).rounded())
                return [
                    "label": rowLabel,
                    "value": "\(s.brand.shortTag) · \(pct)%",
                    "progress": Double(pct) / 100.0
                ]
            }
        }

        if statRows.isEmpty {
            statRows = [[
                "label": "Mac 端 NotchAgent 在线待命",
                "value": "空闲"
            ]]
        }

        let widgetContent: [String: Any] = [
            "template": "stat_list",
            "label": "NotchAgent · AI 监控",
            "subtitle": Self.truncate(subtitle, maxChars: 120),
            "icon": "sparkles",
            "accent_color": accent,
            "stat_rows": statRows
        ]

        if !isWidgetProvisioned {
            let createURL = baseURL.appendingPathComponent("widgets")
            let createBody: [String: Any] = [
                "slug": config.activitySlug,
                "name": "NotchAgent · AI 看板",
                "push_throttle": 60,
                "content": widgetContent
            ]
            let (code, _) = await sendJSONRequest(url: createURL, method: "POST", contentType: "application/json", body: createBody)
            if code == 200 || code == 201 {
                isWidgetProvisioned = true
                lastWidgetPatchAt = now
                return
            } else if code == 409 {
                isWidgetProvisioned = true
            }
        }

        let patchURL = baseURL.appendingPathComponent("widgets/\(config.activitySlug)")
        let patchBody: [String: Any] = [
            "name": "NotchAgent · AI 看板",
            "content": widgetContent
        ]
        let (pCode, _) = await sendJSONRequest(url: patchURL, method: "PATCH", contentType: "application/merge-patch+json", body: patchBody)
        if (200..<300).contains(pCode) {
            isWidgetProvisioned = true
            lastWidgetPatchAt = now
        }
    }

    private func scheduleIdleEndAfterGrace() {
        guard idleEndTask == nil else { return }
        idleEndTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.idleEndGraceNanoseconds)
            guard !Task.isCancelled else { return }
            self.idleEndTask = nil
            self.isPreviewActive = false
            await self.endActivityImmediately()
        }
    }

    private func endActivityImmediately() async {
        idleEndTask?.cancel()
        idleEndTask = nil
        isPreviewActive = false
        let payload: [String: Any] = [
            "state": "ended",
            "dismissal_ttl": 60
        ]
        _ = await patchActivity(payload: payload)
        islandCurrentlyLive = false
        lastStructuralSignature = ""
    }

    // MARK: - PushWard HTTP Calls

    private func ensureActivityProvisioned() async -> Bool {
        if isProvisioned { return true }
        let url = baseURL.appendingPathComponent("activities")
        let body: [String: Any] = [
            "slug": config.activitySlug,
            "name": "NotchAgent · AI 监控",
            "priority": 9,
            "stale_ttl": 3600,
            "ended_ttl": 86400,
            "dismissal_ttl": 600
        ]
        let (code, _) = await sendJSONRequest(url: url, method: "POST", contentType: "application/json", body: body)
        if code == 200 || code == 201 || code == 409 {
            isProvisioned = true
            return true
        }
        lastSyncNote = "创建灵动岛失败 (HTTP \(code))"
        return false
    }

    private func patchActivity(payload: [String: Any]) async -> Bool {
        var comps = URLComponents(url: baseURL.appendingPathComponent("activities/\(config.activitySlug)"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "upsert", value: "true")]
        guard let url = comps.url else { return false }

        let (code, respText) = await sendJSONRequest(
            url: url,
            method: "PATCH",
            contentType: "application/merge-patch+json",
            body: payload
        )
        if (200..<300).contains(code) {
            let fmt = DateFormatter()
            fmt.dateFormat = "HH:mm:ss"
            lastSyncNote = "已同步 \(fmt.string(from: Date()))"
            return true
        }
        NSLog("[NotchAgent][PushWard] PATCH activity failed (\(code)): \(respText)")
        lastSyncNote = "同步异常 (HTTP \(code))"
        return false
    }

    private func sendNotification(
        title: String,
        subtitle: String,
        body: String,
        level: String,
        collapseId: String?
    ) async {
        _ = await ensureActivityProvisioned()
        let url = baseURL.appendingPathComponent("notifications")

        var payload: [String: Any] = [
            "title": Self.truncate(title, maxChars: 240),
            "subtitle": Self.truncate(subtitle, maxChars: 240),
            "body": Self.truncate(body, maxChars: 3900),
            "source": "notch-agent",
            "source_display_name": "NotchAgent",
            "thread_id": "notch-agent",
            "activity_slug": config.activitySlug,
            "level": level,
            "push": true
        ]
        if let collapseId {
            payload["collapse_id"] = collapseId
        }

        var (code, respText) = await sendJSONRequest(
            url: url,
            method: "POST",
            contentType: "application/json",
            body: payload
        )
        if code == 422 && respText.contains("activity_not_found") {
            isProvisioned = false
            payload.removeValue(forKey: "activity_slug")
            (code, respText) = await sendJSONRequest(
                url: url,
                method: "POST",
                contentType: "application/json",
                body: payload
            )
        }

        if (200..<300).contains(code) {
            let fmt = DateFormatter()
            fmt.dateFormat = "HH:mm:ss"
            lastSyncNote = "已推送通知 \(fmt.string(from: Date()))"
        } else {
            NSLog("[NotchAgent][PushWard] POST notification failed (\(code)): \(respText)")
            lastSyncNote = "通知失败 (HTTP \(code))"
        }
    }

    private func sendJSONRequest(
        url: URL,
        method: String,
        contentType: String,
        body: [String: Any]
    ) async -> (Int, String) {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 10
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let text = String(data: data, encoding: .utf8) ?? ""
            return (code, text)
        } catch {
            NSLog("[NotchAgent][PushWard] Network error: \(error.localizedDescription)")
            return (0, error.localizedDescription)
        }
    }

    private static func truncate(_ str: String, maxChars: Int) -> String {
        if str.count <= maxChars { return str }
        return String(str.prefix(max(1, maxChars - 1))) + "…"
    }
}
