import SwiftUI

// MARK: - 02 Nothing Glyph Matrix: Left Rotating Featured Agent Wing

struct IdleLeftGlyphWing: View {
    let sessions: [AgentSession]
    let tick: Int

    var body: some View {
        Canvas { ctx, size in
            PixelArtLibrary.drawDotGrid(in: &ctx, size: size, step: 3.0)
            guard !sessions.isEmpty else { return }

            let activeIdx = (tick / 14) % sessions.count
            let featured = sessions[activeIdx]
            let localFrame = tick % 14
            let isPaused = featured.status == .paused || featured.status == .idle
            let sprFrame: Int
            if isPaused {
                sprFrame = 0
            } else if featured.brand == .claude {
                sprFrame = (tick % 14 == 0) ? 2 : ((tick / 3) % 2)
            } else {
                sprFrame = (tick / 4) % 2
            }

            let cell: CGFloat = min(2.6, (size.height - 4) / 7.2)
            let oy = max(1, (size.height - cell * 7) / 2)

            PixelArtLibrary.drawSprite(
                in: &ctx,
                brand: featured.brand,
                frameIndex: sprFrame,
                origin: CGPoint(x: 5, y: oy),
                cell: cell,
                isWaiting: featured.status == .waiting,
                isPaused: isPaused,
                tick: tick
            )

            // Classic flip-dot scan wipe on rotation
            if localFrame < 2 && sessions.count > 1 {
                let wipeX = 5 + CGFloat(localFrame) * 14
                ctx.fill(
                    Path(CGRect(x: wipeX, y: 1, width: 2.5, height: size.height - 2)),
                    with: .color(Color.white.opacity(0.55))
                )
            }

            // Crisp 3x5 pixel percentage
            let pctText = "\(Int(featured.progress.rounded()))%"
            let textColor = isPaused ? Color(hex: 0x71717A) : featured.brand.primaryColor
            PixelArtLibrary.drawPixelText(
                in: &ctx,
                text: pctText,
                origin: CGPoint(x: 37, y: max(2, oy)),
                cell: 2.0,
                color: textColor
            )

            // Pagination pips for active agents
            let maxDots = min(sessions.count, 5)
            for i in 0..<maxDots {
                let pipColor = (i == activeIdx)
                    ? sessions[i].brand.primaryColor
                    : Color.white.opacity(0.22)
                ctx.fill(
                    Path(CGRect(x: 37 + CGFloat(i) * 7.5, y: size.height - 5.5, width: 4.5, height: 2.6)),
                    with: .color(pipColor)
                )
            }
        }
        .frame(width: 112, height: 22)
    }
}

// MARK: - 02 Nothing Glyph Matrix: Right Kinetic Vertical Dot Columns

struct IdleRightKineticWing: View {
    let sessions: [AgentSession]
    let tick: Int

    var body: some View {
        Canvas { ctx, size in
            PixelArtLibrary.drawDotGrid(in: &ctx, size: size, step: 3.0)
            guard !sessions.isEmpty else { return }

            let totalCols = 16
            let count = sessions.count
            for c in 0..<totalCols {
                let agIdx = min(count - 1, (c * count) / totalCols)
                let ag = sessions[agIdx]
                let isRunning = ag.status == .running
                let isWaiting = ag.status == .waiting
                let isUnreadDone = ag.status == .completed && ag.isUnreadCompleted
                let isPaused = ag.status == .paused || ag.status == .idle

                let wave: Double
                if isRunning {
                    wave = sin(Double(tick) * 0.48 + Double(c) * 0.72) * 0.24 + 0.76
                } else if isUnreadDone {
                    wave = 1.0
                } else {
                    wave = 0.65
                }
                let maxRows = max(1, Int(((ag.progress / 100.0) * 6.0 * wave).rounded()))

                for r in 0..<maxRows {
                    let x = 14 + CGFloat(c) * 5.8
                    let y = (size.height - 5) - CGFloat(r) * 3.0
                    let color: Color
                    if isPaused {
                        color = Color(hex: 0x52525B)
                    } else if isWaiting && (tick % 6 < 3) {
                        color = Color(hex: 0xFF453A)
                    } else if isUnreadDone && r == maxRows - 1 && (tick % 8 < 5) {
                        color = Color(hex: 0x00C48C)
                    } else if r == maxRows - 1 && isRunning {
                        color = Color.white
                    } else {
                        color = ag.brand.primaryColor
                    }
                    ctx.fill(Path(CGRect(x: x, y: y, width: 3.0, height: 2.2)), with: .color(color))
                }
            }
        }
        .frame(width: 112, height: 22)
    }
}

