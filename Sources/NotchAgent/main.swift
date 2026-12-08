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

    @objc private func quitApp() {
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
