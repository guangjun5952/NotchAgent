import SwiftUI

// MARK: - Shared Exact Geometry (Synced 1:1 between NotchPanel Hitbox & SwiftUI Layout)

enum NotchLayout {
    static let cardWidth: CGFloat = 278
    static let cardHeight: CGFloat = 132
    static let gridSpacing: CGFloat = 11
    static let horizontalPadding: CGFloat = 18

    static func islandSize(
        phase: IslandPhase,
        sessionCount: Int,
        barHeight: CGFloat,
        hasPhysicalNotch: Bool,
        isToastAlert: Bool
    ) -> CGSize {
        switch phase {
        case .sleep:
            return CGSize(width: hasPhysicalNotch ? 196 : 168, height: barHeight)
        case .idle:
            return CGSize(width: 396, height: barHeight)
        case .expanded:
            if sessionCount == 0 {
                return CGSize(width: 480, height: barHeight + 144)
            }
            // Exact fit: 1 card = compact 1-column frame; 2+ cards = 2-column frame
            let width: CGFloat = sessionCount == 1
                ? (cardWidth + horizontalPadding * 2) // 314pt compact!
                : (cardWidth * 2 + gridSpacing + horizontalPadding * 2) // 603pt
            let rows = sessionCount <= 2 ? 1 : 2
            let cardsH = CGFloat(rows) * cardHeight + CGFloat(max(0, rows - 1)) * gridSpacing
            let pagerH: CGFloat = sessionCount > 4 ? 26 : 0
            return CGSize(width: width, height: barHeight + 48 + cardsH + pagerH + 16)
        case .toast:
            return CGSize(width: isToastAlert ? 496 : 476, height: barHeight + 78)
        }
    }
}

// MARK: - Apple Concave Bezel Fillet Shape (Merges Notch Seamlessly into Top Screen Edge)

struct ConcaveFilletShape: Shape {
    let isLeft: Bool

    func path(in rect: CGRect) -> Path {
        var p = Path()
        if isLeft {
            p.move(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: rect.maxX, y: 0))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addQuadCurve(to: CGPoint(x: 0, y: 0), control: CGPoint(x: rect.maxX, y: 0))
            p.closeSubpath()
        } else {
            p.move(to: CGPoint(x: rect.maxX, y: 0))
            p.addLine(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: 0, y: rect.maxY))
            p.addQuadCurve(to: CGPoint(x: rect.maxX, y: 0), control: CGPoint(x: 0, y: 0))
            p.closeSubpath()
        }
        return p
    }
}

struct BottomRoundedRect: Shape {
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let r = min(radius, min(rect.width / 2, rect.height))
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.maxY - r),
            radius: r,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.maxY - r),
            radius: r,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        p.closeSubpath()
        return p
    }
}

// MARK: - Main Unified Pure-Black Notch Root View

struct NotchIslandRootView: View {
    @ObservedObject var store: AgentMonitorStore
    let screenID: UInt32
    let barHeight: CGFloat
    let hasPhysicalNotch: Bool

    @State private var toastBarProgress: CGFloat = 1.0
    @State private var currentPage: Int = 0
    @State private var dragOffset: CGFloat = 0

    private var localPhase: IslandPhase {
        store.phase(for: screenID)
    }

