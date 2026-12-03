import AppKit
import SwiftUI

/// Native AppKit click-or-drag surface for the metallic bezel and collapsed paper stub:
/// - `acceptsFirstMouse = true` guarantees **1-click instant response** even when another app is active!
/// - `mouseDownCanMoveWindow = false` prevents macOS from swallowing light clicks as window-drag checks.
/// - Moving < 5pt triggers `onTap` immediately on mouseUp; dragging >= 5pt hands off smoothly to `window.performDrag`.
struct FirstMouseTapOrDragView: NSViewRepresentable {
    var allowsWindowDrag: Bool = true
    let onTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(allowsWindowDrag: allowsWindowDrag, onTap: onTap)
    }

    func makeNSView(context: Context) -> CaptureNSView {
        let view = CaptureNSView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: CaptureNSView, context: Context) {
        context.coordinator.allowsWindowDrag = allowsWindowDrag
        context.coordinator.onTap = onTap
        nsView.coordinator = context.coordinator
    }

    final class Coordinator {
        var allowsWindowDrag: Bool
        var onTap: () -> Void

        init(allowsWindowDrag: Bool, onTap: @escaping () -> Void) {
            self.allowsWindowDrag = allowsWindowDrag
            self.onTap = onTap
        }
    }

    final class CaptureNSView: NSView {
        weak var coordinator: Coordinator?
        private var downEvent: NSEvent?
        private var downScreenPoint: NSPoint = .zero
        private var didStartWindowDrag = false

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override func mouseDown(with event: NSEvent) {
            downEvent = event
            downScreenPoint = NSEvent.mouseLocation
            didStartWindowDrag = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard !didStartWindowDrag,
                  let coord = coordinator,
                  coord.allowsWindowDrag,
                  let initialEvent = downEvent else { return }
            let cur = NSEvent.mouseLocation
            let dist = hypot(cur.x - downScreenPoint.x, cur.y - downScreenPoint.y)
            if dist >= 5.0 {
                didStartWindowDrag = true
                window?.performDrag(with: initialEvent)
            }
        }

        override func mouseUp(with event: NSEvent) {
            defer {
                downEvent = nil
                didStartWindowDrag = false
            }
            guard !didStartWindowDrag else { return }
            let cur = NSEvent.mouseLocation
            let dist = hypot(cur.x - downScreenPoint.x, cur.y - downScreenPoint.y)
            if dist < 6.0 {
                coordinator?.onTap()
            }
        }
    }
}

/// Pure window-drag capture surface for the `DAILY RECEIPT` top header banner
/// (allows dragging the floating widget by its header without enabling full-paper background dragging).
struct WindowDragOnlyView: NSViewRepresentable {
    func makeNSView(context: Context) -> DragOnlyNSView {
        DragOnlyNSView()
    }

    func updateNSView(_ nsView: DragOnlyNSView, context: Context) {}

    final class DragOnlyNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

enum PrinterSlotMetrics {
    static let bezelHeight: CGFloat = 42
    static let slotCenterY: CGFloat = 21          // Dead-center vertically, matching real slot bezel
    static let slotHeight: CGFloat = 8
    static let expandedBezelWidth: CGFloat = 374
    static let expandedPaperWidth: CGFloat = 320  // 27pt brushed metal flange on each side
    static let expandedSlotWidth: CGFloat = 334   // 7pt dark slit visible flanking left & right of paper

