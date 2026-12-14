import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

struct FeishuConfig: Codable {
    var enabled: Bool
    var userOpenId: String
    var chatId: String
    var webhookURL: String
    var notifyOnComplete: Bool
    var notifyOnProgress: Bool
    var notifyOnWaiting: Bool
    var animatedHUD: Bool
    var attachResultMedia: Bool
    var bidirectionalReply: Bool

    enum CodingKeys: String, CodingKey {
        case enabled
        case userOpenId = "user_open_id"
        case chatId = "chat_id"
        case webhookURL = "webhook_url"
        case notifyOnComplete = "notify_on_complete"
        case notifyOnProgress = "notify_on_progress"
        case notifyOnWaiting = "notify_on_waiting"
        case animatedHUD = "animated_hud"
        case attachResultMedia = "attach_result_media"
        case bidirectionalReply = "bidirectional_reply"
    }

    init(
        enabled: Bool = true,
        userOpenId: String = "",
        chatId: String = "",
        webhookURL: String = "",
        notifyOnComplete: Bool = true,
        notifyOnProgress: Bool = true,
        notifyOnWaiting: Bool = true,
        animatedHUD: Bool = true,
        attachResultMedia: Bool = true,
        bidirectionalReply: Bool = true
    ) {
        self.enabled = enabled
        self.userOpenId = userOpenId
        self.chatId = chatId
        self.webhookURL = webhookURL
        self.notifyOnComplete = notifyOnComplete
        self.notifyOnProgress = notifyOnProgress
        self.notifyOnWaiting = notifyOnWaiting
        self.animatedHUD = animatedHUD
        self.attachResultMedia = attachResultMedia
        self.bidirectionalReply = bidirectionalReply
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.userOpenId = try c.decodeIfPresent(String.self, forKey: .userOpenId) ?? ""
        self.chatId = try c.decodeIfPresent(String.self, forKey: .chatId) ?? ""
        self.webhookURL = try c.decodeIfPresent(String.self, forKey: .webhookURL) ?? ""
        self.notifyOnComplete = try c.decodeIfPresent(Bool.self, forKey: .notifyOnComplete) ?? true
        self.notifyOnProgress = try c.decodeIfPresent(Bool.self, forKey: .notifyOnProgress) ?? true
        self.notifyOnWaiting = try c.decodeIfPresent(Bool.self, forKey: .notifyOnWaiting) ?? true
        self.animatedHUD = try c.decodeIfPresent(Bool.self, forKey: .animatedHUD) ?? true
        self.attachResultMedia = try c.decodeIfPresent(Bool.self, forKey: .attachResultMedia) ?? true
        self.bidirectionalReply = try c.decodeIfPresent(Bool.self, forKey: .bidirectionalReply) ?? true
    }

    static let `default` = FeishuConfig()
}

struct SentCardSessionRecord: Codable {
    let messageId: String
    let chatId: String?
    let brand: AgentBrand
    let rawSessionId: String?
    let conversationId: String?
    let project: String
    let workingDirectory: String?
    let terminalApp: String
    let tty: String?
    let isWaiting: Bool
    let waitingKind: WaitingKind?
    let approvalId: String?
    let choiceTitle: String?
    let choiceOptions: [String]?
    let createdAt: Date
}

// MARK: - Distinct Per-Agent Card 2.0 Visual Theme System

private struct FeishuBrandTheme {
    let headerTemplate: String
    let primaryTagColor: String
    let secondaryTagColor: String
    let accentFontColor: String
    let surfaceLightRGBA: String
    let surfaceDarkRGBA: String
    let subtitleEdition: String

    static func forBrand(_ brand: AgentBrand) -> FeishuBrandTheme {
        switch brand {
        case .claude:
            return FeishuBrandTheme(
                headerTemplate: "orange",
                primaryTagColor: "orange",
                secondaryTagColor: "yellow",
                accentFontColor: "orange-600",
                surfaceLightRGBA: "rgba(217,119,87,0.085)",
                surfaceDarkRGBA: "rgba(217,119,87,0.17)",
                subtitleEdition: "Claude Code · Terracotta"
            )
        case .codex:
            return FeishuBrandTheme(
                headerTemplate: "indigo",
                primaryTagColor: "indigo",
                secondaryTagColor: "blue",
                accentFontColor: "indigo-600",
                surfaceLightRGBA: "rgba(100,130,255,0.085)",
                surfaceDarkRGBA: "rgba(100,130,255,0.17)",
                subtitleEdition: "Codex · Cobalt Terminal"
            )
        case .agy:
            return FeishuBrandTheme(
                headerTemplate: "wathet",
                primaryTagColor: "wathet",
                secondaryTagColor: "turquoise",
                accentFontColor: "wathet-600",
                surfaceLightRGBA: "rgba(59,130,246,0.085)",
                surfaceDarkRGBA: "rgba(59,130,246,0.17)",
                subtitleEdition: "Antigravity · Sky Horizon"
            )
        case .workbuddy:
            return FeishuBrandTheme(
                headerTemplate: "turquoise",
                primaryTagColor: "turquoise",
                secondaryTagColor: "green",
                accentFontColor: "turquoise-600",
                surfaceLightRGBA: "rgba(0,196,140,0.085)",
                surfaceDarkRGBA: "rgba(0,196,140,0.17)",
                subtitleEdition: "WorkBuddy · Mint Bot"
            )
        case .cursor, .generic:
            return FeishuBrandTheme(
                headerTemplate: "purple",
                primaryTagColor: "purple",
                secondaryTagColor: "violet",
                accentFontColor: "purple-600",
                surfaceLightRGBA: "rgba(139,92,246,0.085)",
                surfaceDarkRGBA: "rgba(139,92,246,0.17)",
                subtitleEdition: "\(brand.displayName) · Obsidian"
            )
        }
    }

    static let alertTheme = FeishuBrandTheme(
        headerTemplate: "red",
        primaryTagColor: "red",
        secondaryTagColor: "carmine",
        accentFontColor: "red-600",
        surfaceLightRGBA: "rgba(255,69,58,0.09)",
        surfaceDarkRGBA: "rgba(255,69,58,0.18)",
        subtitleEdition: "ACTION REQUIRED"
    )
}

private struct PreparedVideoAttachment {
    let originalPath: String
    let fileName: String
    let posterImageKey: String?
    let posterJPEGData: Data?
}

@MainActor
final class FeishuCardService: ObservableObject {
    @Published private(set) var config: FeishuConfig
    @Published private(set) var lastSendNote: String = "就绪"
    @Published var isCardCallbackSubscribed: Bool = false

    private let configURL: URL
    private let assetCacheURL: URL
    private let sessionRegistryURL: URL
    private var iconKeyCache: [String: String] = [:]
    private var cardSessionRecords: [SentCardSessionRecord] = []
    private var recentNotifications: [String: Date] = [:]

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif"]
    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dir = home.appendingPathComponent(".config/notch-agent", isDirectory: true)
        self.configURL = dir.appendingPathComponent("feishu.json")
        self.assetCacheURL = dir.appendingPathComponent("feishu-assets.json")
        self.sessionRegistryURL = dir.appendingPathComponent("feishu-sessions.json")

        if let cacheData = try? Data(contentsOf: self.assetCacheURL),
           let map = try? JSONDecoder().decode([String: String].self, from: cacheData) {
            self.iconKeyCache = map
        }

        if let regData = try? Data(contentsOf: self.sessionRegistryURL),
           let records = try? JSONDecoder().decode([SentCardSessionRecord].self, from: regData) {
            self.cardSessionRecords = records
        }

