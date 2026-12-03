import SwiftUI

enum ReceiptTheme {
    static let paper = Color(red: 0.985, green: 0.985, blue: 0.982)
    static let paperSubtle = Color(red: 0.935, green: 0.938, blue: 0.942)
    static let ink = Color(red: 0.08, green: 0.08, blue: 0.08)
    static let inkSecondary = Color(red: 0.34, green: 0.34, blue: 0.35)
    static let inkMuted = Color(red: 0.54, green: 0.55, blue: 0.56)
    static let dashLine = Color(red: 0.35, green: 0.35, blue: 0.36)
    static let stampRed = Color(red: 0.80, green: 0.17, blue: 0.14)
    static let accentWarm = Color(red: 0.84, green: 0.32, blue: 0.16)
    static let highlightBg = Color(red: 0.99, green: 0.94, blue: 0.78)
}

/// Photorealistic hanging thermal receipt silhouette with a crisp classic sawtooth serrated hem
/// (matching the iconic serrated bottom edge in the reference receipt images).
struct ThermalReceiptShape: Shape {
    var topPinch: CGFloat = 1.6
    var toothWidth: CGFloat = 13.5
    var toothHeight: CGFloat = 6.5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let p = min(topPinch, rect.width * 0.04)
        let teethBaseY = rect.maxY - toothHeight

        // Flat top edge tucked cleanly inside the dark center printer slot
        path.move(to: CGPoint(x: rect.minX + p, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - p, y: rect.minY))

        // Gentle hanging right edge down to serrated hem
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: teethBaseY),
            control1: CGPoint(x: rect.maxX - p * 0.25, y: teethBaseY * 0.30),
            control2: CGPoint(x: rect.maxX + 0.5, y: teethBaseY * 0.72)
        )

        // Crisp equilateral sawtooth serrated bottom edge (right -> left)
        let count = max(6, Int(round(rect.width / toothWidth)))
        let actualToothWidth = rect.width / CGFloat(count)
        var currentX = rect.maxX
        for _ in 0..<count {
            let midX = currentX - actualToothWidth / 2.0
            let nextX = currentX - actualToothWidth
            path.addLine(to: CGPoint(x: midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: nextX, y: teethBaseY))
            currentX = nextX
        }

        // Gentle hanging left edge back up to top slot
        path.addCurve(
            to: CGPoint(x: rect.minX + p, y: rect.minY),
            control1: CGPoint(x: rect.minX - 0.5, y: teethBaseY * 0.72),
            control2: CGPoint(x: rect.minX + p * 0.25, y: teethBaseY * 0.30)
        )
        path.closeSubpath()
        return path
    }
}

/// Hanging receipt silhouette whose top edge progressively unzips into crisp cutter teeth
/// from left to right as `topTearProgress` moves from 0.0 -> 1.0, while keeping the classic
/// sawtooth serrated bottom hem intact.
struct DoubleSerratedReceiptShape: Shape {
    var topPinch: CGFloat = 1.6
    var toothWidth: CGFloat = 13.5
    var toothHeight: CGFloat = 6.5
    var topToothHeight: CGFloat = 4.8
    var topTearProgress: CGFloat = 0.0