    private var currentSize: CGSize {
        NotchLayout.islandSize(
            phase: localPhase,
            sessionCount: store.displayedSessions.count,
            barHeight: barHeight,
            hasPhysicalNotch: hasPhysicalNotch,
            isToastAlert: store.activeToast?.isAlert ?? false
        )
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.18)) { timeline in
            let tick = Int(timeline.date.timeIntervalSinceReferenceDate / 0.18)

            VStack(spacing: 0) {
                if localPhase != .sleep {
                    HStack(alignment: .top, spacing: 0) {
                        ConcaveFilletShape(isLeft: true)
                            .fill(Color.black)
                            .frame(width: 10, height: 10)

                        islandCore(tick: tick)

                        ConcaveFilletShape(isLeft: false)
                            .fill(Color.black)
                            .frame(width: 10, height: 10)
                    }
                    .transition(.opacity)
                }
                Spacer(minLength: 0)
            }
            .frame(width: NotchWindowController.canvasWidth, height: NotchWindowController.canvasHeight, alignment: .top)
            .animation(.easeInOut(duration: 0.25), value: localPhase == .sleep)
        }
        .onChange(of: store.activeToast?.id) { _, _ in
            guard let toast = store.activeToast else { return }
            toastBarProgress = 1.0
            withAnimation(.linear(duration: toast.duration)) {
                toastBarProgress = 0.0
            }
        }
        .onChange(of: store.displayedSessions.count) { _, _ in
            let maxPage = max(0, store.pageCount - 1)
            if currentPage > maxPage {
                currentPage = maxPage
            }
        }
    }

    private var bottomCornerRadius: CGFloat {
        switch localPhase {
        case .sleep: return 11
        case .idle: return 12
        case .expanded: return 24
        case .toast: return 20
        }
    }

    private var showDropShadow: Bool {
        localPhase == .expanded || localPhase == .toast
    }

    private func islandCore(tick: Int) -> some View {
        ZStack(alignment: .top) {
            BottomRoundedRect(radius: bottomCornerRadius)
                .fill(Color.black)
                .overlay(
                    BottomRoundedRect(radius: bottomCornerRadius)
                        .stroke(borderStrokeColor, lineWidth: showDropShadow ? 1 : 0)
                )

            if !hasPhysicalNotch {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(hex: 0x263144), Color(hex: 0x0A0D13), .black],
                            center: UnitPoint(x: 0.38, y: 0.36),
                            startRadius: 0.5,
                            endRadius: 5
                        )
                    )
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Color.white.opacity(0.05), lineWidth: 1))
                    .frame(height: barHeight)
            }

            if localPhase == .idle {
                HStack(spacing: 0) {
                    IdleLeftGlyphWing(sessions: store.displayedSessions, tick: tick)
                    Spacer(minLength: 132)
                    IdleRightKineticWing(sessions: store.displayedSessions, tick: tick)
                }
                .padding(.horizontal, 14)
                .frame(height: barHeight)
                .transition(.opacity)
            }

            if localPhase == .expanded {
                expandedContent(tick: tick)
                    .transition(.opacity.combined(with: .offset(y: -4)))
            }

            if localPhase == .toast, let toast = store.activeToast {
                toastContent(toast: toast, tick: tick)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .frame(width: currentSize.width, height: currentSize.height, alignment: .top)
        .clipShape(BottomRoundedRect(radius: bottomCornerRadius))
        .shadow(
            color: showDropShadow ? Color.black.opacity(0.55) : .clear,
            radius: showDropShadow ? 26 : 0,
            x: 0,
            y: showDropShadow ? 14 : 0
        )
        .animation(.spring(response: 0.40, dampingFraction: 0.80), value: localPhase)
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: store.displayedSessions.count)
        .onTapGesture {
            if localPhase == .idle || localPhase == .sleep {
                store.toggleExpandedManually(on: screenID)
            }
        }
    }

    private var borderStrokeColor: Color {
        if localPhase == .toast, let toast = store.activeToast, toast.isAlert {
            return Color(hex: 0xFF453A).opacity(0.55)
        }
        return Color.white.opacity(0.11)
    }

    // MARK: - Expanded Panel Content (Exact Count, Zero Filler, Drag-to-Page When > 4)

    private func expandedContent(tick: Int) -> some View {
        let list = store.displayedSessions
        let pages = max(1, Int(ceil(Double(list.count) / 4.0)))
        let safePage = min(currentPage, pages - 1)
        let innerWidth = currentSize.width - NotchLayout.horizontalPadding * 2

        return VStack(spacing: 0) {
            Spacer().frame(height: barHeight + 2)

            // Compact Status Header
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(list.isEmpty ? Color(hex: 0x52525B) : Color(hex: 0x00C48C))
                        .frame(width: 6, height: 6)
                    Text(list.isEmpty ? "STANDBY" : "\(list.count) ACTIVE")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color(hex: 0xF4F4F5))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Color(hex: 0x161618))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.09), lineWidth: 1))

                if list.count != 1 {
                    Text(statusSummaryText)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(Color(hex: 0x7C7C85))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if store.demoModeEnabled {
                    Text("DEMO")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color(hex: 0xD97757))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color(hex: 0x241712))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }

                if store.unreadCompletedCount > 0 {
                    Button(action: { store.markAllCompletedRead() }) {
                        Text("全部已读")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(Color(hex: 0x00C48C))
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 3.5)
                            .background(Color(hex: 0x0F221C))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: 0x00C48C).opacity(0.35), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }

                Button(action: { store.togglePin() }) {
                    Text(store.isPinned ? "PINNED" : "PIN")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(store.isPinned ? Color(hex: 0x09090B) : Color(hex: 0xA1A1AA))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(store.isPinned ? Color(hex: 0xF4F4F5) : Color(hex: 0x161618))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.09), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 11)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            }
            .padding(.bottom, 12)

            if list.isEmpty {
                emptyStateView
            } else {
                // Paginated Horizontal Deck (Draggable when > 4 cards!)
                let pageRows = list.count <= 2 ? 1 : 2
                let deckHeight = CGFloat(pageRows) * NotchLayout.cardHeight + CGFloat(max(0, pageRows - 1)) * NotchLayout.gridSpacing

                GeometryReader { _ in
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<pages, id: \.self) { pageIdx in
                            let start = pageIdx * 4
                            let end = min(start + 4, list.count)
                            let slice = Array(list[start..<end])
                            pageGrid(sessions: slice, startIndex: start, tick: tick, totalCount: list.count)
                                .frame(width: innerWidth, height: deckHeight, alignment: .topLeading)
                        }
                    }
                    .offset(x: -CGFloat(safePage) * innerWidth + dragOffset)
                    .animation(.spring(response: 0.36, dampingFraction: 0.84), value: safePage)
                    .animation(.interactiveSpring(response: 0.25, dampingFraction: 0.85), value: dragOffset)
                }
                .frame(width: innerWidth, height: deckHeight)
                .clipped()
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 16)
                        .onChanged { value in
                            guard pages > 1 else { return }
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            let dx = value.translation.width
                            // Rubber-band resistance at first & last page boundaries
                            if (safePage == 0 && dx > 0) || (safePage == pages - 1 && dx < 0) {
                                dragOffset = dx * 0.28
                            } else {
                                dragOffset = dx
                            }
                        }
                        .onEnded { value in
                            guard pages > 1 else {
                                dragOffset = 0
                                return
                            }
                            let threshold: CGFloat = 46
                            let predicted = value.predictedEndTranslation.width
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                                if (value.translation.width < -threshold || predicted < -120) && safePage < pages - 1 {
                                    currentPage = safePage + 1
                                } else if (value.translation.width > threshold || predicted > 120) && safePage > 0 {
                                    currentPage = safePage - 1
                                }
                                dragOffset = 0
                            }
                        }
                )

                // Interactive Pagination Dots (ONLY shown when > 4 active agents!)
                if pages > 1 {
                    HStack(spacing: 7) {
                        ForEach(0..<pages, id: \.self) { idx in
                            Button(action: {
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                    currentPage = idx
                                }
                            }) {
                                Capsule()
                                    .fill(idx == safePage ? Color.white.opacity(0.92) : Color.white.opacity(0.24))
                                    .frame(width: idx == safePage ? 16 : 5.5, height: 5.5)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(height: 24)
                    .padding(.top, 4)
                }
            }
        }
        .padding(.horizontal, NotchLayout.horizontalPadding)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private func pageGrid(sessions: [AgentSession], startIndex: Int, tick: Int, totalCount: Int) -> some View {
        let cols: [GridItem] = totalCount == 1
            ? [GridItem(.fixed(NotchLayout.cardWidth))]
            : [
                GridItem(.fixed(NotchLayout.cardWidth), spacing: NotchLayout.gridSpacing),
                GridItem(.fixed(NotchLayout.cardWidth), spacing: NotchLayout.gridSpacing)
            ]

        LazyVGrid(columns: cols, alignment: .leading, spacing: NotchLayout.gridSpacing) {
            ForEach(Array(sessions.enumerated()), id: \.element.id) { localIdx, session in
                CartridgeCard3D(
                    session: session,
                    tick: tick,
                    index: startIndex + localIdx,
                    onTapCard: {
                        TerminalFocus.focus(
                            appName: session.terminalApp,
                            tty: session.tty,
                            projectName: session.project,
                            workingDirectory: session.workingDirectory
                        )
                        if session.status == .completed && session.isUnreadCompleted {
                            store.markSessionRead(session)
                        }
                    },
                    onApprove: {
                        store.approveSession(session)
                    }
                )
            }
        }
    }

    private var statusSummaryText: String {
        if store.displayedSessions.isEmpty {
            return "当前没有运行中的 AI"
        }
        var parts: [String] = []
        if store.runningCount > 0 { parts.append("\(store.runningCount) 运行中") }
        if store.waitingCount > 0 { parts.append("\(store.waitingCount) 待授权") }
        if store.unreadCompletedCount > 0 { parts.append("\(store.unreadCompletedCount) 已完成未读") }
        if parts.isEmpty { parts.append("在线待命") }
        if store.pageCount > 1 { parts.append("可左右拖拽翻页") }
        return parts.joined(separator: " · ")
    }

    private var emptyStateView: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("正在静默监听本机 AI Agent")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                Text("打开 Claude Code、Codex、Antigravity 或 WorkBuddy 后会自动亮起")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: 0x80808A))
            }
            Spacer()
            Button(action: { store.toggleDemoMode() }) {
                Text("6 卡翻页演示")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6.5)
                    .background(Color(hex: 0xF4F4F5))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Color(hex: 0x141416))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    // MARK: - Unified Completion / Alert Toast View

    private func toastContent(toast: NotchToast, tick: Int) -> some View {
        let accent = toast.isAlert ? Color(hex: 0xFF453A) : toast.brand.primaryColor
        return ZStack(alignment: .bottomLeading) {
            VStack(spacing: 0) {
                Spacer().frame(height: barHeight + 4)

                HStack(spacing: 13) {
                    ToastPixelScreen(brand: toast.brand, isAlert: toast.isAlert, tick: tick)

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 6) {
                            BrandLogoView(brand: toast.brand, size: 12.5)
                            Text(toast.kicker)
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(accent)
                        }
                        Text(toast.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(toast.subtitle)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(Color(hex: 0x8B8B94))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    HStack(spacing: 7) {
                        if toast.isAlert {
                            Button(action: { store.dismissToast() }) {
                                Text("忽略")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6.5)
                                    .background(Color(hex: 0x1E1E22))
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }

                        Button(action: {
                            TerminalFocus.focus(
                                appName: toast.terminalApp,
                                tty: toast.tty,
                                projectName: toast.projectName,
                                workingDirectory: toast.workingDirectory
                            )
                            store.markToastReadAndDismiss(toast)
                        }) {
                            Text(toast.isAlert ? "去确认 ↗" : "查看 ↗")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(toast.isAlert ? .white : .black)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6.5)
                                .background(toast.isAlert ? Color(hex: 0xFF453A) : Color(hex: 0xF4F4F5))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)

                Spacer(minLength: 10)
            }

            GeometryReader { g in
                Rectangle()
                    .fill(accent)
                    .frame(width: g.size.width * toastBarProgress, height: 2.5)
            }
            .frame(height: 2.5)
        }
    }
}
