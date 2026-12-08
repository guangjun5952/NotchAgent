import SwiftUI

struct CartridgeCard3D: View {
    let session: AgentSession
    let tick: Int
    let index: Int
    let onTapCard: () -> Void
    let onApprove: () -> Void

    @State private var isHovered: Bool = false
    @State private var pointerNormalized: CGPoint = CGPoint(x: 0.5, y: 0.5)
    @State private var rimAngle: Double = 0
    @State private var sweepPhase: CGFloat = -0.35

    // Locked most-restrained director specs
    private let maxTiltDegrees: Double = 5.0
    private let restrainedGlowOpacity: Double = 0.38

    private var isRunning: Bool { session.status == .running }
    private var isWaiting: Bool { session.status == .waiting }
    private var isUnreadDone: Bool { session.status == .completed && session.isUnreadCompleted }
    private var isPaused: Bool { session.status == .paused || session.status == .idle }

    private var pitchX: Double {
        guard isHovered else { return 0 }
        return -((pointerNormalized.y - 0.5) * 2.0) * maxTiltDegrees
    }

    private var rollY: Double {
        guard isHovered else { return 0 }
        return ((pointerNormalized.x - 0.5) * 2.0) * maxTiltDegrees
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // 1pt matte bezel shell + ultra-restrained running chamfer rim light
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(borderBaseColor)

                if isRunning {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            AngularGradient(
                                gradient: Gradient(stops: [
                                    .init(color: .clear, location: 0.0),
                                    .init(color: .clear, location: 0.72),
                                    .init(color: session.brand.primaryColor.opacity(0.85), location: 0.88),
                                    .init(color: .white.opacity(0.42), location: 0.94),
                                    .init(color: .clear, location: 1.0)
                                ]),
                                center: .center,
                                angle: .degrees(rimAngle)
                            )
                        )
                        .opacity(restrainedGlowOpacity)
                }

                // Inner solid matte hardware core (1pt inset)
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(innerBackground)

                    // Calm 1pt top-lip hairline glow ONLY when running
                    if isRunning {
                        Rectangle()
                            .fill(session.brand.primaryColor.opacity(0.36))
                            .frame(height: 1)
                            .padding(.horizontal, 16)
                            .shadow(color: session.brand.primaryColor.opacity(0.32), radius: 5, x: 0, y: 1)
                    }