    var animatableData: CGFloat {
        get { topTearProgress }
        set { topTearProgress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let p = min(topPinch, rect.width * 0.04)
        let teethBaseY = rect.maxY - toothHeight
        let topStartX = rect.minX + p
        let topEndX = rect.maxX - p
        let topSpan = max(1, topEndX - topStartX)
        let progress = max(0.0, min(1.0, topTearProgress))

        if progress <= 0.005 {
            path.move(to: CGPoint(x: topStartX, y: rect.minY))
            path.addLine(to: CGPoint(x: topEndX, y: rect.minY))
        } else {
            let count = max(8, Int(round(topSpan / toothWidth)))
            let actualTW = topSpan / CGFloat(count)
            let tearEndX = topStartX + topSpan * progress

            path.move(to: CGPoint(x: topStartX, y: rect.minY + topToothHeight))
            var x = topStartX
            for _ in 0..<count {
                let midX = x + actualTW * 0.5
                let nextX = x + actualTW
                if x >= tearEndX {
                    break
                }
                if midX <= tearEndX {
                    path.addLine(to: CGPoint(x: midX, y: rect.minY))
                    if nextX <= tearEndX {
                        path.addLine(to: CGPoint(x: nextX, y: rect.minY + topToothHeight))
                    } else {
                        let frac = (tearEndX - midX) / max(0.001, actualTW * 0.5)
                        path.addLine(to: CGPoint(x: tearEndX, y: rect.minY + topToothHeight * frac))
                    }
                } else {
                    let frac = (tearEndX - x) / max(0.001, actualTW * 0.5)
                    path.addLine(to: CGPoint(x: tearEndX, y: rect.minY + topToothHeight * (1.0 - frac)))
                }
                x = nextX
            }

            if tearEndX < topEndX - 0.5 {
                // Smoothly rejoin the still-attached straight top edge tucked into the slot
                path.addLine(to: CGPoint(x: min(topEndX, tearEndX + 2.5), y: rect.minY))
                path.addLine(to: CGPoint(x: topEndX, y: rect.minY))
            } else {
                path.addLine(to: CGPoint(x: topEndX, y: rect.minY + topToothHeight))
            }
        }

        // Gentle hanging right edge down to serrated bottom hem
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: teethBaseY),
            control1: CGPoint(x: rect.maxX - p * 0.25, y: teethBaseY * 0.30),
            control2: CGPoint(x: rect.maxX + 0.5, y: teethBaseY * 0.72)
        )

        // Classic sawtooth serrated bottom edge (right -> left)
        let bottomCount = max(6, Int(round(rect.width / toothWidth)))
        let actualBottomTW = rect.width / CGFloat(bottomCount)
        var currentX = rect.maxX
        for _ in 0..<bottomCount {
            let midX = currentX - actualBottomTW / 2.0
            let nextX = currentX - actualBottomTW
            path.addLine(to: CGPoint(x: midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: nextX, y: teethBaseY))
            currentX = nextX
        }

        // Gentle hanging left edge back up to top
        let topLeftY = progress > 0.005 ? (rect.minY + topToothHeight) : rect.minY
        path.addCurve(
            to: CGPoint(x: topStartX, y: topLeftY),
            control1: CGPoint(x: rect.minX - 0.5, y: teethBaseY * 0.72),
            control2: CGPoint(x: rect.minX + p * 0.25, y: teethBaseY * 0.30)
        )
        path.closeSubpath()
        return path
    }
}

/// Delicate perforation guide visible along the untorn portion of the top seam while pulling.
struct PerforationSeamLine: View {
    let tearProgress: CGFloat
    let tensionOpacity: Double

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let splitX = max(0, min(w, w * tearProgress))
            ZStack(alignment: .leading) {
                if splitX < w - 2 {
                    Path { path in
                        path.move(to: CGPoint(x: splitX + 2, y: 2.5))
                        path.addLine(to: CGPoint(x: w - 2, y: 2.5))
                    }
                    .stroke(
                        ReceiptTheme.ink.opacity(0.32 * tensionOpacity),
                        style: StrokeStyle(lineWidth: 1.0, lineCap: .round, dash: [2.2, 3.0])
                    )
                }

                // Subtle tactile highlight at the active fiber separation point
                if tearProgress > 0.03 && tearProgress < 0.98 {
                    Circle()
                        .fill(ReceiptTheme.ink.opacity(0.28))
                        .frame(width: 4, height: 4)
                        .offset(x: max(0, splitX - 2), y: 0.5)
                }
            }
        }
        .frame(height: 5)
        .allowsHitTesting(false)
    }
}

/// Tiny matching serrated remnant paper stub visible inside the slot as the receipt peels away.
struct SlotRemnantStubView: View {
    let width: CGFloat
    let tearProgress: CGFloat

