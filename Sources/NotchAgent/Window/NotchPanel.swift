import AppKit
import SwiftUI
import Combine

extension NSScreen {
    var displayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

@MainActor
final class NotchWindowController {
    private struct ScreenNotchEntry {
        let screenID: UInt32
        let screen: NSScreen
        let panel: NotchOverlayPanel
        let barHeight: CGFloat
        let hasPhysicalNotch: Bool
    }

    private let store: AgentMonitorStore
    private var entries: [UInt32: ScreenNotchEntry] = [:]
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()

    static let canvasWidth: CGFloat = 660
    static let canvasHeight: CGFloat = 460

    init(store: AgentMonitorStore) {
        self.store = store
    }

    func show() {
        rebuildPanelsForAllScreens()
        installMouseMonitors()
        observeScreenAndState()
        evaluatePointerPosition()
    }

    func screenIDUnderMouse() -> UInt32? {
        let loc = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(loc) })?.displayID
            ?? NSScreen.main?.displayID
            ?? NSScreen.screens.first?.displayID
    }

    private func rebuildPanelsForAllScreens() {
        // Close existing panels cleanly
        for entry in entries.values {
            entry.panel.orderOut(nil)
            entry.panel.close()
        }
        entries.removeAll()

        for screen in NSScreen.screens {
            let sid = screen.displayID
            let (barHeight, hasNotch) = metrics(for: screen)

            let panel = NotchOverlayPanel(
                contentRect: frameForPanel(on: screen),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )

            let rootView = NotchIslandRootView(
                store: store,
                screenID: sid,
                barHeight: barHeight,
                hasPhysicalNotch: hasNotch
            )
            let hosting = NSHostingView(rootView: rootView)
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            panel.contentView = hosting
            panel.orderFrontRegardless()

            entries[sid] = ScreenNotchEntry(
                screenID: sid,
                screen: screen,
                panel: panel,
                barHeight: barHeight,
                hasPhysicalNotch: hasNotch
            )
        }
    }

    private func metrics(for screen: NSScreen) -> (barHeight: CGFloat, hasNotch: Bool) {
        let topInset = screen.safeAreaInsets.top
        let rawMenuBar = screen.frame.maxY - screen.visibleFrame.maxY
        if topInset > 0 {
            return (topInset, true)
        } else if rawMenuBar >= 20 && rawMenuBar <= 48 {
            return (rawMenuBar, false)
        } else {
            return (31, false)
        }
    }

    private func frameForPanel(on screen: NSScreen) -> NSRect {
        let x = screen.frame.midX - Self.canvasWidth / 2
        let y = screen.frame.maxY - Self.canvasHeight
        return NSRect(x: x, y: y, width: Self.canvasWidth, height: Self.canvasHeight)
    }

    private func activeNotchScreenRect(for entry: ScreenNotchEntry) -> NSRect {
        let localPhase = store.phase(for: entry.screenID)
        let size = islandSize(for: localPhase, barHeight: entry.barHeight, hasPhysicalNotch: entry.hasPhysicalNotch)
        let x = entry.screen.frame.midX - size.width / 2
        let y = entry.screen.frame.maxY - size.height
        let pad: CGFloat = (localPhase == .expanded || localPhase == .toast) ? 6 : 2
        return NSRect(x: x - pad, y: y - pad, width: size.width + pad * 2, height: size.height + pad)
    }

    private func islandSize(for phase: IslandPhase, barHeight: CGFloat, hasPhysicalNotch: Bool) -> CGSize {
        NotchLayout.islandSize(
            phase: phase,
            sessionCount: store.displayedSessions.count,
            barHeight: barHeight,
            hasPhysicalNotch: hasPhysicalNotch,
            isToastAlert: store.activeToast?.isAlert ?? false
        )
    }

    private func installMouseMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.evaluatePointerPosition()
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            Task { @MainActor in
                self?.evaluatePointerPosition()
            }
            return event
        }
    }

    private func evaluatePointerPosition() {
        let mouseLoc = NSEvent.mouseLocation
        var hoveredEntryID: UInt32? = nil

        for entry in entries.values {
            let localPhase = store.phase(for: entry.screenID)

            // Completely invisible & click-through when sleeping (no AI running)
            if localPhase == .sleep {
                entry.panel.alphaValue = 0
                entry.panel.ignoresMouseEvents = true
                continue
            }

            // Independent per-screen fullscreen auto-hide check
            if store.hideInFullscreen {
                let menuBarGone = !entry.hasPhysicalNotch && abs(entry.screen.frame.maxY - entry.screen.visibleFrame.maxY) < 2
                entry.panel.alphaValue = menuBarGone ? 0 : 1
                if menuBarGone {
                    entry.panel.ignoresMouseEvents = true
                    continue
                }
            } else {
                entry.panel.alphaValue = 1
            }

            let hitRect = activeNotchScreenRect(for: entry)
            let inside = hitRect.contains(mouseLoc)
            entry.panel.ignoresMouseEvents = !inside
            if inside {
                hoveredEntryID = entry.screenID
            }
        }

        if let hitID = hoveredEntryID {
            store.handleMouseEntered(on: hitID)
        } else {
            store.handleMouseExitedAll()
        }
    }

    private func observeScreenAndState() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.rebuildPanelsForAllScreens()
                self?.evaluatePointerPosition()
            }
        }

        store.$phase
            .combineLatest(store.$expandedScreenID, store.$demoModeEnabled)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _ in
                self?.evaluatePointerPosition()
            }
            .store(in: &cancellables)
    }

    deinit {
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m) }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m) }
        if let o = screenObserver { NotificationCenter.default.removeObserver(o) }
    }
}

final class NotchOverlayPanel: NSPanel {
    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        self.isFloatingPanel = true
        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        self.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = true
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        self.acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