    static let collapsedBezelWidth: CGFloat = 246
    static let collapsedPaperWidth: CGFloat = 200
    static let collapsedSlotWidth: CGFloat = 212
}

/// Layer 1 (Back): Complete photorealistic brushed-silver metallic printer bezel
/// including the inner recessed channel, dead-center deep black exit slot, and lower metallic lip.
struct PrinterSlotBackLayer: View {
    let bezelWidth: CGFloat
    let slotWidth: CGFloat
    var isStaticPreview: Bool = false
    var onTapBezel: (() -> Void)? = nil

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color(white: 0.72), location: 0.00),
                            .init(color: Color(white: 0.98), location: 0.09),
                            .init(color: Color(white: 0.94), location: 0.22),
                            .init(color: Color(white: 0.78), location: 0.46),
                            .init(color: Color(white: 0.74), location: 0.54),
                            .init(color: Color(white: 0.89), location: 0.80),
                            .init(color: Color(white: 0.96), location: 0.92),
                            .init(color: Color(white: 0.62), location: 1.00)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: Color.black.opacity(0.14), location: 0.00),
                                    .init(color: Color.white.opacity(0.32), location: 0.08),
                                    .init(color: Color.black.opacity(0.05), location: 0.26),
                                    .init(color: Color.white.opacity(0.24), location: 0.50),
                                    .init(color: Color.black.opacity(0.06), location: 0.76),
                                    .init(color: Color.white.opacity(0.30), location: 0.92),
                                    .init(color: Color.black.opacity(0.16), location: 1.00)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color(white: 0.55), Color(white: 0.92), Color(white: 0.42)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.9
                        )
                )
                .shadow(color: Color.black.opacity(0.28), radius: 6, x: 0, y: 3)
                .shadow(color: Color.black.opacity(0.14), radius: 1.5, x: 0, y: 1)

            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color(white: 0.62), location: 0.00),
                            .init(color: Color(white: 0.80), location: 0.22),
                            .init(color: Color(white: 0.90), location: 0.44),
                            .init(color: Color(white: 0.72), location: 0.50),
                            .init(color: Color(white: 0.88), location: 0.60),
                            .init(color: Color(white: 0.82), location: 0.82),
                            .init(color: Color(white: 0.66), location: 1.00)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.black.opacity(0.30), Color.white.opacity(0.75)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                )
                .padding(.horizontal, 5)
                .padding(.vertical, 4)

            ZStack {
                Capsule()
                    .fill(Color.black.opacity(0.24))
                    .frame(width: slotWidth + 4, height: PrinterSlotMetrics.slotHeight + 2.5)
                    .blur(radius: 0.8)

                Capsule()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color(white: 0.02), location: 0.0),
                                .init(color: Color(white: 0.08), location: 0.55),
                                .init(color: Color(white: 0.02), location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: slotWidth, height: PrinterSlotMetrics.slotHeight)
                    .overlay(
                        Capsule()
                            .stroke(Color.white.opacity(0.35), lineWidth: 0.6)
                            .offset(y: 0.8)
                            .mask(Capsule())
                    )
            }
            if !isStaticPreview, let onTapBezel {
                FirstMouseTapOrDragView(allowsWindowDrag: true, onTap: onTapBezel)
                    .frame(width: bezelWidth, height: PrinterSlotMetrics.bezelHeight)
            }
        }
        .frame(width: bezelWidth, height: PrinterSlotMetrics.bezelHeight)
    }
}

enum BezelLampStyle: Equatable {
    case calmGreen
    case openAmberPulse
    case urgentRedPulse
    case standbyDim
}

/// Layer 3 (Front, top half ONLY): Sits above y = slotCenterY so the emerging paper
/// passes cleanly underneath the upper metallic lip while draping OVER the lower metallic lip.
struct PrinterSlotUpperOverlay: View {
    let bezelWidth: CGFloat
    let isRecording: Bool
    let isPrinting: Bool
    let hasReminder: Bool
    let isExpanded: Bool
    let isHoveringBezel: Bool
    var isClosedForDay: Bool = false
    var isFocusing: Bool = false
    var isStaticPreview: Bool = false
    var lampStyle: BezelLampStyle = .calmGreen
    var statusLabel: String? = nil

    let onToggleExpand: () -> Void
    let onToggleVoice: () -> Void
    let onOpenSettings: () -> Void

    @State private var ledBlink: Bool = false