    var body: some View {
        ZStack(alignment: .top) {
            ThermalPaperSurface()
            SlotContactShadow()
        }
        .frame(width: width, height: 11)
        .clipShape(ThermalReceiptShape(topPinch: 1.6, toothWidth: 13.5, toothHeight: 4.5))
        .shadow(color: Color.black.opacity(0.18), radius: 2, x: 0, y: 1.5)
        .mask(
            HStack(spacing: 0) {
                Rectangle()
                    .frame(width: max(0, width * max(0, min(1, tearProgress))))
                Spacer(minLength: 0)
            }
            .frame(width: width)
        )
        .allowsHitTesting(false)
    }
}

struct ThermalPaperSurface: View {
    var body: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: Color(red: 0.91, green: 0.915, blue: 0.925), location: 0.00),
                    .init(color: Color(red: 0.992, green: 0.992, blue: 0.990), location: 0.14),
                    .init(color: Color(red: 0.998, green: 0.998, blue: 0.996), location: 0.30),
                    .init(color: Color(red: 0.922, green: 0.926, blue: 0.935), location: 0.50),
                    .init(color: Color(red: 0.916, green: 0.920, blue: 0.930), location: 0.57),
                    .init(color: Color(red: 0.994, green: 0.994, blue: 0.992), location: 0.80),
                    .init(color: Color(red: 0.968, green: 0.970, blue: 0.974), location: 0.93),
                    .init(color: Color(red: 0.885, green: 0.890, blue: 0.900), location: 1.00)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(0.065), location: 0.00),
                    .init(color: Color.black.opacity(0.015), location: 0.025),
                    .init(color: Color.clear, location: 0.07),
                    .init(color: Color.clear, location: 0.93),
                    .init(color: Color.black.opacity(0.018), location: 0.975),
                    .init(color: Color.black.opacity(0.075), location: 1.00)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
    }
}

struct SlotContactShadow: View {
    var body: some View {
        LinearGradient(
            stops: [
                .init(color: Color.black.opacity(0.52), location: 0.00),
                .init(color: Color.black.opacity(0.24), location: 0.24),
                .init(color: Color.black.opacity(0.07), location: 0.58),
                .init(color: Color.clear, location: 1.00)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 20)
        .allowsHitTesting(false)
    }
}

struct DashedDivider: View {
    var body: some View {
        GeometryReader { geo in
            Path { path in
                path.move(to: CGPoint(x: 0, y: geo.size.height / 2))
                path.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height / 2))
            }
            .stroke(
                ReceiptTheme.dashLine.opacity(0.82),
                style: StrokeStyle(lineWidth: 1, dash: [3.2, 2.8])
            )
        }
        .frame(height: 1)
    }
}

/// Delicate Swiss receipt dotted leader line ("…………") linking task title to right-aligned time.
struct DottedLeaderLine: View {
    var body: some View {
        GeometryReader { geo in
            Path { path in
                let y = geo.size.height - 2
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: geo.size.width, y: y))
            }
            .stroke(
                ReceiptTheme.ink.opacity(0.24),
                style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [1, 3.2])
            )
        }
        .frame(height: 10)
        .frame(minWidth: 12)
    }
}

struct DecorativeBarcodeView: View {
    let seed: String
    var height: CGFloat = 30
    var barCount: Int = 56

    private var bars: [CGFloat] {
        var hash: UInt64 = 5381
        for byte in seed.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        var widths: [CGFloat] = []
        for i in 0..<barCount {
            let bit = (hash >> UInt64(i % 56)) & 0x3
            switch bit {
            case 0: widths.append(1.0)
            case 1: widths.append(2.3)
            case 2: widths.append(1.4)
            default: widths.append(3.2)
            }
            hash = hash &* 6364136223846793005 &+ 1
        }
        return widths
    }