// MARK: - Recessed Live Pixel Screen inside Cartridge Card

struct CardPixelScreen: View {
    let session: AgentSession
    let tick: Int
    let index: Int

    var body: some View {
        let isRunning = session.status == .running
        let isPaused = session.status == .paused || session.status == .idle

        Canvas { ctx, size in
            PixelArtLibrary.drawDotGrid(in: &ctx, size: size, step: 3.0)
            let frame: Int
            if isPaused {
                frame = 0
            } else if session.brand == .claude {
                frame = ((tick + index) % 14 == 0) ? 2 : (((tick + index) / 3) % 2)
            } else {
                frame = ((tick + index) / 3) % 2
            }

            PixelArtLibrary.drawSprite(
                in: &ctx,
                brand: session.brand,
                frameIndex: frame,
                origin: CGPoint(x: 6, y: 4.5),
                cell: 2.7,
                isWaiting: session.status == .waiting,
                isPaused: isPaused,
                tick: tick
            )
        }
        .frame(width: 36, height: 28)
        .frame(width: 46, height: 38)
        .background(Color(hex: 0x060607))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(
                    isRunning
                        ? session.brand.primaryColor.opacity(0.28)
                        : Color.white.opacity(0.09),
                    lineWidth: 1
                )
        )
        .overlay(alignment: .bottom) {
            if isRunning {
                // Whisper-quiet recessed OLED light reflection at screen bottom lip
                LinearGradient(
                    colors: [session.brand.primaryColor.opacity(0.20), .clear],
                    startPoint: .bottom,
                    endPoint: .top
                )
                .frame(height: 6)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Pixel Mascot Celebration / Alert Screen inside Toast

struct ToastPixelScreen: View {
    let brand: AgentBrand
    let isAlert: Bool
    let tick: Int

    var body: some View {
        Canvas { ctx, size in
            PixelArtLibrary.drawDotGrid(in: &ctx, size: size, step: 3.0)
            if isAlert {
                let dy: CGFloat = (tick % 4 < 2) ? 0 : 1
                PixelArtLibrary.drawSprite(
                    in: &ctx,
                    brand: brand,
                    frameIndex: tick % 2,
                    origin: CGPoint(x: 5, y: 8 + dy),
                    cell: 2.7,
                    tick: tick
                )
                if tick % 4 < 3 {
                    PixelArtLibrary.drawPixelText(
                        in: &ctx,
                        text: "!",
                        origin: CGPoint(x: 30, y: 4),
                        cell: 2.3,
                        color: Color(hex: 0xFF453A)
                    )
                }
            } else {
                // Joyful pixel mascot bounce + 1-bit pixel confetti bursts
                let jump: CGFloat = (tick % 4 < 2) ? 0 : -3
                PixelArtLibrary.drawSprite(
                    in: &ctx,
                    brand: brand,
                    frameIndex: 0,
                    origin: CGPoint(x: 7, y: 10 + jump),
                    cell: 2.7,
                    tick: tick
                )
                let sparks: [(CGFloat, CGFloat)] = [(4, 4), (31, 5), (17, 2), (33, 14), (3, 16)]
                for (i, pt) in sparks.enumerated() where (tick + i) % 3 != 0 {
                    let c = (i % 2 == 0) ? brand.primaryColor : Color.white
                    ctx.fill(
                        Path(CGRect(x: pt.0, y: pt.1 + CGFloat((tick + i) % 2), width: 2.5, height: 2.5)),
                        with: .color(c)
                    )
                }
            }
        }
        .frame(width: 38, height: 34)
        .frame(width: 48, height: 44)
        .background(Color(hex: 0x09090A))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(
                    isAlert ? Color(hex: 0xFF453A).opacity(0.45) : brand.primaryColor.opacity(0.35),
                    lineWidth: 1
                )
        )
    }
}