    private var isLedPulsing: Bool {
        if isRecording || isPrinting || hasReminder || isFocusing { return true }
        return lampStyle == .openAmberPulse || lampStyle == .urgentRedPulse
    }

    private var ledColor: Color {
        if isRecording || hasReminder || isFocusing { return ReceiptTheme.stampRed }
        if isPrinting { return Color(red: 0.14, green: 0.82, blue: 0.42) }
        if isClosedForDay { return Color(white: 0.52) }
        switch lampStyle {
        case .calmGreen: return Color(red: 0.24, green: 0.72, blue: 0.44)
        case .openAmberPulse: return Color(red: 0.90, green: 0.46, blue: 0.14)
        case .urgentRedPulse: return ReceiptTheme.stampRed
        case .standbyDim: return Color(white: 0.52)
        }
    }

    private var pulseDuration: Double {
        if isRecording || hasReminder { return 0.50 }
        if lampStyle == .urgentRedPulse || isFocusing { return 0.75 }
        return 1.25
    }

    private var effectiveStatusText: (text: String, color: Color)? {
        if isRecording {
            return ("REC", ReceiptTheme.stampRed)
        }
        if isPrinting {
            return ("PRINTING", Color(white: 0.24))
        }
        if isFocusing {
            return ("FOCUSING", ReceiptTheme.stampRed)
        }
        if let label = statusLabel, !label.isEmpty {
            let color: Color = (lampStyle == .urgentRedPulse)
                ? ReceiptTheme.stampRed
                : Color(white: 0.26)
            return (label, color)
        }
        return nil
    }

    var body: some View {
        ZStack(alignment: .top) {
            if !isStaticPreview {
                FirstMouseTapOrDragView(allowsWindowDrag: true, onTap: onToggleExpand)
                    .frame(width: bezelWidth, height: PrinterSlotMetrics.slotCenterY)
            }

            HStack(spacing: 5.5) {
                Circle()
                    .fill(ledColor)
                    .frame(width: 4.8, height: 4.8)
                    .shadow(color: ledColor.opacity(0.9), radius: isLedPulsing ? 3.5 : 1.0)
                    .opacity(isLedPulsing ? (ledBlink ? 1.0 : 0.30) : 0.88)
                    .allowsHitTesting(false)
                    .onAppear {
                        if isLedPulsing {
                            withAnimation(.easeInOut(duration: pulseDuration).repeatForever(autoreverses: true)) {
                                ledBlink = true
                            }
                        }
                    }
                    .onChange(of: isLedPulsing) { _, active in
                        if active {
                            withAnimation(.easeInOut(duration: pulseDuration).repeatForever(autoreverses: true)) {
                                ledBlink = true
                            }
                        } else {
                            withAnimation(.default) { ledBlink = false }
                        }
                    }

                if let status = effectiveStatusText {
                    Text(status.text)
                        .font(.system(size: 7.8, weight: .bold, design: .monospaced))
                        .tracking(0.55)
                        .foregroundColor(status.color)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                } else {
                    // Subtle laser-engraved maker mark on the brushed-silver bezel (zero visual noise)
                    MakerMiniMark(color: Color(white: 0.22), size: 11.5, isLineStyle: false)
                        .opacity(isHoveringBezel ? 0.66 : 0.38)
                        .animation(.easeOut(duration: 0.16), value: isHoveringBezel)
                        .allowsHitTesting(false)
                }

                Spacer(minLength: 4)

                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(Color(white: 0.26))
                        .frame(width: 22, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("打开设置")
                .opacity((isHoveringBezel || isRecording || isPrinting) ? 0.92 : 0.45)
                .animation(.easeOut(duration: 0.16), value: isHoveringBezel)
            }
            .padding(.horizontal, 10)
            .padding(.top, 2)
        }
        .frame(width: bezelWidth, height: PrinterSlotMetrics.slotCenterY, alignment: .top)
    }
}
