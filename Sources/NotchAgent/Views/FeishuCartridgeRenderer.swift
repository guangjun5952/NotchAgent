import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

enum FeishuHUDMode {
    case completed
    case progressUpdate
    case waiting
}

// MARK: - Square Brand Header Icon Badge (Rendered to 2x PNG for Feishu Card 2.0 custom_icon)

private struct FeishuBrandBadgeIconView: View {
    let brand: AgentBrand

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [brand.tileBackground, Color(hex: 0x0D0D10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(brand.primaryColor.opacity(0.55), lineWidth: 2)

            BrandLogoView(brand: brand, size: 38)
        }
        .frame(width: 64, height: 64)
    }
}

// MARK: - Authentic NotchAgent 3D Cartridge + Pixel Mascot + Kinetic Matrix Animated HUD

private struct FeishuCartridgeBannerView: View {
    let session: AgentSession
    let mode: FeishuHUDMode
    let runningCount: Int
    let frameIndex: Int
    let totalFrames: Int

    private var isAlert: Bool { mode == .waiting }
    private var isProgress: Bool { mode == .progressUpdate }

    private var accentColor: Color {
        switch mode {
        case .waiting:
            return session.waitingKind == .choice ? Color(hex: 0xF59E0B) : Color(hex: 0xFF453A)
        case .progressUpdate:
            return session.brand.primaryColor
        case .completed:
            return session.brand.primaryColor
        }
    }

    private var phaseProgress: Double {
        Double(frameIndex) / Double(max(1, totalFrames))
    }

    private var kickerText: String {
        switch mode {
        case .completed:
            return "\(session.brand.shortTag) · TASK COMPLETE"
        case .progressUpdate:
            return "\(session.brand.shortTag) · IN PROGRESS"
        case .waiting:
            if session.waitingKind == .choice {
                return "\(session.brand.shortTag) · CHOICE NEEDED"
            }
            return "\(session.brand.shortTag) · PERMISSION"
        }
    }

    private var badgeText: String {
        switch mode {
        case .completed:
            return session.elapsedFormatted
        case .progressUpdate:
            return "进行中"
        case .waiting:
            return session.waitingKind == .choice ? "待选择" : "待审批"
        }
    }

    private var rightMetricText: String {
        switch mode {
        case .completed:
            return "100%"
        case .progressUpdate:
            let pct = max(12, min(95, Int(session.progress.rounded())))
            return "\(pct)%"
        case .waiting:
            return session.waitingKind == .choice ? "PICK" : "AUTH"
        }
    }

