import SwiftUI

enum MonsterTheme {
    static let canvas = Color(hex: 0x13161C)
    static let sidebar = Color(hex: 0x0F1218)
    static let card = Color(hex: 0x1B2029)
    static let cardElevated = Color(hex: 0x222834)
    static let border = Color.white.opacity(0.08)

    static let amber = Color(hex: 0xF5A623)
    static let mint = Color(hex: 0x34D399)
    static let coral = Color(hex: 0xF97066)
    static let sky = Color(hex: 0x38BDF8)
    static let violet = Color(hex: 0xA78BFA)
}

enum MonsterMood: Equatable {
    case ready
    case scanning
    case hungry
    case explorer
    case tuning
    case ai
    case healthy
    case busy

    var accent: Color {
        switch self {
        case .ready, .hungry: return MonsterTheme.amber
        case .scanning, .explorer: return MonsterTheme.sky
        case .tuning, .healthy: return MonsterTheme.mint
        case .ai: return MonsterTheme.violet
        case .busy: return MonsterTheme.coral
        }
    }

    var captionKey: String {
        switch self {
        case .ready: return "monster.mood.ready"
        case .scanning: return "monster.mood.scanning"
        case .hungry: return "monster.mood.hungry"
        case .explorer: return "monster.mood.explorer"
        case .tuning: return "monster.mood.tuning"
        case .ai: return "monster.mood.ai"
        case .healthy: return "monster.mood.healthy"
        case .busy: return "monster.mood.busy"
        }
    }
}

