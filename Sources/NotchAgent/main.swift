import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = AgentMonitorStore()
    private var notchController: NotchWindowController?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // No Dock icon; clean menu bar + notch utility

        let controller = NotchWindowController(store: store)
        controller.show()
        self.notchController = controller

        setupMenuBarItem()
    }

    private func setupMenuBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = makePixelMenuIcon()
            button.image?.isTemplate = true
            button.toolTip = "NotchAgent · AI 刘海监控"
        }

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.statusItem = item
    }

    private func makePixelMenuIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: true) { _ in
            NSColor.black.setFill()
            // Minimal 3x3 pixel-matrix motif for menu bar icon
            let coords: [(CGFloat, CGFloat)] = [
                (3, 4), (7.5, 4), (12, 4),
                (3, 8), (12, 8),
                (3, 12), (7.5, 12), (12, 12)
            ]
            for (x, y) in coords {
                NSBezierPath(roundedRect: NSRect(x: x, y: y, width: 3, height: 3), xRadius: 0.6, yRadius: 0.6).fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    // MARK: - Menu Actions

    @objc private func toggleExpand() {
        store.toggleExpandedManually(on: notchController?.screenIDUnderMouse())
    }

    @objc private func toggleDemoMode() {
        store.toggleDemoMode()
    }

    @objc private func toggleSound() {
        store.soundEnabled.toggle()
    }

    @objc private func toggleFullscreenHide() {
        store.hideInFullscreen.toggle()
    }

    @objc private func testClaudeDone() {
        store.triggerTestToast(brand: .claude)
    }

    @objc private func testCodexDone() {
        store.triggerTestToast(brand: .codex)
    }

    @objc private func testAgyDone() {
        store.triggerTestToast(brand: .agy)
    }

    @objc private func testWorkBuddyAlert() {
        store.triggerTestToast(brand: .workbuddy, alert: true)
    }

    @objc private func markAllRead() {
        store.markAllCompletedRead()
    }

    @objc private func togglePushWardSync() {
        store.pushWard.setEnabled(!store.pushWard.config.enabled)
    }

    @objc private func togglePushWardNotify() {
        let next = !(store.pushWard.config.notifyOnComplete || store.pushWard.config.notifyOnWaiting)
        store.pushWard.setNotifyEnabled(next)
    }

    @objc private func togglePushWardWidget() {
        store.pushWard.setWidgetSyncEnabled(!store.pushWard.config.syncWidget)
    }

    @objc private func selectCompactStyleProject() {
        store.pushWard.setCompactStyle(.projectFirst)
    }

    @objc private func selectCompactStyleMatrix() {
        store.pushWard.setCompactStyle(.agentMatrix)
    }

    @objc private func previewStyleProjectOnPhone() {
        store.pushWard.sendTestToPhone(styleOverride: .projectFirst, notify: true)
    }

    @objc private func previewStyleMatrixOnPhone() {
        store.pushWard.sendTestToPhone(styleOverride: .agentMatrix, notify: true)
    }

    @objc private func sendPushWardTest() {
        store.pushWard.sendTestToPhone()
    }

    @objc private func configurePushWardKey() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "配置 PushWard API Key"
        alert.informativeText = "填入 iPhone 端 PushWard 的 Integration Key（hlk_ 开头），即可在手机灵动岛实时同步运行中任务并接收 AI 回复摘要通知。"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        input.placeholderString = "hlk_..."
        input.stringValue = store.pushWard.config.apiKey
        alert.accessoryView = input

        if alert.runModal() == .alertFirstButtonReturn {
            store.pushWard.updateAPIKey(input.stringValue)
        }
    }

    @objc private func toggleFeishuCards() {
        store.feishu.setEnabled(!store.feishu.config.enabled)
    }

    @objc private func toggleFeishuComplete() {
        store.feishu.setNotifyOnComplete(!store.feishu.config.notifyOnComplete)
    }

    @objc private func toggleFeishuProgress() {
        store.feishu.setNotifyOnProgress(!store.feishu.config.notifyOnProgress)
    }

    @objc private func toggleFeishuWaiting() {
        store.feishu.setNotifyOnWaiting(!store.feishu.config.notifyOnWaiting)
    }

    @objc private func toggleFeishuAnimatedHUD() {
        store.feishu.setAnimatedHUD(!store.feishu.config.animatedHUD)
    }

    @objc private func toggleFeishuMedia() {
        store.feishu.setAttachResultMedia(!store.feishu.config.attachResultMedia)
    }

    @objc private func toggleFeishuReply() {
        store.feishu.setBidirectionalReply(!store.feishu.config.bidirectionalReply)
        store.feishuBridge?.refreshConnectionState()
    }

    @objc private func openCardCallbackSetup() {
        if let s = store.feishuBridge?.cardCallbackSetupURL, let url = URL(string: s) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func sendFeishuTestCard() {
        store.feishu.sendTestCard(runningCount: store.runningCount)
    }

    @objc private func sendFeishuMultiThemeShowcase() {
        store.feishu.sendMultiAgentThemeShowcase()
    }

    @objc private func configureFeishuTarget() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "配置飞书机器人推送目标"
        alert.informativeText = "默认无需填 Webhook，填入你的飞书 open_id 即可通过本机 lark-cli 机器人私聊推送。如果你想改推到某个飞书群，也可以在第一行填入群自定义机器人 Webhook URL。"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 92))

        let lbl1 = NSTextField(labelWithString: "群机器人 Webhook URL（留空则走本机机器人私聊）：")
        lbl1.frame = NSRect(x: 0, y: 72, width: 340, height: 16)
        container.addSubview(lbl1)

        let webhookInput = NSTextField(frame: NSRect(x: 0, y: 46, width: 340, height: 24))
        webhookInput.placeholderString = "https://open.feishu.cn/open-apis/bot/v2/hook/...（可选）"
        webhookInput.stringValue = store.feishu.config.webhookURL
        container.addSubview(webhookInput)

        let lbl2 = NSTextField(labelWithString: "私聊接收人 open_id：")
        lbl2.frame = NSRect(x: 0, y: 26, width: 340, height: 16)
        container.addSubview(lbl2)

        let openIdInput = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        openIdInput.placeholderString = "ou_..."
        openIdInput.stringValue = store.feishu.config.userOpenId
        container.addSubview(openIdInput)

        alert.accessoryView = container

        if alert.runModal() == .alertFirstButtonReturn {
            store.feishu.updateTarget(webhookURL: webhookInput.stringValue, userOpenId: openIdInput.stringValue)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.feishuBridge?.stop()
    }

    @objc private func quitApp() {
        store.feishuBridge?.stop()
        NSApp.terminate(nil)
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        store.checkHooksStatus()

        let header = NSMenuItem(
            title: "NotchAgent · \(store.displayedSessions.count) 个在线（\(store.runningCount) 运行中）",
            action: nil,
            keyEquivalent: ""
        )
        header.isEnabled = false
        menu.addItem(header)

        let hookStatus = NSMenuItem(
            title: store.hooksInstalled ? "Claude / Codex Hooks：已挂载 ✓" : "Claude / Codex Hooks：未挂载",
            action: nil,
            keyEquivalent: ""
        )
        hookStatus.isEnabled = false
        menu.addItem(hookStatus)

        let pwStatusText: String
        if !store.pushWard.isConfigured {
            pwStatusText = "iPhone 灵动岛：未配置 Key"
        } else if !store.pushWard.config.enabled {
            pwStatusText = "iPhone 灵动岛：已暂停"
        } else {
            pwStatusText = "iPhone 灵动岛：已开启 ✓（\(store.pushWard.lastSyncNote)）"
        }
        let pwStatusItem = NSMenuItem(title: pwStatusText, action: nil, keyEquivalent: "")
        pwStatusItem.isEnabled = false
        menu.addItem(pwStatusItem)

        let feishuStatusText: String
        if !store.feishu.isReady {
            feishuStatusText = "飞书卡片：未就绪"
        } else if !store.feishu.config.enabled {
            feishuStatusText = "飞书卡片：已暂停"
        } else {
            feishuStatusText = "飞书卡片：\(store.feishu.channelDisplayLabel) ✓（\(store.feishu.lastSendNote)）"
        }
        let fsCardStatusItem = NSMenuItem(title: feishuStatusText, action: nil, keyEquivalent: "")
        fsCardStatusItem.isEnabled = false
        menu.addItem(fsCardStatusItem)

        menu.addItem(.separator())

        let expandItem = NSMenuItem(
            title: store.phase == .expanded ? "收起刘海面板" : "展开刘海面板",
            action: #selector(toggleExpand),
            keyEquivalent: "e"
        )
        expandItem.target = self
        menu.addItem(expandItem)

        if store.unreadCompletedCount > 0 {
            let readAll = NSMenuItem(
                title: "全部已完成标记已读（\(store.unreadCompletedCount)）",
                action: #selector(markAllRead),
                keyEquivalent: "r"
            )
            readAll.target = self
            menu.addItem(readAll)
        }

        let demoItem = NSMenuItem(
            title: store.demoModeEnabled ? "关闭 6 卡翻页演示（切回真实监测）" : "开启 6 卡翻页演示模式",
            action: #selector(toggleDemoMode),
            keyEquivalent: "d"
        )
        demoItem.target = self
        menu.addItem(demoItem)

        menu.addItem(.separator())

        let testMenu = NSMenu()
        let tests: [(String, Selector)] = [
            ("Claude Code 完成动画", #selector(testClaudeDone)),
            ("Codex CLI 完成动画", #selector(testCodexDone)),
            ("Antigravity 完成动画", #selector(testAgyDone)),
            ("WorkBuddy 待授权提醒", #selector(testWorkBuddyAlert))
        ]
        for (title, sel) in tests {
            let mi = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            mi.target = self
            testMenu.addItem(mi)
        }
        let testParent = NSMenuItem(title: "测试弹出动画", action: nil, keyEquivalent: "")
        testParent.submenu = testMenu
        menu.addItem(testParent)

        menu.addItem(.separator())

        let phoneMenu = NSMenu()
        let syncToggle = NSMenuItem(title: "同步运行中任务到 iPhone 灵动岛", action: #selector(togglePushWardSync), keyEquivalent: "")
        syncToggle.target = self
        syncToggle.state = (store.pushWard.config.enabled && store.pushWard.isConfigured) ? .on : .off
        phoneMenu.addItem(syncToggle)

        let notifyToggle = NSMenuItem(title: "任务完成 / 待确认时推送回复摘要", action: #selector(togglePushWardNotify), keyEquivalent: "")
        notifyToggle.target = self
        notifyToggle.state = (store.pushWard.config.notifyOnComplete || store.pushWard.config.notifyOnWaiting) ? .on : .off
        phoneMenu.addItem(notifyToggle)

        let widgetToggle = NSMenuItem(title: "同步 iPhone 桌面常驻小组件 (Widget)", action: #selector(togglePushWardWidget), keyEquivalent: "")
        widgetToggle.target = self
        widgetToggle.state = store.pushWard.config.syncWidget ? .on : .off
        phoneMenu.addItem(widgetToggle)

        phoneMenu.addItem(.separator())

        let styleHeader = NSMenuItem(title: "灵动岛收起态信息排法（点击即刻切换）", action: nil, keyEquivalent: "")
        styleHeader.isEnabled = false
        phoneMenu.addItem(styleHeader)

        let style1Item = NSMenuItem(
            title: CompactIslandStyle.projectFirst.menuTitle,
            action: #selector(selectCompactStyleProject),
            keyEquivalent: ""
        )
        style1Item.target = self
        style1Item.state = store.pushWard.config.compactStyle == .projectFirst ? .on : .off
        phoneMenu.addItem(style1Item)

        let style2Item = NSMenuItem(
            title: CompactIslandStyle.agentMatrix.menuTitle,
            action: #selector(selectCompactStyleMatrix),
            keyEquivalent: ""
        )
        style2Item.target = self
        style2Item.state = store.pushWard.config.compactStyle == .agentMatrix ? .on : .off
        phoneMenu.addItem(style2Item)

        phoneMenu.addItem(.separator())

        let preview1Item = NSMenuItem(title: "推送实测到 iPhone：预览排法 1（项目名 + 2▶1✓）", action: #selector(previewStyleProjectOnPhone), keyEquivalent: "")
        preview1Item.target = self
        preview1Item.isEnabled = store.pushWard.isConfigured
        phoneMenu.addItem(preview1Item)

        let preview2Item = NSMenuItem(title: "推送实测到 iPhone：预览排法 2（C1X1 + 2▶1✓）", action: #selector(previewStyleMatrixOnPhone), keyEquivalent: "")
        preview2Item.target = self
        preview2Item.isEnabled = store.pushWard.isConfigured
        phoneMenu.addItem(preview2Item)

        let configKeyItem = NSMenuItem(title: "配置 PushWard API Key…", action: #selector(configurePushWardKey), keyEquivalent: "")
        configKeyItem.target = self
        phoneMenu.addItem(configKeyItem)

        let phoneParent = NSMenuItem(title: "iPhone 灵动岛同步 (PushWard)", action: nil, keyEquivalent: "")
        phoneParent.submenu = phoneMenu
        menu.addItem(phoneParent)

        let feishuMenu = NSMenu()
        let fsEnableItem = NSMenuItem(title: "启用飞书 Card 2.0 机器人推送", action: #selector(toggleFeishuCards), keyEquivalent: "")
        fsEnableItem.target = self
        fsEnableItem.state = (store.feishu.config.enabled && store.feishu.isReady) ? .on : .off
        feishuMenu.addItem(fsEnableItem)

        let fsDoneItem = NSMenuItem(title: "任务完成时发送结果摘要卡片", action: #selector(toggleFeishuComplete), keyEquivalent: "")
        fsDoneItem.target = self
        fsDoneItem.state = store.feishu.config.notifyOnComplete ? .on : .off
        feishuMenu.addItem(fsDoneItem)

        let fsProgressItem = NSMenuItem(title: "中途阶段汇报发「进行中」进展卡（不误报完成）", action: #selector(toggleFeishuProgress), keyEquivalent: "")
        fsProgressItem.target = self
        fsProgressItem.state = store.feishu.config.notifyOnProgress ? .on : .off
        feishuMenu.addItem(fsProgressItem)

        let fsWaitItem = NSMenuItem(title: "卡住选择 / 权限审批时发远程交互卡片", action: #selector(toggleFeishuWaiting), keyEquivalent: "")
        fsWaitItem.target = self
        fsWaitItem.state = store.feishu.config.notifyOnWaiting ? .on : .off
        feishuMenu.addItem(fsWaitItem)

        let fsAnimItem = NSMenuItem(title: "卡片内嵌动态刘海像素卡带 HUD", action: #selector(toggleFeishuAnimatedHUD), keyEquivalent: "")
        fsAnimItem.target = self
        fsAnimItem.state = store.feishu.config.animatedHUD ? .on : .off
        feishuMenu.addItem(fsAnimItem)

        let fsMediaItem = NSMenuItem(title: "自动附带产出图片 / 可播放视频", action: #selector(toggleFeishuMedia), keyEquivalent: "")
        fsMediaItem.target = self
        fsMediaItem.state = store.feishu.config.attachResultMedia ? .on : .off
        feishuMenu.addItem(fsMediaItem)

        let bridge = store.feishuBridge
        let replyTitle: String
        if !store.feishu.config.bidirectionalReply {
            replyTitle = "回复卡片指挥 Agent（已关闭）"
        } else if bridge?.isMessageStreamConnected == true {
            let busy = (bridge?.activeRemoteTasks ?? 0) > 0 ? " · \(bridge!.activeRemoteTasks) 个远程任务执行中" : ""
            replyTitle = "回复卡片指挥 Agent（已连接 ✓\(busy)）"
        } else {
            replyTitle = "回复卡片指挥 Agent（连接中…）"
        }
        let fsReplyItem = NSMenuItem(title: replyTitle, action: #selector(toggleFeishuReply), keyEquivalent: "")
        fsReplyItem.target = self
        fsReplyItem.state = store.feishu.config.bidirectionalReply ? .on : .off
        feishuMenu.addItem(fsReplyItem)

        if store.feishu.config.bidirectionalReply {
            if store.feishu.isCardCallbackSubscribed {
                let ok = NSMenuItem(title: "卡片内输入框 / 一键允许按钮：已启用 ✓", action: nil, keyEquivalent: "")
                ok.isEnabled = false
                feishuMenu.addItem(ok)
            } else if bridge?.cardCallbackSetupURL != nil {
                let setup = NSMenuItem(title: "开通卡片内输入框（扫码订阅卡片回调）…", action: #selector(openCardCallbackSetup), keyEquivalent: "")
                setup.target = self
                feishuMenu.addItem(setup)
            }
        }

        feishuMenu.addItem(.separator())

        let fsTestItem = NSMenuItem(title: "发送单张实测卡片（Claude 陶土橙）", action: #selector(sendFeishuTestCard), keyEquivalent: "")
        fsTestItem.target = self
        fsTestItem.isEnabled = store.feishu.isReady
        feishuMenu.addItem(fsTestItem)

        let fsShowcaseItem = NSMenuItem(title: "发送多 Agent 主题对比集（Claude / Codex / AGY）", action: #selector(sendFeishuMultiThemeShowcase), keyEquivalent: "")
        fsShowcaseItem.target = self
        fsShowcaseItem.isEnabled = store.feishu.isReady
        feishuMenu.addItem(fsShowcaseItem)

        let fsConfigItem = NSMenuItem(title: "配置推送目标（私聊 / 群 Webhook）…", action: #selector(configureFeishuTarget), keyEquivalent: "")
        fsConfigItem.target = self
        feishuMenu.addItem(fsConfigItem)

        let feishuParent = NSMenuItem(title: "飞书机器人卡片通知", action: nil, keyEquivalent: "")
        feishuParent.submenu = feishuMenu
        menu.addItem(feishuParent)

        menu.addItem(.separator())

        let soundItem = NSMenuItem(title: "完成时播放轻提示音", action: #selector(toggleSound), keyEquivalent: "")
        soundItem.target = self
        soundItem.state = store.soundEnabled ? .on : .off
        menu.addItem(soundItem)

        let fsItem = NSMenuItem(title: "全屏看视频自动隐藏", action: #selector(toggleFullscreenHide), keyEquivalent: "")
        fsItem.target = self
        fsItem.state = store.hideInFullscreen ? .on : .off
        menu.addItem(fsItem)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 NotchAgent", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
