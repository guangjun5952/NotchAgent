import SwiftUI
import AppKit
import Combine

@MainActor
final class AgentMonitorStore: ObservableObject {
    @Published var sessions: [AgentSession] = []
    @Published var phase: IslandPhase = .sleep
    @Published var expandedScreenID: UInt32? = nil
    @Published var isPinned: Bool = false
    @Published var activeToast: NotchToast? = nil
    @Published var demoModeEnabled: Bool = false
    @Published var soundEnabled: Bool = true
    @Published var hideInFullscreen: Bool = true
    @Published var hooksInstalled: Bool = false

    let pushWard = PushWardSyncService()
    let feishu = FeishuCardService()
    private(set) var feishuBridge: FeishuReplyBridge?

    private var hookSessions: [String: AgentSession] = [:]
    private var processSessions: [String: AgentSession] = [:]
    private var codexRolloutSessions: [String: AgentSession] = [:]
    private var agyActiveSessions: [String: AgentSession] = [:]
    private var unreadCompletedSessions: [String: AgentSession] = [:]
    private var agyTranscriptSnapshots: [AgyTranscriptSnapshot] = []
    private var demoSessions: [AgentSession] = []

    private var eventServer: LocalEventServer?
    private let processScanner = ProcessScanner()
    private let agyWatcher = AgyTranscriptWatcher()
    private let codexWatcher = CodexSessionWatcher()

    private var pollTimer: Timer?
    private var uiTickTimer: Timer?
    private var toastDismissTask: Task<Void, Never>?
    private var hoveredScreenID: UInt32? = nil
    private var hoverIntentTask: Task<Void, Never>?
    private var hoverLeaveTask: Task<Void, Never>?

    var isHovering: Bool { hoveredScreenID != nil }

    var unreadCompletedCount: Int {
        displayedSessions.filter { $0.status == .completed && $0.isUnreadCompleted }.count
    }

    var hasActiveWork: Bool {
        displayedSessions.contains {
            $0.status == .running || $0.status == .waiting || ($0.status == .completed && $0.isUnreadCompleted)
        }
    }

    func phase(for screenID: UInt32) -> IslandPhase {
        switch phase {
        case .toast:
            return .toast
        case .expanded:
            if expandedScreenID == nil || expandedScreenID == screenID {
                return .expanded
            }
            return hasActiveWork ? .idle : .sleep
        case .idle:
            return hasActiveWork ? .idle : .sleep
        case .sleep:
            return .sleep
        }
    }

    init() {
        checkHooksStatus()
        startServices()
        let bridge = FeishuReplyBridge(store: self, feishu: feishu)
        self.feishuBridge = bridge
        bridge.start()
    }

    /// Called by FeishuReplyBridge when a remote follow-up turn finishes.
    func completeRemoteSession(
        runSessionKey: String,
        completedSession: AgentSession,
        replyToFeishuMessageId: String
    ) {
        hookSessions.removeValue(forKey: runSessionKey)
        unreadCompletedSessions[completedSession.id] = completedSession
        rebuildSessionList()
        pushWard.notifyTaskCompleted(completedSession)
        feishu.notifyTaskCompleted(
            completedSession,
            runningCount: runningCount,
            replyToMessageId: replyToFeishuMessageId,
            bypassDedup: true
        )
        showToast(NotchToast(
            sessionId: completedSession.id,
            brand: completedSession.brand,
            kicker: "\(completedSession.brand.displayName) · 飞书远程完成",
            title: "\(completedSession.project) 远程指令已完成",
            subtitle: completedSession.step,
            isAlert: false,
            terminalApp: completedSession.terminalApp,
            projectName: completedSession.project,
            workingDirectory: completedSession.workingDirectory,
            duration: 5.0
        ))
    }

    var displayedSessions: [AgentSession] {
        demoModeEnabled ? demoSessions : sessions
    }

    var pageCount: Int {
        max(1, Int(ceil(Double(displayedSessions.count) / 4.0)))
    }

    var runningCount: Int {
        displayedSessions.filter { $0.status == .running }.count
    }

    var waitingCount: Int {
        displayedSessions.filter { $0.status == .waiting }.count
    }

    var averageProgress: Int {
        let list = displayedSessions
        guard !list.isEmpty else { return 0 }
        let sum = list.reduce(0.0) { $0 + $1.progress }
        return Int((sum / Double(list.count)).rounded())
    }

    // MARK: - Lifecycle