/// Original vector-drawn animated Disk Monster character.
struct MonsterMascot: View {
    let mood: MonsterMood
    var size: CGFloat = 120
    var active: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || size < 36)) { timeline in
            let elapsed = reduceMotion ? 0 : timeline.date.timeIntervalSince(startDate)
            let floatY = reduceMotion ? 0 : sin(elapsed * (active ? 4.2 : 2.1)) * (size * 0.024)
            let blinkCycle = elapsed.truncatingRemainder(dividingBy: 4.4)
            let isBlinking = !reduceMotion && blinkCycle > 4.22
            let chomp = (mood == .hungry && !reduceMotion) ? abs(sin(elapsed * 5.2)) : 0
            let radarPhase = (elapsed * 0.85).truncatingRemainder(dividingBy: 1.0)
            let lookX = (active || mood == .scanning) && !reduceMotion ? sin(elapsed * 3.1) * (size * 0.025) : 0

            ZStack {
                // Ambient glow behind mascot
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [mood.accent.opacity(active ? 0.34 : 0.22), mood.accent.opacity(0.0)],
                            center: .center,
                            startRadius: size * 0.12,
                            endRadius: size * 0.68
                        )
                    )
                    .frame(width: size * 1.38, height: size * 1.38)

                // Radar rings when scanning / active
                if (active || mood == .scanning) && size >= 56 && !reduceMotion {
                    ForEach(0..<2, id: \.self) { idx in
                        let p = (radarPhase + Double(idx) * 0.5).truncatingRemainder(dividingBy: 1.0)
                        Circle()
                            .stroke(mood.accent.opacity((1 - p) * 0.55), lineWidth: max(1.5, size * 0.016))
                            .frame(width: size * (0.72 + p * 0.65), height: size * (0.72 + p * 0.65))
                    }
                }

                // Floating byte crumbs when hungry
                if mood == .hungry && size >= 80 {
                    ForEach(0..<3, id: \.self) { i in
                        let angle = Double(i) * 2.1 + elapsed * 1.6
                        let dist = size * (0.56 - 0.06 * sin(elapsed * 3 + Double(i)))
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(mood.accent.opacity(0.85))
                            .frame(width: size * 0.065, height: size * 0.065)
                            .rotationEffect(.radians(angle))
                            .offset(x: cos(angle) * dist, y: sin(angle) * dist * 0.72)
                    }
                }

                // Character body + face
                Canvas { context, canvasSize in
                    let w = canvasSize.width
                    let h = canvasSize.height
                    let scale = min(w, h) / 100.0
                    let ox = (w - 100 * scale) / 2
                    let oy = (h - 100 * scale) / 2

                    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                        CGPoint(x: ox + x * scale, y: oy + y * scale)
                    }

                    // Body silhouette (cute cat-eared Disk Monster)
                    var bodyPath = Path()
                    bodyPath.move(to: pt(18, 66))
                    bodyPath.addCurve(to: pt(22, 40), control1: pt(14, 56), control2: pt(18, 46))
                    bodyPath.addCurve(to: pt(24, 21), control1: pt(19, 31), control2: pt(21, 22))
                    bodyPath.addCurve(to: pt(39, 29), control1: pt(28, 19), control2: pt(35, 28))
                    bodyPath.addCurve(to: pt(61, 29), control1: pt(45, 26), control2: pt(55, 26))
                    bodyPath.addCurve(to: pt(76, 21), control1: pt(65, 28), control2: pt(72, 19))
                    bodyPath.addCurve(to: pt(78, 40), control1: pt(79, 22), control2: pt(81, 31))
                    bodyPath.addCurve(to: pt(82, 66), control1: pt(82, 46), control2: pt(86, 56))
                    bodyPath.addCurve(to: pt(18, 66), control1: pt(76, 84), control2: pt(24, 84))
                    bodyPath.closeSubpath()

                    let bodyGradient = Gradient(colors: [Color(hex: 0x30384A), Color(hex: 0x1D222E)])
                    context.fill(
                        bodyPath,
                        with: .linearGradient(bodyGradient, startPoint: pt(50, 18), endPoint: pt(50, 84))
                    )
                    context.stroke(
                        bodyPath,
                        with: .color(mood.accent.opacity(0.65)),
                        lineWidth: max(1.2, 2.2 * scale)
                    )

                    // Inner ear accents
                    for (ex, tipX) in [(27.0, 26.0), (73.0, 74.0)] {
                        var ear = Path()
                        ear.move(to: pt(tipX, 25))
                        ear.addLine(to: pt(ex + (ex < 50 ? 6 : -6), 31))
                        ear.addLine(to: pt(ex + (ex < 50 ? -1 : 1), 35))
                        ear.closeSubpath()
                        context.fill(ear, with: .color(mood.accent.opacity(0.35)))
                    }

                    // Belly subtle highlight
                    let bellyRect = CGRect(
                        x: ox + 34 * scale, y: oy + 67 * scale, width: 32 * scale, height: 10 * scale
                    )
                    context.fill(Path(ellipseIn: bellyRect), with: .color(Color.white.opacity(0.06)))

                    // Eyes
                    let eyeY: CGFloat = 46
                    let eyeOffset = lookX / max(scale, 0.01)
                    if mood == .ai {
                        // Sleek glowing cyber visor
                        let visor = CGRect(
                            x: ox + (29 + eyeOffset * 0.5) * scale, y: oy + 41 * scale,
                            width: 42 * scale, height: 11 * scale
                        )
                        context.fill(
                            Path(roundedRect: visor, cornerRadius: 5.5 * scale),
                            with: .color(MonsterTheme.violet.opacity(0.28))
                        )
                        context.stroke(
                            Path(roundedRect: visor, cornerRadius: 5.5 * scale),
                            with: .color(MonsterTheme.violet),
                            lineWidth: max(1, 1.6 * scale)
                        )
                        for cx in [39.0, 61.0] {
                            let dot = CGRect(
                                x: ox + (cx - 2.6 + eyeOffset * 0.6) * scale, y: oy + 44 * scale,
                                width: 5.2 * scale, height: 5.2 * scale
                            )
                            context.fill(Path(ellipseIn: dot), with: .color(.white))
                        }
                    } else if isBlinking {
                        for cx in [38.0, 62.0] {
                            var lid = Path()
                            lid.move(to: pt(cx - 5, eyeY))
                            lid.addQuadCurve(to: pt(cx + 5, eyeY), control: pt(cx, eyeY + 2.5))
                            context.stroke(
                                lid, with: .color(.white.opacity(0.9)),
                                style: StrokeStyle(lineWidth: max(1.4, 2.4 * scale), lineCap: .round)
                            )
                        }
                    } else {
                        for cx in [38.0, 62.0] {
                            let eyeH: CGFloat = mood == .hungry ? 12.5 : 11.0
                            let eyeRect = CGRect(
                                x: ox + (cx - 4.4 + eyeOffset) * scale, y: oy + (eyeY - eyeH / 2) * scale,
                                width: 8.8 * scale, height: eyeH * scale
                            )
                            context.fill(Path(ellipseIn: eyeRect), with: .color(.white))

                            // Pupil sparkle
                            let sparkle = CGRect(
                                x: ox + (cx - 1.2 + eyeOffset * 1.15) * scale, y: oy + (eyeY - 3.6) * scale,
                                width: 2.6 * scale, height: 2.6 * scale
                            )
                            context.fill(Path(ellipseIn: sparkle), with: .color(mood.accent))
                        }

                        // Focused brows for busy/alert state
                        if mood == .busy {
                            var leftBrow = Path()
                            leftBrow.move(to: pt(32, 37))
                            leftBrow.addLine(to: pt(44, 40))
                            var rightBrow = Path()
                            rightBrow.move(to: pt(68, 37))
                            rightBrow.addLine(to: pt(56, 40))
                            let style = StrokeStyle(lineWidth: max(1.2, 2.2 * scale), lineCap: .round)
                            context.stroke(leftBrow, with: .color(MonsterTheme.coral), style: style)
                            context.stroke(rightBrow, with: .color(MonsterTheme.coral), style: style)
                        }
                    }

                    // Rosy cheeks
                    for cx in [28.0, 72.0] {
                        let cheek = CGRect(
                            x: ox + (cx - 4.2) * scale, y: oy + 53 * scale,
                            width: 8.4 * scale, height: 4.8 * scale
                        )
                        context.fill(Path(ellipseIn: cheek), with: .color(mood.accent.opacity(0.28)))
                    }

                    // Mouth
                    if mood == .hungry {
                        let openH = (6.5 + chomp * 5.0) * scale
                        let mouthRect = CGRect(
                            x: ox + 36 * scale, y: oy + 58 * scale, width: 28 * scale, height: openH
                        )
                        context.fill(
                            Path(roundedRect: mouthRect, cornerRadius: openH * 0.45),
                            with: .color(Color(hex: 0x0E1117))
                        )
                        // Cute little monster fangs
                        for fx in [42.0, 58.0] {
                            var fang = Path()
                            fang.move(to: pt(fx - 2.3, 58.2))
                            fang.addLine(to: pt(fx + 2.3, 58.2))
                            fang.addLine(to: pt(fx, 62.6))
                            fang.closeSubpath()
                            context.fill(fang, with: .color(.white))
                        }
                    } else if mood == .busy {
                        var flat = Path()
                        flat.move(to: pt(41, 61))
                        flat.addQuadCurve(to: pt(59, 61), control: pt(50, 58.5))
                        context.stroke(
                            flat, with: .color(.white.opacity(0.85)),
                            style: StrokeStyle(lineWidth: max(1.3, 2.4 * scale), lineCap: .round)
                        )
                    } else {
                        var smile = Path()
                        smile.move(to: pt(39, 59))
                        smile.addQuadCurve(to: pt(61, 59), control: pt(50, 66.5))
                        context.stroke(
                            smile, with: .color(.white.opacity(0.92)),
                            style: StrokeStyle(lineWidth: max(1.4, 2.6 * scale), lineCap: .round)
                        )
                    }
                }
                .frame(width: size, height: size)
                .offset(y: floatY)
            }
            .frame(width: size, height: size)
        }
        .accessibilityHidden(true)
    }
}

/// Circular storage utilization badge replacing the old planet orb in Space Map sidebar.
struct DiskVolumeBadge: View {
    let usedRatio: Double
    let accent: Color
    var size: CGFloat = 86

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.08), lineWidth: 7)
            Circle()
                .trim(from: 0, to: min(1, max(0.03, usedRatio)))
                .stroke(
                    AngularGradient(
                        colors: [accent, MonsterTheme.amber],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 7, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            VStack(spacing: 2) {
                Image(systemName: "internaldrive.fill")
                    .font(.system(size: size * 0.24))
                    .foregroundStyle(accent)
                Text("\(Int(round(usedRatio * 100)))%")
                    .font(.system(size: size * 0.16, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
        }
        .frame(width: size, height: size)
    }
}
