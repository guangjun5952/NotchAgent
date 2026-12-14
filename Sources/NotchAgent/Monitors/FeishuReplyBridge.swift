import Foundation
import AppKit

private final class LockedLineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func appendAndDrainLines(_ chunk: Data) -> [Data] {
        lock.lock()
        defer { lock.unlock() }
        buffer.append(chunk)
        var lines: [Data] = []
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[..<nl])
            buffer.removeSubrange(...nl)
            if !line.isEmpty { lines.append(line) }
        }
        return lines
    }

    func appendRaw(_ chunk: Data) {
        lock.lock()
        buffer.append(chunk)
        lock.unlock()
    }

    func allString() -> String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: buffer, encoding: .utf8) ?? ""
    }
}

@MainActor
final class FeishuReplyBridge: ObservableObject {
    @Published private(set) var isMessageStreamConnected: Bool = false
    @Published private(set) var cardCallbackSetupURL: String? = nil
    @Published private(set) var activeRemoteTasks: Int = 0

    private weak var store: AgentMonitorStore?
    private let feishu: FeishuCardService

    private var messageConsumerProc: Process?
    private var messageStdinPipe: Pipe?
    private var cardConsumerProc: Process?
    private var cardStdinPipe: Pipe?

    private var isStopped = false
    private var startupDate = Date()
    private var processedEventKeys = Set<String>()
    private var reconnectMessageTask: Task<Void, Never>?
    private var reconnectCardTask: Task<Void, Never>?

    init(store: AgentMonitorStore, feishu: FeishuCardService) {
        self.store = store
        self.feishu = feishu
    }

    func start() {
        isStopped = false
        startupDate = Date()
        guard feishu.config.enabled, feishu.config.bidirectionalReply else { return }
        launchMessageConsumerIfNeeded()
        launchCardActionConsumerIfNeeded()
    }

    func stop() {
        isStopped = true
        reconnectMessageTask?.cancel()
        reconnectCardTask?.cancel()
        terminateConsumer(proc: &messageConsumerProc, stdinPipe: &messageStdinPipe)
        terminateConsumer(proc: &cardConsumerProc, stdinPipe: &cardStdinPipe)
        isMessageStreamConnected = false
        feishu.isCardCallbackSubscribed = false
    }

    func refreshConnectionState() {
        if feishu.config.enabled && feishu.config.bidirectionalReply && !feishu.isWebhookMode {
            if messageConsumerProc == nil {
                isStopped = false
                launchMessageConsumerIfNeeded()
            }
            if cardConsumerProc == nil {
                isStopped = false
                launchCardActionConsumerIfNeeded()
            }
        } else {
            stop()
        }
    }

    private func terminateConsumer(proc: inout Process?, stdinPipe: inout Pipe?) {
        if let pipe = stdinPipe {
            try? pipe.fileHandleForWriting.close()
        }
        stdinPipe = nil
        if let p = proc, p.isRunning {
            p.terminate() // SIGTERM graceful shutdown per lark-event contract (never kill -9)
        }
        proc = nil
    }

    // MARK: - Stream 1: im.message.receive_v1 (Card Swipe-Reply & Direct Chat Follow-ups)

    private func launchMessageConsumerIfNeeded() {
        guard !isStopped,
              messageConsumerProc == nil,
              feishu.config.enabled,
              feishu.config.bidirectionalReply,
              !feishu.isWebhookMode,
              let larkBin = feishu.larkCLIBinaryPath else { return }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: larkBin)
        proc.arguments = ["event", "consume", "im.message.receive_v1", "--as", "bot"]