                    // Pointer-tracked whisper-subtle brushed specular sheen
                    if isHovered {
                        RadialGradient(
                            colors: [Color.white.opacity(0.065), .clear],
                            center: UnitPoint(x: pointerNormalized.x, y: pointerNormalized.y),
                            startRadius: 4,
                            endRadius: 130
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .allowsHitTesting(false)
                    }

                    cardContent
                }
                .padding(1)
            }
            .shadow(
                color: Color.black.opacity(isHovered ? 0.68 : 0.36),
                radius: isHovered ? 16 : 8,
                x: isHovered ? CGFloat(-rollY * 0.9) : 0,
                y: isHovered ? CGFloat(8 + pitchX * 0.6) : 4
            )
            .scaleEffect(isHovered ? 1.022 : 1.0)
            .offset(y: isHovered ? -2 : 0)
            .rotation3DEffect(.degrees(pitchX), axis: (x: 1, y: 0, z: 0), perspective: 0.55)
            .rotation3DEffect(.degrees(rollY), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
            .animation(.spring(response: 0.28, dampingFraction: 0.78), value: isHovered)
            .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.82), value: pointerNormalized)
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let pt):
                    isHovered = true
                    let nx = min(1, max(0, pt.x / max(1, geo.size.width)))
                    let ny = min(1, max(0, pt.y / max(1, geo.size.height)))
                    pointerNormalized = CGPoint(x: nx, y: ny)
                case .ended:
                    isHovered = false
                    pointerNormalized = CGPoint(x: 0.5, y: 0.5)
                }
            }
            .onTapGesture {
                onTapCard()
            }
            .onAppear {
                startSubtleRunningLights()
            }
        }
        .frame(height: 132)
    }

    private var borderBaseColor: Color {
        if isWaiting { return Color(hex: 0xFF453A).opacity(0.55) }
        if isUnreadDone { return Color(hex: 0x00C48C).opacity(0.45) }
        return Color.white.opacity(isHovered ? 0.17 : 0.095)
    }

    private var innerBackground: Color {
        if isWaiting { return Color(hex: 0x1A1111) }
        if isUnreadDone { return isHovered ? Color(hex: 0x161E1B) : Color(hex: 0x121816) }
        if isHovered { return Color(hex: 0x19191C) }
        return Color(hex: 0x141416)
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Top Row: Recessed Live Pixel Screen + Brand Lockup + Right Stat/Action
            HStack(spacing: 10) {
                CardPixelScreen(session: session, tick: tick, index: index)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        HStack(spacing: 5) {
                            BrandLogoView(brand: session.brand, size: 13)
                            Text(session.brand.displayName)
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(isPaused ? Color(hex: 0x8E8E93) : session.brand.primaryColor)
                        }
                        Spacer(minLength: 4)
                        rightBadge
                    }

                    Text(session.project)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(Color(hex: 0xF4F4F5))
                        .lineLimit(1)
                }
            }
            .offset(
                x: isHovered ? CGFloat(rollY * 0.22) : 0,
                y: isHovered ? CGFloat(-pitchX * 0.20) : 0
            )

            // Middle Row: CLI Step & Host Terminal
            HStack(spacing: 8) {
                Text("> \(session.step)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Color(hex: 0x80808A))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(session.terminalApp)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(Color(hex: 0x5A5A63))
                    .lineLimit(1)
            }

            // Bottom Row: 16-Segment Hardware LED Bar + Elapsed Time
            HStack(spacing: 9) {
                segmentedLEDMeter
                Text(session.elapsedFormatted)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Color(hex: 0x7C7C86))
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .opacity(isPaused ? 0.74 : 1.0)
    }

    @ViewBuilder
    private var rightBadge: some View {
        if isWaiting {
            Button(action: onApprove) {
                Text("处理 ↗")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color(hex: 0xFF453A))
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(.plain)
        } else if isUnreadDone {
            HStack(spacing: 4) {
                Circle()
                    .fill(Color(hex: 0x00C48C))
                    .frame(width: 5, height: 5)
                Text("未读 · 完成")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(Color(hex: 0x00C48C))
            }
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(Color(hex: 0x0F221C))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else if isPaused {
            Text("IDLE")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color(hex: 0x71717A))
        } else {
            Text("\(Int(session.progress.rounded()))%")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundColor(.white)
        }
    }

    private var segmentedLEDMeter: some View {
        let total = 16
        let lit = Int(((session.progress / 100.0) * Double(total)).rounded())
        return GeometryReader { g in
            ZStack(alignment: .leading) {
                HStack(spacing: 2.5) {
                    ForEach(0..<total, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                            .fill(segmentColor(lit: i < lit))
                    }
                }
                if isRunning {
                    LinearGradient(
                        colors: [.clear, .white.opacity(0.46), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: g.size.width * 0.30)
                    .offset(x: sweepPhase * g.size.width)
                    .opacity(restrainedGlowOpacity)
                    .allowsHitTesting(false)
                }
            }
            .clipped()
        }
        .frame(height: 5)
    }

    private func segmentColor(lit: Bool) -> Color {
        guard lit else { return Color.white.opacity(0.08) }
        if isWaiting { return Color(hex: 0xFF453A) }
        if isPaused { return Color(hex: 0x52525B) }
        return session.brand.primaryColor
    }

    private func startSubtleRunningLights() {
        withAnimation(.linear(duration: 5.8).repeatForever(autoreverses: false)) {
            rimAngle = 360
        }
        withAnimation(.easeInOut(duration: 3.4).repeatForever(autoreverses: false)) {
            sweepPhase = 1.15
        }
    }
}