    var body: some View {
        ZStack {
            Color(hex: 0x09090B)

            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.white.opacity(0.09))

                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        AngularGradient(
                            gradient: Gradient(stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .clear, location: 0.68),
                                .init(color: accentColor.opacity(0.88), location: 0.86),
                                .init(color: Color.white.opacity(0.48), location: 0.93),
                                .init(color: .clear, location: 1.0)
                            ]),
                            center: .center,
                            angle: .degrees(phaseProgress * 360.0)
                        )
                    )
                    .opacity(0.58)

                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    isAlert ? (session.waitingKind == .choice ? Color(hex: 0x221A0E) : Color(hex: 0x1F1012)) : session.brand.tileBackground,
                                    Color(hex: 0x111114),
                                    Color(hex: 0x0D0D10)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )

                    Rectangle()
                        .fill(accentColor.opacity(0.45))
                        .frame(height: 1)
                        .padding(.horizontal, 20)

                    HStack(spacing: 14) {
                        recessedMascotScreen
                        centerTelemetryColumn
                        recessedKineticMatrix
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .padding(1.2)
            }
            .padding(3)
        }
        .frame(width: 480, height: 104)
    }

    private var recessedMascotScreen: some View {
        Canvas { ctx, size in
            PixelArtLibrary.drawDotGrid(in: &ctx, size: size, step: 3.5)
            switch mode {
            case .waiting:
                let dy: CGFloat = (frameIndex % 4 < 2) ? 0 : 1.5
                PixelArtLibrary.drawSprite(
                    in: &ctx,
                    brand: session.brand,
                    frameIndex: frameIndex % 2,
                    origin: CGPoint(x: 9, y: 15 + dy),
                    cell: 3.4,
                    isWaiting: true,
                    tick: frameIndex
                )
                if frameIndex % 4 < 3 {
                    PixelArtLibrary.drawPixelText(
                        in: &ctx,
                        text: session.waitingKind == .choice ? "?" : "!",
                        origin: CGPoint(x: 42, y: 8),
                        cell: 2.8,
                        color: accentColor
                    )
                }

            case .progressUpdate:
                // Steady working sprite with moving horizontal scanline (no celebration sparks!)
                let sprFrame = (frameIndex / 3) % 2
                let swayX: CGFloat = (frameIndex % 6 < 3) ? 0 : 1.5
                PixelArtLibrary.drawSprite(
                    in: &ctx,
                    brand: session.brand,
                    frameIndex: sprFrame,
                    origin: CGPoint(x: 10 + swayX, y: 17),
                    cell: 3.5,
                    tick: frameIndex
                )
                let scanY = 6 + CGFloat(frameIndex) * 3.8
                ctx.fill(
                    Path(CGRect(x: 4, y: scanY.truncatingRemainder(dividingBy: size.height - 8), width: size.width - 8, height: 2.0)),
                    with: .color(accentColor.opacity(0.32))
                )

            case .completed:
                let hopTable: [CGFloat] = [0, -2, -4, -3, -1, 0, 0, -2, -4, -3, -1, 0]
                let jump = hopTable[frameIndex % hopTable.count]
                let sprFrame: Int = (session.brand == .claude && frameIndex == 6) ? 2 : ((frameIndex / 3) % 2)

                PixelArtLibrary.drawSprite(
                    in: &ctx,
                    brand: session.brand,
                    frameIndex: sprFrame,
                    origin: CGPoint(x: 11, y: 17 + jump),
                    cell: 3.5,
                    tick: frameIndex
                )

                let sparks: [(CGFloat, CGFloat)] = [(6, 7), (45, 8), (25, 4), (47, 22), (6, 25), (43, 42)]
                for (i, pt) in sparks.enumerated() where (frameIndex + i) % 3 != 0 {
                    let c = (i % 2 == 0) ? accentColor : Color.white.opacity(0.92)
                    let dy = CGFloat((frameIndex + i) % 2) * 1.2
                    ctx.fill(
                        Path(CGRect(x: pt.0, y: pt.1 + dy, width: 3.0, height: 3.0)),
                        with: .color(c)
                    )
                }
            }
        }
        .frame(width: 58, height: 58)
        .background(Color(hex: 0x050507))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(accentColor.opacity(0.38), lineWidth: 1)
        )
        .overlay(alignment: .bottom) {
            LinearGradient(
                colors: [accentColor.opacity(0.24), .clear],
                startPoint: .bottom,
                endPoint: .top
            )
            .frame(height: 8)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var centerTelemetryColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                BrandLogoView(brand: session.brand, size: 13)
                Text(kickerText)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(accentColor)

                Spacer(minLength: 4)

                statusPill
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(session.project)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundColor(Color(hex: 0xF4F4F5))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(session.terminalApp)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(Color(hex: 0x71717A))
                    .lineLimit(1)
            }

            HStack(spacing: 9) {
                sweeping16SegmentLEDBar
                Text(rightMetricText)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(isAlert ? accentColor : Color(hex: 0xE4E4E7))
            }
        }
    }

    private var statusPill: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(isAlert ? Color.white : accentColor)
                .frame(width: 5, height: 5)
            Text(badgeText)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundColor(isAlert ? Color.white : accentColor)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(isAlert ? accentColor.opacity(0.88) : Color.black.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(accentColor.opacity(0.38), lineWidth: 0.8)
        )
    }

    private var sweeping16SegmentLEDBar: some View {
        let total = 16
        let litCount: Int
        switch mode {
        case .completed:
            litCount = total
        case .progressUpdate:
            litCount = max(4, min(total - 2, Int((session.progress / 100.0) * Double(total))))
        case .waiting:
            litCount = max(5, min(total - 3, Int((session.progress / 100.0) * Double(total))))
        }
        let sweepCenter = phaseProgress * Double(litCount + 3) - 1.5

        return HStack(spacing: 2.6) {
            ForEach(0..<total, id: \.self) { idx in
                let isLit = idx < litCount
                let dist = abs(Double(idx) - sweepCenter)
                let highlight = isLit ? max(0.0, 1.0 - dist / 2.4) : 0.0
                let isPulseTip = isProgress && idx == litCount && (frameIndex % 4 < 2)

                RoundedRectangle(cornerRadius: 1.4, style: .continuous)
                    .fill(isLit ? accentColor : (isPulseTip ? accentColor.opacity(0.45) : Color.white.opacity(0.09)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 1.4, style: .continuous)
                            .fill(Color.white.opacity(highlight * 0.62))
                    )
            }
        }
        .frame(height: 5.5)
    }

    private var recessedKineticMatrix: some View {
        Canvas { ctx, size in
            PixelArtLibrary.drawDotGrid(in: &ctx, size: size, step: 3.5)
            let cols = 9
            let maxDots = 10
            let twoPi = Double.pi * 2.0

            for c in 0..<cols {
                let wave = sin(phaseProgress * twoPi + Double(c) * 0.72) * 0.30 + 0.70
                let activeRows: Int
                switch mode {
                case .waiting:
                    activeRows = (frameIndex % 4 < 2) ? max(2, Int((wave * 8.0).rounded())) : 2
                case .progressUpdate:
                    activeRows = max(2, min(8, Int((wave * 7.5).rounded())))
                case .completed:
                    activeRows = max(2, min(maxDots, Int((wave * Double(maxDots)).rounded())))
                }

                for r in 0..<activeRows {
                    let x = 7.0 + CGFloat(c) * 6.8
                    let y = (size.height - 8.0) - CGFloat(r) * 4.6
                    let dotColor: Color
                    if r == activeRows - 1 {
                        dotColor = Color.white.opacity(0.95)
                    } else {
                        dotColor = accentColor.opacity(0.88)
                    }
                    ctx.fill(
                        Path(CGRect(x: x, y: y, width: 4.2, height: 3.0)),
                        with: .color(dotColor)
                    )
                }
            }
        }
        .frame(width: 72, height: 58)
        .background(Color(hex: 0x050507))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(0.09), lineWidth: 1)
        )
    }
}