    func startServices() {
        let server = LocalEventServer(
            onEvent: { [weak self] event in
                Task { @MainActor in
                    self?.ingestHookEvent(event)
                }
            },
            onApprovalWait: { [weak self] approvalId, event in
                Task { @MainActor in
                    self?.ingestApprovalWaitRequest(approvalId: approvalId, event: event)
                }
            }
        )
        server.start()
        self.eventServer = server

        // Initial poll immediately
        runPollingCycle()

        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.runPollingCycle()
            }
        }

        // 1-second timer to gently advance active progress & elapsed time
        uiTickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickLiveSessions()
            }
        }
    }

    private func runPollingCycle() {
        processScanner.scan { [weak self] scanned in
            Task { @MainActor in
                self?.mergeScannedProcesses(scanned)
            }
        }
        agyWatcher.poll { [weak self] snaps in
            Task { @MainActor in
                self?.mergeAgySnapshots(snaps)
            }
        }
        codexWatcher.poll { [weak self] snaps in
            Task { @MainActor in
                self?.mergeCodexSnapshots(snaps)
            }
        }
    }

    /// Resolves a blocking local PermissionRequest / Choice hook from Feishu remote action.
    func resolvePendingApproval(
        approvalId: String,
        behavior: String,
        message: String? = nil,
        selectedChoice: String? = nil,
        completion: (@Sendable (Bool) -> Void)? = nil
    ) {
        for (k, var s) in hookSessions where s.approvalId == approvalId {
            s.approvalId = nil
            s.waitingKind = nil
            s.choiceQuestion = nil
            s.status = (behavior == "allow") ? .running : .paused
            s.step = (behavior == "allow") ? "飞书已远程放行，继续执行..." : "已在飞书远程拒绝"
            hookSessions[k] = s
        }
        rebuildSessionList()
        eventServer?.resolveApproval(
            id: approvalId,
            behavior: behavior,
            message: message,
            selectedChoice: selectedChoice,
            completion: completion
        )
    }

    func ingestApprovalWaitRequest(approvalId: String, event: IncomingHookEvent) {
        let brand = parseBrand(event.agent)
        let sessionKey = event.sessionId ?? "\(brand.rawValue)-\(event.cwd ?? "default")"
        let project = event.project ?? event.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? brand.displayName
        let terminal = event.terminal ?? "Terminal"

        var existing = hookSessions[sessionKey] ?? AgentSession(
            id: "hook-\(sessionKey)",
            brand: brand,
            project: project,
            step: "等待远程审批",
            progress: 52,
            startedAt: Date(),
            lastUpdatedAt: Date(),
            status: .waiting,
            terminalApp: terminal,
            tty: nil,
            conversationId: event.sessionId,
            workingDirectory: event.cwd,
            pid: event.pid,
            source: "hook",
            rawSessionId: event.sessionId
        )

        let msg = event.message ?? event.step ?? "需要你的远程权限审批"
        existing.lastUpdatedAt = Date()
        existing.status = .waiting
        existing.isUnreadCompleted = false
        existing.step = msg
        existing.approvalId = approvalId
        existing.permissionDetail = event.toolInputSummary

        if let qTitle = event.choiceQuestion, let opts = event.choiceOptions, !opts.isEmpty {
            existing.waitingKind = .choice
            existing.choiceQuestion = AgentChoiceQuestion(title: qTitle, options: opts)
        } else {
            existing.waitingKind = .permission
            existing.choiceQuestion = nil
        }

        hookSessions[sessionKey] = existing
        rebuildSessionList()
        pushWard.notifyTaskWaiting(existing, reason: msg)
        feishu.notifyTaskWaiting(existing, reason: msg, runningCount: runningCount)
        showToast(NotchToast(
            sessionId: existing.id,
            brand: brand,
            kicker: "\(brand.displayName) · \(existing.waitingKind == .choice ? "CHOICE NEEDED" : "PERMISSION")",
            title: "\(project) \(existing.waitingKind == .choice ? "等你做选择" : "请求权限审批")",
            subtitle: msg,
            isAlert: true,
            terminalApp: existing.terminalApp,
            tty: existing.tty,
            projectName: existing.project,
            workingDirectory: existing.workingDirectory,
            duration: 6.5
        ))
    }

    // MARK: - Hook Ingestion (Claude Code, Codex CLI, Custom Scripts)

    func ingestHookEvent(_ event: IncomingHookEvent) {
        let brand = parseBrand(event.agent)
        let sessionKey = event.sessionId ?? "\(brand.rawValue)-\(event.cwd ?? "default")"
        let eventName = (event.event ?? "progress").lowercased()
        let project = event.project ?? event.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? brand.displayName
        let terminal = event.terminal ?? "Terminal"

        var existing = hookSessions[sessionKey] ?? AgentSession(
            id: "hook-\(sessionKey)",
            brand: brand,
            project: project,
            step: "已连接会话",
            progress: 12,
            startedAt: Date(),
            lastUpdatedAt: Date(),
            status: .running,
            terminalApp: terminal,
            tty: nil,
            conversationId: event.sessionId,
            workingDirectory: event.cwd,
            pid: event.pid,
            source: "hook",
            rawSessionId: event.sessionId
        )

        existing.lastUpdatedAt = Date()
        if let sid = event.sessionId, !sid.isEmpty {
            existing.rawSessionId = sid
            existing.conversationId = sid
        }
        if !project.isEmpty { existing.project = project }
        if let cwd = event.cwd { existing.workingDirectory = cwd }
        if let term = event.terminal, !term.isEmpty { existing.terminalApp = term }

        switch eventName {
        case "sessionstart":
            existing.status = .idle
            existing.step = "会话就绪，等待指令"
            existing.progress = 8

        case "userpromptsubmit":
            existing.status = .running
            existing.isUnreadCompleted = false
            existing.startedAt = Date()
            existing.step = event.step ?? "理解需求与制定方案..."
            existing.progress = 18
            unreadCompletedSessions.removeValue(forKey: existing.id)

        case "pretooluse":
            if let sid = event.sessionId { eventServer?.cancelPendingApprovals(forSessionKey: sid) }
            existing.status = .running
            existing.isUnreadCompleted = false
            existing.waitingKind = nil
            existing.choiceQuestion = nil
            existing.approvalId = nil
            let tool = event.toolName ?? event.step ?? "执行操作"
            existing.step = "正在调用 \(tool)..."
            existing.progress = min(92, max(existing.progress + 7, 25))
            unreadCompletedSessions.removeValue(forKey: existing.id)

        case "posttooluse":
            if let sid = event.sessionId { eventServer?.cancelPendingApprovals(forSessionKey: sid) }
            existing.status = .running
            existing.isUnreadCompleted = false
            existing.waitingKind = nil
            existing.choiceQuestion = nil
            existing.approvalId = nil
            let tool = event.toolName ?? event.step ?? "步骤"
            existing.step = "已完成 \(tool)，继续推进..."
            existing.progress = min(95, existing.progress + 6)
            unreadCompletedSessions.removeValue(forKey: existing.id)

        case "progress_update", "commentary":
            existing.status = .running
            existing.isUnreadCompleted = false
            let progText = event.replySummary ?? event.message ?? event.step ?? "阶段进展汇报"
            let firstLine = progText.split(separator: "\n").first.map { String($0.prefix(48)) } ?? "阶段进展汇报"
            existing.step = firstLine
            existing.progress = min(92, max(existing.progress + 8, 36))
            unreadCompletedSessions.removeValue(forKey: existing.id)
            hookSessions[sessionKey] = existing
            rebuildSessionList()
            feishu.notifyProgressUpdate(existing, progressText: progText, runningCount: max(1, runningCount))
            return

        case "notification", "permission", "permissionrequest", "waiting":
            let msg = event.message ?? event.step ?? "需要你的授权确认"
            existing.status = .waiting
            existing.isUnreadCompleted = false
            existing.step = msg
            existing.permissionDetail = event.toolInputSummary
            if let qTitle = event.choiceQuestion, let opts = event.choiceOptions, !opts.isEmpty {
                existing.waitingKind = .choice
                existing.choiceQuestion = AgentChoiceQuestion(title: qTitle, options: opts)
            } else if event.waitingKind == "permission" || eventName == "permissionrequest" {
                existing.waitingKind = .permission
                existing.choiceQuestion = nil
            } else {
                existing.waitingKind = .generic
                existing.choiceQuestion = nil
            }
            hookSessions[sessionKey] = existing
            rebuildSessionList()
            pushWard.notifyTaskWaiting(existing, reason: msg)
            feishu.notifyTaskWaiting(existing, reason: msg, runningCount: runningCount)
            showToast(NotchToast(
                sessionId: existing.id,
                brand: brand,
                kicker: "\(brand.displayName) · ACTION REQUIRED",
                title: "\(project) \(existing.waitingKind == .choice ? "等待选择" : "等待确认")",
                subtitle: msg,
                isAlert: true,
                terminalApp: existing.terminalApp,
                tty: existing.tty,
                projectName: existing.project,
                workingDirectory: existing.workingDirectory,
                duration: 6.5
            ))
            return

        case "stop", "completed", "done":
            existing.status = .completed
            existing.isUnreadCompleted = true
            existing.progress = 100
            let summary = event.message ?? event.step ?? "本轮任务已完成"
            existing.step = summary
            existing.replySummary = event.replySummary
            existing.filesSummary = event.filesSummary
            if let mp = event.mediaPaths, !mp.isEmpty {
                existing.mediaPaths = mp
            }
            hookSessions.removeValue(forKey: sessionKey)

            let recentCodexRolloutDone = brand == .codex && unreadCompletedSessions.values.contains { s in
                s.brand == .codex &&
                s.id.hasPrefix("done-codex-") &&
                Date().timeIntervalSince(s.lastUpdatedAt) < 15 &&
                ((existing.rawSessionId != nil && s.rawSessionId == existing.rawSessionId) ||
                 (existing.workingDirectory != nil && s.workingDirectory == existing.workingDirectory) ||
                 s.project == existing.project)
            }
            if recentCodexRolloutDone {
                rebuildSessionList()
                return
            }

            unreadCompletedSessions[existing.id] = existing
            rebuildSessionList()
            pushWard.notifyTaskCompleted(existing)
            feishu.notifyTaskCompleted(existing, runningCount: runningCount)
            showToast(NotchToast(
                sessionId: existing.id,
                brand: brand,
                kicker: "\(brand.displayName) · COMPLETED",
                title: "\(project) 任务已完成",
                subtitle: "\(summary) · 用时 \(existing.elapsedFormatted)",
                isAlert: false,
                terminalApp: existing.terminalApp,
                tty: existing.tty,
                projectName: existing.project,
                workingDirectory: existing.workingDirectory,
                duration: 5.0
            ))
            return

        case "sessionend":
            hookSessions.removeValue(forKey: sessionKey)
            rebuildSessionList()
            return

        default:
            existing.status = .running
            existing.isUnreadCompleted = false
            if let s = event.step { existing.step = s }
            if let p = event.progress { existing.progress = min(100, max(0, p)) }
            unreadCompletedSessions.removeValue(forKey: existing.id)
        }

        hookSessions[sessionKey] = existing
        rebuildSessionList()
    }

    // MARK: - Process & Antigravity Transcript Merge

    private func mergeScannedProcesses(_ scanned: [ScannedProcess]) {
        var next: [String: AgentSession] = [:]
        let now = Date()

        for proc in scanned {
            let key = "proc-\(proc.pid)"
            let prev = processSessions[key]

            // Estimate activity from CPU or existing status
            let isBusy = proc.cpu >= 1.2
            var progress = prev?.progress ?? (isBusy ? 32 : 18)
            if isBusy {
                progress = progress >= 94 ? 42 : min(94, progress + 1.5)
            }

            let step: String
            let matchedSnap: AgyTranscriptSnapshot? = (proc.brand == .agy)
                ? agyTranscriptSnapshots.first(where: { $0.conversationId == proc.conversationId })
                : nil

            if let matchedSnap {
                step = matchedSnap.stepDescription
            } else {
                step = isBusy ? "正在后台执行任务 (CPU \(String(format: "%.1f%%", proc.cpu)))" : "会话运行中 · 待命监测"
            }

            let status: AgentStatus
            if let matchedSnap {
                status = matchedSnap.isActivelyWorking ? .running : .paused
            } else {
                status = isBusy ? .running : .paused
            }

            next[key] = AgentSession(
                id: key,
                brand: proc.brand,
                project: proc.projectName,
                step: step,
                progress: progress,
                startedAt: prev?.startedAt ?? now.addingTimeInterval(-Double(min(proc.elapsedSeconds, 7200))),
                lastUpdatedAt: now,
                status: status,
                terminalApp: proc.terminalApp,
                tty: proc.tty,
                conversationId: proc.conversationId,
                workingDirectory: proc.cwd,
                pid: proc.pid,
                source: "process"
            )
        }

        processSessions = next
        rebuildSessionList()
    }

    private func mergeAgySnapshots(_ snaps: [AgyTranscriptSnapshot]) {
        agyTranscriptSnapshots = snaps
        let homeFolder = FileManager.default.homeDirectoryForCurrentUser.lastPathComponent
        var nextActive: [String: AgentSession] = [:]

        for snap in snaps {
            let activeKey = "agy-\(snap.conversationId)"
            let doneKey = "done-agy-\(snap.conversationId)"
            let matchedProc = processSessions.values.first(where: {
                $0.brand == .agy && $0.conversationId == snap.conversationId
            })
            let procFolder = matchedProc?.project ?? ""
            let projectTitle = (!procFolder.isEmpty && procFolder != homeFolder && procFolder != "Antigravity")
                ? procFolder
                : snap.projectTitle
            let terminal = matchedProc?.terminalApp ?? "Terminal"

            if let choice = snap.choiceQuestion {
                let waitingSession = AgentSession(
                    id: activeKey,
                    brand: .agy,
                    project: projectTitle,
                    step: snap.stepDescription,
                    progress: min(90.0, max(35.0, Double(snap.stepCount) * 8.0)),
                    startedAt: agyActiveSessions[activeKey]?.startedAt ?? matchedProc?.startedAt ?? snap.modifiedAt.addingTimeInterval(-20),
                    lastUpdatedAt: snap.modifiedAt,
                    status: .waiting,
                    terminalApp: terminal,
                    tty: matchedProc?.tty,
                    conversationId: snap.conversationId,
                    workingDirectory: matchedProc?.workingDirectory,
                    pid: matchedProc?.pid,
                    source: "agy-transcript",
                    rawSessionId: snap.conversationId,
                    waitingKind: .choice,
                    choiceQuestion: choice
                )
                nextActive[activeKey] = waitingSession
                if snap.justRequestedChoice {
                    pushWard.notifyTaskWaiting(waitingSession, reason: choice.title)
                    feishu.notifyTaskWaiting(waitingSession, reason: choice.title, runningCount: nextActive.count)
                    showToast(NotchToast(
                        sessionId: activeKey,
                        brand: .agy,
                        kicker: "Antigravity · CHOICE NEEDED",
                        title: "\(projectTitle) 等你做选择",
                        subtitle: choice.title,
                        isAlert: true,
                        terminalApp: terminal,
                        tty: matchedProc?.tty,
                        projectName: projectTitle,
                        workingDirectory: matchedProc?.workingDirectory,
                        duration: 6.5
                    ))
                }
            } else if snap.isActivelyWorking {
                unreadCompletedSessions.removeValue(forKey: doneKey)
                let prev = agyActiveSessions[activeKey]
                let prog = min(92.0, max(20.0, Double(snap.stepCount) * 8.0))
                nextActive[activeKey] = AgentSession(
                    id: activeKey,
                    brand: .agy,
                    project: projectTitle,
                    step: snap.stepDescription,
                    progress: prog,
                    startedAt: prev?.startedAt ?? matchedProc?.startedAt ?? snap.modifiedAt.addingTimeInterval(-15),
                    lastUpdatedAt: snap.modifiedAt,
                    status: .running,
                    terminalApp: terminal,
                    tty: matchedProc?.tty,
                    conversationId: snap.conversationId,
                    workingDirectory: matchedProc?.workingDirectory,
                    pid: matchedProc?.pid,
                    source: "agy-transcript"
                )
            } else if snap.justCompleted {
                let firstLine = snap.replySummary?.split(separator: "\n").first.map(String.init)
                let subtitleStep = (firstLine != nil && !firstLine!.isEmpty)
                    ? String(firstLine!.prefix(64))
                    : snap.stepDescription
                let completedSession = AgentSession(
                    id: doneKey,
                    brand: .agy,
                    project: projectTitle,
                    step: subtitleStep,
                    progress: 100,
                    startedAt: agyActiveSessions[activeKey]?.startedAt ?? matchedProc?.startedAt ?? snap.modifiedAt.addingTimeInterval(-30),
                    lastUpdatedAt: snap.modifiedAt,
                    status: .completed,
                    terminalApp: terminal,
                    tty: matchedProc?.tty,
                    conversationId: snap.conversationId,
                    workingDirectory: matchedProc?.workingDirectory,
                    pid: matchedProc?.pid,
                    source: "unread-done",
                    isUnreadCompleted: true,
                    replySummary: snap.replySummary,
                    rawSessionId: snap.conversationId,
                    mediaPaths: snap.mediaPaths
                )
                unreadCompletedSessions[doneKey] = completedSession
                pushWard.notifyTaskCompleted(completedSession)
                feishu.notifyTaskCompleted(completedSession, runningCount: nextActive.count)

                showToast(NotchToast(
                    sessionId: doneKey,
                    brand: .agy,
                    kicker: "Antigravity · COMPLETED",
                    title: "\(projectTitle) 本轮执行完成",
                    subtitle: "\(subtitleStep) · \(terminal)",
                    isAlert: false,
                    terminalApp: terminal,
                    tty: matchedProc?.tty,
                    projectName: matchedProc?.project,
                    workingDirectory: matchedProc?.workingDirectory,
                    duration: 5.0
                ))
            }
        }
        agyActiveSessions = nextActive
        rebuildSessionList()
    }

    private func mergeCodexSnapshots(_ snaps: [CodexSessionSnapshot]) {
        var next: [String: AgentSession] = [:]
        for snap in snaps {
            let key = "codex-rollout-\(snap.sessionId)"
            let doneKey = "done-codex-\(snap.sessionId)"
            let appName = snap.isDesktopApp ? "Codex Desktop" : "Terminal"

            if let choice = snap.choiceQuestion {
                let waitingSession = AgentSession(
                    id: key,
                    brand: .codex,
                    project: snap.projectTitle,
                    step: snap.stepDescription,
                    progress: snap.progress,
                    startedAt: snap.startedAt,
                    lastUpdatedAt: snap.modifiedAt,
                    status: .waiting,
                    terminalApp: appName,
                    tty: nil,
                    conversationId: snap.sessionId,
                    workingDirectory: snap.cwd,
                    pid: nil,
                    source: "codex-rollout",
                    rawSessionId: snap.codexUUID ?? snap.sessionId,
                    waitingKind: .choice,
                    choiceQuestion: choice
                )
                next[key] = waitingSession
                if snap.justRequestedChoice {
                    pushWard.notifyTaskWaiting(waitingSession, reason: choice.title)
                    feishu.notifyTaskWaiting(waitingSession, reason: choice.title, runningCount: max(1, next.count))
                    showToast(NotchToast(
                        sessionId: key,
                        brand: .codex,
                        kicker: "Codex · CHOICE NEEDED",
                        title: "\(snap.projectTitle) 等你做选择",
                        subtitle: choice.title,
                        isAlert: true,
                        terminalApp: appName,
                        projectName: snap.projectTitle,
                        workingDirectory: snap.cwd,
                        duration: 6.5
                    ))
                }
            } else if snap.isRunning || snap.justReportedProgress {
                unreadCompletedSessions.removeValue(forKey: doneKey)
                let activeSession = AgentSession(
                    id: key,
                    brand: .codex,
                    project: snap.projectTitle,
                    step: snap.stepDescription,
                    progress: snap.progress,
                    startedAt: snap.startedAt,
                    lastUpdatedAt: snap.modifiedAt,
                    status: .running,
                    terminalApp: appName,
                    tty: nil,
                    conversationId: snap.sessionId,
                    workingDirectory: snap.cwd,
                    pid: nil,
                    source: "codex-rollout",
                    rawSessionId: snap.codexUUID ?? snap.sessionId
                )
                if snap.isRunning {
                    next[key] = activeSession
                }
                if snap.justReportedProgress, let progText = snap.progressReportText {
                    feishu.notifyProgressUpdate(activeSession, progressText: progText, runningCount: max(1, next.count))
                }
            } else if snap.justCompleted {
                let recentHookDone = unreadCompletedSessions.values.contains { s in
                    s.brand == .codex &&
                    s.id.hasPrefix("hook-") &&
                    Date().timeIntervalSince(s.lastUpdatedAt) < 15 &&
                    ((snap.codexUUID != nil && s.rawSessionId == snap.codexUUID) ||
                     (snap.cwd != nil && s.workingDirectory == snap.cwd) ||
                     s.project == snap.projectTitle)
                }
                if !recentHookDone {
                    let firstLine = snap.replySummary?.split(separator: "\n").first.map { String($0.prefix(64)) }
                    let completedSession = AgentSession(
                        id: doneKey,
                        brand: .codex,
                        project: snap.projectTitle,
                        step: firstLine ?? "本轮任务已完成 · 点击查看",
                        progress: 100,
                        startedAt: snap.startedAt,
                        lastUpdatedAt: snap.modifiedAt,
                        status: .completed,
                        terminalApp: appName,
                        tty: nil,
                        conversationId: snap.sessionId,
                        workingDirectory: snap.cwd,
                        pid: nil,
                        source: "unread-done",
                        isUnreadCompleted: true,
                        replySummary: snap.replySummary,
                        rawSessionId: snap.codexUUID ?? snap.sessionId,
                        mediaPaths: snap.mediaPaths
                    )
                    unreadCompletedSessions[doneKey] = completedSession
                    pushWard.notifyTaskCompleted(completedSession)
                    feishu.notifyTaskCompleted(completedSession, runningCount: next.count)

                    showToast(NotchToast(
                        sessionId: doneKey,
                        brand: .codex,
                        kicker: "Codex · COMPLETED",
                        title: "\(snap.projectTitle) 已完成",
                        subtitle: "用时 \(completedSession.elapsedFormatted) · \(firstLine ?? "点击切回 Codex 查看")",
                        isAlert: false,
                        terminalApp: appName,
                        projectName: snap.projectTitle,
                        workingDirectory: snap.cwd,
                        duration: 5.0
                    ))
                }
            }
        }
        codexRolloutSessions = next
        rebuildSessionList()
    }

    private func rebuildSessionList() {
        let now = Date()
        hookSessions = hookSessions.filter { _, s in
            now.timeIntervalSince(s.lastUpdatedAt) < 900
        }

        // Only surface actively running, waiting, or unread-completed sessions
        var merged: [AgentSession] = hookSessions.values.filter { $0.status == .running || $0.status == .waiting }

        for codexSession in codexRolloutSessions.values where codexSession.status == .running || codexSession.status == .waiting {
            let duplicate = merged.contains { hs in
                hs.brand == .codex &&
                (hs.workingDirectory == codexSession.workingDirectory || hs.project == codexSession.project)
            }
            if !duplicate {
                merged.append(codexSession)
            }
        }

        for agySession in agyActiveSessions.values where agySession.status == .running || agySession.status == .waiting {
            merged.append(agySession)
        }

        for procSession in processSessions.values where procSession.status == .running || procSession.status == .waiting {
            if let cid = procSession.conversationId {
                unreadCompletedSessions.removeValue(forKey: "done-agy-\(cid)")
            }
            let duplicateOfAgy = procSession.brand == .agy && merged.contains {
                $0.brand == .agy && ($0.conversationId == procSession.conversationId || $0.pid == procSession.pid)
            }
            if duplicateOfAgy { continue }

            let duplicateOfHook = merged.contains { hs in
                hs.source == "hook" &&
                hs.brand == procSession.brand &&
                ((hs.pid != nil && hs.pid == procSession.pid) ||
                 (hs.workingDirectory != nil && hs.workingDirectory == procSession.workingDirectory))
            }
            if !duplicateOfHook {
                merged.append(procSession)
            }
        }

        // Keep ALL unread completed tasks parked until user clicks them or marks all read!
        for doneSession in unreadCompletedSessions.values {
            let alreadyRunning = merged.contains { active in
                active.brand == doneSession.brand &&
                ((doneSession.conversationId != nil && active.conversationId == doneSession.conversationId) ||
                 (doneSession.pid != nil && active.pid == doneSession.pid))
            }
            if !alreadyRunning {
                merged.append(doneSession)
            }
        }

        merged.sort { a, b in
            let rank: (AgentSession) -> Int = {
                if $0.status == .waiting { return 0 }
                if $0.status == .completed && $0.isUnreadCompleted { return 1 }
                if $0.status == .running { return 2 }
                return 3
            }
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            return a.lastUpdatedAt > b.lastUpdatedAt
        }

        sessions = merged
        syncIdleSleepPhase()
        if !demoModeEnabled {
            pushWard.scheduleSync(sessions: merged, hooksInstalled: hooksInstalled)
        }
    }

    func markSessionRead(_ session: AgentSession) {
        if demoModeEnabled {
            demoSessions.removeAll { $0.id == session.id && $0.status == .completed }
        } else {
            unreadCompletedSessions.removeValue(forKey: session.id)
            if let cid = session.conversationId {
                unreadCompletedSessions.removeValue(forKey: "done-agy-\(cid)")
                unreadCompletedSessions.removeValue(forKey: "done-codex-\(cid)")
            }
            rebuildSessionList()
        }
        if !hasActiveWork && phase == .expanded {
            isPinned = false
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                expandedScreenID = nil
                phase = .sleep
            }
        }
    }

    func markAllCompletedRead() {
        if demoModeEnabled {
            demoSessions.removeAll { $0.status == .completed }
        } else {
            unreadCompletedSessions.removeAll()
            rebuildSessionList()
        }
        if !hasActiveWork {
            isPinned = false
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                expandedScreenID = nil
                phase = .sleep
            }
        }
    }

    func markToastReadAndDismiss(_ toast: NotchToast) {
        if let sid = toast.sessionId {
            unreadCompletedSessions.removeValue(forKey: sid)
            if demoModeEnabled {
                demoSessions.removeAll { $0.id == sid && $0.status == .completed }
            } else {
                rebuildSessionList()
            }
        }
        dismissToast()
    }

    private func syncIdleSleepPhase() {
        if phase == .toast || phase == .expanded { return }
        let next: IslandPhase = hasActiveWork ? .idle : .sleep
        if phase != next {
            withAnimation(.easeInOut(duration: 0.28)) {
                phase = next
            }
        }
    }

    private func tickLiveSessions() {
        if demoModeEnabled {
            for idx in demoSessions.indices {
                if demoSessions[idx].status == .running {
                    let next = demoSessions[idx].progress + Double.random(in: 0.4...1.3)
                    demoSessions[idx].progress = next >= 98 ? 24 : next
                }
            }
        } else {
            // Trigger SwiftUI refresh for elapsed timers
            if !sessions.isEmpty {
                objectWillChange.send()
            }
        }
    }

    // MARK: - Hover & Phase Interaction (160ms Anti-Accidental Trigger, Per-Screen)

    func handleMouseEntered(on screenID: UInt32) {
        if hoveredScreenID == screenID && (phase == .expanded || hoverIntentTask != nil) {
            return
        }
        hoveredScreenID = screenID
        hoverLeaveTask?.cancel()
        hoverLeaveTask = nil

        if phase == .expanded && expandedScreenID != screenID && !isPinned {
            withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                expandedScreenID = screenID
            }
            return
        }

        guard phase == .idle || phase == .sleep else { return }
        hoverIntentTask?.cancel()
        hoverIntentTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 160_000_000) // 160ms hover-intent
            guard !Task.isCancelled, let self, self.hoveredScreenID == screenID else { return }
            withAnimation(.spring(response: 0.40, dampingFraction: 0.80)) {
                self.expandedScreenID = screenID
                self.phase = .expanded
            }
        }
    }

    func handleMouseExitedAll() {
        guard hoveredScreenID != nil else { return }
        hoveredScreenID = nil
        hoverIntentTask?.cancel()
        hoverIntentTask = nil

        guard !isPinned else { return }
        if phase == .expanded {
            hoverLeaveTask?.cancel()
            hoverLeaveTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 240_000_000)
                guard !Task.isCancelled, let self, !self.isHovering, !self.isPinned else { return }
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                    self.expandedScreenID = nil
                    self.phase = self.hasActiveWork ? .idle : .sleep
                }
            }
        } else if phase == .toast {
            scheduleToastDismiss(after: 1.4)
        }
    }

    func toggleExpandedManually(on screenID: UInt32? = nil) {
        if phase == .expanded && (screenID == nil || expandedScreenID == screenID) {
            isPinned = false
            withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                expandedScreenID = nil
                phase = hasActiveWork ? .idle : .sleep
            }
        } else {
            isPinned = true
            withAnimation(.spring(response: 0.40, dampingFraction: 0.80)) {
                expandedScreenID = screenID ?? expandedScreenID
                phase = .expanded
            }
        }
    }

    func togglePin() {
        isPinned.toggle()
        if !isPinned && !isHovering {
            withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                expandedScreenID = nil
                phase = hasActiveWork ? .idle : .sleep
            }
        }
    }

    func dismissToast() {
        toastDismissTask?.cancel()
        activeToast = nil
        expandedScreenID = nil
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
            phase = hasActiveWork ? .idle : .sleep
        }
    }

    func showToast(_ toast: NotchToast) {
        hoverIntentTask?.cancel()
        hoverLeaveTask?.cancel()
        isPinned = false
        activeToast = toast

        withAnimation(.spring(response: 0.40, dampingFraction: 0.78)) {
            phase = .toast
        }

        if soundEnabled {
            let soundName = toast.isAlert ? "Basso" : "Tink"
            if let s = NSSound(named: NSSound.Name(soundName)) {
                s.volume = 0.35
                s.play()
            }
        }

        scheduleToastDismiss(after: toast.duration)
    }

    private func scheduleToastDismiss(after seconds: TimeInterval) {
        toastDismissTask?.cancel()
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            if !self.isHovering && self.phase == .toast {
                self.dismissToast()
            }
        }
    }

    // MARK: - Demo Mode & Test Helpers

    func toggleDemoMode() {
        demoModeEnabled.toggle()
        if demoModeEnabled {
            let now = Date()
            demoSessions = [
                AgentSession(
                    id: "demo-claude",
                    brand: .claude,
                    project: "video-timeline-cli",
                    step: "Edit exporter.py · validate audio sync",
                    progress: 78,
                    startedAt: now.addingTimeInterval(-134),
                    lastUpdatedAt: now,
                    status: .running,
                    terminalApp: "Cursor",
                    tty: nil,
                    conversationId: nil,
                    workingDirectory: nil,
                    pid: nil,
                    source: "demo"
                ),
                AgentSession(
                    id: "demo-codex",
                    brand: .codex,
                    project: "render-engine",
                    step: "pytest · 15/18 specs passed",
                    progress: 84,
                    startedAt: now.addingTimeInterval(-92),
                    lastUpdatedAt: now,
                    status: .running,
                    terminalApp: "Codex Desktop",
                    tty: nil,
                    conversationId: nil,
                    workingDirectory: nil,
                    pid: nil,
                    source: "demo"
                ),
                AgentSession(
                    id: "demo-agy",
                    brand: .agy,
                    project: "NotchAgent",
                    step: "SwiftUI NotchPanel & 3D Cartridge",
                    progress: 68,
                    startedAt: now.addingTimeInterval(-54),
                    lastUpdatedAt: now,
                    status: .running,
                    terminalApp: "iTerm2",
                    tty: nil,
                    conversationId: nil,
                    workingDirectory: nil,
                    pid: nil,
                    source: "demo"
                ),
                AgentSession(
                    id: "demo-workbuddy",
                    brand: .workbuddy,
                    project: "asset-pipeline",
                    step: "等待授权 · 批量重命名 24 个素材文件",
                    progress: 45,
                    startedAt: now.addingTimeInterval(-214),
                    lastUpdatedAt: now,
                    status: .waiting,
                    terminalApp: "WorkBuddy",
                    tty: nil,
                    conversationId: nil,
                    workingDirectory: nil,
                    pid: nil,
                    source: "demo"
                ),
                AgentSession(
                    id: "demo-claude-2",
                    brand: .claude,
                    project: "storyboard-studio",
                    step: "Edit TimelinePreview.tsx · align cues",
                    progress: 52,
                    startedAt: now.addingTimeInterval(-64),
                    lastUpdatedAt: now,
                    status: .running,
                    terminalApp: "Cursor",
                    tty: nil,
                    conversationId: nil,
                    workingDirectory: nil,
                    pid: nil,
                    source: "demo"
                ),
                AgentSession(
                    id: "demo-codex-2",
                    brand: .codex,
                    project: "ai-digest-bot",
                    step: "Summarizing 8 engineering blog posts",
                    progress: 34,
                    startedAt: now.addingTimeInterval(-38),
                    lastUpdatedAt: now,
                    status: .running,
                    terminalApp: "Codex Desktop",
                    tty: nil,
                    conversationId: nil,
                    workingDirectory: nil,
                    pid: nil,
                    source: "demo"
                )
            ]
        }
        syncIdleSleepPhase()
    }

    func approveSession(_ session: AgentSession) {
        if demoModeEnabled, let idx = demoSessions.firstIndex(where: { $0.id == session.id }) {
            demoSessions[idx].status = .running
            demoSessions[idx].step = "已放行 · 正在后台执行"
            demoSessions[idx].progress = 68
        } else {
            TerminalFocus.focus(
                appName: session.terminalApp,
                tty: session.tty,
                projectName: session.project,
                workingDirectory: session.workingDirectory
            )
        }
    }

    func triggerTestToast(brand: AgentBrand, alert: Bool = false) {
        if alert {
            showToast(NotchToast(
                brand: brand,
                kicker: "\(brand.displayName) · ACTION REQUIRED",
                title: "请求执行批量素材重命名（24 个文件）",
                subtitle: "点击右侧立即切回 \(brand.displayName) 确认",
                isAlert: true,
                terminalApp: brand == .workbuddy ? "WorkBuddy" : "Cursor",
                duration: 6.2
            ))
            return
        }

        let (title, sub): (String, String) = {
            switch brand {
            case .claude: return ("video-timeline-cli 重构完成", "改动 4 个文件 · 测试通过 · 02:14")
            case .codex: return ("render-engine 18/18 回归测试通过", "0 失败 · 耗时 01:32")
            case .agy: return ("NotchAgent 原生版构建完成", "0 报错 · 已挂载实时监测 · 00:54")
            case .workbuddy: return ("asset-pipeline 24 个素材归档完毕", "自动分类整理完成 · 03:20")
            default: return ("AI 后台任务已完成", "点击查看终端输出结果")
            }
        }()

        let doneId = "test-done-\(brand.rawValue)-\(UUID().uuidString.prefix(4))"
        let testDoneSession = AgentSession(
            id: doneId,
            brand: brand,
            project: title,
            step: sub,
            progress: 100,
            startedAt: Date().addingTimeInterval(-95),
            lastUpdatedAt: Date(),
            status: .completed,
            terminalApp: brand == .codex ? "Codex Desktop" : "Cursor",
            tty: nil,
            conversationId: nil,
            workingDirectory: nil,
            pid: nil,
            source: "unread-done",
            isUnreadCompleted: true
        )
        unreadCompletedSessions[doneId] = testDoneSession
        rebuildSessionList()

        showToast(NotchToast(
            sessionId: doneId,
            brand: brand,
            kicker: "\(brand.displayName) · COMPLETED",
            title: title,
            subtitle: sub,
            isAlert: false,
            terminalApp: testDoneSession.terminalApp,
            duration: 5.0
        ))
    }

    // MARK: - Hook Installation Helper

    func checkHooksStatus() {
        let claudeSettings = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
        if let str = try? String(contentsOf: claudeSettings, encoding: .utf8), str.contains("notch-agent-hook") {
            hooksInstalled = true
            return
        }
        hooksInstalled = false
    }

    private func parseBrand(_ raw: String?) -> AgentBrand {
        guard let lower = raw?.lowercased() else { return .generic }
        if lower.contains("claude") { return .claude }
        if lower.contains("codex") { return .codex }
        if lower.contains("agy") || lower.contains("antigravity") { return .agy }
        if lower.contains("workbuddy") || lower.contains("buddy") { return .workbuddy }
        if lower.contains("cursor") { return .cursor }
        return .generic
    }
}
