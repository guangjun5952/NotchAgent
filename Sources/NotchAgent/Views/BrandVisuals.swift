import SwiftUI

// MARK: - Crisp Vector Brand Logos (Matching Authentic macOS App Icons)

struct BrandLogoView: View {
    let brand: AgentBrand
    var size: CGFloat = 14

    var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height)
            let ox = (sz.width - s) / 2
            let oy = (sz.height - s) / 2

            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color, radius: CGFloat = 0) {
                let r = CGRect(x: ox + x * s, y: oy + y * s, width: w * s, height: h * s)
                if radius > 0 {
                    ctx.fill(Path(roundedRect: r, cornerRadius: radius * s), with: .color(color))
                } else {
                    ctx.fill(Path(r), with: .color(color))
                }
            }

            switch brand {
            case .claude:
                // Iconic terracotta Clawd pixel robot
                let c = brand.primaryColor
                let eye = Color(hex: 0x16110E)
                rect(0.22, 0.16, 0.56, 0.45, c, radius: 0.06)
                rect(0.10, 0.33, 0.12, 0.17, c)
                rect(0.78, 0.33, 0.12, 0.17, c)
                rect(0.33, 0.30, 0.10, 0.13, eye)
                rect(0.57, 0.30, 0.10, 0.13, eye)
                rect(0.27, 0.61, 0.09, 0.19, c)
                rect(0.41, 0.61, 0.09, 0.19, c)
                rect(0.55, 0.61, 0.09, 0.19, c)
                rect(0.69, 0.61, 0.09, 0.19, c)

            case .codex:
                // Cobalt blue cloud + crisp white >_ prompt
                var cloud = Path()
                cloud.addEllipse(in: CGRect(x: ox + 0.10 * s, y: oy + 0.38 * s, width: 0.40 * s, height: 0.38 * s))
                cloud.addEllipse(in: CGRect(x: ox + 0.25 * s, y: oy + 0.18 * s, width: 0.46 * s, height: 0.48 * s))
                cloud.addEllipse(in: CGRect(x: ox + 0.52 * s, y: oy + 0.36 * s, width: 0.38 * s, height: 0.40 * s))
                cloud.addRoundedRect(in: CGRect(x: ox + 0.22 * s, y: oy + 0.46 * s, width: 0.54 * s, height: 0.30 * s), cornerSize: CGSize(width: 2, height: 2))
                ctx.fill(cloud, with: .color(brand.primaryColor))

                var prompt = Path()
                prompt.move(to: CGPoint(x: ox + 0.33 * s, y: oy + 0.45 * s))
                prompt.addLine(to: CGPoint(x: ox + 0.46 * s, y: oy + 0.55 * s))
                prompt.addLine(to: CGPoint(x: ox + 0.33 * s, y: oy + 0.65 * s))
                ctx.stroke(prompt, with: .color(.white), style: StrokeStyle(lineWidth: max(1.3, s * 0.10), lineCap: .round, lineJoin: .round))

                var cursor = Path()
                cursor.move(to: CGPoint(x: ox + 0.53 * s, y: oy + 0.65 * s))
                cursor.addLine(to: CGPoint(x: ox + 0.69 * s, y: oy + 0.65 * s))
                ctx.stroke(cursor, with: .color(.white), style: StrokeStyle(lineWidth: max(1.3, s * 0.10), lineCap: .round))

            case .agy:
                // Levitating A arch with warm amber spark apex
                var arch = Path()
                arch.move(to: CGPoint(x: ox + 0.18 * s, y: oy + 0.82 * s))
                arch.addCurve(
                    to: CGPoint(x: ox + 0.50 * s, y: oy + 0.20 * s),
                    control1: CGPoint(x: ox + 0.32 * s, y: oy + 0.68 * s),
                    control2: CGPoint(x: ox + 0.38 * s, y: oy + 0.20 * s)
                )
                arch.addCurve(
                    to: CGPoint(x: ox + 0.82 * s, y: oy + 0.82 * s),
                    control1: CGPoint(x: ox + 0.62 * s, y: oy + 0.20 * s),
                    control2: CGPoint(x: ox + 0.68 * s, y: oy + 0.68 * s)
                )
                ctx.stroke(arch, with: .color(brand.primaryColor), style: StrokeStyle(lineWidth: max(1.8, s * 0.15), lineCap: .round))

                var bridge = Path()
                bridge.move(to: CGPoint(x: ox + 0.35 * s, y: oy + 0.60 * s))
                bridge.addQuadCurve(to: CGPoint(x: ox + 0.65 * s, y: oy + 0.60 * s), control: CGPoint(x: ox + 0.50 * s, y: oy + 0.46 * s))
                ctx.stroke(bridge, with: .color(brand.primaryColor), style: StrokeStyle(lineWidth: max(1.4, s * 0.11), lineCap: .round))

                let dotR = s * 0.10
                ctx.fill(Path(ellipseIn: CGRect(x: ox + 0.50 * s - dotR, y: oy + 0.20 * s - dotR, width: dotR * 2, height: dotR * 2)), with: .color(Color(hex: 0xF59E0B)))

            case .workbuddy:
                // Mint emerald cat-eared buddy
                var body = Path()
                body.move(to: CGPoint(x: ox + 0.18 * s, y: oy + 0.44 * s))
                body.addLine(to: CGPoint(x: ox + 0.26 * s, y: oy + 0.18 * s))
                body.addLine(to: CGPoint(x: ox + 0.44 * s, y: oy + 0.32 * s))
                body.addLine(to: CGPoint(x: ox + 0.56 * s, y: oy + 0.32 * s))
                body.addLine(to: CGPoint(x: ox + 0.74 * s, y: oy + 0.18 * s))
                body.addLine(to: CGPoint(x: ox + 0.82 * s, y: oy + 0.44 * s))
                body.addLine(to: CGPoint(x: ox + 0.82 * s, y: oy + 0.68 * s))
                body.addQuadCurve(to: CGPoint(x: ox + 0.66 * s, y: oy + 0.84 * s), control: CGPoint(x: ox + 0.82 * s, y: oy + 0.84 * s))
                body.addLine(to: CGPoint(x: ox + 0.34 * s, y: oy + 0.84 * s))
                body.addQuadCurve(to: CGPoint(x: ox + 0.18 * s, y: oy + 0.68 * s), control: CGPoint(x: ox + 0.18 * s, y: oy + 0.84 * s))
                body.closeSubpath()
                ctx.fill(body, with: .color(brand.primaryColor))

                let dark = Color(hex: 0x0B1F18)
                rect(0.34, 0.47, 0.10, 0.19, dark, radius: 0.05)
                rect(0.56, 0.47, 0.10, 0.19, dark, radius: 0.05)

            case .cursor, .generic:
                var hex = Path()
                hex.move(to: CGPoint(x: ox + 0.50 * s, y: oy + 0.12 * s))
                hex.addLine(to: CGPoint(x: ox + 0.84 * s, y: oy + 0.32 * s))
                hex.addLine(to: CGPoint(x: ox + 0.84 * s, y: oy + 0.68 * s))
                hex.addLine(to: CGPoint(x: ox + 0.50 * s, y: oy + 0.88 * s))
                hex.addLine(to: CGPoint(x: ox + 0.16 * s, y: oy + 0.68 * s))
                hex.addLine(to: CGPoint(x: ox + 0.16 * s, y: oy + 0.32 * s))
                hex.closeSubpath()
                ctx.fill(hex, with: .color(brand.primaryColor))
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - 8-Bit Pixel Art Sprite Bitmaps & 3x5 Pixel Font

enum PixelArtLibrary {
    static let sprites: [AgentBrand: [[String]]] = [
        .claude: [
            ["..#####..", ".#######.", "##E###E##", "#########", ".#######.", "..#.#.#..", ".#.....#."],
            [".........", "..#####..", ".#######.", "##E###E##", "#########", "..#...#..", "...#.#..."],
            ["..#####..", ".#######.", "#########", "#########", ".#######.", "..#.#.#..", ".#.....#."]
        ],
        .codex: [
            ["...###...", ".#######.", "##W#####.", "###W#####", "##W##WW##", ".#######.", "........."],
            ["...###...", ".#######.", "##W#####.", "###W#####", "##W######", ".#######.", "........."]
        ],
        .agy: [
            ["....A....", "...###...", "..##.##..", "..##.##..", ".##...##.", "##.....##", "........."],
            ["...#A#...", "..##.##..", "..##.##..", ".##...##.", "##.....##", ".........", "....W...."]
        ],
        .workbuddy: [
            [".#.....#.", ".##...##.", ".#######.", ".#W###W#.", ".#W###W#.", ".#######.", "..#####.."],
            [".#.....#.", ".##...##.", ".#######.", ".#######.", ".#W###W#.", ".#######.", "..#####.."]
        ],
        .cursor: [
            ["....#....", "..#####..", ".###W###.", "####W####", ".#######.", "..#####..", "....#...."],
            ["....#....", "..#####..", ".#######.", "###WWW###", ".#######.", "..#####..", "....#...."]
        ],
        .generic: [
            ["...###...", "..#####..", ".##W#W##.", ".#######.", "..#####..", "...###...", "........."],
            [".........", "...###...", "..##W##..", ".#######.", "..#####..", "...###...", "........."]
        ]
    ]

    static let font3x5: [Character: [String]] = [
        "0": ["111", "101", "101", "101", "111"],
        "1": ["010", "110", "010", "010", "111"],
        "2": ["111", "001", "111", "100", "111"],
        "3": ["111", "001", "111", "001", "111"],
        "4": ["101", "101", "111", "001", "001"],
        "5": ["111", "100", "111", "001", "111"],
        "6": ["111", "100", "111", "101", "111"],
        "7": ["111", "001", "010", "010", "010"],
        "8": ["111", "101", "111", "101", "111"],
        "9": ["111", "101", "111", "001", "111"],
        "%": ["101", "001", "010", "100", "101"],
        "!": ["010", "010", "010", "000", "010"]
    ]

    static func drawDotGrid(in ctx: inout GraphicsContext, size: CGSize, step: CGFloat = 3.0) {
        let dotColor = Color.white.opacity(0.065)
        var y: CGFloat = 1
        while y < size.height - 1 {
            var x: CGFloat = 1
            while x < size.width - 1 {
                ctx.fill(Path(CGRect(x: x, y: y, width: step - 1.0, height: step - 1.0)), with: .color(dotColor))
                x += step
            }
            y += step
        }
    }

    static func drawSprite(
        in ctx: inout GraphicsContext,
        brand: AgentBrand,
        frameIndex: Int,
        origin: CGPoint,
        cell: CGFloat = 2.6,
        isWaiting: Bool = false,
        isPaused: Bool = false,
        tick: Int = 0
    ) {
        let frames = sprites[brand] ?? sprites[.generic]!
        let bitmap = frames[frameIndex % frames.count]
        for (r, row) in bitmap.enumerated() {
            for (c, ch) in row.enumerated() {
                guard ch != "." else { continue }
                let color: Color
                if isPaused {
                    color = ch == "E" ? Color(hex: 0x090909) : Color(hex: 0x63636B)
                } else {
                    switch ch {
                    case "#": color = brand.primaryColor
                    case "E": color = Color(hex: 0x090909)
                    case "W": color = Color(hex: 0xF4F4F5)
                    case "A": color = Color(hex: 0xF59E0B)
                    default: color = brand.primaryColor
                    }
                }
                let rect = CGRect(
                    x: origin.x + CGFloat(c) * cell,
                    y: origin.y + CGFloat(r) * cell,
                    width: cell - 0.55,
                    height: cell - 0.55
                )
                ctx.fill(Path(rect), with: .color(color))
            }
        }

        if isWaiting && (tick % 6 < 4) {
            let pip = CGRect(
                x: origin.x + CGFloat(bitmap[0].count) * cell - 3,
                y: max(0, origin.y - 1),
                width: 3,
                height: 3
            )
            ctx.fill(Path(pip), with: .color(Color(hex: 0xFF453A)))
        }
    }

    static func drawPixelText(
        in ctx: inout GraphicsContext,
        text: String,
        origin: CGPoint,
        cell: CGFloat = 2.1,
        color: Color
    ) {
        var cx = origin.x
        for ch in text {
            guard let glyph = font3x5[ch] else {
                cx += cell * 2
                continue
            }
            for (r, row) in glyph.enumerated() {
                for (c, bit) in row.enumerated() where bit == "1" {
                    let rect = CGRect(
                        x: cx + CGFloat(c) * cell,
                        y: origin.y + CGFloat(r) * cell,
                        width: cell - 0.45,
                        height: cell - 0.45
                    )
                    ctx.fill(Path(rect), with: .color(color))
                }
            }
            cx += CGFloat(glyph[0].count + 1) * cell
        }
    }
}
