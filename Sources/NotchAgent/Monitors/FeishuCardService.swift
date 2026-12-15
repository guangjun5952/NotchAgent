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
        notifyOnProgress: Bool = false,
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
        self.notifyOnProgress = try c.decodeIfPresent(Bool.self, forKey: .notifyOnProgress) ?? false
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
            title: "🟢 搞定｜\(session.brand.compactLabel)·\(Self.compactProjectTitle(session.project, maxChars: 14))",
            color: FeishuBrandTheme.forBrand(session.brand).headerTemplate,
            markdown: "**\(session.brand.compactLabel)** · \(session.elapsedFormatted)\n\n\(Self.escapeCardMarkdown(Self.distillCardBody(session.replySummary ?? session.step).concise))"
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
            title: "⏳ \(max(12, min(95, Int(session.progress.rounded()))))%｜\(session.brand.compactLabel)·\(Self.compactProjectTitle(session.project, maxChars: 14))",
            color: "blue",
            markdown: "**\(session.brand.compactLabel)** · 进行中\n\n\(Self.escapeCardMarkdown(Self.distillCardBody(progressText, maxChars: 140).concise))"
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
        let isChoice = session.waitingKind == .choice
        let isPermission = session.waitingKind == .permission
        let actionBadge = isChoice ? "🟡 选方案" : (isPermission ? "🔴 放行？" : "🟠 待确认")
        let fallback1 = buildFallbackCardV1(
            title: "\(actionBadge)｜\(session.brand.compactLabel)·\(Self.compactProjectTitle(session.project, maxChars: 14))",
            color: isChoice ? "orange" : "red",
            markdown: "**\(session.brand.compactLabel)**\n\n\(Self.escapeCardMarkdown(Self.distillCardBody(reason, maxChars: 160).concise))"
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

    // MARK: - Card 2.0 Builders (Minimal High-Signal Cards + Crisp Lock-Screen Summaries)

    private func buildCompletedCardV2(
        session: AgentSession,
        runningCount: Int,
        brandIconKey: String?,
        animatedBannerKey: String?,
        resultImages: [(name: String, key: String)],
        videoAttachments: [PreparedVideoAttachment]
    ) -> [String: Any] {
        let theme = FeishuBrandTheme.forBrand(session.brand)
        let brandLabel = session.brand.compactLabel
        let cardTitle = Self.compactProjectTitle(session.project, maxChars: 18)
        let summaryProj = Self.compactProjectTitle(session.project, maxChars: 10)

        let rawReply: String
        if let r = session.replySummary?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty {
            rawReply = r
        } else if !session.step.isEmpty && session.step != "本轮任务已完成" {
            rawReply = session.step
        } else {
            rawReply = "本轮任务已完成。"
        }

        let distilled = Self.distillCardBody(rawReply, maxChars: 160, maxBullets: 3)
        let changedFiles = Self.parseChangedFiles(session.filesSummary)
        let previewText = Self.extractNotificationPreview(rawReply, maxChars: 28)

        var subtitleParts: [String] = [brandLabel, session.elapsedFormatted]
        if !changedFiles.isEmpty {
            subtitleParts.append("改 \(changedFiles.count) 文件")
        }
        if runningCount > 0 {
            subtitleParts.append("另有 \(runningCount) 运行中")
        }

        var bodyElements: [[String: Any]] = []

        // Live Animated NotchAgent Hardware Cartridge HUD banner (enabled by default)
        if let animatedBannerKey {
            bodyElements.append([
                "tag": "img",
                "img_key": animatedBannerKey,
                "scale_type": "fit_horizontal",
                "corner_radius": "10px",
                "preview": false,
                "alt": ["tag": "plain_text", "content": "\(brandLabel) HUD"]
            ])
        }

        // 1. Distilled core conclusion & key takeaways
        bodyElements.append([
            "tag": "markdown",
            "content": Self.escapeCardMarkdown(distilled.concise)
        ])

        // 2. Output images & video previews (only rendered when artifacts exist)
        if !resultImages.isEmpty {
            let namesLabel = resultImages.map { Self.escapeCardMarkdown($0.name) }.joined(separator: " · ")
            bodyElements.append([
                "tag": "markdown",
                "text_size": "notation",
                "content": "<font color='grey'>🖼️ \(namesLabel)</font>"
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
                "content": "<font color='\(theme.accentFontColor)'>🎬 \(Self.escapeCardMarkdown(vid.fileName))</font> <font color='grey'>（视频紧随下方）</font>"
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

        // 3. Compact one-line changed files note
        if !changedFiles.isEmpty {
            let shown = changedFiles.prefix(3).map { Self.escapeCardMarkdown($0) }.joined(separator: ", ")
            let suffix = changedFiles.count > 3 ? " 等 \(changedFiles.count) 个" : ""
            bodyElements.append([
                "tag": "markdown",
                "text_size": "notation",
                "content": "<font color='grey'>📄 改动：\(shown)\(suffix)</font>"
            ])
        }

        // 4. Collapsible full output (only when reply was actually trimmed)
        if distilled.wasTruncated {
            var fullParts: [String] = [Self.escapeCardMarkdown(rawReply)]
            if let cwd = session.workingDirectory, !cwd.isEmpty {
                fullParts.append("<font color='grey'>目录：\(Self.escapeCardMarkdown(cwd))</font>")
            }
            bodyElements.append([
                "tag": "collapsible_panel",
                "expanded": false,
                "background_color": "grey-50",
                "padding": "6px 10px 6px 10px",
                "header": [
                    "title": [
                        "tag": "plain_text",
                        "content": "展开全文（共 \(distilled.totalChars) 字）"
                    ],
                    "icon": [
                        "tag": "standard_icon",
                        "token": "down-small-ccm_outlined",
                        "color": "grey"
                    ],
                    "icon_position": "right",
                    "icon_expanded_angle": 180
                ],
                "elements": [
                    [
                        "tag": "markdown",
                        "text_size": "notation",
                        "content": fullParts.joined(separator: "\n\n")
                    ]
                ]
            ])
        }

        // 5. Subtle one-line reply hint (replaces bulky inline form)
        if config.bidirectionalReply && !isWebhookMode {
            bodyElements.append([
                "tag": "markdown",
                "text_size": "notation",
                "content": "<font color='grey'>↩ 回复此消息可继续指挥 \(Self.escapeCardMarkdown(brandLabel))</font>"
            ])
        }

        let headerIcon: [String: Any] = if let brandIconKey {
            ["tag": "custom_icon", "img_key": brandIconKey]
        } else {
            ["tag": "standard_icon", "token": "ai-common_colorful"]
        }

        let summaryLine = Self.formatSummaryLine(
            badge: "🟢 搞定",
            brand: brandLabel,
            project: summaryProj,
            detail: previewText
        )

        return [
            "schema": "2.0",
            "config": [
                "update_multi": true,
                "width_mode": "default",
                "summary": [
                    "content": summaryLine
                ]
            ],
            "header": [
                "title": [
                    "tag": "plain_text",
                    "content": cardTitle
                ],
                "subtitle": [
                    "tag": "plain_text",
                    "content": subtitleParts.joined(separator: " · ")
                ],
                "template": theme.headerTemplate,
                "icon": headerIcon,
                "text_tag_list": [
                    [
                        "tag": "text_tag",
                        "text": ["tag": "plain_text", "content": "已完成"],
                        "color": theme.primaryTagColor
                    ]
                ]
            ],
            "body": [
                "direction": "vertical",
                "padding": "10px 12px 12px 12px",
                "vertical_spacing": "8px",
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
        let brandLabel = session.brand.compactLabel
        let cardTitle = Self.compactProjectTitle(session.project, maxChars: 18)
        let summaryProj = Self.compactProjectTitle(session.project, maxChars: 10)
        let pct = max(12, min(95, Int(session.progress.rounded())))

        let cleanText = progressText.trimmingCharacters(in: .whitespacesAndNewlines)
        let distilled = Self.distillCardBody(cleanText, maxChars: 140, maxBullets: 3)
        let previewText = Self.extractNotificationPreview(cleanText, maxChars: 26)

        var bodyElements: [[String: Any]] = []
        if let animatedBannerKey {
            bodyElements.append([
                "tag": "img",
                "img_key": animatedBannerKey,
                "scale_type": "fit_horizontal",
                "corner_radius": "10px",
                "preview": false,
                "alt": ["tag": "plain_text", "content": "\(brandLabel) HUD"]
            ])
        }

        bodyElements.append([
            "tag": "markdown",
            "content": Self.escapeCardMarkdown(distilled.concise)
        ])

        if distilled.wasTruncated {
            bodyElements.append([
                "tag": "collapsible_panel",
                "expanded": false,
                "background_color": "grey-50",
                "padding": "6px 10px 6px 10px",
                "header": [
                    "title": ["tag": "plain_text", "content": "展开详细进展（共 \(distilled.totalChars) 字）"],
                    "icon": ["tag": "standard_icon", "token": "down-small-ccm_outlined", "color": "grey"],
                    "icon_position": "right",
                    "icon_expanded_angle": 180
                ],
                "elements": [
                    [
                        "tag": "markdown",
                        "text_size": "notation",
                        "content": Self.escapeCardMarkdown(cleanText)
                    ]
                ]
            ])
        }

        let headerIcon: [String: Any] = if let brandIconKey {
            ["tag": "custom_icon", "img_key": brandIconKey]
        } else {
            ["tag": "standard_icon", "token": "ai-common_colorful"]
        }

        let summaryLine = Self.formatSummaryLine(
            badge: "⏳ \(pct)%",
            brand: brandLabel,
            project: summaryProj,
            detail: previewText
        )

        return [
            "schema": "2.0",
            "config": [
                "update_multi": true,
                "width_mode": "default",
                "summary": [
                    "content": summaryLine
                ]
            ],
            "header": [
                "title": ["tag": "plain_text", "content": cardTitle],
                "subtitle": ["tag": "plain_text", "content": "\(brandLabel) · 进行中 \(pct)% · \(session.elapsedFormatted)"],
                "template": "blue",
                "icon": headerIcon,
                "text_tag_list": [
                    [
                        "tag": "text_tag",
                        "text": ["tag": "plain_text", "content": "进行中"],
                        "color": "blue"
                    ]
                ]
            ],
            "body": [
                "direction": "vertical",
                "padding": "10px 12px 12px 12px",
                "vertical_spacing": "8px",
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
            subtitleEdition: "CHOICE"
        ) : FeishuBrandTheme.alertTheme

        let brandLabel = session.brand.compactLabel
        let cardTitle = Self.compactProjectTitle(session.project, maxChars: 18)
        let summaryProj = Self.compactProjectTitle(session.project, maxChars: 10)
        let cleanReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)

        var bodyElements: [[String: Any]] = []

        if let animatedBannerKey {
            bodyElements.append([
                "tag": "img",
                "img_key": animatedBannerKey,
                "scale_type": "fit_horizontal",
                "corner_radius": "10px",
                "preview": false,
                "alt": ["tag": "plain_text", "content": "\(brandLabel) HUD"]
            ])
        }

        let summaryDetailSource: String
        if isChoice, let choice = session.choiceQuestion {
            summaryDetailSource = choice.title.isEmpty ? cleanReason : choice.title
            let cleanQuestion = Self.distillCardBody(choice.title.isEmpty ? cleanReason : choice.title, maxChars: 120, maxBullets: 2).concise
            let showButtons = config.bidirectionalReply && !isWebhookMode && isCardCallbackSubscribed

            if showButtons {
                bodyElements.append([
                    "tag": "markdown",
                    "content": Self.escapeCardMarkdown(cleanQuestion)
                ])
                for (idx, opt) in choice.options.enumerated() {
                    let shortLabel = opt.count > 28 ? String(opt.prefix(28)) + "…" : opt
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
            } else {
                let optionLines = choice.options.enumerated().map { idx, opt in
                    "\(idx + 1). **\(Self.escapeCardMarkdown(opt))**"
                }.joined(separator: "\n")
                bodyElements.append([
                    "tag": "markdown",
                    "content": "\(Self.escapeCardMarkdown(cleanQuestion))\n\n\(optionLines)"
                ])
            }

            if config.bidirectionalReply && !isWebhookMode {
                bodyElements.append([
                    "tag": "markdown",
                    "text_size": "notation",
                    "content": "<font color='grey'>↩ \(showButtons ? "点按钮或" : "")回复序号 / 想法即可继续</font>"
                ])
            }
        } else {
            let fallbackReason = cleanReason.isEmpty ? "等待你的确认或输入" : cleanReason
            summaryDetailSource = (session.permissionDetail?.isEmpty == false) ? session.permissionDetail! : fallbackReason
            let conciseReason = Self.distillCardBody(fallbackReason, maxChars: 140, maxBullets: 2).concise

            let detailBlock: String
            if let permDetail = session.permissionDetail?.trimmingCharacters(in: .whitespacesAndNewlines), !permDetail.isEmpty {
                let clipped = permDetail.count > 220 ? String(permDetail.prefix(220)) + "…" : permDetail
                detailBlock = "\(Self.escapeCardMarkdown(conciseReason))\n```\n\(Self.escapeCardMarkdown(clipped))\n```"
            } else {
                detailBlock = Self.escapeCardMarkdown(conciseReason)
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
                        "horizontal_spacing": "8px",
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
                                        "text": ["tag": "plain_text", "content": "✓ 允许"],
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
                                        "text": ["tag": "plain_text", "content": "✕ 拒绝"],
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
                    "tag": "markdown",
                    "text_size": "notation",
                    "content": "<font color='grey'>↩ \(isCardCallbackSubscribed ? "点按钮或" : "")回复 y 放行 / n 拦截</font>"
                ])
            }
        }

        let headerIcon: [String: Any] = if let brandIconKey {
            ["tag": "custom_icon", "img_key": brandIconKey]
        } else {
            ["tag": "standard_icon", "token": "ai-common_colorful"]
        }

        let headerSub = isChoice
            ? "\(brandLabel) · 等你拍板"
            : (isPermission ? "\(brandLabel) · 等你放行" : "\(brandLabel) · 等你确认")
        let firstTag = isChoice ? "待选择" : (isPermission ? "待审批" : "待确认")
        let summaryBadge = isChoice ? "🟡 选方案" : (isPermission ? "🔴 放行？" : "🟠 待确认")
        let summaryDetail = Self.extractNotificationPreview(summaryDetailSource, maxChars: 26)
        let summaryLine = Self.formatSummaryLine(
            badge: summaryBadge,
            brand: brandLabel,
            project: summaryProj,
            detail: summaryDetail
        )

        return [
            "schema": "2.0",
            "config": [
                "update_multi": true,
                "width_mode": "default",
                "summary": [
                    "content": summaryLine
                ]
            ],
            "header": [
                "title": [
                    "tag": "plain_text",
                    "content": cardTitle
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
                    ]
                ]
            ],
            "body": [
                "direction": "vertical",
                "padding": "10px 12px 12px 12px",
                "vertical_spacing": "8px",
                "elements": bodyElements
            ]
        ]
    }

    // MARK: - Concise Summary & Body Distillation Helpers

    private static func formatSummaryLine(badge: String, brand: String, project: String, detail: String) -> String {
        let head = "\(badge)｜\(brand)·\(project)"
        let cleanDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanDetail.isEmpty, cleanDetail != project else {
            return head
        }
        return "\(head)：\(cleanDetail)"
    }

    static func compactProjectTitle(_ raw: String, maxChars: Int = 14) -> String {
        var s = raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let trailingTrim = CharacterSet(charactersIn: "….,。！？!?:：;；\"'“”‘’ ")
        s = s.trimmingCharacters(in: trailingTrim)

        let fillerPrefixes = [
            "你还记得我让你帮我做的",
            "你还记得之前让我做的",
            "帮我检查一下我的",
            "给我检查一下我的",
            "帮我检查一下",
            "给我检查一下",
            "你能帮我看看",
            "请你帮我看看",
            "可以帮我看看",
            "帮我看看",
            "帮我写一个",
            "帮我做一个",
            "帮我改一下",
            "帮我优化一下",
            "我想让你帮我",
            "请问一下",
            "请帮我",
            "帮我",
            "给我",
            "我想问一下",
            "我发现现在",
            "我发现",
            "请问",
            "我的",
            "我"
        ]
        // Only strip conversational filler for longer free-form prompts (keep short repo/folder names intact)
        if s.count > 10 {
            for prefix in fillerPrefixes {
                if s.hasPrefix(prefix) {
                    let rest = String(s.dropFirst(prefix.count))
                        .trimmingCharacters(in: CharacterSet(charactersIn: " ，,：:的"))
                    if rest.count >= 4 {
                        s = rest
                        break
                    }
                }
            }
        }

        // Collapse multiple spaces
        while s.contains("  ") {
            s = s.replacingOccurrences(of: "  ", with: " ")
        }

        if s.isEmpty { return "任务" }
        if s.count <= maxChars { return s }
        return String(s.prefix(maxChars)).trimmingCharacters(in: trailingTrim) + "…"
    }

    static func stripMarkdownForPlainText(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n")

        // Remove fenced code blocks completely for previews
        text = replacingRegex(in: text, pattern: "```[\\s\\S]*?```", with: " ")
        // Replace markdown links [label](url) with just label
        text = replacingRegex(in: text, pattern: "\\[([^\\]]+)\\]\\([^\\)]+\\)", with: "$1")
        // Remove HTML/Feishu font tags
        text = replacingRegex(in: text, pattern: "</?[^>]+>", with: "")
        // Remove inline code backticks, bold/italic/strike markers
        for token in ["**", "__", "~~", "`"] {
            text = text.replacingOccurrences(of: token, with: "")
        }
        // Strip leading heading/quote/list prefixes per line
        let lines = text.components(separatedBy: "\n").map { line -> String in
            var l = line.trimmingCharacters(in: .whitespaces)
            l = replacingRegex(in: l, pattern: "^#{1,6}\\s*", with: "")
            l = replacingRegex(in: l, pattern: "^>+\\s*", with: "")
            l = replacingRegex(in: l, pattern: "^[-*•]\\s+", with: "")
            l = replacingRegex(in: l, pattern: "^\\d+[.、)]\\s+", with: "")
            return l.trimmingCharacters(in: .whitespaces)
        }
        return lines.joined(separator: "\n")
    }

    static func extractNotificationPreview(_ raw: String, maxChars: Int = 26) -> String {
        let plain = stripMarkdownForPlainText(raw)
        let lines = plain
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                guard !line.isEmpty else { return false }
                if line.allSatisfy({ "-=_*~·— ".contains($0) }) { return false }
                if line.hasPrefix("http://") || line.hasPrefix("https://") || line.hasPrefix("/") { return false }
                return true
            }

        guard var lead = lines.first else { return "" }

        // Remove common chatty lead-in phrases so the conclusion surfaces immediately
        let chattyLeadIns = [
            "好的，", "好的！", "好，", "没问题，", "没问题！", "当然，", "当然可以，",
            "我已经帮你", "已经帮你", "已为你", "帮你", "刚看了一下，", "刚翻了一遍，"
        ]
        for phrase in chattyLeadIns where lead.hasPrefix(phrase) {
            let trimmed = String(lead.dropFirst(phrase.count)).trimmingCharacters(in: .whitespaces)
            if trimmed.count >= 4 {
                lead = trimmed
                break
            }
        }

        // Prefer stopping at the first sentence boundary if it already carries enough info
        let sentenceStops: Set<Character> = ["。", "！", "？", "!", "?"]
        if let stopIdx = lead.firstIndex(where: { sentenceStops.contains($0) }) {
            let firstSentence = String(lead[...stopIdx])
            if firstSentence.count >= 8 && firstSentence.count <= maxChars + 4 {
                lead = firstSentence
            }
        }

        while lead.contains("  ") {
            lead = lead.replacingOccurrences(of: "  ", with: " ")
        }
        if lead.count <= maxChars {
            return lead
        }
        let clipped = String(lead.prefix(maxChars))
            .trimmingCharacters(in: CharacterSet(charactersIn: " ，,、：:;；-"))
        return clipped + "…"
    }

    static func distillCardBody(
        _ raw: String,
        maxChars: Int = 160,
        maxBullets: Int = 3
    ) -> (concise: String, wasTruncated: Bool, totalChars: Int) {
        let trimmedRaw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let totalChars = trimmedRaw.count
        guard !trimmedRaw.isEmpty else {
            return ("任务已完成。", false, 0)
        }

        // Lightly clean markdown: remove code fences, simplify file:// links to basename, drop horizontal rules
        var cleaned = trimmedRaw.replacingOccurrences(of: "\r\n", with: "\n")
        let hadCodeFence = cleaned.contains("```")
        cleaned = replacingRegex(in: cleaned, pattern: "```[\\s\\S]*?```", with: "")
        cleaned = replacingRegex(in: cleaned, pattern: "\\[([^\\]]+)\\]\\([^\\)]+\\)", with: "$1")
        cleaned = replacingRegex(in: cleaned, pattern: "(?m)^\\s*[-*_]{3,}\\s*$", with: "")

        let rawLines = cleaned
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var leadParagraph = ""
        var bullets: [String] = []

        for line in rawLines {
            // Skip pure heading lines if they are generic labels like "总结" or "修改如下"
            if line.hasPrefix("#") {
                let headingBody = replacingRegex(in: line, pattern: "^#{1,6}\\s*", with: "")
                    .trimmingCharacters(in: .whitespaces)
                if leadParagraph.isEmpty && headingBody.count >= 6 {
                    leadParagraph = "**\(headingBody)**"
                }
                continue
            }

            let isBullet = line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ")
                || (line.range(of: "^\\d+[.、)]\\s+", options: .regularExpression) != nil)

            if isBullet {
                let body = replacingRegex(in: line, pattern: "^([-*•]|\\d+[.、)])\\s+", with: "")
                    .trimmingCharacters(in: .whitespaces)
                guard !body.isEmpty else { continue }
                if bullets.count < maxBullets {
                    let shortItem = body.count > 44 ? String(body.prefix(44)) + "…" : body
                    bullets.append("• \(shortItem)")
                }
            } else if leadParagraph.isEmpty {
                var first = line
                if first.count > 88 {
                    if let stopIdx = first.prefix(88).lastIndex(where: { "。！？!?.；;".contains($0) }),
                       first.distance(from: first.startIndex, to: stopIdx) >= 24 {
                        first = String(first[...stopIdx])
                    } else {
                        first = String(first.prefix(86)) + "…"
                    }
                }
                leadParagraph = first
            } else if bullets.count < maxBullets && leadParagraph.count < 90 {
                // Secondary short prose lines become compact bullets
                let shortItem = line.count > 44 ? String(line.prefix(44)) + "…" : line
                bullets.append("• \(shortItem)")
            }
        }

        var parts: [String] = []
        if !leadParagraph.isEmpty {
            parts.append(leadParagraph)
        }
        if !bullets.isEmpty {
            parts.append(bullets.joined(separator: "\n"))
        }

        var concise = parts.joined(separator: "\n")
        if concise.isEmpty {
            concise = String(trimmedRaw.prefix(maxChars))
        }
        if concise.count > maxChars {
            concise = String(concise.prefix(maxChars)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }

        let wasTruncated = hadCodeFence || totalChars > maxChars + 25 || rawLines.count > (bullets.count + 2)
        return (concise, wasTruncated, totalChars)
    }

    private static func parseChangedFiles(_ filesSummary: String?) -> [String] {
        guard var raw = filesSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return []
        }
        for prefix in ["改动文件：", "改动文件:", "修改文件：", "修改文件:", "改动：", "改动:"] {
            if raw.hasPrefix(prefix) {
                raw = String(raw.dropFirst(prefix.count))
                break
            }
        }
        return raw
            .components(separatedBy: CharacterSet(charactersIn: ",，、\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func replacingRegex(in text: String, pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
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