        if let data = try? Data(contentsOf: self.configURL),
           let decoded = try? JSONDecoder().decode(FeishuConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = .default
            saveConfig()
        }
    }

    var isWebhookMode: Bool {
        !config.webhookURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var larkCLIBinaryPath: String? {
        let candidates = [
            "/opt/homebrew/bin/lark-cli",
            "/usr/local/bin/lark-cli",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/lark-cli").path
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    var ffmpegBinaryPath: String? {
        let candidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    var isReady: Bool {
        if isWebhookMode { return true }
        let targetOk = !config.userOpenId.isEmpty || !config.chatId.isEmpty
        return targetOk && larkCLIBinaryPath != nil
    }

    var channelDisplayLabel: String {
        if isWebhookMode { return "群自定义 Webhook" }
        if !config.chatId.isEmpty { return "飞书机器人群聊" }
        return "飞书机器人私聊"
    }

    // MARK: - Session Lookup for Incoming Feishu Replies

    func recordSentCard(messageId: String, chatId: String?, session: AgentSession, isWaiting: Bool) {
        guard !messageId.isEmpty else { return }
        let rec = SentCardSessionRecord(
            messageId: messageId,
            chatId: chatId,
            brand: session.brand,
            rawSessionId: session.rawSessionId,
            conversationId: session.conversationId,
            project: session.project,
            workingDirectory: session.workingDirectory,
            terminalApp: session.terminalApp,
            tty: session.tty,
            isWaiting: isWaiting,
            waitingKind: session.waitingKind,
            approvalId: session.approvalId,
            choiceTitle: session.choiceQuestion?.title,
            choiceOptions: session.choiceQuestion?.options,
            createdAt: Date()
        )
        cardSessionRecords.removeAll { $0.messageId == messageId }
        cardSessionRecords.insert(rec, at: 0)
        if cardSessionRecords.count > 120 {
            cardSessionRecords = Array(cardSessionRecords.prefix(120))
        }
        saveSessionRegistry()
    }

    func lookupSessionRecordByApprovalId(_ approvalId: String) -> SentCardSessionRecord? {
        guard !approvalId.isEmpty else { return nil }
        return cardSessionRecords.first(where: { $0.approvalId == approvalId })
    }

    func lookupSessionRecord(
        replyToId: String?,
        rootId: String?,
        preferredBrand: AgentBrand? = nil
    ) -> SentCardSessionRecord? {
        if let replyToId, !replyToId.isEmpty,
           let exact = cardSessionRecords.first(where: { $0.messageId == replyToId }) {
            return exact
        }
        if let rootId, !rootId.isEmpty,
           let rootMatch = cardSessionRecords.first(where: { $0.messageId == rootId }) {
            return rootMatch
        }
        if let preferredBrand,
           let brandMatch = cardSessionRecords.first(where: { $0.brand == preferredBrand }) {
            return brandMatch
        }
        return cardSessionRecords.first
    }

    // MARK: - Config Persistence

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

    private func saveIconCache() {
        let fm = FileManager.default
        let dir = assetCacheURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(iconKeyCache) {
            try? data.write(to: assetCacheURL, options: .atomic)
        }
    }

    private func saveSessionRegistry() {
        let fm = FileManager.default
        let dir = sessionRegistryURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(cardSessionRecords) {
            try? data.write(to: sessionRegistryURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: sessionRegistryURL.path)
        }
    }

    func setEnabled(_ value: Bool) {
        config.enabled = value
        saveConfig()
    }

    func setNotifyOnComplete(_ value: Bool) {
        config.notifyOnComplete = value
        saveConfig()
    }

    func setNotifyOnProgress(_ value: Bool) {
        config.notifyOnProgress = value
        saveConfig()
    }

    func setNotifyOnWaiting(_ value: Bool) {
        config.notifyOnWaiting = value
        saveConfig()
    }

    func setAnimatedHUD(_ value: Bool) {
        config.animatedHUD = value
        saveConfig()
    }

    func setAttachResultMedia(_ value: Bool) {
        config.attachResultMedia = value
        saveConfig()
    }

    func setBidirectionalReply(_ value: Bool) {
        config.bidirectionalReply = value
        saveConfig()
    }

    func updateTarget(webhookURL: String, userOpenId: String) {
        config.webhookURL = webhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOpenId = userOpenId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanOpenId.isEmpty {
            config.userOpenId = cleanOpenId
        }
        config.enabled = true
        saveConfig()
    }

    // MARK: - Public Event Triggers

    func notifyTaskCompleted(
        _ session: AgentSession,
        runningCount: Int,
        replyToMessageId: String? = nil,
        bypassDedup: Bool = false
    ) {
        guard config.enabled, config.notifyOnComplete, isReady else { return }
        if !bypassDedup {
            let dedupKey = "done:\(session.brand.rawValue):\(session.project)"
            let now = Date()
            if let prev = recentNotifications[dedupKey], now.timeIntervalSince(prev) < 10 {
                return
            }
            recentNotifications[dedupKey] = now
        }

        Task {
            await prepareAndSendCompleted(
                session: session,
                runningCount: runningCount,
                replyToMessageId: replyToMessageId
            )
        }
    }

    func notifyProgressUpdate(_ session: AgentSession, progressText: String, runningCount: Int) {
        guard config.enabled, config.notifyOnProgress, isReady else { return }
        let dedupKey = "prog:\(session.brand.rawValue):\(session.project):\(progressText.prefix(24))"
        let now = Date()
        if let prev = recentNotifications[dedupKey], now.timeIntervalSince(prev) < 20 {
            return
        }
        recentNotifications[dedupKey] = now

        Task {
            await prepareAndSendProgress(session: session, progressText: progressText, runningCount: runningCount)
        }
    }

    func notifyTaskWaiting(_ session: AgentSession, reason: String, runningCount: Int) {
        guard config.enabled, config.notifyOnWaiting, isReady else { return }
        let dedupKey = "wait:\(session.brand.rawValue):\(session.project):\(session.approvalId ?? String(reason.prefix(24)))"
        let now = Date()
        if let prev = recentNotifications[dedupKey], now.timeIntervalSince(prev) < 12 {
            return
        }
        recentNotifications[dedupKey] = now

        Task {
            await prepareAndSendWaiting(session: session, reason: reason, runningCount: runningCount)
        }
    }

    /// Updates an interactive waiting/approval/choice card in-place once the user responds.
    func patchResolvedCard(
        messageId: String,
        title: String,
        subtitle: String,
        detailMarkdown: String,
        templateColor: String = "green"
    ) async {
        guard let bin = larkCLIBinaryPath, !messageId.isEmpty, !isWebhookMode else { return }
        let card: [String: Any] = [
            "schema": "2.0",
            "config": [
                "update_multi": true,
                "width_mode": "default"
            ],
            "header": [
                "title": ["tag": "plain_text", "content": title],
                "subtitle": ["tag": "plain_text", "content": subtitle],
                "template": templateColor
            ],
            "body": [
                "direction": "vertical",
                "padding": "12px 12px 16px 12px",
                "vertical_spacing": "10px",
                "elements": [
                    [
                        "tag": "markdown",
                        "content": detailMarkdown
                    ]
                ]
            ]
        ]
        guard let cardData = try? JSONSerialization.data(withJSONObject: card),
              let cardStr = String(data: cardData, encoding: .utf8),
              let reqBody = try? JSONSerialization.data(withJSONObject: ["content": cardStr]) else {
            return
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: bin)
                proc.arguments = [
                    "im", "messages", "patch",
                    "--as", "bot",
                    "--message-id", messageId,
                    "--data", "-"
                ]
                var env = ProcessInfo.processInfo.environment
                env["LARK_CLI_NO_PROXY"] = "1"
                proc.environment = env
                let inPipe = Pipe()
                proc.standardInput = inPipe
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                do {
                    try proc.run()
                    inPipe.fileHandleForWriting.write(reqBody)
                    try? inPipe.fileHandleForWriting.close()
                    proc.waitUntilExit()
                } catch {
                    // Best-effort card patch
                }
                continuation.resume()
            }
        }
    }

    func sendTextReply(toMessageId messageId: String, text: String) async {
        guard let bin = larkCLIBinaryPath, !messageId.isEmpty else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: bin)
                proc.arguments = [
                    "im", "+messages-reply",
                    "--as", "bot",
                    "--message-id", messageId,
                    "--text", text
                ]
                var env = ProcessInfo.processInfo.environment
                env["LARK_CLI_NO_PROXY"] = "1"
                proc.environment = env
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                try? proc.run()
                proc.waitUntilExit()
                continuation.resume()
            }
        }
    }

    func sendTestCard(runningCount: Int) {
        guard isReady else {
            lastSendNote = "未检测到 lark-cli 或 Webhook"
            return
        }
        let sample = AgentSession(
            id: "feishu-test-claude",
            brand: .claude,
            project: "兰溪宣传",
            step: "合成 V5 连续音轨与片尾字幕",
            progress: 100,
            startedAt: Date().addingTimeInterval(-194),
            lastUpdatedAt: Date(),
            status: .completed,
            terminalApp: "Cursor",
            tty: nil,
            conversationId: nil,
            workingDirectory: "/Users/guangjun/Desktop/兰溪宣传",
            pid: nil,
            source: "hook",
            isUnreadCompleted: true,
            replySummary: "已完成 V5 全片连续音轨合成与混音校准。\n现在你可以直接在飞书里左滑「回复」这张卡片（或直接在下方打字），指挥该 Agent 继续修改；如果任务产出了图片或视频，卡片也会自动把预览图和可播放视频一并发给你。",
            filesSummary: "改动文件：export_v5.py, timeline.fcpxml"
        )
        Task {
            await prepareAndSendCompleted(session: sample, runningCount: runningCount, replyToMessageId: nil)
        }
    }

    func sendMultiAgentThemeShowcase() {
        guard isReady else {
            lastSendNote = "未检测到 lark-cli 或 Webhook"
            return
        }
        let now = Date()
        let samples: [(AgentSession, Int)] = [
            (
                AgentSession(
                    id: "showcase-claude",
                    brand: .claude,
                    project: "兰溪宣传",
                    step: "合成 V5 连续音轨与片尾字幕",
                    progress: 100,
                    startedAt: now.addingTimeInterval(-194),
                    lastUpdatedAt: now,
                    status: .completed,
                    terminalApp: "Cursor",
                    tty: nil,
                    conversationId: nil,
                    workingDirectory: "/Users/guangjun/Desktop/兰溪宣传",
                    pid: nil,
                    source: "hook",
                    isUnreadCompleted: true,
                    replySummary: "Claude Code 专属「陶土橙 Terracotta」主题：搭载动态跳跃 Clawd 像素机器人、16 段扫光硬件 LED 条与右侧律动点阵波纹。",
                    filesSummary: "改动文件：timeline_v5.fcpxml, mix_master.wav"
                ),
                2
            ),
            (
                AgentSession(
                    id: "showcase-codex",
                    brand: .codex,
                    project: "cover-studio",
                    step: "渲染 3:4 代码封面与新穿搭",
                    progress: 100,
                    startedAt: now.addingTimeInterval(-108),
                    lastUpdatedAt: now,
                    status: .completed,
                    terminalApp: "Codex Desktop",
                    tty: nil,
                    conversationId: nil,
                    workingDirectory: "/Users/guangjun/cover-studio",
                    pid: nil,
                    source: "codex-rollout",
                    isUnreadCompleted: true,
                    replySummary: "Codex 专属「深钴蓝 Cobalt Terminal」主题：搭载云朵终端像素精灵与冷峻极客蓝紫框体。",
                    filesSummary: "改动文件：scripts/render.py, output/cover_3x4.png"
                ),
                1
            ),
            (
                AgentSession(
                    id: "showcase-agy",
                    brand: .agy,
                    project: "NotchAgent",
                    step: "多 Agent 专属主题与双向交互上线",
                    progress: 100,
                    startedAt: now.addingTimeInterval(-76),
                    lastUpdatedAt: now,
                    status: .completed,
                    terminalApp: "iTerm2",
                    tty: nil,
                    conversationId: nil,
                    workingDirectory: "/Users/guangjun/Downloads/刘海cli助手/NotchAgent",
                    pid: nil,
                    source: "agy-transcript",
                    isUnreadCompleted: true,
                    replySummary: "Antigravity 专属「天青蓝 Sky Horizon」主题：直接回复任意一张卡片即可跨端唤醒对应 Agent 继续操作。",
                    filesSummary: "改动文件：FeishuReplyBridge.swift, FeishuCardService.swift"
                ),
                0
            )
        ]

        Task {
            for (session, remaining) in samples {
                await prepareAndSendCompleted(session: session, runningCount: remaining, replyToMessageId: nil)
            }
        }
    }

    // MARK: - Media Discovery (Images & Videos from Reply Text + Project Output Folders)

    private func discoverResultMedia(for session: AgentSession) -> (images: [String], videos: [String]) {
        guard config.attachResultMedia else { return ([], []) }

        var candidates: [String] = []
        var seen = Set<String>()
        let fm = FileManager.default

        func addPath(_ path: String) {
            let std = URL(fileURLWithPath: path).standardizedFileURL.path
            guard !seen.contains(std) else { return }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: std, isDirectory: &isDir), !isDir.boolValue else { return }
            seen.insert(std)
            candidates.append(std)
        }

        for p in session.mediaPaths {
            addPath(p)
        }

        if let summary = session.replySummary {
            for p in AgyTranscriptWatcher.extractMediaPaths(from: summary, cwd: session.workingDirectory) {
                addPath(p)
            }
        }

        // Shallow scan of project output directories for files freshly created/updated during this turn
        if let cwd = session.workingDirectory, !cwd.isEmpty {
            let home = fm.homeDirectoryForCurrentUser.standardizedFileURL.path
            let stdCwd = URL(fileURLWithPath: cwd).standardizedFileURL.path
            if stdCwd != "/" && stdCwd != home {
                let cutoff = session.startedAt.addingTimeInterval(-3)
                let subdirs = ["", "output", "outputs", "out", "dist", "renders", "export", "exports"]
                var freshFiles: [(path: String, modDate: Date)] = []

                for sub in subdirs {
                    let dirURL = sub.isEmpty
                        ? URL(fileURLWithPath: stdCwd)
                        : URL(fileURLWithPath: stdCwd).appendingPathComponent(sub)
                    guard let urls = try? fm.contentsOfDirectory(
                        at: dirURL,
                        includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                        options: [.skipsHiddenFiles]
                    ) else { continue }

                    for u in urls {
                        let ext = u.pathExtension.lowercased()
                        guard Self.imageExtensions.contains(ext) || Self.videoExtensions.contains(ext) else { continue }
                        guard let vals = try? u.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                              vals.isRegularFile == true,
                              let mod = vals.contentModificationDate,
                              mod >= cutoff else { continue }
                        freshFiles.append((u.standardizedFileURL.path, mod))
                    }
                }

                for item in freshFiles.sorted(by: { $0.modDate > $1.modDate }).prefix(6) {
                    addPath(item.path)
                }
            }
        }

        var images: [String] = []
        var videos: [String] = []
        for path in candidates {
            let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
            if Self.imageExtensions.contains(ext) {
                if images.count < 4 { images.append(path) }
            } else if Self.videoExtensions.contains(ext) {
                if videos.count < 2 { videos.append(path) }
            }
        }
        return (images, videos)
    }

    // MARK: - Async Asset Preparation + Card & Video Delivery

    private func prepareAndSendCompleted(
        session: AgentSession,
        runningCount: Int,
        replyToMessageId: String?
    ) async {
        let iconKey = await ensureBrandIconUploaded(brand: session.brand)
        var bannerKey: String? = nil
        if config.animatedHUD, larkCLIBinaryPath != nil {
            if let gifData = await FeishuCartridgeRenderer.renderAnimatedCartridgeGIF(
                session: session,
                isAlert: false,
                runningCount: runningCount
            ) {
                bannerKey = await uploadMediaViaLarkCLI(data: gifData, fileExtension: "gif")
            }
        }

        // Upload discovered output images & video poster thumbnails
        var uploadedResultImages: [(name: String, key: String)] = []
        var preparedVideos: [PreparedVideoAttachment] = []

        if larkCLIBinaryPath != nil {
            let discovered = discoverResultMedia(for: session)
            for imgPath in discovered.images {
                if let (data, ext) = Self.prepareImageForFeishuUpload(path: imgPath),
                   let key = await uploadMediaViaLarkCLI(data: data, fileExtension: ext) {
                    uploadedResultImages.append((URL(fileURLWithPath: imgPath).lastPathComponent, key))
                }
            }

            for vidPath in discovered.videos {
                let posterData = await extractVideoPosterJPEG(videoPath: vidPath)
                var posterKey: String? = nil
                if let posterData {
                    posterKey = await uploadMediaViaLarkCLI(data: posterData, fileExtension: "jpg")
                }
                preparedVideos.append(PreparedVideoAttachment(
                    originalPath: vidPath,
                    fileName: URL(fileURLWithPath: vidPath).lastPathComponent,
                    posterImageKey: posterKey,
                    posterJPEGData: posterData
                ))
            }
        }

        let card2 = buildCompletedCardV2(
            session: session,
            runningCount: runningCount,
            brandIconKey: iconKey,
            animatedBannerKey: bannerKey,
            resultImages: uploadedResultImages,
            videoAttachments: preparedVideos
        )
        let fallback1 = buildFallbackCardV1(
            title: "✅ [\(session.brand.shortTag)] \(session.project) 已完成",
            color: FeishuBrandTheme.forBrand(session.brand).headerTemplate,
            markdown: "**\(session.brand.displayName)** · 用时 \(session.elapsedFormatted)\n\n\(Self.escapeCardMarkdown(session.replySummary ?? session.step))"
        )

        let sentIds = await deliverCard(
            cardV2: card2,
            fallbackV1: fallback1,
            replyToMessageId: replyToMessageId
        )

        if let msgId = sentIds.messageId {
            recordSentCard(messageId: msgId, chatId: sentIds.chatId, session: session, isWaiting: false)

            // Immediately attach native playable MP4 videos right below the card!
            for vid in preparedVideos {
                await sendPlayableVideoReply(
                    parentCardMessageId: msgId,
                    video: vid
                )
            }
        }
    }

    private func prepareAndSendProgress(session: AgentSession, progressText: String, runningCount: Int) async {
        let iconKey = await ensureBrandIconUploaded(brand: session.brand)
        var bannerKey: String? = nil
        if config.animatedHUD, larkCLIBinaryPath != nil {
            if let gifData = await FeishuCartridgeRenderer.renderAnimatedCartridgeGIF(
                session: session,
                mode: .progressUpdate,
                runningCount: max(1, runningCount)
            ) {
                bannerKey = await uploadMediaViaLarkCLI(data: gifData, fileExtension: "gif")
            }
        }

        let card2 = buildProgressCardV2(
            session: session,
            progressText: progressText,
            runningCount: max(1, runningCount),
            brandIconKey: iconKey,
            animatedBannerKey: bannerKey
        )
        let fallback1 = buildFallbackCardV1(
            title: "⏳ [\(session.brand.shortTag)] \(session.project) · 阶段进展（仍在运行）",
            color: "blue",
            markdown: "**\(session.brand.displayName)** · 任务仍在运行中（\(Int(session.progress))%）\n\n\(Self.escapeCardMarkdown(progressText))"
        )

        let sentIds = await deliverCard(cardV2: card2, fallbackV1: fallback1, replyToMessageId: nil)
        if let msgId = sentIds.messageId {
            recordSentCard(messageId: msgId, chatId: sentIds.chatId, session: session, isWaiting: false)
        }
    }

    private func prepareAndSendWaiting(session: AgentSession, reason: String, runningCount: Int) async {
        let iconKey = await ensureBrandIconUploaded(brand: session.brand)
        var bannerKey: String? = nil
        if config.animatedHUD, larkCLIBinaryPath != nil {
            if let gifData = await FeishuCartridgeRenderer.renderAnimatedCartridgeGIF(
                session: session,
                mode: .waiting,
                runningCount: runningCount
            ) {
                bannerKey = await uploadMediaViaLarkCLI(data: gifData, fileExtension: "gif")
            }
        }

        let card2 = buildWaitingCardV2(
            session: session,
            reason: reason,
            brandIconKey: iconKey,
            animatedBannerKey: bannerKey
        )
        let titlePrefix = session.waitingKind == .choice ? "🤔" : "🛡️"
        let titleSuffix = session.waitingKind == .choice ? "等待你的选择" : "权限审批"
        let fallback1 = buildFallbackCardV1(
            title: "\(titlePrefix) [\(session.brand.shortTag)] \(session.project) · \(titleSuffix)",
            color: session.waitingKind == .choice ? "orange" : "red",
            markdown: "**\(session.brand.displayName)**\n\n\(Self.escapeCardMarkdown(reason))"
        )
        let sentIds = await deliverCard(cardV2: card2, fallbackV1: fallback1, replyToMessageId: nil)
        if let msgId = sentIds.messageId {
            recordSentCard(messageId: msgId, chatId: sentIds.chatId, session: session, isWaiting: true)
        }
    }

    private func ensureBrandIconUploaded(brand: AgentBrand) async -> String? {
        let cacheKey = "icon-v2-\(brand.rawValue)"
        if let cached = iconKeyCache[cacheKey], !cached.isEmpty {
            return cached
        }
        guard larkCLIBinaryPath != nil,
              let pngData = FeishuCartridgeRenderer.renderBrandIconPNG(brand: brand),
              let uploadedKey = await uploadMediaViaLarkCLI(data: pngData, fileExtension: "png") else {
            return nil
        }
        iconKeyCache[cacheKey] = uploadedKey
        saveIconCache()
        return uploadedKey
    }

    // MARK: - Image & Video Processing Helpers

    private static func prepareImageForFeishuUpload(path: String) -> (Data, String)? {
        let url = URL(fileURLWithPath: path)
        let ext = url.pathExtension.lowercased()
        guard let rawData = try? Data(contentsOf: url), !rawData.isEmpty else { return nil }

        // Feishu Card 2.0 limit: <= 10MB and <= 1500x3000px
        if rawData.count <= 8_500_000 {
            if ext == "gif" { return (rawData, "gif") }
            if let src = CGImageSourceCreateWithData(rawData as CFData, nil),
               let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
               let w = props[kCGImagePropertyPixelWidth] as? Int,
               let h = props[kCGImagePropertyPixelHeight] as? Int,
               w <= 1500 && h <= 2800 {
                return (rawData, ext.isEmpty ? "png" : ext)
            }
        }

        // Downscale oversized 4K/retina renders cleanly to <=1440px JPEG so upload always succeeds
        guard let src = CGImageSourceCreateWithData(rawData as CFData, nil) else { return nil }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1440
        ]
        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) else {
            return nil
        }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let jpgOpts = [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary
        CGImageDestinationAddImage(dest, cgThumb, jpgOpts)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (out as Data, "jpg")
    }

    private func extractVideoPosterJPEG(videoPath: String) async -> Data? {
        guard let ffmpeg = ffmpegBinaryPath else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let fm = FileManager.default
                let tempURL = fm.temporaryDirectory.appendingPathComponent("notchagent-poster-\(UUID().uuidString).jpg")
                defer { try? fm.removeItem(at: tempURL) }

                for seekSec in ["0.5", "0.0"] {
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: ffmpeg)
                    proc.arguments = [
                        "-y", "-ss", seekSec,
                        "-i", videoPath,
                        "-frames:v", "1",
                        "-vf", "scale='min(1280,iw)':-2",
                        "-q:v", "3",
                        tempURL.path
                    ]
                    proc.standardOutput = FileHandle.nullDevice
                    proc.standardError = FileHandle.nullDevice
                    try? proc.run()
                    proc.waitUntilExit()

                    if let data = try? Data(contentsOf: tempURL), !data.isEmpty {
                        continuation.resume(returning: data)
                        return
                    }
                }
                continuation.resume(returning: nil)
            }
        }
    }

    private func sendPlayableVideoReply(
        parentCardMessageId: String,
        video: PreparedVideoAttachment
    ) async {
        guard let bin = larkCLIBinaryPath else { return }
        let ffmpeg = ffmpegBinaryPath

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async {
                let fm = FileManager.default
                let tempDir = fm.temporaryDirectory.appendingPathComponent("notchagent-vid-\(UUID().uuidString)", isDirectory: true)
                defer { try? fm.removeItem(at: tempDir) }

                do {
                    try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
                } catch {
                    continuation.resume()
                    return
                }

                // Write poster cover image (required by Feishu --video-cover)
                let coverURL = tempDir.appendingPathComponent("cover.jpg")
                if let poster = video.posterJPEGData, !poster.isEmpty {
                    try? poster.write(to: coverURL)
                } else {
                    // Minimal fallback 16:9 dark cover JPEG if video had no extractable frame
                    let fallbackImg = NSImage(size: NSSize(width: 640, height: 360), flipped: false) { rect in
                        NSColor(calibratedRed: 0.08, green: 0.08, blue: 0.10, alpha: 1.0).setFill()
                        rect.fill()
                        return true
                    }
                    if let tiff = fallbackImg.tiffRepresentation,
                       let rep = NSBitmapImageRep(data: tiff),
                       let jpg = rep.representation(using: .jpeg, properties: [:]) {
                        try? jpg.write(to: coverURL)
                    }
                }

                let srcURL = URL(fileURLWithPath: video.originalPath)
                let srcExt = srcURL.pathExtension.lowercased()
                let fileSize = (try? fm.attributesOfItem(atPath: video.originalPath)[.size] as? Int64) ?? 0
                let targetVideoURL = tempDir.appendingPathComponent("preview.mp4")

                var readyToUpload = false
                if srcExt == "mp4" && fileSize > 0 && fileSize <= 45_000_000 {
                    try? fm.copyItem(at: srcURL, to: targetVideoURL)
                    readyToUpload = fm.fileExists(atPath: targetVideoURL.path)
                } else if let ffmpeg {
                    // Hardware-accelerated H.264 MP4 transcode so QuickTime Animation .mov / ProRes / large files play inline on iPhone!
                    let trans = Process()
                    trans.executableURL = URL(fileURLWithPath: ffmpeg)
                    trans.arguments = [
                        "-y", "-i", video.originalPath,
                        "-t", "180",
                        "-c:v", "h264_videotoolbox",
                        "-b:v", "4200k",
                        "-vf", "scale='min(1920,iw)':-2",
                        "-pix_fmt", "yuv420p",
                        "-c:a", "aac",
                        "-b:a", "128k",
                        "-movflags", "+faststart",
                        targetVideoURL.path
                    ]
                    trans.standardOutput = FileHandle.nullDevice
                    trans.standardError = FileHandle.nullDevice
                    try? trans.run()
                    trans.waitUntilExit()
                    readyToUpload = fm.fileExists(atPath: targetVideoURL.path)
                }

                guard readyToUpload else {
                    continuation.resume()
                    return
                }

                let sendProc = Process()
                sendProc.executableURL = URL(fileURLWithPath: bin)
                sendProc.currentDirectoryURL = tempDir
                sendProc.arguments = [
                    "im", "+messages-reply",
                    "--as", "bot",
                    "--message-id", parentCardMessageId,
                    "--video", "./preview.mp4",
                    "--video-cover", "./cover.jpg"
                ]
                var env = ProcessInfo.processInfo.environment
                env["LARK_CLI_NO_PROXY"] = "1"
                sendProc.environment = env
                sendProc.standardOutput = FileHandle.nullDevice
                sendProc.standardError = FileHandle.nullDevice
                try? sendProc.run()
                sendProc.waitUntilExit()
                continuation.resume()
            }
        }
    }

    // MARK: - Card 2.0 Builders (Per-Agent Theme + Live HUD + Rich Media + Reply Controls)

    private func buildCompletedCardV2(
        session: AgentSession,
        runningCount: Int,
        brandIconKey: String?,
        animatedBannerKey: String?,
        resultImages: [(name: String, key: String)],
        videoAttachments: [PreparedVideoAttachment]
    ) -> [String: Any] {
        let theme = FeishuBrandTheme.forBrand(session.brand)

        let rawReply: String
        if let r = session.replySummary?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty {
            rawReply = r
        } else if !session.step.isEmpty && session.step != "本轮任务已完成" {
            rawReply = session.step
        } else {
            rawReply = "\(session.brand.displayName) 已完成本轮任务。"
        }

        let briefLimit = 440
        let isLongReply = rawReply.count > briefLimit
        let briefText = isLongReply ? String(rawReply.prefix(briefLimit)) + "…" : rawReply
        let escapedBrief = Self.escapeCardMarkdown(briefText)
        let queueLabel = runningCount > 0 ? "\(runningCount) 运行中" : "全部空闲"

        var bodyElements: [[String: Any]] = []

        // 1. Live Animated NotchAgent Hardware Cartridge HUD
        if let animatedBannerKey {
            bodyElements.append([
                "tag": "img",
                "img_key": animatedBannerKey,
                "scale_type": "fit_horizontal",
                "corner_radius": "11px",
                "preview": false,
                "alt": [
                    "tag": "plain_text",
                    "content": "\(session.brand.displayName) Live Cartridge HUD"
                ]
            ])
        }

        // 2. Brand-Tinted 3-Column Telemetry Strip
        bodyElements.append([
            "tag": "column_set",
            "flex_mode": "none",
            "horizontal_spacing": "10px",
            "background_style": "brand-surface",
            "columns": [
                makeMetaColumn(
                    label: "AGENT 引擎",
                    valueMarkdown: "**<font color='\(theme.accentFontColor)'>\(Self.escapeCardMarkdown(session.brand.displayName))</font>**"
                ),
                makeMetaColumn(
                    label: "执行耗时",
                    valueMarkdown: "**\(session.elapsedFormatted)**"
                ),
                makeMetaColumn(
                    label: "后台队列",
                    valueMarkdown: "**\(queueLabel)**"
                )
            ]
        ])

        // 3. Primary Focus — AI Reply Summary
        bodyElements.append([
            "tag": "markdown",
            "content": "**AI 回复摘要**\n\(escapedBrief)"
        ])

        // 4. Generated Output Images & Video Poster Previews
        if !resultImages.isEmpty {
            let namesLabel = resultImages.map { Self.escapeCardMarkdown($0.name) }.joined(separator: " · ")
            bodyElements.append([
                "tag": "markdown",
                "text_size": "notation",
                "content": "<font color='grey'>🖼️ 产出画面（点击可放大查看原图）：\(namesLabel)</font>"
            ])

            if resultImages.count == 1 {
                bodyElements.append([
                    "tag": "img",
                    "img_key": resultImages[0].key,
                    "scale_type": "fit_horizontal",
                    "corner_radius": "10px",
                    "preview": true,
                    "alt": ["tag": "plain_text", "content": resultImages[0].name]
                ])
            } else {
                let mode: String
                switch resultImages.count {
                case 2: mode = "double"
                case 3: mode = "triple"
                default: mode = "bisect"
                }
                bodyElements.append([
                    "tag": "img_combination",
                    "combination_mode": mode,
                    "corner_radius": "10px",
                    "img_list": resultImages.map { ["img_key": $0.key] }
                ])
            }
        }

        for vid in videoAttachments {
            bodyElements.append([
                "tag": "markdown",
                "text_size": "notation",
                "content": "<font color='\(theme.accentFontColor)'>🎬 产出视频：\(Self.escapeCardMarkdown(vid.fileName))</font> <font color='grey'>（完整可播放视频已紧随本卡下方发出）</font>"
            ])
            if let posterKey = vid.posterImageKey {
                bodyElements.append([
                    "tag": "img",
                    "img_key": posterKey,
                    "scale_type": "fit_horizontal",
                    "corner_radius": "10px",
                    "preview": true,
                    "alt": ["tag": "plain_text", "content": vid.fileName]
                ])
            }
        }

        // 5. Collapsible Inspector for Changed Files / Long Output / Directory
        var extraLines: [String] = []
        if isLongReply {
            extraLines.append("**完整回复输出**\n\(Self.escapeCardMarkdown(rawReply))")
        }
        if let files = session.filesSummary, !files.isEmpty {
            extraLines.append("**\(Self.escapeCardMarkdown(files))**")
        }
        if let cwd = session.workingDirectory, !cwd.isEmpty {
            extraLines.append("<font color='grey'>工作目录：\(Self.escapeCardMarkdown(cwd))</font>")
        }

        if !extraLines.isEmpty {
            let panelTitle: String
            if isLongReply {
                panelTitle = "展开完整回复与文件改动明细"
            } else if let files = session.filesSummary, !files.isEmpty {
                panelTitle = Self.escapeCardMarkdown(files)
            } else {
                panelTitle = "查看终端与工作目录"
            }

            bodyElements.append([
                "tag": "collapsible_panel",
                "expanded": false,
                "background_color": "grey-50",
                "padding": "8px 12px 8px 12px",
                "header": [
                    "title": [
                        "tag": "plain_text",
                        "content": String(panelTitle.prefix(46))
                    ],
                    "icon": [
                        "tag": "standard_icon",
                        "token": "info_outlined",
                        "color": "grey"
                    ],
                    "icon_position": "right",
                    "icon_expanded_angle": 180
                ],
                "elements": [
                    [
                        "tag": "markdown",
                        "text_size": "notation",
                        "content": extraLines.joined(separator: "\n\n")
                    ]
                ]
            ])
        }

        // 6. Interactive Follow-up Footer (Inline Form when card.action.trigger active + Direct Chat Reply Hint)
        if config.bidirectionalReply && !isWebhookMode {
            if isCardCallbackSubscribed {
                bodyElements.append([
                    "tag": "form",
                    "name": "agent_followup_form",
                    "vertical_spacing": "8px",
                    "elements": [
                        [
                            "tag": "input",
                            "name": "followup_prompt",
                            "width": "fill",
                            "required": true,
                            "placeholder": [
                                "tag": "plain_text",
                                "content": "继续吩咐 \(session.brand.displayName)（如：把字号调大一点再导出一版）…"
                            ]
                        ],
                        [
                            "tag": "button",
                            "name": "submit_followup",
                            "type": "primary_filled",
                            "width": "fill",
                            "form_action_type": "submit",
                            "text": [
                                "tag": "plain_text",
                                "content": "▶ 发送给 \(session.brand.displayName) 继续执行"
                            ]
                        ]
                    ]
                ])
            } else {
                bodyElements.append([
                    "tag": "column_set",
                    "flex_mode": "none",
                    "background_style": "grey-50",
                    "columns": [
                        [
                            "tag": "column",
                            "width": "weighted",
                            "weight": 1,
                            "padding": "7px 10px 7px 10px",
                            "elements": [
                                [
                                    "tag": "markdown",
                                    "text_size": "notation",
                                    "content": "<font color='grey'>💬 左滑本卡「回复」（或直接在下方打字），即可直接指挥该 \(Self.escapeCardMarkdown(session.brand.displayName)) 会话继续操作</font>"
                                ]
                            ]
                        ]
                    ]
                ])
            }
        }

        let headerIcon: [String: Any] = if let brandIconKey {
            ["tag": "custom_icon", "img_key": brandIconKey]
        } else {
            ["tag": "standard_icon", "token": "ai-common_colorful"]
        }

        return [
            "schema": "2.0",
            "config": [
                "update_multi": true,
                "width_mode": "default",
                "summary": [
                    "content": "✅ [\(session.brand.shortTag)] \(session.project) · \(String(rawReply.prefix(40)).replacingOccurrences(of: "\n", with: " "))"
                ],
                "style": [
                    "color": [
                        "brand-surface": [
                            "light_mode": theme.surfaceLightRGBA,
                            "dark_mode": theme.surfaceDarkRGBA
                        ]
                    ]
                ]
            ],
            "header": [
                "title": [
                    "tag": "plain_text",
                    "content": "\(session.project) · 任务完成"
                ],
                "subtitle": [
                    "tag": "plain_text",
                    "content": "\(theme.subtitleEdition) · \(session.terminalApp)"
                ],
                "template": theme.headerTemplate,
                "icon": headerIcon,
                "text_tag_list": [
                    [
                        "tag": "text_tag",
                        "text": ["tag": "plain_text", "content": session.brand.shortTag],
                        "color": theme.primaryTagColor
                    ],
                    [
                        "tag": "text_tag",
                        "text": ["tag": "plain_text", "content": "✓ \(session.elapsedFormatted)"],
                        "color": theme.secondaryTagColor
                    ]
                ]
            ],
            "body": [
                "direction": "vertical",
                "padding": "12px 12px 18px 12px",
                "vertical_spacing": "12px",
                "elements": bodyElements
            ]
        ]
    }

    private func buildProgressCardV2(
        session: AgentSession,
        progressText: String,
        runningCount: Int,
        brandIconKey: String?,
        animatedBannerKey: String?
    ) -> [String: Any] {
        let theme = FeishuBrandTheme.forBrand(session.brand)
        let cleanText = progressText.trimmingCharacters(in: .whitespacesAndNewlines)
        let brief = cleanText.count > 480 ? String(cleanText.prefix(480)) + "…" : cleanText
        let pct = max(12, min(95, Int(session.progress.rounded())))

        var bodyElements: [[String: Any]] = []
        if let animatedBannerKey {
            bodyElements.append([
                "tag": "img",
                "img_key": animatedBannerKey,
                "scale_type": "fit_horizontal",
                "corner_radius": "11px",
                "preview": false,
                "alt": ["tag": "plain_text", "content": "\(session.brand.displayName) In Progress HUD"]
            ])
        }

        bodyElements.append([
            "tag": "column_set",
            "flex_mode": "none",
            "horizontal_spacing": "10px",
            "background_style": "brand-surface",
            "columns": [
                makeMetaColumn(label: "当前状态", valueMarkdown: "**<font color='blue-600'>持续执行中</font>**"),
                makeMetaColumn(label: "阶段进度", valueMarkdown: "**\(pct)%**"),
                makeMetaColumn(label: "已用时间", valueMarkdown: "**\(session.elapsedFormatted)**")
            ]
        ])

        bodyElements.append([
            "tag": "markdown",
            "content": "**阶段进展汇报（任务尚未结束）**\n\(Self.escapeCardMarkdown(brief))"
        ])

        bodyElements.append([
            "tag": "column_set",
            "flex_mode": "none",
            "background_style": "grey-50",
            "columns": [
                [
                    "tag": "column",
                    "width": "weighted",
                    "weight": 1,
                    "padding": "7px 10px 7px 10px",
                    "elements": [
                        [
                            "tag": "markdown",
                            "text_size": "notation",
                            "content": "<font color='grey'>⏳ 这是 \(Self.escapeCardMarkdown(session.brand.displayName)) 在执行中途发回的阶段汇报，全部跑完后会自动发送「任务完成」卡片</font>"
                        ]
                    ]
                ]
            ]
        ])

        let headerIcon: [String: Any] = if let brandIconKey {
            ["tag": "custom_icon", "img_key": brandIconKey]
        } else {
            ["tag": "standard_icon", "token": "ai-common_colorful"]
        }

        return [
            "schema": "2.0",
            "config": [
                "update_multi": true,
                "width_mode": "default",
                "summary": [
                    "content": "⏳ [\(session.brand.shortTag)] \(session.project) 阶段进展：\(String(cleanText.prefix(36)).replacingOccurrences(of: "\n", with: " "))"
                ],
                "style": [
                    "color": [
                        "brand-surface": [
                            "light_mode": theme.surfaceLightRGBA,
                            "dark_mode": theme.surfaceDarkRGBA
                        ]
                    ]
                ]
            ],
            "header": [
                "title": ["tag": "plain_text", "content": "\(session.project) · 阶段进展"],
                "subtitle": ["tag": "plain_text", "content": "\(session.brand.displayName) 正在继续运行 · \(session.terminalApp)"],
                "template": "blue",
                "icon": headerIcon,
                "text_tag_list": [
                    [
                        "tag": "text_tag",
                        "text": ["tag": "plain_text", "content": "进行中"],
                        "color": "blue"
                    ],
                    [
                        "tag": "text_tag",
                        "text": ["tag": "plain_text", "content": "阶段汇报"],
                        "color": "wathet"
                    ]
                ]
            ],
            "body": [
                "direction": "vertical",
                "padding": "12px 12px 18px 12px",
                "vertical_spacing": "12px",
                "elements": bodyElements
            ]
        ]
    }

    private func buildWaitingCardV2(
        session: AgentSession,
        reason: String,
        brandIconKey: String?,
        animatedBannerKey: String?
    ) -> [String: Any] {
        let isChoice = (session.waitingKind == .choice) && (session.choiceQuestion?.options.isEmpty == false)
        let isPermission = (session.waitingKind == .permission)
        let theme = isChoice ? FeishuBrandTheme(
            headerTemplate: "orange",
            primaryTagColor: "orange",
            secondaryTagColor: "yellow",
            accentFontColor: "orange-600",
            surfaceLightRGBA: "rgba(245,158,11,0.09)",
            surfaceDarkRGBA: "rgba(245,158,11,0.18)",
            subtitleEdition: "CHOICE REQUIRED"
        ) : FeishuBrandTheme.alertTheme

        let cleanReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayReason = Self.escapeCardMarkdown(cleanReason.isEmpty ? "任务正在等待你的终端确认或输入。" : cleanReason)

        var bodyElements: [[String: Any]] = []

        if let animatedBannerKey {
            bodyElements.append([
                "tag": "img",
                "img_key": animatedBannerKey,
                "scale_type": "fit_horizontal",
                "corner_radius": "11px",
                "preview": false,
                "alt": [
                    "tag": "plain_text",
                    "content": "\(session.brand.displayName) Action Required HUD"
                ]
            ])
        }

        bodyElements.append([
            "tag": "column_set",
            "flex_mode": "none",
            "horizontal_spacing": "10px",
            "background_style": "brand-surface",
            "columns": [
                makeMetaColumn(label: "AGENT 引擎", valueMarkdown: "**<font color='\(theme.accentFontColor)'>\(Self.escapeCardMarkdown(session.brand.displayName))</font>**"),
                makeMetaColumn(label: "等待类型", valueMarkdown: "**\(isChoice ? "方案选择" : (isPermission ? "电脑权限审批" : "人工确认"))**"),
                makeMetaColumn(label: "所在终端", valueMarkdown: "**\(Self.escapeCardMarkdown(session.terminalApp))**")
            ]
        ])

        if isChoice, let choice = session.choiceQuestion {
            let numEmojis = ["1️⃣", "2️⃣", "3️⃣", "4️⃣", "5️⃣", "6️⃣"]
            let optionLines = choice.options.enumerated().map { idx, opt in
                let badge = idx < numEmojis.count ? numEmojis[idx] : "\(idx + 1)."
                return "\(badge) **\(Self.escapeCardMarkdown(opt))**"
            }.joined(separator: "\n")

            bodyElements.append([
                "tag": "markdown",
                "content": "**需要你做选择**\n\(Self.escapeCardMarkdown(choice.title))\n\n\(optionLines)"
            ])

            if config.bidirectionalReply && !isWebhookMode {
                if isCardCallbackSubscribed {
                    for (idx, opt) in choice.options.enumerated() {
                        let shortLabel = opt.count > 26 ? String(opt.prefix(26)) + "…" : opt
                        var cbVal: [String: Any] = [
                            "action": "select_choice",
                            "choice_index": idx,
                            "choice_text": opt
                        ]
                        if let aprId = session.approvalId { cbVal["approval_id"] = aprId }
                        bodyElements.append([
                            "tag": "button",
                            "type": idx == 0 ? "primary_filled" : "default",
                            "width": "fill",
                            "text": ["tag": "plain_text", "content": "\(idx + 1). \(shortLabel)"],
                            "behaviors": [
                                ["type": "callback", "value": cbVal]
                            ]
                        ])
                    }
                }
                bodyElements.append([
                    "tag": "column_set",
                    "flex_mode": "none",
                    "background_style": "grey-50",
                    "columns": [
                        [
                            "tag": "column",
                            "width": "weighted",
                            "weight": 1,
                            "padding": "7px 10px 7px 10px",
                            "elements": [
                                [
                                    "tag": "markdown",
                                    "text_size": "notation",
                                    "content": "<font color='grey'>💬 \(isCardCallbackSubscribed ? "直接点上方选项按钮，或" : "")左滑本卡回复数字 1 / 2（也可直接回复你的想法），即可立刻回传给 \(Self.escapeCardMarkdown(session.brand.displayName)) 继续执行</font>"
                                ]
                            ]
                        ]
                    ]
                ])
            }
        } else {
            let detailBlock: String
            if let permDetail = session.permissionDetail, !permDetail.isEmpty {
                detailBlock = "**待你审批的电脑操作**\n\(displayReason)\n```\n\(Self.escapeCardMarkdown(String(permDetail.prefix(320))))\n```"
            } else {
                detailBlock = "**待你审批的电脑操作**\n\(displayReason)"
            }
            bodyElements.append([
                "tag": "markdown",
                "content": detailBlock
            ])

            if config.bidirectionalReply && !isWebhookMode {
                if isCardCallbackSubscribed {
                    var allowVal: [String: Any] = ["action": "approve_permission"]
                    var denyVal: [String: Any] = ["action": "deny_permission"]
                    if let aprId = session.approvalId {
                        allowVal["approval_id"] = aprId
                        denyVal["approval_id"] = aprId
                    }
                    bodyElements.append([
                        "tag": "column_set",
                        "flex_mode": "none",
                        "horizontal_spacing": "10px",
                        "columns": [
                            [
                                "tag": "column",
                                "width": "weighted",
                                "weight": 1,
                                "elements": [
                                    [
                                        "tag": "button",
                                        "type": "primary_filled",
                                        "width": "fill",
                                        "text": ["tag": "plain_text", "content": "✓ 允许执行"],
                                        "behaviors": [
                                            ["type": "callback", "value": allowVal]
                                        ]
                                    ]
                                ]
                            ],
                            [
                                "tag": "column",
                                "width": "weighted",
                                "weight": 1,
                                "elements": [
                                    [
                                        "tag": "button",
                                        "type": "danger",
                                        "width": "fill",
                                        "text": ["tag": "plain_text", "content": "✕ 拒绝操作"],
                                        "behaviors": [
                                            ["type": "callback", "value": denyVal]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ])
                }
                bodyElements.append([
                    "tag": "column_set",
                    "flex_mode": "none",
                    "background_style": "grey-50",
                    "columns": [
                        [
                            "tag": "column",
                            "width": "weighted",
                            "weight": 1,
                            "padding": "7px 10px 7px 10px",
                            "elements": [
                                [
                                    "tag": "markdown",
                                    "text_size": "notation",
                                    "content": "<font color='grey'>🛡️ \(isCardCallbackSubscribed ? "直接点按钮，或" : "")左滑本卡回复「允许 / y」立即在 Mac 上放行；回复「拒绝 / n」拦截本次操作</font>"
                                ]
                            ]
                        ]
                    ]
                ])
            }
        }

        let headerIcon: [String: Any] = if let brandIconKey {
            ["tag": "custom_icon", "img_key": brandIconKey]
        } else {
            ["tag": "standard_icon", "token": "ai-common_colorful"]
        }

        let headerTitle = isChoice ? "\(session.project) · 等待你的选择" : (isPermission ? "\(session.project) · 权限审批" : "\(session.project) · 等待你的确认")
        let headerSub = isChoice ? "\(session.brand.displayName) · 停下来等你拍板方案" : "\(session.brand.displayName) · 需要你放行电脑操作权限"
        let firstTag = isChoice ? "待选择" : (isPermission ? "权限审批" : "待确认")

        return [
            "schema": "2.0",
            "config": [
                "update_multi": true,
                "width_mode": "default",
                "summary": [
                    "content": "\(isChoice ? "🤔" : "🛡️") [\(session.brand.shortTag)] \(headerTitle)：\(String(cleanReason.prefix(36)))"
                ],
                "style": [
                    "color": [
                        "brand-surface": [
                            "light_mode": theme.surfaceLightRGBA,
                            "dark_mode": theme.surfaceDarkRGBA
                        ]
                    ]
                ]
            ],
            "header": [
                "title": [
                    "tag": "plain_text",
                    "content": headerTitle
                ],
                "subtitle": [
                    "tag": "plain_text",
                    "content": headerSub
                ],
                "template": theme.headerTemplate,
                "icon": headerIcon,
                "text_tag_list": [
                    [
                        "tag": "text_tag",
                        "text": ["tag": "plain_text", "content": firstTag],
                        "color": theme.primaryTagColor
                    ],
                    [
                        "tag": "text_tag",
                        "text": ["tag": "plain_text", "content": session.brand.shortTag],
                        "color": theme.secondaryTagColor
                    ]
                ]
            ],
            "body": [
                "direction": "vertical",
                "padding": "12px 12px 18px 12px",
                "vertical_spacing": "12px",
                "elements": bodyElements
            ]
        ]
    }

    private func makeMetaColumn(label: String, valueMarkdown: String) -> [String: Any] {
        [
            "tag": "column",
            "width": "weighted",
            "weight": 1,
            "padding": "8px 10px 8px 10px",
            "elements": [
                [
                    "tag": "markdown",
                    "text_size": "notation",
                    "content": "<font color='grey'>\(label)</font>\n\(valueMarkdown)"
                ]
            ]
        ]
    }

    private func buildFallbackCardV1(title: String, color: String, markdown: String) -> [String: Any] {
        [
            "config": ["wide_screen_mode": true],
            "header": [
                "title": ["tag": "plain_text", "content": title],
                "template": color
            ],
            "elements": [
                [
                    "tag": "div",
                    "text": [
                        "tag": "lark_md",
                        "content": String(markdown.prefix(2000))
                    ]
                ]
            ]
        ]
    }

    private static func escapeCardMarkdown(_ text: String) -> String {
        text.replacingOccurrences(of: "<", with: "&#60;")
            .replacingOccurrences(of: ">", with: "&#62;")
    }

    // MARK: - Media Upload & Card Delivery

    private func uploadMediaViaLarkCLI(data: Data, fileExtension: String) async -> String? {
        guard let bin = larkCLIBinaryPath else { return nil }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let fm = FileManager.default
                let tempDir = fm.temporaryDirectory.appendingPathComponent("notchagent-feishu-\(UUID().uuidString)", isDirectory: true)
                let fileName = "asset.\(fileExtension)"
                let fileURL = tempDir.appendingPathComponent(fileName)

                do {
                    try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
                    try data.write(to: fileURL)
                } catch {
                    continuation.resume(returning: nil)
                    return
                }

                defer {
                    try? fm.removeItem(at: tempDir)
                }

                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: bin)
                proc.currentDirectoryURL = tempDir
                proc.arguments = [
                    "im", "images", "create",
                    "--as", "bot",
                    "--data", "{\"image_type\":\"message\"}",
                    "--file", "./\(fileName)"
                ]

                var env = ProcessInfo.processInfo.environment
                env["LARK_CLI_NO_PROXY"] = "1"
                proc.environment = env

                let outPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = FileHandle.nullDevice

                do {
                    try proc.run()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()

                    guard proc.terminationStatus == 0,
                          let obj = try? JSONSerialization.jsonObject(with: outData) as? [String: Any],
                          (obj["ok"] as? Bool) == true,
                          let payload = obj["data"] as? [String: Any],
                          let imgKey = payload["image_key"] as? String,
                          !imgKey.isEmpty else {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: imgKey)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func deliverCard(
        cardV2: [String: Any],
        fallbackV1: [String: Any],
        replyToMessageId: String?
    ) async -> (messageId: String?, chatId: String?) {
        let res2 = await sendSingleCardPayload(cardV2, replyToMessageId: replyToMessageId)
        if res2.ok {
            let fmt = DateFormatter()
            fmt.dateFormat = "HH:mm:ss"
            lastSendNote = "已推送 \(fmt.string(from: Date()))"
            return (res2.messageId, res2.chatId)
        }

        let res1 = await sendSingleCardPayload(fallbackV1, replyToMessageId: replyToMessageId)
        if res1.ok {
            let fmt = DateFormatter()
            fmt.dateFormat = "HH:mm:ss"
            lastSendNote = "已推送(1.0) \(fmt.string(from: Date()))"
            return (res1.messageId, res1.chatId)
        }

        lastSendNote = "发送失败"
        return (nil, nil)
    }

    private func sendSingleCardPayload(
        _ card: [String: Any],
        replyToMessageId: String?
    ) async -> (ok: Bool, messageId: String?, chatId: String?) {
        if isWebhookMode {
            let ok = await sendViaWebhook(card: card)
            return (ok, nil, nil)
        }
        return await sendViaLarkCLI(card: card, replyToMessageId: replyToMessageId)
    }

    private func sendViaWebhook(card: [String: Any]) async -> Bool {
        guard let url = URL(string: config.webhookURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return false
        }
        let payload: [String: Any] = [
            "msg_type": "interactive",
            "card": card
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: payload) else {
            return false
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = bodyData

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let httpOk = ((resp as? HTTPURLResponse)?.statusCode ?? 0) == 200
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let code = obj["code"] as? Int {
                return httpOk && code == 0
            }
            return httpOk
        } catch {
            NSLog("[NotchAgent][Feishu] Webhook error: \(error.localizedDescription)")
            return false
        }
    }

    private func sendViaLarkCLI(
        card: [String: Any],
        replyToMessageId: String?
    ) async -> (ok: Bool, messageId: String?, chatId: String?) {
        guard let bin = larkCLIBinaryPath,
              let cardData = try? JSONSerialization.data(withJSONObject: card) else {
            return (false, nil, nil)
        }

        var args: [String]
        if let replyToMessageId, !replyToMessageId.isEmpty {
            args = [
                "im", "+messages-reply",
                "--as", "bot",
                "--message-id", replyToMessageId,
                "--msg-type", "interactive",
                "--content", "-"
            ]
        } else {
            args = ["im", "+messages-send", "--as", "bot"]
            if !config.chatId.isEmpty {
                args.append(contentsOf: ["--chat-id", config.chatId])
            } else {
                args.append(contentsOf: ["--user-id", config.userOpenId])
            }
            args.append(contentsOf: ["--msg-type", "interactive", "--content", "-"])
        }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: bin)
                proc.arguments = args

                var env = ProcessInfo.processInfo.environment
                env["LARK_CLI_NO_PROXY"] = "1"
                proc.environment = env

                let inPipe = Pipe()
                let outPipe = Pipe()
                proc.standardInput = inPipe
                proc.standardOutput = outPipe
                proc.standardError = FileHandle.nullDevice

                do {
                    try proc.run()
                    inPipe.fileHandleForWriting.write(cardData)
                    try? inPipe.fileHandleForWriting.close()

                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()

                    if proc.terminationStatus == 0,
                       let obj = try? JSONSerialization.jsonObject(with: outData) as? [String: Any],
                       (obj["ok"] as? Bool) == true {
                        let payload = obj["data"] as? [String: Any]
                        let msgId = payload?["message_id"] as? String
                        let cid = payload?["chat_id"] as? String
                        continuation.resume(returning: (true, msgId, cid))
                        return
                    }
                    let errStr = String(data: outData, encoding: .utf8) ?? ""
                    NSLog("[NotchAgent][Feishu] lark-cli failed (\(proc.terminationStatus)): \(errStr)")
                    continuation.resume(returning: (false, nil, nil))
                } catch {
                    NSLog("[NotchAgent][Feishu] Failed to launch lark-cli: \(error.localizedDescription)")
                    continuation.resume(returning: (false, nil, nil))
                }
            }
        }
    }
}