        var env = ProcessInfo.processInfo.environment
        env["LARK_CLI_NO_PROXY"] = "1"
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let stdoutBuf = LockedLineBuffer()
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            for lineData in stdoutBuf.appendAndDrainLines(chunk) {
                Task { @MainActor in
                    self?.handleMessageEventLine(lineData)
                }
            }
        }

        let stderrBuf = LockedLineBuffer()
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            for lineData in stderrBuf.appendAndDrainLines(chunk) {
                if let text = String(data: lineData, encoding: .utf8), text.contains("[event] ready") {
                    Task { @MainActor in
                        self?.isMessageStreamConnected = true
                    }
                }
            }
        }

        proc.terminationHandler = { [weak self] _ in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            Task { @MainActor in
                guard let self else { return }
                self.messageConsumerProc = nil
                self.messageStdinPipe = nil
                self.isMessageStreamConnected = false
                guard !self.isStopped, self.feishu.config.enabled, self.feishu.config.bidirectionalReply else { return }
                self.reconnectMessageTask?.cancel()
                self.reconnectMessageTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    guard !Task.isCancelled else { return }
                    self?.launchMessageConsumerIfNeeded()
                }
            }
        }

        do {
            try proc.run()
            self.messageConsumerProc = proc
            self.messageStdinPipe = inPipe
        } catch {
            NSLog("[NotchAgent][FeishuReplyBridge] Failed to start im.message.receive_v1: \(error.localizedDescription)")
        }
    }

    // MARK: - Stream 2: card.action.trigger (Optional Embedded Card Form & Quick Buttons)

    private func launchCardActionConsumerIfNeeded() {
        guard !isStopped,
              cardConsumerProc == nil,
              feishu.config.enabled,
              feishu.config.bidirectionalReply,
              !feishu.isWebhookMode,
              let larkBin = feishu.larkCLIBinaryPath else { return }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: larkBin)
        proc.arguments = ["event", "consume", "card.action.trigger", "--as", "bot"]

        var env = ProcessInfo.processInfo.environment
        env["LARK_CLI_NO_PROXY"] = "1"
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let stdoutBuf = LockedLineBuffer()
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            for lineData in stdoutBuf.appendAndDrainLines(chunk) {
                Task { @MainActor in
                    self?.handleCardActionLine(lineData)
                }
            }
        }

        let stderrAccum = LockedLineBuffer()
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            stderrAccum.appendRaw(chunk)
            if let text = String(data: chunk, encoding: .utf8), text.contains("[event] ready") {
                Task { @MainActor in
                    self?.feishu.isCardCallbackSubscribed = true
                    self?.cardCallbackSetupURL = nil
                }
            }
        }

        proc.terminationHandler = { [weak self] p in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            let errText = stderrAccum.allString()
            Task { @MainActor in
                guard let self else { return }
                self.cardConsumerProc = nil
                self.cardStdinPipe = nil
                self.feishu.isCardCallbackSubscribed = false

                // Extract launcher URL if card.action.trigger is not subscribed yet in Feishu console
                if let range = errText.range(of: "https://open.feishu.cn/page/launcher?[^\"\\s\\\\]+", options: .regularExpression) {
                    self.cardCallbackSetupURL = String(errText[range])
                }

                guard !self.isStopped, self.feishu.config.enabled, self.feishu.config.bidirectionalReply else { return }
                let delayNs: UInt64 = (p.terminationStatus == 2 || errText.contains("failed_precondition"))
                    ? 60_000_000_000 // Poll quietly once per minute until user enables callback in console
                    : 8_000_000_000
                self.reconnectCardTask?.cancel()
                self.reconnectCardTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: delayNs)
                    guard !Task.isCancelled else { return }
                    self?.launchCardActionConsumerIfNeeded()
                }
            }
        }

        do {
            try proc.run()
            self.cardConsumerProc = proc
            self.cardStdinPipe = inPipe
        } catch {
            NSLog("[NotchAgent][FeishuReplyBridge] Failed to start card.action.trigger: \(error.localizedDescription)")
        }
    }

    // MARK: - Event Handlers

    private func handleMessageEventLine(_ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let senderType = obj["sender_type"] as? String ?? ""
        guard senderType == "user" else { return }

        let senderId = obj["sender_id"] as? String ?? ""
        let expectedUser = feishu.config.userOpenId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !expectedUser.isEmpty && senderId != expectedUser {
            return // Security boundary: only execute instructions from the authorized Mac owner!
        }

        let messageId = (obj["message_id"] as? String) ?? (obj["id"] as? String) ?? ""
        guard !messageId.isEmpty else { return }
        if processedEventKeys.contains(messageId) { return }

        // Ignore stale backlog older than startup - 8s
        if let createMsStr = (obj["create_time"] as? String) ?? (obj["timestamp"] as? String),
           let createMs = Double(createMsStr) {
            let msgDate = Date(timeIntervalSince1970: createMs / 1000.0)
            if msgDate < startupDate.addingTimeInterval(-8) {
                return
            }
        }
        processedEventKeys.insert(messageId)

        var rawText = (obj["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip @bot mention tokens if sent in a group chat
        if let mentions = obj["mentions"] as? [[String: Any]] {
            for m in mentions {
                if let key = m["key"] as? String, !key.isEmpty {
                    rawText = rawText.replacingOccurrences(of: key, with: "")
                }
            }
        }
        rawText = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawText.isEmpty else { return }

        let replyTo = obj["reply_to"] as? String
        let rootId = obj["root_id"] as? String

        let (brandOverride, cleanPrompt) = Self.parseBrandPrefix(from: rawText)
        guard !cleanPrompt.isEmpty else { return }

        dispatchUserInstruction(
            prompt: cleanPrompt,
            replyToCardId: replyTo,
            rootCardId: rootId,
            preferredBrand: brandOverride,
            incomingUserMessageId: messageId
        )
    }

    private func handleCardActionLine(_ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let operatorId = obj["operator_id"] as? String ?? ""
        let expectedUser = feishu.config.userOpenId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !expectedUser.isEmpty && !operatorId.isEmpty && operatorId != expectedUser {
            return
        }

        let eventId = obj["event_id"] as? String ?? UUID().uuidString
        if processedEventKeys.contains(eventId) { return }
        processedEventKeys.insert(eventId)

        let cardMessageId = obj["message_id"] as? String ?? ""
        var promptText = ""

        if let actionStr = obj["action_value"] as? String, !actionStr.isEmpty,
           let actionData = actionStr.data(using: .utf8),
           let actionObj = try? JSONSerialization.jsonObject(with: actionData) as? [String: Any],
           let actionName = actionObj["action"] as? String {
            let approvalId = actionObj["approval_id"] as? String
            switch actionName {
            case "approve_permission", "approve":
                handlePermissionDecision(
                    approved: true,
                    approvalId: approvalId,
                    cardMessageId: cardMessageId,
                    replyMessageId: cardMessageId
                )
                return
            case "deny_permission", "deny":
                handlePermissionDecision(
                    approved: false,
                    approvalId: approvalId,
                    cardMessageId: cardMessageId,
                    replyMessageId: cardMessageId
                )
                return
            case "select_choice":
                let choiceText = (actionObj["choice_text"] as? String) ?? ""
                let choiceIdx = actionObj["choice_index"] as? Int
                if !choiceText.isEmpty {
                    handleChoiceSelection(
                        selectedText: choiceText,
                        choiceIndex: choiceIdx,
                        approvalId: approvalId,
                        cardMessageId: cardMessageId,
                        replyMessageId: cardMessageId
                    )
                    return
                }
            default:
                break
            }
        }

        if let formStr = obj["form_value"] as? String, !formStr.isEmpty,
           let formData = formStr.data(using: .utf8),
           let formObj = try? JSONSerialization.jsonObject(with: formData) as? [String: Any],
           let val = formObj["followup_prompt"] as? String {
            promptText = val.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let inputVal = obj["input_value"] as? String, !inputVal.isEmpty {
            promptText = inputVal.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let actionStr = obj["action_value"] as? String, !actionStr.isEmpty {
            if actionStr.contains("approve") {
                handlePermissionDecision(approved: true, approvalId: nil, cardMessageId: cardMessageId, replyMessageId: cardMessageId)
                return
            }
        }

        guard !promptText.isEmpty else { return }

        dispatchUserInstruction(
            prompt: promptText,
            replyToCardId: cardMessageId,
            rootCardId: cardMessageId,
            preferredBrand: nil,
            incomingUserMessageId: cardMessageId
        )
    }

    private func handlePermissionDecision(
        approved: Bool,
        approvalId: String?,
        cardMessageId: String,
        replyMessageId: String
    ) {
        let record = approvalId.flatMap { feishu.lookupSessionRecordByApprovalId($0) }
            ?? feishu.lookupSessionRecord(replyToId: cardMessageId, rootId: cardMessageId)
        let targetApprovalId = approvalId ?? record?.approvalId
        let project = record?.project ?? "任务"
        let brandName = record?.brand.displayName ?? "Agent"

        if let targetApprovalId, !targetApprovalId.isEmpty {
            store?.resolvePendingApproval(
                approvalId: targetApprovalId,
                behavior: approved ? "allow" : "deny",
                message: approved ? "用户在飞书点击允许" : "用户在飞书拒绝了本次权限请求"
            ) { [weak self] resolved in
                Task { @MainActor in
                    guard let self else { return }
                    let targetCardId = record?.messageId ?? cardMessageId
                    let shortProject = FeishuCardService.compactProjectTitle(project, maxChars: 16)
                    let shortBrand = record?.brand.compactLabel ?? brandName
                    if approved {
                        await self.feishu.patchResolvedCard(
                            messageId: targetCardId,
                            title: shortProject,
                            subtitle: "\(shortBrand) · 已放行",
                            detailMarkdown: "已远程放行，Mac 端继续执行中。",
                            templateColor: "green"
                        )
                        await self.feishu.sendTextReply(
                            toMessageId: replyMessageId,
                            text: resolved ? "✅ 已放行（\(shortBrand)·\(shortProject)）" : "✅ 已记录放行（Mac 端可能已处理）"
                        )
                    } else {
                        await self.feishu.patchResolvedCard(
                            messageId: targetCardId,
                            title: shortProject,
                            subtitle: "\(shortBrand) · 已拒绝",
                            detailMarkdown: "已远程拦截本次操作。",
                            templateColor: "grey"
                        )
                        await self.feishu.sendTextReply(
                            toMessageId: replyMessageId,
                            text: resolved ? "🛑 已拒绝（\(shortBrand)·\(shortProject)）" : "🛑 已记录拒绝（请求可能已超时）"
                        )
                    }
                }
            }
            return
        }

        // Fallback: TTY injection for interactive terminal sessions without blocking hook
        if let record, let tty = record.tty, !tty.isEmpty {
            let ok = Self.sendTextToTerminalTTY(text: approved ? "y" : "n", tty: tty, terminalApp: record.terminalApp)
            if ok {
                Task {
                    await feishu.patchResolvedCard(
                        messageId: record.messageId,
                        title: approved ? "✅ \(project) · 已放行终端权限" : "🛑 \(project) · 已拒绝终端权限",
                        subtitle: "\(brandName) · \(record.terminalApp) (\(tty))",
                        detailMarkdown: approved ? "已向原终端会话发送确认放行指令。" : "已向原终端会话发送拒绝指令。",
                        templateColor: approved ? "green" : "grey"
                    )
                    await feishu.sendTextReply(
                        toMessageId: replyMessageId,
                        text: approved ? "✅ 已向 \(record.terminalApp) (\(tty)) 发送确认放行指令！" : "🛑 已向 \(record.terminalApp) (\(tty)) 发送拒绝指令。"
                    )
                }
                return
            }
        }

        Task {
            await feishu.sendTextReply(
                toMessageId: replyMessageId,
                text: approved ? "⚠️ 未找到仍在等待的审批连接（可能已在 Mac 上处理或已超时）。" : "⚠️ 未找到仍在等待的审批连接。"
            )
        }
    }

    private func handleChoiceSelection(
        selectedText: String,
        choiceIndex: Int?,
        approvalId: String?,
        cardMessageId: String,
        replyMessageId: String
    ) {
        let record = approvalId.flatMap { feishu.lookupSessionRecordByApprovalId($0) }
            ?? feishu.lookupSessionRecord(replyToId: cardMessageId, rootId: cardMessageId)
        let project = record?.project ?? "任务"
        let brandName = record?.brand.displayName ?? "Agent"
        let targetCardId = record?.messageId ?? cardMessageId

        let shortProject = FeishuCardService.compactProjectTitle(project, maxChars: 16)
        let shortBrand = record?.brand.compactLabel ?? brandName
        Task {
            await feishu.patchResolvedCard(
                messageId: targetCardId,
                title: shortProject,
                subtitle: "\(shortBrand) · 已选方案",
                detailMarkdown: "已选：**\(selectedText)**",
                templateColor: "green"
            )
        }

        // If backed by a blocking approval hook (e.g. AskUserQuestion PermissionRequest), release it first
        if let aprId = approvalId ?? record?.approvalId, !aprId.isEmpty {
            store?.resolvePendingApproval(
                approvalId: aprId,
                behavior: "allow",
                message: "用户选择：\(selectedText)",
                selectedChoice: selectedText
            )
        }

        // If backed by a live interactive TTY (e.g., iTerm2 / Terminal), also send directly if appropriate
        if let record, let tty = record.tty, !tty.isEmpty, let choiceIndex {
            let _ = Self.sendTextToTerminalTTY(text: "\(choiceIndex + 1)", tty: tty, terminalApp: record.terminalApp)
        }

        let qContext = record?.choiceTitle.map { "关于你刚才停下来让我选择的问题「\($0)」，我的选择是：\(selectedText)。请直接按这个方案继续执行。" }
            ?? "我的选择是：\(selectedText)。请直接按这个方案继续执行。"

        dispatchUserInstruction(
            prompt: qContext,
            replyToCardId: targetCardId,
            rootCardId: targetCardId,
            preferredBrand: record?.brand,
            incomingUserMessageId: replyMessageId,
            skipWaitingShortcut: true
        )
    }

    private static func parseBrandPrefix(from text: String) -> (AgentBrand?, String) {
        let prefixes: [(String, AgentBrand)] = [
            ("@claude", .claude), ("claude:", .claude), ("claude：", .claude),
            ("@codex", .codex), ("codex:", .codex), ("codex：", .codex),
            ("@agy", .agy), ("agy:", .agy), ("agy：", .agy), ("@antigravity", .agy)
        ]
        let lower = text.lowercased()
        for (p, brand) in prefixes where lower.hasPrefix(p) {
            let rest = String(text.dropFirst(p.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return (brand, rest)
        }
        return (nil, text)
    }

    // MARK: - Dispatch & Execute Follow-Up Instruction on Exact Agent Session

    private func dispatchUserInstruction(
        prompt: String,
        replyToCardId: String?,
        rootCardId: String?,
        preferredBrand: AgentBrand?,
        incomingUserMessageId: String,
        skipWaitingShortcut: Bool = false
    ) {
        let record = feishu.lookupSessionRecord(
            replyToId: replyToCardId,
            rootId: rootCardId,
            preferredBrand: preferredBrand
        )

        // Fast-Path 1: Swipe-replying to a Permission Approval card ("允许 / y" or "拒绝 / n")
        if !skipWaitingShortcut, let record, record.isWaiting,
           (record.waitingKind == .permission || record.approvalId != nil) {
            if Self.isApprovalKeyword(prompt) {
                handlePermissionDecision(
                    approved: true,
                    approvalId: record.approvalId,
                    cardMessageId: record.messageId,
                    replyMessageId: incomingUserMessageId
                )
                return
            } else if Self.isDenyKeyword(prompt) {
                handlePermissionDecision(
                    approved: false,
                    approvalId: record.approvalId,
                    cardMessageId: record.messageId,
                    replyMessageId: incomingUserMessageId
                )
                return
            }
        }

        // Fast-Path 2: Swipe-replying a number/letter ("1" / "2" / "A" / "B") or answer to a Choice Card
        if !skipWaitingShortcut, let record, record.isWaiting,
           record.waitingKind == .choice,
           let options = record.choiceOptions, !options.isEmpty {
            let resolvedIdx = Self.parseChoiceIndex(from: prompt, count: options.count)
            let resolvedText = resolvedIdx.map { options[$0] } ?? prompt
            handleChoiceSelection(
                selectedText: resolvedText,
                choiceIndex: resolvedIdx,
                approvalId: record.approvalId,
                cardMessageId: record.messageId,
                replyMessageId: incomingUserMessageId
            )
            return
        }

        let brand = preferredBrand ?? record?.brand ?? store?.displayedSessions.first?.brand ?? .claude
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let cwd = record?.workingDirectory ?? store?.displayedSessions.first?.workingDirectory ?? home
        let project = record?.project ?? URL(fileURLWithPath: cwd).lastPathComponent
        let rawSessionId = record?.rawSessionId
        let convId = record?.conversationId

        // Special Fast-Path 3: Generic waiting card with scriptable TTY
        if !skipWaitingShortcut, let record, record.isWaiting, Self.isApprovalKeyword(prompt), let tty = record.tty, !tty.isEmpty {
            if Self.sendTextToTerminalTTY(text: "y", tty: tty, terminalApp: record.terminalApp) {
                Task {
                    await feishu.sendTextReply(
                        toMessageId: incomingUserMessageId,
                        text: "✅ 已向 \(record.terminalApp) (\(tty)) 发送确认放行指令！"
                    )
                }
                return
            }
        }

        let runSessionKey = rawSessionId ?? "feishu-\(brand.rawValue)-\(UUID().uuidString.prefix(6))"
        let startTime = Date()
        activeRemoteTasks += 1

        // 1. Immediately light up Mac Notch & iPhone Dynamic Island!
        store?.ingestHookEvent(IncomingHookEvent(
            agent: brand.rawValue,
            event: "UserPromptSubmit",
            sessionId: runSessionKey,
            cwd: cwd,
            project: project,
            toolName: nil,
            step: "飞书远程指令：\(String(prompt.prefix(36)))",
            message: nil,
            replySummary: nil,
            filesSummary: nil,
            mediaPaths: nil,
            progress: 24,
            terminal: "飞书远程",
            pid: nil
        ))

        Task {
            // 2. Immediately acknowledge in Feishu thread so user sees instant feedback on phone
            let previewPrompt = prompt.count > 60 ? String(prompt.prefix(60)) + "…" : prompt
            await feishu.sendTextReply(
                toMessageId: incomingUserMessageId,
                text: "⚡ 已转交 \(brand.displayName)（\(project)）继续执行：\n「\(previewPrompt)」"
            )

            // 3. Execute non-interactive resumed turn on the target Agent CLI
            let result = await Self.executeAgentCLI(
                brand: brand,
                prompt: prompt,
                cwd: cwd,
                rawSessionId: rawSessionId,
                conversationId: convId
            )

            self.activeRemoteTasks = max(0, self.activeRemoteTasks - 1)

            let rawReply = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            let media = AgyTranscriptWatcher.extractMediaPaths(from: rawReply, cwd: cwd)
            let cleanSummary = AgyTranscriptWatcher.cleanSummary(
                rawReply.isEmpty ? (result.exitCode == 0 ? "指令已执行完毕。" : "执行异常退出（code \(result.exitCode)）") : rawReply,
                maxLen: 1800
            )
            let firstLine = cleanSummary.split(separator: "\n").first.map { String($0.prefix(68)) } ?? "飞书远程指令已完成"
            let gitSummary = Self.computeGitChangedFiles(cwd: cwd)

            // 4. Update Mac Notch + iPhone Dynamic Island + PushWard & send rich Feishu Card 2.0 reply (with images/videos!)
            let completedSession = AgentSession(
                id: "hook-\(runSessionKey)",
                brand: brand,
                project: project,
                step: firstLine,
                progress: 100,
                startedAt: startTime,
                lastUpdatedAt: Date(),
                status: .completed,
                terminalApp: "飞书远程",
                tty: nil,
                conversationId: result.resolvedSessionId ?? convId ?? rawSessionId,
                workingDirectory: cwd,
                pid: nil,
                source: "unread-done",
                isUnreadCompleted: true,
                replySummary: cleanSummary,
                filesSummary: gitSummary,
                rawSessionId: result.resolvedSessionId ?? rawSessionId,
                mediaPaths: media
            )

            self.store?.completeRemoteSession(
                runSessionKey: runSessionKey,
                completedSession: completedSession,
                replyToFeishuMessageId: incomingUserMessageId
            )
        }
    }

    // MARK: - Background Agent CLI Runner (Claude / Codex / Antigravity)

    private struct AgentExecResult: Sendable {
        let exitCode: Int32
        let output: String
        let resolvedSessionId: String?
    }

    nonisolated private static func executeAgentCLI(
        brand: AgentBrand,
        prompt: String,
        cwd: String,
        rawSessionId: String?,
        conversationId: String?
    ) async -> AgentExecResult {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser.path
            let validCwd = fm.fileExists(atPath: cwd) ? cwd : home

            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "\(home)/.local/bin:\(home)/.npm-global/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            env["NOTCH_AGENT_REMOTE_RUN"] = "1"
            env["HOME"] = home

            func runCmd(_ bin: String, _ args: [String]) -> (Int32, String) {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: bin)
                proc.currentDirectoryURL = URL(fileURLWithPath: validCwd)
                proc.arguments = args
                proc.environment = env

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                proc.standardInput = FileHandle.nullDevice

                do {
                    try proc.run()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    let outStr = String(data: outData, encoding: .utf8) ?? ""
                    let errStr = String(data: errData, encoding: .utf8) ?? ""
                    let combined = outStr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? errStr : outStr
                    return (proc.terminationStatus, combined)
                } catch {
                    return (-1, "无法启动 \(bin): \(error.localizedDescription)")
                }
            }

            switch brand {
            case .codex:
                let codexBin = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", "\(home)/.local/bin/codex"]
                    .first { fm.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/codex"
                let outMsgURL = fm.temporaryDirectory.appendingPathComponent("notchagent-codex-\(UUID().uuidString).txt")
                defer { try? fm.removeItem(at: outMsgURL) }

                let uuidCandidate = extractUUID(from: rawSessionId) ?? extractUUID(from: conversationId)
                if let uuidCandidate {
                    let (code, stdout) = runCmd(codexBin, [
                        "exec", "resume", "--skip-git-repo-check", "-o", outMsgURL.path, uuidCandidate, prompt
                    ])
                    let lastMsg = (try? String(contentsOf: outMsgURL, encoding: .utf8)) ?? ""
                    if code == 0 || !lastMsg.isEmpty {
                        return AgentExecResult(exitCode: code, output: lastMsg.isEmpty ? stdout : lastMsg, resolvedSessionId: uuidCandidate)
                    }
                }
                // Fallback to --last in cwd, then fresh exec
                let (codeLast, stdoutLast) = runCmd(codexBin, [
                    "exec", "resume", "--skip-git-repo-check", "-o", outMsgURL.path, "--last", prompt
                ])
                let lastMsg = (try? String(contentsOf: outMsgURL, encoding: .utf8)) ?? ""
                if codeLast == 0 || !lastMsg.isEmpty {
                    return AgentExecResult(exitCode: codeLast, output: lastMsg.isEmpty ? stdoutLast : lastMsg, resolvedSessionId: uuidCandidate)
                }
                let (codeFresh, stdoutFresh) = runCmd(codexBin, [
                    "exec", "--skip-git-repo-check", "-o", outMsgURL.path, prompt
                ])
                let freshMsg = (try? String(contentsOf: outMsgURL, encoding: .utf8)) ?? ""
                return AgentExecResult(exitCode: codeFresh, output: freshMsg.isEmpty ? stdoutFresh : freshMsg, resolvedSessionId: nil)

            case .agy:
                let agyBin = ["\(home)/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
                    .first { fm.isExecutableFile(atPath: $0) } ?? "\(home)/.local/bin/agy"
                let conv = extractUUID(from: conversationId) ?? extractUUID(from: rawSessionId)
                if let conv {
                    let (code, out) = runCmd(agyBin, ["--resume", conv, "--mode", "auto", "-p", prompt])
                    if code == 0 || !out.isEmpty {
                        return AgentExecResult(exitCode: code, output: out, resolvedSessionId: conv)
                    }
                }
                let (code, out) = runCmd(agyBin, ["--continue", "--mode", "auto", "-p", prompt])
                return AgentExecResult(exitCode: code, output: out, resolvedSessionId: conv)

            case .claude, .workbuddy, .cursor, .generic:
                let claudeBin = ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
                    .first { fm.isExecutableFile(atPath: $0) } ?? "\(home)/.local/bin/claude"
                let uuid = extractUUID(from: rawSessionId) ?? extractUUID(from: conversationId)
                if let uuid {
                    let (code, out) = runCmd(claudeBin, [
                        "--resume", uuid, "-p", prompt, "--permission-mode", "acceptEdits"
                    ])
                    if code == 0 {
                        return AgentExecResult(exitCode: code, output: out, resolvedSessionId: uuid)
                    }
                }
                let (codeCont, outCont) = runCmd(claudeBin, [
                    "--continue", "-p", prompt, "--permission-mode", "acceptEdits"
                ])
                if codeCont == 0 {
                    return AgentExecResult(exitCode: codeCont, output: outCont, resolvedSessionId: uuid)
                }
                let (codeFresh, outFresh) = runCmd(claudeBin, [
                    "-p", prompt, "--permission-mode", "acceptEdits"
                ])
                return AgentExecResult(exitCode: codeFresh, output: outFresh, resolvedSessionId: nil)
            }
        }.value
    }

    nonisolated private static func extractUUID(from str: String?) -> String? {
        guard let str, str.count >= 36 else { return nil }
        let suffix = String(str.suffix(36))
        if UUID(uuidString: suffix) != nil { return suffix }
        if UUID(uuidString: str) != nil { return str }
        return nil
    }

    nonisolated private static func computeGitChangedFiles(cwd: String) -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.standardizedFileURL.path
        let std = URL(fileURLWithPath: cwd).standardizedFileURL.path
        guard std != "/" && std != home else { return nil }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        proc.arguments = ["-C", std, "status", "--porcelain", "-uno"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0,
                  let text = String(data: data, encoding: .utf8),
                  !text.isEmpty else { return nil }
            var names: [String] = []
            for line in text.split(separator: "\n") where line.count > 3 {
                let rawPath = String(line.dropFirst(3)).components(separatedBy: " -> ").last ?? ""
                let base = URL(fileURLWithPath: rawPath.trimmingCharacters(in: CharacterSet(charactersIn: " \""))).lastPathComponent
                if !base.isEmpty && !names.contains(base) {
                    names.append(base)
                }
            }
            guard !names.isEmpty else { return nil }
            var preview = names.prefix(4).joined(separator: ", ")
            if names.count > 4 {
                preview += " 等 \(names.count) 个文件"
            }
            return "改动文件：\(preview)"
        } catch {
            return nil
        }
    }

    private static func isApprovalKeyword(_ text: String) -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["y", "yes", "ok", "allow", "允许", "同意", "继续", "放行", "确认", "通过", "批准"].contains(clean)
    }

    private static func isDenyKeyword(_ text: String) -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["n", "no", "deny", "reject", "拒绝", "不允许", "拦截", "取消", "不通过", "驳回"].contains(clean)
    }

    private static func parseChoiceIndex(from text: String, count: Int) -> Int? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let n = Int(clean), n >= 1 && n <= count {
            return n - 1
        }
        let letterMap: [String: Int] = ["a": 0, "b": 1, "c": 2, "d": 3, "e": 4, "f": 5]
        if let idx = letterMap[clean], idx < count {
            return idx
        }
        let cnMap: [String: Int] = ["选1": 0, "选2": 1, "选3": 2, "选4": 3, "第一个": 0, "第二个": 1, "第三个": 2, "方案1": 0, "方案2": 1, "方案3": 2, "方案一": 0, "方案二": 1, "方案三": 2]
        if let idx = cnMap[clean], idx < count {
            return idx
        }
        return nil
    }

    private static func sendTextToTerminalTTY(text: String, tty: String, terminalApp: String) -> Bool {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let lowerApp = terminalApp.lowercased()
        let script: String
        if lowerApp.contains("iterm") {
            script = """
            tell application "iTerm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is "\(tty)" then
                                tell s to write text "\(escaped)"
                                return true
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
            return false
            """
        } else if lowerApp == "terminal" {
            script = """
            tell application "Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is "\(tty)" then
                            do script "\(escaped)" in t
                            return true
                        end if
                    end repeat
                end repeat
            end tell
            return false
            """
        } else {
            return false
        }

        if let appleScript = NSAppleScript(source: script) {
            var err: NSDictionary?
            let res = appleScript.executeAndReturnError(&err)
            return err == nil && res.booleanValue
        }
        return false
    }
}