    var body: some View {
        HStack(spacing: 1.35) {
            ForEach(Array(bars.enumerated()), id: \.offset) { idx, width in
                Rectangle()
                    .fill(idx % 2 == 0 ? ReceiptTheme.ink.opacity(0.92) : Color.clear)
                    .frame(width: width, height: height)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

enum MakerStampVariant: String, CaseIterable, Identifiable {
    case girl = "girl"     // 常规主形象：短发小螺旋版 (40%)
    case cap = "cap"       // 常规主形象：棒球帽小螺旋版 (40%)
    case cat = "cat"       // 稀有隐藏彩蛋：炸毛小猫拍勾选框 (10%)
    case bunny = "bunny"   // 稀有隐藏彩蛋：大耳圈圈呆毛兔 (10%)

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .girl: return "短发"
        case .cap: return "棒球帽"
        case .cat: return "炸毛猫"
        case .bunny: return "大耳兔"
        }
    }

    var menuTitle: String {
        switch self {
        case .girl: return "短发小螺旋"
        case .cap: return "棒球帽小螺旋"
        case .cat: return "炸毛小猫（隐藏款）"
        case .bunny: return "大耳精灵（隐藏款）"
        }
    }

    var isRareEasterEgg: Bool {
        self == .cat || self == .bunny
    }

    var resourceName: String {
        switch self {
        case .girl: return "stamp_girl"
        case .cap: return "stamp_cap"
        case .cat: return "stamp_cat"
        case .bunny: return "stamp_bunny"
        }
    }

    var tiltDegrees: Double {
        switch self {
        case .girl: return -11.5
        case .cap: return -13.5
        case .cat: return -9.5
        case .bunny: return -12.5
        }
    }

    /// Weighted deterministic per-day blind-box selection:
    /// - 80% signature maker portraits (`girl` 40%, `cap` 40%)
    /// - 20% rare Easter egg critters (`cat` 10%, `bunny` 10%)
    /// Keeps the live receipt and exported share poster 100% consistent on the same day.
    static func forSeed(_ seed: String) -> MakerStampVariant {
        var hash: UInt64 = 14695981039346656037
        for b in seed.utf8 {
            hash ^= UInt64(b)
            hash = hash &* 1099511628211
        }
        hash ^= hash >> 33
        hash = hash &* 0xff51afd7ed558ccd
        hash ^= hash >> 33
        let bucket = Int(hash % 100)
        switch bucket {
        case 0..<40:
            return .girl
        case 40..<80:
            return .cap
        case 80..<90:
            return .cat
        default:
            return .bunny
        }
    }

    static func resolve(seed: String, overrideID: String?) -> MakerStampVariant {
        if let overrideID, let explicit = MakerStampVariant(rawValue: overrideID) {
            return explicit
        }
        return forSeed(seed)
    }
}

enum MakerBrand {
    static let stampCrimson = Color(red: 0.788, green: 0.165, blue: 0.133) // #C92A22 朱红印泥

    private static var cachedStamps: [MakerStampVariant: NSImage] = [:]

    @MainActor
    static func stampImage(for variant: MakerStampVariant) -> NSImage? {
        if let cached = cachedStamps[variant] {
            return cached
        }
        let name = variant.resourceName
        // 1. Standard .app bundle Resources/
        if let url = Bundle.main.url(forResource: name, withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            cachedStamps[variant] = img
            return img
        }
        // 2. Development / --render-preview fallback relative to workspace Resources/
        let cwdCandidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/\(name).png")
        if FileManager.default.fileExists(atPath: cwdCandidate.path),
           let img = NSImage(contentsOf: cwdCandidate) {
            cachedStamps[variant] = img
            return img
        }
        return nil
    }
}

/// Crisp minimalist line/silhouette emblem modeled after the maker's spiral-hair deadpan character,
/// tailored for micro sizes on the brushed-silver printer bezel (laser engraved) and Settings header badge.
struct MakerMiniMark: View {
    var color: Color = .white
    var size: CGFloat = 14
    var isLineStyle: Bool = false

    var body: some View {
        Canvas { ctx, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            let s = min(w, h)
            let cx = w * 0.50
            let cy = h * 0.54

            if isLineStyle {
                // Crisp monochrome line-art variant (ideal for white-on-black Settings badge)
                let strokeW = max(1.15, s * 0.082)

                // Fluffy bob hair outer contour
                var hair = Path()
                hair.move(to: CGPoint(x: cx - s * 0.34, y: cy + s * 0.28))
                hair.addCurve(
                    to: CGPoint(x: cx - s * 0.36, y: cy - s * 0.08),
                    control1: CGPoint(x: cx - s * 0.44, y: cy + s * 0.22),
                    control2: CGPoint(x: cx - s * 0.42, y: cy + s * 0.04)
                )
                hair.addCurve(
                    to: CGPoint(x: cx + s * 0.36, y: cy - s * 0.08),
                    control1: CGPoint(x: cx - s * 0.28, y: cy - s * 0.50),
                    control2: CGPoint(x: cx + s * 0.28, y: cy - s * 0.50)
                )
                hair.addCurve(
                    to: CGPoint(x: cx + s * 0.34, y: cy + s * 0.28),
                    control1: CGPoint(x: cx + s * 0.42, y: cy + s * 0.04),
                    control2: CGPoint(x: cx + s * 0.44, y: cy + s * 0.22)
                )
                ctx.stroke(hair, with: .color(color), style: StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round))

                // Rounded chin curve
                var chin = Path()
                chin.move(to: CGPoint(x: cx - s * 0.25, y: cy + s * 0.04))
                chin.addQuadCurve(
                    to: CGPoint(x: cx + s * 0.25, y: cy + s * 0.04),
                    control: CGPoint(x: cx, y: cy + s * 0.46)
                )
                ctx.stroke(chin, with: .color(color), style: StrokeStyle(lineWidth: strokeW, lineCap: .round))

                // Cute bangs across forehead
                var bangs = Path()
                bangs.move(to: CGPoint(x: cx - s * 0.26, y: cy - s * 0.03))
                bangs.addLine(to: CGPoint(x: cx - s * 0.14, y: cy - s * 0.12))
                bangs.addLine(to: CGPoint(x: cx - s * 0.06, y: cy - s * 0.03))
                bangs.addLine(to: CGPoint(x: cx + s * 0.06, y: cy - s * 0.03))
                bangs.addLine(to: CGPoint(x: cx + s * 0.14, y: cy - s * 0.12))
                bangs.addLine(to: CGPoint(x: cx + s * 0.26, y: cy - s * 0.03))
                ctx.stroke(bangs, with: .color(color), style: StrokeStyle(lineWidth: strokeW * 0.88, lineCap: .round, lineJoin: .round))

                // Signature spiral swirl on upper-right hair!
                var spiral = Path()
                let spCx = cx + s * 0.155
                let spCy = cy - s * 0.235
                let steps = 28
                for i in 0...steps {
                    let t = Double(i) / Double(steps)
                    let angle = t * Double.pi * 3.1 - 0.5
                    let radius = s * (0.018 + 0.102 * t)
                    let pt = CGPoint(x: spCx + CGFloat(cos(angle)) * radius, y: spCy + CGFloat(sin(angle)) * radius)
                    if i == 0 { spiral.move(to: pt) } else { spiral.addLine(to: pt) }
                }
                ctx.stroke(spiral, with: .color(color), style: StrokeStyle(lineWidth: max(1.0, strokeW * 0.85), lineCap: .round))

                // Signature flat-topped deadpan half-lidded eyes
                let eyeY = cy + s * 0.06
                var lids = Path()
                lids.move(to: CGPoint(x: cx - s * 0.20, y: eyeY))
                lids.addLine(to: CGPoint(x: cx - s * 0.05, y: eyeY))
                lids.move(to: CGPoint(x: cx + s * 0.05, y: eyeY))
                lids.addLine(to: CGPoint(x: cx + s * 0.20, y: eyeY))
                ctx.stroke(lids, with: .color(color), style: StrokeStyle(lineWidth: strokeW * 0.95, lineCap: .round))

                let pupilR = s * 0.048
                let leftPupil = Path(ellipseIn: CGRect(x: cx - s * 0.125 - pupilR, y: eyeY, width: pupilR * 2, height: pupilR * 1.6))
                let rightPupil = Path(ellipseIn: CGRect(x: cx + s * 0.125 - pupilR, y: eyeY, width: pupilR * 2, height: pupilR * 1.6))
                ctx.fill(leftPupil, with: .color(color))
                ctx.fill(rightPupil, with: .color(color))

                // Tiny centered deadpan dash mouth
                var mouth = Path()
                mouth.move(to: CGPoint(x: cx - s * 0.045, y: cy + s * 0.21))
                mouth.addLine(to: CGPoint(x: cx + s * 0.045, y: cy + s * 0.21))
                ctx.stroke(mouth, with: .color(color), style: StrokeStyle(lineWidth: strokeW * 0.92, lineCap: .round))
            } else {
                // Laser-engraved stamp silhouette variant (ideal for brushed-silver metallic bezel!)
                let strokeW = max(0.95, s * 0.088)

                // Outer seal ring echoing the circular stamp
                let ring = Path(ellipseIn: CGRect(x: cx - s * 0.45, y: cy - s * 0.49, width: s * 0.90, height: s * 0.90))
                ctx.stroke(ring, with: .color(color.opacity(0.75)), lineWidth: max(0.8, s * 0.065))

                // Fluffy hair arch
                var hair = Path()
                hair.move(to: CGPoint(x: cx - s * 0.28, y: cy + s * 0.20))
                hair.addCurve(
                    to: CGPoint(x: cx + s * 0.28, y: cy + s * 0.20),
                    control1: CGPoint(x: cx - s * 0.34, y: cy - s * 0.42),
                    control2: CGPoint(x: cx + s * 0.34, y: cy - s * 0.42)
                )
                ctx.stroke(hair, with: .color(color), style: StrokeStyle(lineWidth: strokeW * 1.1, lineCap: .round))

                // Chin arc
                var chin = Path()
                chin.move(to: CGPoint(x: cx - s * 0.22, y: cy + s * 0.05))
                chin.addQuadCurve(
                    to: CGPoint(x: cx + s * 0.22, y: cy + s * 0.05),
                    control: CGPoint(x: cx, y: cy + s * 0.34)
                )
                ctx.stroke(chin, with: .color(color), style: StrokeStyle(lineWidth: strokeW * 0.95, lineCap: .round))

                // Tiny spiral curl on upper-right
                var spiral = Path()
                let spCx = cx + s * 0.13
                let spCy = cy - s * 0.18
                for i in 0...22 {
                    let t = Double(i) / 22.0
                    let angle = t * Double.pi * 2.8 - 0.5
                    let radius = s * (0.014 + 0.075 * t)
                    let pt = CGPoint(x: spCx + CGFloat(cos(angle)) * radius, y: spCy + CGFloat(sin(angle)) * radius)
                    if i == 0 { spiral.move(to: pt) } else { spiral.addLine(to: pt) }
                }
                ctx.stroke(spiral, with: .color(color), style: StrokeStyle(lineWidth: max(0.75, strokeW * 0.78), lineCap: .round))

                // Deadpan flat-top eyes
                let eyeY = cy + s * 0.02
                var eyes = Path()
                eyes.move(to: CGPoint(x: cx - s * 0.16, y: eyeY))
                eyes.addLine(to: CGPoint(x: cx - s * 0.04, y: eyeY))
                eyes.move(to: CGPoint(x: cx + s * 0.04, y: eyeY))
                eyes.addLine(to: CGPoint(x: cx + s * 0.16, y: eyeY))
                ctx.stroke(eyes, with: .color(color), style: StrokeStyle(lineWidth: strokeW, lineCap: .round))

                let pr = s * 0.04
                ctx.fill(Path(ellipseIn: CGRect(x: cx - s * 0.10 - pr, y: eyeY, width: pr * 2, height: pr * 1.5)), with: .color(color))
                ctx.fill(Path(ellipseIn: CGRect(x: cx + s * 0.10 - pr, y: eyeY, width: pr * 2, height: pr * 1.5)), with: .color(color))

                // Tiny dash mouth
                var mouth = Path()
                mouth.move(to: CGPoint(x: cx - s * 0.04, y: cy + s * 0.14))
                mouth.addLine(to: CGPoint(x: cx + s * 0.04, y: cy + s * 0.14))
                ctx.stroke(mouth, with: .color(color), style: StrokeStyle(lineWidth: strokeW * 0.85, lineCap: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 款 3 · 右下角“真实手盖压印”朱红印泥大圆核销章:
/// Renders the user's hand-carved crimson stamp PNG (`stamp_girl.png` / `stamp_cap.png`)
/// with `.blendMode(.multiply)` and organic diagonal tilt so the thermal paper grain bleeds naturally through the ink.
struct CircularMakerStampView: View {
    var diameter: CGFloat = 96
    var seed: String = ""
    var overrideID: String? = nil
    var forcedVariant: MakerStampVariant? = nil

    private var activeVariant: MakerStampVariant {
        forcedVariant ?? MakerStampVariant.resolve(seed: seed, overrideID: overrideID)
    }

    var body: some View {
        let variant = activeVariant
        Group {
            if let img = MakerBrand.stampImage(for: variant) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: diameter, height: diameter)
            } else {
                // Safe vector fallback if PNG resource were ever absent
                ZStack {
                    Circle()
                        .stroke(MakerBrand.stampCrimson, lineWidth: 2.2)
                        .frame(width: diameter, height: diameter)
                    Circle()
                        .stroke(MakerBrand.stampCrimson.opacity(0.6), lineWidth: 0.8)
                        .frame(width: diameter - 6, height: diameter - 6)
                    VStack(spacing: 2) {
                        Text("今日核销")
                            .font(.system(size: 10, weight: .black))
                        MakerMiniMark(color: MakerBrand.stampCrimson, size: diameter * 0.42, isLineStyle: true)
                        Text("ALL DONE")
                            .font(.system(size: 8.5, weight: .black, design: .monospaced))
                    }
                    .foregroundColor(MakerBrand.stampCrimson)
                }
                .frame(width: diameter, height: diameter)
            }
        }
        .rotationEffect(.degrees(variant.tiltDegrees))
        .opacity(0.89)
        .blendMode(.multiply)
        .allowsHitTesting(false)
        .transition(.scale(scale: 1.32).combined(with: .opacity))
    }
}

struct StampBadgeView: View {
    var seed: String = ""
    var body: some View {
        CircularMakerStampView(diameter: 90, seed: seed)
    }
}

/// Retro monospace thermal-receipt block progress bar (`[██████░░░░] 60%`)
struct ThermalProgressBarView: View {
    let done: Int
    let total: Int

    private var ratio: Double {
        guard total > 0 else { return 0 }
        return min(1.0, max(0.0, Double(done) / Double(total)))
    }

    private var filledBlocks: Int {
        Int(round(ratio * 10.0))
    }

    private var percent: Int {
        Int(round(ratio * 100.0))
    }

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 2.2) {
                ForEach(0..<10, id: \.self) { idx in
                    let isFilled = idx < filledBlocks
                    Rectangle()
                        .fill(
                            isFilled
                                ? ReceiptTheme.ink
                                : ReceiptTheme.ink.opacity(0.13)
                        )
                        .frame(height: 5.5)
                        .cornerRadius(0.8)
                }
            }
            .frame(maxWidth: .infinity)

            Text("\(percent)%")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(done == total ? ReceiptTheme.ink : ReceiptTheme.inkSecondary)
                .frame(width: 34, alignment: .trailing)
        }
    }
}