// MARK: - SwiftUI -> Retina Animated GIF & Brand PNG Encoder

enum FeishuCartridgeRenderer {
    @MainActor
    static func renderBrandIconPNG(brand: AgentBrand) -> Data? {
        let view = FeishuBrandBadgeIconView(brand: brand)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0
        guard let cgImage = renderer.cgImage else { return nil }

        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    @MainActor
    static func renderAnimatedCartridgeGIF(
        session: AgentSession,
        mode: FeishuHUDMode,
        runningCount: Int,
        frameCount: Int = 12,
        frameDelay: Double = 0.11
    ) async -> Data? {
        var frames: [CGImage] = []
        frames.reserveCapacity(frameCount)

        for idx in 0..<frameCount {
            let view = FeishuCartridgeBannerView(
                session: session,
                mode: mode,
                runningCount: runningCount,
                frameIndex: idx,
                totalFrames: frameCount
            )
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2.0
            renderer.isOpaque = true
            if let cg = renderer.cgImage {
                frames.append(cg)
            }
        }

        guard !frames.isEmpty else { return nil }

        return await Task.detached(priority: .utility) {
            let data = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(
                data,
                UTType.gif.identifier as CFString,
                frames.count,
                nil
            ) else {
                return nil
            }

            let fileProps = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFLoopCount: 0
                ]
            ] as CFDictionary
            CGImageDestinationSetProperties(dest, fileProps)

            let frameProps = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: frameDelay,
                    kCGImagePropertyGIFUnclampedDelayTime: frameDelay
                ]
            ] as CFDictionary

            for cg in frames {
                CGImageDestinationAddImage(dest, cg, frameProps)
            }

            guard CGImageDestinationFinalize(dest) else { return nil }
            return data as Data
        }.value
    }

    @MainActor
    static func renderAnimatedCartridgeGIF(
        session: AgentSession,
        isAlert: Bool,
        runningCount: Int,
        frameCount: Int = 12,
        frameDelay: Double = 0.11
    ) async -> Data? {
        await renderAnimatedCartridgeGIF(
            session: session,
            mode: isAlert ? .waiting : .completed,
            runningCount: runningCount,
            frameCount: frameCount,
            frameDelay: frameDelay
        )
    }
}
