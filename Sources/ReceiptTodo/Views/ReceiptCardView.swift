import AppKit
import SwiftUI

struct RootWidgetView: View {
    @ObservedObject var store: TodoStore
    @ObservedObject var speech: SpeechService

    private var anchorAlignment: Alignment {
        store.isAnchoredLeft ? .topLeading : .topTrailing
    }

    var body: some View {
        ZStack(alignment: anchorAlignment) {
            if store.isExpanded {
                ReceiptCardView(store: store, speech: speech)
            } else {
                CollapsedPillView(store: store, speech: speech)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: anchorAlignment)
        .background(Color.clear)
        .contextMenu {
            Button(store.isExpanded ? "收起小票" : "展开小票") {
                store.toggleExpanded()
            }
            Button(
                speech.isRecording
                    ? "停止录音并打印"
                    : (store.settings.globalHotkeyEnabled
                        ? "语音输入今日待办 (\(store.settings.globalHotkey.displaySymbols))"
                        : "语音输入今日待办")
            ) {
                store.toggleVoiceRecording()
            }
            Button("AI 一键整理当前待办") {
                Task { await store.reorganizePendingWithAI() }
            }
            if store.receipt.doneCount > 0 {
                Button("复制已完成事项 (日报/周报)") {
                    store.copyCompletedToClipboard()
                }
            }
            if !store.receipt.items.isEmpty {
                Button("生成打卡分享图...") {
                    store.openShareCardForCurrentReceipt()
                }
            }
            Button("重新吐纸打印效果") {
                store.replayPrintAnimation()
            }
            if store.canTearOffCurrentReceipt {
                Button("结束今日 · 撕下小票") {
                    store.triggerAnimatedTearOff()
                }
            }
            if store.isTodayTornOff {
                Button("撤销撕下 · 恢复今日小票") {
                    store.undoTearOffToday()
                }
            }
            if store.settings.makerStudioUnlocked {
                Menu("今日核销印章") {
                    Button {
                        store.setCustomStampForCurrentReceipt(nil)
                    } label: {
                        HStack {
                            Text("盲盒随机（默认 80% / 20%）")
                            if store.receipt.customStampID == nil {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    Divider()
                    ForEach(MakerStampVariant.allCases) { variant in
                        Button {
                            store.setCustomStampForCurrentReceipt(variant.rawValue)
                        } label: {
                            HStack {
                                Text(variant.menuTitle)
                                if store.receipt.customStampID == variant.rawValue {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
            }
            Divider()
            Button("设置语音引擎与 API Key...") {
                store.openSettings()
            }
            Button("回到右上角默认位置") {
                store.resetWindowPosition()
            }
            Divider()
            Button("退出小票待办") {
                NSApp.terminate(nil)
            }
        }
    }
}

private struct PaperHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 520
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private enum DragSlotKind: Equatable {
    case item(UUID, groupID: UUID?)
    case groupHeader(UUID?)
}

private struct DragSlotFrame: Equatable {
    let kind: DragSlotKind
    let frame: CGRect
}

private struct DragSlotFramesKey: PreferenceKey {
    static var defaultValue: [DragSlotFrame] = []
    static func reduce(value: inout [DragSlotFrame], nextValue: () -> [DragSlotFrame]) {
        value.append(contentsOf: nextValue())
    }
}

private struct DropTargetState: Equatable {
    let targetID: UUID?
    let insertAfter: Bool
    let targetGroupID: UUID?
}

private enum ComposerGroupSelection: Equatable {
    case auto
    case group(UUID)
    case other
}

private struct GroupSectionFramesKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct ReceiptCardView: View {
    @ObservedObject var store: TodoStore
    @ObservedObject var speech: SpeechService

    @State private var newTaskTitle: String = ""
    @State private var editingItemID: UUID?
    @State private var editingDraft: String = ""
    @State private var measuredPaperHeight: CGFloat = 520
    @State private var isHoveringBezel: Bool = false
    @State private var isHoveringTearHandle: Bool = false
    @State private var isActivelyDraggingTear: Bool = false

    // Inline custom group creation / rename
    @State private var isCreatingGroup: Bool = false
    @State private var newGroupName: String = ""
    @State private var newGroupColor: TodoColorTag = .red
    @State private var renamingGroupID: UUID?
    @State private var renamingGroupDraft: String = ""

    // Subtask inline addition / editing
    @State private var addingSubtaskForItemID: UUID?
    @State private var newSubtaskDraft: String = ""

    // Smooth pointer drag-and-drop state (zero window-drag conflict!)
    @State private var draggingItemID: UUID?
    @State private var dragOffsetY: CGFloat = 0
    @State private var dragSlotFrames: [DragSlotFrame] = []
    @State private var dropTarget: DropTargetState?

    // Whole-group priority drag-and-drop state
    @State private var draggingGroupID: UUID?
    @State private var groupDragOffsetY: CGFloat = 0
    @State private var groupSectionFrames: [UUID: CGRect] = [:]
    @State private var groupDropTargetIndex: Int?
    @State private var hoveringGroupHeaderID: UUID?

    // Composer group target (AI auto-classify when API Key set, or local Plan B / manual selection)
    @State private var composerGroupSelection: ComposerGroupSelection = .auto

    // Hover lock so auto-collapse never fires while typing or editing
    @FocusState private var isComposerFocused: Bool
    @FocusState private var isNewGroupFieldFocused: Bool

    private var hasActiveInlineInteraction: Bool {
        isComposerFocused
            || isNewGroupFieldFocused
            || editingItemID != nil
            || isCreatingGroup
            || renamingGroupID != nil
            || addingSubtaskForItemID != nil
            || draggingItemID != nil
            || draggingGroupID != nil
    }

    private let bezelWidth = PrinterSlotMetrics.expandedBezelWidth
    private let slotWidth = PrinterSlotMetrics.expandedSlotWidth
    private let paperWidth = PrinterSlotMetrics.expandedPaperWidth

    private var verticalFeedOffset: CGFloat {
        let clamped = max(0.0, min(1.02, store.paperReveal))
        return -(1.0 - clamped) * measuredPaperHeight
    }

    /// Gentle, non-violent physical downward travel:
    /// right-hand untorn corner stays closely anchored to the cutter slit until detachment,
    /// while the torn left edge opens cleanly downward; after full tear, drifts peacefully down.
    private var tearVerticalOffset: CGFloat {
        let tension = min(store.tearPullDistance, 22.0) * 0.16
        let peelDrop = store.tearProgress * 5.5
        let driftDrop = store.tearDriftProgress * 78.0
        return tension + peelDrop + driftDrop
    }

    /// Subtle leftward compensation while tilting so the bottom-right serrated corner never clips the viewport
    private var tearHorizontalOffset: CGFloat {
        -(store.tearProgress * 11.0 + store.tearDriftProgress * 8.0)
    }

    /// Gentle hinge pivot around the still-attached top-right cutter edge
    private var tearTiltDegrees: Double {
        -(Double(store.tearProgress) * 2.8 + Double(store.tearDriftProgress) * 2.6)
    }

    private var paperOpacity: Double {
        max(0.0, 1.0 - Double(store.tearDriftProgress))
    }

    private var remnantStubOpacity: Double {
        guard store.tearProgress > 0.03 else { return 0.0 }
        return max(0.0, 1.0 - Double(store.tearDriftProgress) * 1.55)
    }

    var body: some View {
        ZStack(alignment: .top) {
            // LAYER 1 (Back): Complete brushed-silver printer bezel + center black slot + lower lip
            PrinterSlotBackLayer(
                bezelWidth: bezelWidth,
                slotWidth: slotWidth,
                isStaticPreview: store.isRenderingStaticPreview,
                onTapBezel: {
                    if store.focusedItem != nil {
                        store.exitFocusMode()
                    } else {
                        store.collapseToSlot()
                    }
                }
            )
            .zIndex(1)

            // LAYER 2 (Middle): Paper Viewport anchored at EXACT center of the dark slit
            ZStack(alignment: .top) {
                // Matching tiny serrated remnant stub staying inside the cutter slit as the receipt peels away
                if store.tearProgress > 0.03 {
                    SlotRemnantStubView(width: paperWidth, tearProgress: store.tearProgress)
                        .offset(y: -store.tearDriftProgress * 11.0)
                        .opacity(remnantStubOpacity)
                        .zIndex(1)
                }

                Group {
                    if let focused = store.focusedItem {
                        focusLockPaperStrip(focused)
                    } else if store.isShowingPostTearStub {
                        postTearRestStubPaper
                    } else {
                        paperStripContent
                    }
                }
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: PaperHeightKey.self, value: geo.size.height)
                    }
                )
                .rotationEffect(.degrees(store.paperNudgeAngle), anchor: .top)
                .rotationEffect(.degrees(tearTiltDegrees), anchor: .topTrailing)
                .offset(x: tearHorizontalOffset, y: verticalFeedOffset + tearVerticalOffset)
                .opacity(paperOpacity)
                .rotation3DEffect(
                    .degrees(store.isPrinting ? 3.0 : 0.0),
                    axis: (x: 1, y: 0, z: 0),
                    anchor: .top,
                    perspective: 0.45
                )
                .animation(.spring(response: 0.34, dampingFraction: 0.64), value: store.isPrinting)
                .padding(.bottom, (store.isShowingPostTearStub || store.focusedItem != nil) ? 16 : 64)
                .zIndex(2)

                SlotContactShadow()
                    .frame(width: paperWidth - 4)
                    .opacity(store.paperReveal > 0.01 ? max(0.0, 1.0 - Double(store.tearDriftProgress) * 1.4) : 0.0)
                    .zIndex(3)
            }
            .frame(width: bezelWidth, alignment: .top)
            .clipped()
            .padding(.top, PrinterSlotMetrics.slotCenterY)
            .zIndex(5)
            .onPreferenceChange(PaperHeightKey.self) { height in
                if height > 80 {
                    measuredPaperHeight = height
                }
            }

            // LAYER 3 (Front, upper half only): Hardware LED & discreet rim controls
            PrinterSlotUpperOverlay(
                bezelWidth: bezelWidth,
                isRecording: speech.isRecording,
                isPrinting: store.isPrinting,
                hasReminder: store.activeReminderItem != nil,
                isExpanded: true,
                isHoveringBezel: isHoveringBezel,
                isClosedForDay: store.isTodayTornOff,
                isFocusing: store.focusedItem != nil,
                isStaticPreview: store.isRenderingStaticPreview,
                lampStyle: store.bezelLampStyle,
                statusLabel: store.isHoverPinned ? "PINNED" : nil,
                onToggleExpand: {
                    if store.focusedItem != nil {
                        store.exitFocusMode()
                    } else {
                        store.collapseToSlot()
                    }
                },
                onToggleVoice: { store.toggleVoiceRecording() },
                onOpenSettings: { store.openSettings() }
            )
            .onHover { hovering in
                isHoveringBezel = hovering
            }
            .zIndex(10)
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .onChange(of: hasActiveInlineInteraction) { _, active in
            store.isUserInteracting = active
        }
    }

    // MARK: - Physical Hanging Thermal Paper Strip (Airy Editorial Receipt Layout + Serrated Hem)

    private var paperStripContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Design A: Inverted carbon-black thermal reminder strip (only when a scheduled task is due!)
            if let reminder = store.activeReminderItem {
                InvertedThermalReminderStrip(
                    item: reminder,
                    onComplete: { store.completeActiveReminder() },
                    onSnooze: { store.snoozeActiveReminder(minutes: 10) },
                    onDismiss: { store.dismissActiveReminder() }
                )
                .padding(.top, 18)
                .padding(.bottom, 14)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Generous airy breathing room below the slot contact shadow
            receiptHeaderSection
                .padding(.top, store.activeReminderItem == nil ? 22 : 2)
                .padding(.bottom, 14)

            // Clean structured receipt metadata block
            metadataSection
                .padding(.bottom, 12)

            // Editorial column header: ITEM / TIME framed by crisp thin rules
            columnHeaderSection
                .padding(.bottom, 6)

            if store.isViewingActiveDay && !store.carryOverCandidates.isEmpty {
                carryOverSection
                    .padding(.vertical, 8)
            }

            // Inline new-group creator bar (appears smoothly only when user clicks "+ 分组" or menu item)
            if isCreatingGroup && store.isViewingActiveDay {
                inlineGroupCreatorBar
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Breathable todo items list (flat or Image-2 custom groups, draggable & colorable)
            todoListSection
                .padding(.top, 2)

            // Seamless inline ghost input + compact mic (Scheme 1A: in-place voice recording & parsing!)
            if store.isViewingActiveDay {
                inlineComposerAndVoiceRow
                    .padding(.top, store.receipt.items.isEmpty ? 4 : 6)
            } else {
                archiveReturnSection
                    .padding(.top, 12)
            }

            if let err = store.aiErrorBanner {
                aiErrorCard(err)
                    .padding(.top, 10)
            }

            if let toast = store.toastMessage {
                toastBanner(toast)
                    .padding(.top, 8)
            }

            DashedDivider()
                .padding(.top, 14)
                .padding(.bottom, 12)

            // Airy footer with totals, barcode + condensed ··· frosted menu
            let showBottomTearCue = store.isViewingToday && !store.isTodayTornOff && !store.receipt.items.isEmpty
            footerSection
                .padding(.bottom, (showBottomTearCue || store.isViewingTomorrow) ? 10 : 22)

            // Active today: discreet tactile bottom-hem pull-to-tear handle
            if showBottomTearCue {
                tearOffHandleSection
                    .padding(.bottom, 10)
            } else if store.isViewingTomorrow {
                tomorrowFooterNote
                    .padding(.bottom, 12)
            }
        }
        .padding(.horizontal, 24) // Wide editorial margins for real receipt breathing room!
        .frame(width: paperWidth)
        .background(ThermalPaperSurface())
        .overlay(alignment: .bottomTrailing) {
            if store.receipt.isAllDone {
                let showBottomTearCue = store.isViewingToday && !store.isTodayTornOff && !store.receipt.items.isEmpty
                CircularMakerStampView(
                    diameter: 118,
                    seed: store.receipt.dateString,
                    overrideID: store.receipt.customStampID
                )
                .padding(.trailing, 10)
                .padding(.bottom, showBottomTearCue ? 26 : 10)
            }
        }
        .clipShape(
            DoubleSerratedReceiptShape(
                topPinch: 1.6,
                toothWidth: 13.5,
                toothHeight: 6.5,
                topToothHeight: 4.8,
                topTearProgress: store.tearProgress
            )
        )
        .overlay(
            DoubleSerratedReceiptShape(
                topPinch: 1.6,
                toothWidth: 13.5,
                toothHeight: 6.5,
                topToothHeight: 4.8,
                topTearProgress: store.tearProgress
            )
            .stroke(Color.black.opacity(0.08), lineWidth: 0.6)
        )
        .shadow(color: Color.black.opacity(0.28), radius: 13, x: 0, y: 8)
        .shadow(color: Color.black.opacity(0.14), radius: 2.5, x: 0, y: 2)
        .overlay(alignment: .top) {
            if store.tearPullDistance > 2 && store.tearProgress < 0.99 {
                PerforationSeamLine(
                    tearProgress: store.tearProgress,
                    tensionOpacity: min(1.0, Double(store.tearPullDistance) / 18.0)
                )
                .padding(.horizontal, 2)
                .padding(.top, 1)
            }
        }
        .padding(.bottom, 18) // Space inside viewport so serrated shadow never clips
    }

    // MARK: - Subtle Tactile Bottom-Hem Pull-to-Tear Handle

    private var tearHandleLabel: String {
        if isActivelyDraggingTear || store.tearPullDistance > 2 {
            if store.tearProgress >= 0.70 {
                return "松手即可撕下归档"
            } else if store.tearProgress > 0.05 {
                return "正在沿齿线撕开 · \(Int(store.tearProgress * 100))%"
            } else {
                return "继续轻拉 · 沿齿线撕开"
            }
        }
        return "下拉撕下今日小票"
    }

    private var tearOffHandleSection: some View {
        let active = isActivelyDraggingTear || store.tearPullDistance > 2
        let ready = store.tearProgress >= 0.70

        return ZStack {
            VStack(spacing: 4) {
                // Delicate grip bar / progressive hairline indicator
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(ReceiptTheme.ink.opacity(active ? 0.14 : (isHoveringTearHandle ? 0.24 : 0.12)))
                        .frame(width: active ? 64 : 26, height: 2.5)

                    if active && store.tearProgress > 0.01 {
                        Capsule()
                            .fill(ready ? ReceiptTheme.ink : ReceiptTheme.inkSecondary)
                            .frame(width: 64 * max(0.05, min(1.0, store.tearProgress)), height: 2.5)
                    }
                }
                .animation(.easeOut(duration: 0.16), value: active)

                HStack(spacing: 3.5) {
                    if !active {
                        Image(systemName: "chevron.compact.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(ReceiptTheme.inkMuted.opacity(isHoveringTearHandle ? 0.85 : 0.45))
                    }
                    Text(tearHandleLabel)
                        .font(.system(size: 9.5, weight: ready ? .bold : .medium, design: .monospaced))
                        .foregroundColor(
                            ready
                                ? ReceiptTheme.ink
                                : (active || isHoveringTearHandle ? ReceiptTheme.inkSecondary : ReceiptTheme.inkMuted.opacity(0.62))
                        )
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .contentShape(Rectangle())

            // AppKit NSView capture layer: guarantees mouseDownCanMoveWindow = false so pulling NEVER drags the NSPanel!
            if !store.isRenderingStaticPreview {
                PullToTearMouseCaptureView(
                    isEnabled: store.canTearOffCurrentReceipt,
                    onHoverChanged: { hovering in
                        withAnimation(.easeOut(duration: 0.16)) {
                            isHoveringTearHandle = hovering
                        }
                    },
                    onActiveChanged: { dragging in
                        isActivelyDraggingTear = dragging
                    },
                    onPullChanged: { dy in
                        store.updateManualTear(pullDistance: dy)
                    },
                    onPullEnded: { dy in
                        store.finishManualTear(pullDistance: dy)
                    }
                )
                .frame(maxWidth: .infinity)
                .frame(height: 30)
            }
        }
        .padding(.horizontal, -8)
        .help("按住此处轻轻向下拉，可沿顶部齿线撕下今日小票")
    }

    // MARK: - Focus Lock Mode: High-Urgency Giant Countdown Black Thermal Strip

    private func focusLockPaperStrip(_ item: TodoItem) -> some View {
        let urgentRed = Color(red: 0.96, green: 0.28, blue: 0.22)
        let isUrgent = store.isFocusFinalStretch
        let clockColor: Color = isUrgent ? urgentRed : .white

        return VStack(alignment: .leading, spacing: 0) {
            // Top bar: live status + 1-click countdown presets (15m / 25m / 45m)
            HStack(spacing: 6) {
                Circle()
                    .fill(store.isFocusPaused ? Color.white.opacity(0.35) : urgentRed)
                    .frame(width: 6.5, height: 6.5)

                Text(store.isFocusOvertime ? "已超时" : (store.isFocusPaused ? "已暂停" : "死磕倒计时"))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .tracking(0.9)
                    .foregroundColor(store.isFocusOvertime ? urgentRed : Color.white.opacity(0.72))

                Spacer()

                HStack(spacing: 4) {
                    ForEach([15, 25, 45], id: \.self) { mins in
                        let selected = store.focusTotalSeconds == mins * 60 && !store.isFocusOvertime
                        Button {
                            store.setFocusDuration(minutes: mins)
                        } label: {
                            Text("\(mins)m")
                                .font(.system(size: 9.5, weight: selected ? .bold : .medium, design: .monospaced))
                                .foregroundColor(selected ? ReceiptTheme.ink : Color.white.opacity(0.65))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(selected ? Color.white : Color.white.opacity(0.10))
                                .cornerRadius(3)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.top, 16)

            // HERO GIANT COUNTDOWN CLOCK (Visceral Urgency!)
            Text(store.formattedFocusCountdown)
                .font(.system(size: 46, weight: .black, design: .monospaced))
                .monospacedDigit()
                .tracking(1.5)
                .foregroundColor(clockColor)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .contentTransition(.numericText(countsDown: true))

            // Draining tension progress bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.14))
                        .frame(height: 3.5)

                    Capsule()
                        .fill(isUrgent ? urgentRed : Color.white.opacity(0.92))
                        .frame(width: max(0, geo.size.width * store.focusRemainingFraction), height: 3.5)
                        .animation(.linear(duration: 0.9), value: store.focusRemainingSeconds)
                }
            }
            .frame(height: 4)
            .padding(.bottom, 12)

            // Current locked task title
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(item.title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if let timeLabel = item.displayTimeLabel {
                    Text(timeLabel)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(store.isItemDue(item) ? urgentRed : Color.white.opacity(0.55))
                        .fixedSize()
                }
            }

            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(height: 1)
                .padding(.vertical, 11)

            // Bottom action row: Complete + Pause/Resume + +5m + Exit
            HStack(spacing: 8) {
                Button {
                    store.completeFocusedItem()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .black))
                        Text("划掉完成")
                            .font(.system(size: 11.5, weight: .bold))
                    }
                    .foregroundColor(ReceiptTheme.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Color.white)
                    .cornerRadius(4)
                }
                .buttonStyle(.plain)

                Button {
                    store.toggleFocusPause()
                } label: {
                    Image(systemName: store.isFocusPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white.opacity(0.88))
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.12))
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)
                .help(store.isFocusPaused ? "继续倒计时" : "暂停倒计时")

                Button {
                    store.extendFocus(minutes: 5)
                } label: {
                    Text("+5m")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.82))
                        .padding(.horizontal, 7)
                        .frame(height: 28)
                        .background(Color.white.opacity(0.10))
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)
                .help("加时 5 分钟")

                Spacer()

                Button {
                    store.exitFocusMode()
                } label: {
                    Text("退出")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.55))
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 18)
        }
        .padding(.horizontal, 22)
        .frame(width: paperWidth)
        .background(
            Color(red: 0.08, green: 0.082, blue: 0.09)
                .clipShape(ThermalReceiptShape(topPinch: 1.6, toothWidth: 13.5, toothHeight: 6.5))
                .shadow(color: Color.black.opacity(0.38), radius: 16, x: 0, y: 9)
                .shadow(color: Color.black.opacity(0.20), radius: 3, x: 0, y: 2)
        )
        .overlay(
            ThermalReceiptShape(topPinch: 1.6, toothWidth: 13.5, toothHeight: 6.5)
                .stroke(isUrgent ? urgentRed.opacity(0.35) : Color.white.opacity(0.08), lineWidth: 0.8)
        )
        .padding(.bottom, 12)
    }

    // MARK: - Post-Tear Serene Compact "NEXT ROLL" Stub (After Today Is Torn Off)

    private var postTearRestStubPaper: some View {
        let shortToday = store.todayDateString.suffix(5).replacingOccurrences(of: "-", with: ".")
        let allDone = store.tornOffTodayTotalCount > 0 && store.tornOffTodayDoneCount == store.tornOffTodayTotalCount

        return VStack(spacing: 0) {
            // Calm fresh-roll header
            VStack(spacing: 5) {
                Text("NEXT ROLL")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .tracking(2.2)
                    .foregroundColor(ReceiptTheme.inkMuted)

                HStack(spacing: 6) {
                    Button {
                        store.goToPreviousDate()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(store.canGoPreviousDate ? ReceiptTheme.inkSecondary : ReceiptTheme.inkMuted.opacity(0.3))
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!store.canGoPreviousDate)
                    .help("翻看今日已撕下的小票")

                    Text(DailyReceipt.displayDate(for: store.receipt.dateString))
                        .font(.system(size: 15, weight: .black, design: .monospaced))
                        .foregroundColor(ReceiptTheme.ink)

                    Color.clear.frame(width: 16, height: 16)
                }
            }
            .padding(.top, 22)
            .padding(.bottom, 13)

            DashedDivider()
                .opacity(0.55)
                .padding(.bottom, 12)

            // Quiet single-line completion summary for today
            HStack {
                Text("今日已收官 · \(shortToday)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(ReceiptTheme.inkSecondary)
                Spacer()
                Text("\(store.tornOffTodayDoneCount) / \(store.tornOffTodayTotalCount) DONE")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(allDone ? ReceiptTheme.stampRed : ReceiptTheme.inkSecondary)
            }
            .padding(.bottom, 14)

            // Quiet, balanced 3-action bar: Start Tomorrow / View Share Card / Restore Today
            HStack(spacing: 10) {
                Button {
                    store.startPlanningTomorrow()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                        Text("写明天")
                            .font(.system(size: 11.5, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(ReceiptTheme.ink)
                    .cornerRadius(5)
                }
                .buttonStyle(.plain)
                .help("展开明日空白小票，提前规划明天安排")

                Spacer(minLength: 4)

                Button {
                    store.openShareCardForTornOffToday()
                } label: {
                    Text("[ 打卡图 ]")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(ReceiptTheme.inkSecondary)
                }
                .buttonStyle(.plain)
                .help("再次展示今日打卡分享图")

                Button {
                    store.undoTearOffToday()
                } label: {
                    Text("[ 恢复今日 ]")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(ReceiptTheme.inkMuted)
                }
                .buttonStyle(.plain)
                .help("撤销撕下，恢复今日小票")
            }
            .padding(.bottom, 22)
        }
        .padding(.horizontal, 24)
        .frame(width: paperWidth)
        .background(
            ThermalPaperSurface()
                .clipShape(ThermalReceiptShape(topPinch: 1.6, toothWidth: 13.5, toothHeight: 6.5))
                .shadow(color: Color.black.opacity(0.24), radius: 11, x: 0, y: 6)
                .shadow(color: Color.black.opacity(0.12), radius: 2, x: 0, y: 1.5)
        )
        .overlay(
            ThermalReceiptShape(topPinch: 1.6, toothWidth: 13.5, toothHeight: 6.5)
                .stroke(Color.black.opacity(0.08), lineWidth: 0.6)
        )
        .padding(.bottom, 14)
    }

    // MARK: - Editorial Header

    private var receiptHeaderSection: some View {
        VStack(spacing: 6) {
            Text("DAILY RECEIPT")
                .font(.system(size: 21, weight: .black, design: .rounded))
                .tracking(2.0)
                .foregroundColor(ReceiptTheme.ink)
                .frame(maxWidth: .infinity, alignment: .center)

            if store.isViewingTomorrow {
                Text("TOMORROW · 明日预备")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .tracking(1.2)
                    .foregroundColor(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(ReceiptTheme.ink)
                    .cornerRadius(2)
            } else {
                Text("TODAY'S TO-DO LIST")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(2.2)
                    .foregroundColor(ReceiptTheme.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .overlay {
            if !store.isRenderingStaticPreview {
                WindowDragOnlyView()
            }
        }
    }

    private var tomorrowFooterNote: some View {
        HStack(spacing: 6) {
            Text("明日预备页 · 零点自动切为今日")
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundColor(ReceiptTheme.inkMuted.opacity(0.72))
            Spacer()
            Button("恢复今日") {
                store.undoTearOffToday()
            }
            .buttonStyle(.plain)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundColor(ReceiptTheme.inkSecondary)
            .help("撤销今日撕票，恢复今日小票")
        }
        .padding(.top, 2)
    }

    // MARK: - Metadata Block (Clean Spaced Receipt Info + History Paging)

    private var metadataSection: some View {
        VStack(spacing: 4) {
            HStack(spacing: 5) {
                Text("DATE:")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(ReceiptTheme.inkMuted)

                Button {
                    store.goToPreviousDate()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(store.canGoPreviousDate ? ReceiptTheme.ink : ReceiptTheme.inkMuted.opacity(0.35))
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!store.canGoPreviousDate)
                .help("查看上一天小票")

                Text(DailyReceipt.displayDate(for: store.receipt.dateString))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(ReceiptTheme.inkSecondary)

                Button {
                    store.goToNextDate()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(store.canGoNextDate ? ReceiptTheme.ink : ReceiptTheme.inkMuted.opacity(0.35))
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!store.canGoNextDate)
                .help("查看下一天小票")

                Spacer()

                if !store.isViewingActiveDay {
                    Button(store.isTodayTornOff ? "[ 明日 ]" : "[ 今日 ]") {
                        store.goToActiveDay()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(ReceiptTheme.ink)
                } else if store.streakDays > 0 {
                    Text("🔥 \(store.streakDays) DAYS")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(ReceiptTheme.accentWarm)
                }
            }

            HStack {
                Text("RECEIPT NO.:")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(ReceiptTheme.inkMuted)
                Text(store.receipt.receiptNo)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(ReceiptTheme.inkSecondary)
                Spacer()
                if store.isViewingTomorrow {
                    Text("TOMORROW")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .tracking(1.0)
                        .foregroundColor(ReceiptTheme.inkSecondary)
                } else if store.isViewingTornOffTodayArchive {
                    Text("TORN OFF")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .tracking(1.0)
                        .foregroundColor(ReceiptTheme.inkMuted)
                } else if !store.isViewingActiveDay {
                    Text("ARCHIVE")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .tracking(1.0)
                        .foregroundColor(ReceiptTheme.inkMuted)
                } else {
                    Button {
                        beginCreateGroup()
                    } label: {
                        Text("+ 分组")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(ReceiptTheme.inkMuted.opacity(0.85))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("新建自定义分组")
                }
            }
        }
    }

    // MARK: - Column Header (ITEM / TIME)

    private var columnHeaderSection: some View {
        VStack(spacing: 6) {
            Rectangle()
                .fill(ReceiptTheme.ink.opacity(0.75))
                .frame(height: 1.0)

            HStack {
                Text("ITEM")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .tracking(1.2)
                    .foregroundColor(ReceiptTheme.ink)
                Spacer()
                Text("TIME")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .tracking(1.2)
                    .foregroundColor(ReceiptTheme.ink)
            }

            Rectangle()
                .fill(ReceiptTheme.ink.opacity(0.75))
                .frame(height: 1.0)
        }
    }

    // MARK: - Minimalist Carry-Over Card (Version 1 Refined: Low-Stress Single-Line Dashed Stub)

    private var carryOverSection: some View {
        let shortSource = (store.carryOverSourceDate ?? "").suffix(5).replacingOccurrences(of: "-", with: ".")
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("结余 \(store.carryOverCandidates.count) 项")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(ReceiptTheme.ink)
                    .fixedSize()
                if !shortSource.isEmpty {
                    Text(shortSource)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(ReceiptTheme.inkMuted)
                        .fixedSize()
                }
                Spacer(minLength: 4)

                if !store.isCarryOverPickerOpen {
                    Button {
                        store.rolloverAllCarryOver()
                    } label: {
                        Text("顺延")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(ReceiptTheme.ink)
                            .cornerRadius(4)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("将全部结余待办顺延到今天")

                    Button("挑选") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            store.isCarryOverPickerOpen = true
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(ReceiptTheme.inkSecondary)
                    .fixedSize()
                }

                Button("放下") {
                    store.dismissCarryOver()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(ReceiptTheme.inkMuted)
                .fixedSize()
            }

            if store.isCarryOverPickerOpen {
                DashedDivider()
                    .opacity(0.35)

                VStack(alignment: .leading, spacing: 5.5) {
                    ForEach(store.carryOverCandidates) { item in
                        let checked = store.selectedCarryOverIDs.contains(item.id)
                        Button {
                            store.toggleCarryOverSelection(item.id)
                        } label: {
                            HStack(spacing: 6) {
                                Text(checked ? "[✓]" : "[ ]")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundColor(checked ? ReceiptTheme.ink : ReceiptTheme.inkMuted)
                                Text(item.title)
                                    .font(.system(size: 12))
                                    .foregroundColor(checked ? ReceiptTheme.ink : ReceiptTheme.inkMuted)
                                    .strikethrough(!checked, color: ReceiptTheme.inkMuted.opacity(0.6))
                                    .lineLimit(1)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 1)

                HStack(spacing: 10) {
                    Spacer()
                    Button("收起") {
                        withAnimation(.easeOut(duration: 0.18)) {
                            store.isCarryOverPickerOpen = false
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5))
                    .foregroundColor(ReceiptTheme.inkMuted)

                    Button("顺延所选 (\(store.selectedCarryOverIDs.count))") {
                        store.confirmCarryOverSelected()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(ReceiptTheme.ink)
                    .cornerRadius(4)
                    .disabled(store.selectedCarryOverIDs.isEmpty)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(Color.black.opacity(0.026))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(ReceiptTheme.dashLine.opacity(0.48), style: StrokeStyle(lineWidth: 0.9, dash: [3.2, 2.6]))
        )
        .cornerRadius(7)
    }

    private var archiveReturnSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    store.goToActiveDay()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.uturn.left")
                            .font(.system(size: 10.5, weight: .bold))
                        Text(store.isTodayTornOff ? "返回明日小票" : "返回今日小票")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .background(ReceiptTheme.ink)
                    .cornerRadius(5)
                }
                .buttonStyle(.plain)

                if !store.receipt.items.isEmpty {
                    Button {
                        store.openShareCardForCurrentReceipt()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("打卡图")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundColor(ReceiptTheme.ink)
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .background(ReceiptTheme.paperSubtle)
                        .cornerRadius(5)
                    }
                    .buttonStyle(.plain)
                    .help("生成该日小票的打卡分享图")
                }
            }

            if store.isViewingTornOffTodayArchive {
                Button {
                    store.undoTearOffToday()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("撤销撕下 · 恢复为今日小票")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundColor(ReceiptTheme.inkSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .background(Color.black.opacity(0.04))
                    .cornerRadius(5)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Inline Custom Group Creator (Quick & Discreet)

    private var inlineGroupCreatorBar: some View {
        HStack(spacing: 6) {
            // Color dot cycler / selector
            Menu {
                ForEach(TodoColorTag.selectableColors) { tag in
                    Button {
                        newGroupColor = tag
                    } label: {
                        HStack {
                            Text(tag.displayName)
                            if newGroupColor == tag {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Circle()
                    .fill(newGroupColor.dotColor)
                    .frame(width: 9, height: 9)
                    .padding(4)
                    .background(Color.black.opacity(0.05))
                    .clipShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 18)
            .help("切换分组圆点颜色")

            TextField("输入分组名称（如 优先 / 工作）...", text: $newGroupName)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(ReceiptTheme.ink)
                .focused($isNewGroupFieldFocused)
                .onSubmit {
                    commitNewGroup()
                }
                .onExitCommand {
                    cancelCreateGroup()
                }

            Button {
                commitNewGroup()
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 20, height: 20)
                    .background(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? ReceiptTheme.inkMuted.opacity(0.4) : ReceiptTheme.ink)
                    .cornerRadius(4)
            }
            .buttonStyle(.plain)
            .disabled(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Button {
                cancelCreateGroup()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(ReceiptTheme.inkMuted)
                    .frame(width: 18, height: 20)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.035))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.black.opacity(0.10), lineWidth: 0.8)
        )
        .cornerRadius(6)
    }

    // MARK: - Todo List (Flat or Image-2 Custom Groups + Free Drag Reordering)

    private var visibleVisualRowUnits: CGFloat {
        let visibleItems: [TodoItem]
        let groupHeaders: Int
        if store.hasActiveCustomGroups {
            var collected: [TodoItem] = []
            for g in store.settings.customGroups where !g.isCollapsed {
                collected.append(contentsOf: store.items(inGroup: g.id))
            }
            if !store.settings.isUngroupedCollapsed {
                collected.append(contentsOf: store.visibleUngroupedItems)
            }
            visibleItems = collected
            groupHeaders = store.settings.customGroups.count + (store.visibleUngroupedItems.isEmpty ? 0 : 1)
        } else {
            visibleItems = store.receipt.items
            groupHeaders = 0
        }

        let itemUnits = visibleItems.reduce(CGFloat(0)) { acc, item in
            let wrapBonus: CGFloat = item.title.count > 16 ? 0.45 : 0.0
            let subUnits: CGFloat = item.isSubtasksCollapsed ? 0 : CGFloat(item.subtasks.count) * 0.62
            return acc + 1.0 + wrapBonus + subUnits
        }
        return itemUnits + CGFloat(groupHeaders) * 0.78
    }

    private var shouldScrollTodoList: Bool {
        let maxHeight = ReceiptLayoutMetrics.maxTodoListHeight()
        let maxVisibleRows = max(4.2, maxHeight / 42.0)
        if store.isRenderingStaticPreview && visibleVisualRowUnits <= maxVisibleRows + 1.0 {
            return false
        }
        return visibleVisualRowUnits > maxVisibleRows
    }

    private var todoListSection: some View {
        let maxScrollHeight = ReceiptLayoutMetrics.maxTodoListHeight()
        return Group {
            if store.receipt.items.isEmpty && !store.hasActiveCustomGroups {
                VStack(spacing: 6) {
                    Text("* NO ITEMS YET *")
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .tracking(1.0)
                        .foregroundColor(ReceiptTheme.inkSecondary)
                    Text("在下方直接输入，或点行尾 🎤 语音添加")
                        .font(.system(size: 11.5))
                        .foregroundColor(ReceiptTheme.inkMuted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
            } else if !shouldScrollTodoList {
                todoRowsStack
            } else if store.isRenderingStaticPreview {
                todoRowsStack
                    .padding(.vertical, 2)
                    .frame(height: maxScrollHeight, alignment: .top)
                    .clipped()
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        todoRowsStack
                            .padding(.vertical, 2)
                            .padding(.trailing, 4)
                    }
                    .frame(height: maxScrollHeight)
                    .onChange(of: store.receipt.items.count) { oldCount, newCount in
                        if newCount > oldCount, let targetID = store.newlyAddedIDs.first ?? store.receipt.items.last?.id {
                            withAnimation(.easeOut(duration: 0.25)) {
                                proxy.scrollTo(targetID, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }

    private var todoRowsStack: some View {
        VStack(alignment: .leading, spacing: 2) {
            if store.hasActiveCustomGroups {
                // Image-2 Style Custom Groups: ● 组名 0/1 ────────── › (supports whole-group priority drag!)
                ForEach(Array(store.settings.customGroups.enumerated()), id: \.element.id) { gIdx, group in
                    let groupItems = store.items(inGroup: group.id)
                    let isDraggingThisGroup = draggingGroupID == group.id
                    let showGroupDropBefore = draggingGroupID != nil && !isDraggingThisGroup && groupDropTargetIndex == gIdx

                    VStack(alignment: .leading, spacing: 0) {
                        if showGroupDropBefore {
                            DropInsertionLine()
                                .padding(.vertical, 2)
                        }

                        groupSectionView(
                            groupID: group.id,
                            groupIndex: gIdx,
                            totalCustomGroups: store.settings.customGroups.count,
                            name: group.name,
                            dotColor: group.dotColor.dotColor,
                            items: groupItems,
                            isCollapsed: group.isCollapsed,
                            isCustomGroup: true,
                            isDraggingThisGroup: isDraggingThisGroup,
                            onToggleCollapse: { store.toggleGroupCollapsed(group.id) }
                        )
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: GroupSectionFramesKey.self,
                                    value: [group.id: geo.frame(in: .named("todoDragSpace"))]
                                )
                            }
                        )
                        .scaleEffect(isDraggingThisGroup ? 1.016 : 1.0)
                        .rotationEffect(.degrees(isDraggingThisGroup ? -0.65 : 0))
                        .offset(y: isDraggingThisGroup ? groupDragOffsetY : 0)
                        .shadow(
                            color: isDraggingThisGroup ? Color.black.opacity(0.14) : .clear,
                            radius: isDraggingThisGroup ? 9 : 0,
                            x: 0,
                            y: isDraggingThisGroup ? 5 : 0
                        )
                        .zIndex(isDraggingThisGroup ? 25 : 0)
                        .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isDraggingThisGroup)
                    }
                }

                if draggingGroupID != nil && groupDropTargetIndex == store.settings.customGroups.count {
                    DropInsertionLine()
                        .padding(.vertical, 2)
                }

                // "其他" section (gentler than "未分组", always stays peacefully at the bottom)
                let ungrouped = store.visibleUngroupedItems
                if !ungrouped.isEmpty || draggingItemID != nil {
                    groupSectionView(
                        groupID: nil,
                        groupIndex: nil,
                        totalCustomGroups: store.settings.customGroups.count,
                        name: "其他",
                        dotColor: TodoColorTag.none.dotColor,
                        items: ungrouped,
                        isCollapsed: store.settings.isUngroupedCollapsed,
                        isCustomGroup: false,
                        isDraggingThisGroup: false,
                        onToggleCollapse: { store.toggleUngroupedCollapsed() }
                    )
                }
            } else {
                // Pure Flat Mode (zero group chrome; free drag ordering across all items!)
                todoItemsList(store.receipt.items, groupID: nil)
            }
        }
        .coordinateSpace(name: "todoDragSpace")
        .onPreferenceChange(DragSlotFramesKey.self) { frames in
            dragSlotFrames = frames
        }
        .onPreferenceChange(GroupSectionFramesKey.self) { frames in
            groupSectionFrames = frames
        }
    }

    @ViewBuilder
    private func groupSectionView(
        groupID: UUID?,
        groupIndex: Int?,
        totalCustomGroups: Int,
        name: String,
        dotColor: Color,
        items: [TodoItem],
        isCollapsed: Bool,
        isCustomGroup: Bool,
        isDraggingThisGroup: Bool,
        onToggleCollapse: @escaping () -> Void
    ) -> some View {
        let doneCount = items.filter(\.isDone).count
        let isDropIntoHeader = dropTarget != nil && dropTarget?.targetID == nil && dropTarget?.targetGroupID == groupID
        let isHoveringThisHeader = isCustomGroup && groupID != nil && hoveringGroupHeaderID == groupID

        VStack(alignment: .leading, spacing: 2) {
            if let groupID, renamingGroupID == groupID {
                HStack(spacing: 6) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                    TextField("分组名...", text: $renamingGroupDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(ReceiptTheme.ink)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.white)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(ReceiptTheme.ink.opacity(0.28), lineWidth: 0.8))
                        .cornerRadius(4)
                        .onSubmit {
                            if let g = store.settings.customGroups.first(where: { $0.id == groupID }) {
                                store.updateCustomGroup(groupID, name: renamingGroupDraft, dotColor: g.dotColor)
                            }
                            renamingGroupID = nil
                        }
                        .onExitCommand {
                            renamingGroupID = nil
                        }
                    Button {
                        if let g = store.settings.customGroups.first(where: { $0.id == groupID }) {
                            store.updateCustomGroup(groupID, name: renamingGroupDraft, dotColor: g.dotColor)
                        }
                        renamingGroupID = nil
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 18, height: 18)
                            .background(ReceiptTheme.ink)
                            .cornerRadius(4)
                    }
                    .buttonStyle(.plain)
                    Button {
                        renamingGroupID = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(ReceiptTheme.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 4)
            } else {
                // Exact Image-2 Header: [⋮⋮] ● 组名 0/1 ──────────────── ›
                HStack(spacing: 5.5) {
                    if isCustomGroup && !store.isRenderingStaticPreview && totalCustomGroups > 1 {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(ReceiptTheme.inkMuted)
                            .frame(width: 8)
                            .opacity((isHoveringThisHeader || isDraggingThisGroup) ? 0.58 : 0.0)
                            .animation(.easeOut(duration: 0.14), value: isHoveringThisHeader)
                    }

                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)

                    Text(name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Color(red: 0.21, green: 0.21, blue: 0.22))
                        .lineLimit(1)

                    Text("\(doneCount)/\(items.count)")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundColor(ReceiptTheme.inkMuted)
                        .fixedSize()

                    Rectangle()
                        .fill(isDropIntoHeader ? ReceiptTheme.ink.opacity(0.55) : Color.black.opacity(0.09))
                        .frame(height: isDropIntoHeader ? 1.5 : 1.0)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 2)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(ReceiptTheme.inkMuted)
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                        .animation(.spring(response: 0.24, dampingFraction: 0.80), value: isCollapsed)
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isDraggingThisGroup ? Color.white.opacity(0.95) : (isHoveringThisHeader ? Color.black.opacity(0.025) : Color.clear))
                )
                .contentShape(Rectangle())
                .overlay {
                    if isCustomGroup, let groupID, !store.isRenderingStaticPreview, totalCustomGroups > 1 {
                        RowDragMouseCaptureView(
                            onSingleClick: onToggleCollapse,
                            onDoubleClick: {
                                NSApp.activate(ignoringOtherApps: true)
                                renamingGroupID = groupID
                                renamingGroupDraft = name
                            },
                            onDragStart: {
                                draggingGroupID = groupID
                                groupDragOffsetY = 0
                                groupDropTargetIndex = groupIndex
                            },
                            onDragChanged: { dy in
                                groupDragOffsetY = dy
                                updateGroupDropTarget(for: groupID, offsetY: dy)
                            },
                            onDragEnded: {
                                handleGroupDragEnded(groupID: groupID)
                            }
                        )
                    } else {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture {
                                onToggleCollapse()
                            }
                    }
                }
                .onHover { hovering in
                    if isCustomGroup, let groupID {
                        hoveringGroupHeaderID = hovering ? groupID : (hoveringGroupHeaderID == groupID ? nil : hoveringGroupHeaderID)
                    }
                }
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: DragSlotFramesKey.self,
                            value: [DragSlotFrame(kind: .groupHeader(groupID), frame: geo.frame(in: .named("todoDragSpace")))]
                        )
                    }
                )
                .contextMenu {
                    if isCustomGroup, let groupID {
                        if let gIdx = groupIndex, totalCustomGroups > 1 {
                            if gIdx > 0 {
                                Button {
                                    store.moveCustomGroupToTop(groupID)
                                } label: {
                                    Label("移到最前（最高优先）", systemImage: "arrow.up.to.line")
                                }
                                Button {
                                    store.moveCustomGroupByOffset(groupID, delta: -1)
                                } label: {
                                    Label("上移一位", systemImage: "arrow.up")
                                }
                            }
                            if gIdx < totalCustomGroups - 1 {
                                Button {
                                    store.moveCustomGroupByOffset(groupID, delta: 1)
                                } label: {
                                    Label("下移一位", systemImage: "arrow.down")
                                }
                            }
                            Divider()
                        }
                        Button("重命名分组") {
                            NSApp.activate(ignoringOtherApps: true)
                            renamingGroupID = groupID
                            renamingGroupDraft = name
                        }
                        Menu("更换圆点颜色") {
                            ForEach(TodoColorTag.selectableColors) { tag in
                                Button(tag.displayName) {
                                    store.updateCustomGroup(groupID, name: name, dotColor: tag)
                                }
                            }
                        }
                        Divider()
                        Button("删除分组（保留待办）", role: .destructive) {
                            store.deleteCustomGroup(groupID)
                        }
                    }
                }
            }

            if isDropIntoHeader {
                DropInsertionLine()
                    .padding(.vertical, 1)
            }

            if !isCollapsed {
                if items.isEmpty {
                    Text("可拖动待办到此分组")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(ReceiptTheme.inkMuted.opacity(0.65))
                        .padding(.leading, 16)
                        .padding(.vertical, 4)
                } else {
                    todoItemsList(items, groupID: groupID)
                }
            }
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func todoItemsList(_ items: [TodoItem], groupID: UUID?) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
            let isBeingDragged = draggingItemID == item.id
            let showDropBefore = dropTarget?.targetID == item.id && dropTarget?.insertAfter == false && !isBeingDragged
            let showDropAfter = dropTarget?.targetID == item.id && dropTarget?.insertAfter == true && !isBeingDragged

            VStack(alignment: .leading, spacing: 0) {
                if showDropBefore {
                    DropInsertionLine()
                        .padding(.vertical, 2)
                }

                TodoRowView(
                    item: item,
                    isDue: store.isItemDue(item),
                    overdueLabel: store.overdueCompactLabel(for: item),
                    emphasizeCarryOver: store.settings.pushUrgeEnabled,
                    isViewingToday: store.isViewingActiveDay,
                    isHighlighted: store.newlyAddedIDs.contains(item.id),
                    isJustColored: store.recentlyColoredID == item.id,
                    isJustDropped: store.recentlyDroppedID == item.id,
                    isDragging: isBeingDragged,
                    isAnyRowDragging: draggingItemID != nil || draggingGroupID != nil,
                    isStaticPreview: store.isRenderingStaticPreview,
                    customGroups: store.settings.customGroups,
                    pinnedRowActions: store.settings.pinnedRowActions,
                    isEditing: editingItemID == item.id,
                    editingDraft: $editingDraft,
                    isAddingSubtask: addingSubtaskForItemID == item.id,
                    newSubtaskDraft: $newSubtaskDraft,
                    onToggle: { store.toggleItem(item.id) },
                    onFocus: { store.startFocusing(on: item) },
                    onBeginEdit: {
                        NSApp.activate(ignoringOtherApps: true)
                        editingItemID = item.id
                        if let t = item.displayTimeLabel {
                            editingDraft = "\(t) \(item.title)"
                        } else {
                            editingDraft = item.title
                        }
                    },
                    onCommitEdit: {
                        store.updateItemTitle(item.id, newTitle: editingDraft)
                        editingItemID = nil
                    },
                    onCancelEdit: {
                        editingItemID = nil
                    },
                    onSetColor: { color in
                        store.setItemColor(item.id, color: color)
                    },
                    onAssignGroup: { gid in
                        store.assignItem(item.id, toGroup: gid)
                    },
                    onTogglePinnedAction: { action in
                        store.togglePinnedRowAction(action)
                    },
                    onCreateGroup: {
                        beginCreateGroup()
                    },
                    onToggleSubtasksCollapsed: {
                        store.toggleSubtasksCollapsed(for: item.id)
                    },
                    onBeginAddSubtask: {
                        NSApp.activate(ignoringOtherApps: true)
                        addingSubtaskForItemID = item.id
                        newSubtaskDraft = ""
                    },
                    onCommitAddSubtask: {
                        let text = newSubtaskDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty {
                            store.addSubtask(to: item.id, title: text)
                            newSubtaskDraft = ""
                        } else {
                            addingSubtaskForItemID = nil
                        }
                    },
                    onCancelAddSubtask: {
                        addingSubtaskForItemID = nil
                        newSubtaskDraft = ""
                    },
                    onToggleSubtask: { subID in
                        store.toggleSubtask(itemID: item.id, subtaskID: subID)
                    },
                    onUpdateSubtask: { subID, title in
                        store.updateSubtask(itemID: item.id, subtaskID: subID, title: title)
                    },
                    onDeleteSubtask: { subID in
                        store.deleteSubtask(itemID: item.id, subtaskID: subID)
                    },
                    onClearTime: { store.clearItemSchedule(item.id) },
                    onBringToToday: { store.copyArchiveItemToToday(item) },
                    onDelete: { store.deleteItem(item.id) },
                    onDragStart: {
                        handleRowDragStart(itemID: item.id)
                    },
                    onDragChanged: { dy in
                        handleRowDragChanged(itemID: item.id, deltaY: dy)
                    },
                    onDragEnded: {
                        handleRowDragEnded(itemID: item.id)
                    }
                )
                .id(item.id)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: DragSlotFramesKey.self,
                            value: [DragSlotFrame(kind: .item(item.id, groupID: groupID), frame: geo.frame(in: .named("todoDragSpace")))]
                        )
                    }
                )
                .offset(y: isBeingDragged ? dragOffsetY : 0)
                .scaleEffect(isBeingDragged ? 1.028 : 1.0)
                .rotationEffect(.degrees(isBeingDragged ? -1.0 : 0.0))
                .shadow(
                    color: isBeingDragged ? Color.black.opacity(0.18) : Color.clear,
                    radius: isBeingDragged ? 12 : 0,
                    x: 0,
                    y: isBeingDragged ? 6 : 0
                )
                .zIndex(isBeingDragged ? 100 : 1)
                .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isBeingDragged)

                if showDropAfter {
                    DropInsertionLine()
                        .padding(.vertical, 2)
                }

                if idx < items.count - 1 {
                    DashedDivider()
                        .opacity(0.20)
                        .padding(.vertical, 1)
                }
            }
        }
    }

    // MARK: - Seamless Inline Ghost Input + Compact Mic (Scheme 1A: In-Place Voice Recording!)

    private var inlineComposerAndVoiceRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !store.receipt.items.isEmpty {
                DashedDivider()
                    .opacity(0.24)
                    .padding(.bottom, 5)
            }

            if speech.isRecording {
                // In-place sleek voice recording transformation (no giant red box!)
                HStack(alignment: .center, spacing: 7) {
                    Circle()
                        .fill(ReceiptTheme.stampRed)
                        .frame(width: 6.5, height: 6.5)

                    Text(speech.liveTranscript.isEmpty
                         ? (store.settings.speechEngine == .doubao ? "豆包语音聆听中..." : "正在聆听今日安排...")
                         : speech.liveTranscript)
                        .font(.system(size: 12.5))
                        .foregroundColor(speech.liveTranscript.isEmpty ? ReceiptTheme.stampRed.opacity(0.85) : ReceiptTheme.ink)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    // Compact live audio wave
                    HStack(alignment: .center, spacing: 2) {
                        ForEach(Array(speech.audioLevels.prefix(5).enumerated()), id: \.offset) { _, lvl in
                            Capsule()
                                .fill(ReceiptTheme.stampRed.opacity(0.85))
                                .frame(width: 2.0, height: max(3, lvl * 13))
                        }
                    }
                    .frame(height: 14)
                    .animation(.easeOut(duration: 0.08), value: speech.audioLevels)

                    Button {
                        Task { await store.finishVoiceAndOrganize() }
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 21, height: 21)
                            .background(ReceiptTheme.ink)
                            .cornerRadius(5)
                    }
                    .buttonStyle(.plain)
                    .help("停止录音并整理打印")

                    Button {
                        store.cancelVoiceRecording()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(ReceiptTheme.inkSecondary)
                            .frame(width: 20, height: 21)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("取消录音")
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 7)
                .background(ReceiptTheme.stampRed.opacity(0.065))
                .cornerRadius(6)
                .transition(.opacity)
            } else if store.isParsingVoice {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                    Text(store.settings.hasAPIKey ? "AI 整理排版中，即将出纸..." : "正在整理，即将出纸...")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundColor(ReceiptTheme.inkSecondary)
                    Spacer()
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.035))
                .cornerRadius(6)
                .transition(.opacity)
            } else {
                // Idle ghost todo row: blends seamlessly with items above!
                let canSubmit = !newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                HStack(alignment: .center, spacing: 6) {
                    if store.hasActiveCustomGroups && !store.isRenderingStaticPreview {
                        composerGroupPickerPill
                    } else {
                        Text("+")
                            .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                            .foregroundColor(isComposerFocused || canSubmit ? ReceiptTheme.ink : ReceiptTheme.inkMuted.opacity(0.65))
                            .frame(width: 22, alignment: .center)
                    }

                    if store.isRenderingStaticPreview {
                        Text(store.isViewingTomorrow ? "提前记一条明日待办，回车添加..." : "记一条新待办，回车添加...")
                            .font(.system(size: 13))
                            .foregroundColor(ReceiptTheme.inkMuted.opacity(0.70))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .lineLimit(1)
                    } else {
                        TextField(
                            store.isViewingTomorrow ? "提前记一条明日待办，回车添加..." : "记一条新待办，回车添加...",
                            text: $newTaskTitle
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundColor(ReceiptTheme.ink)
                        .focused($isComposerFocused)
                        .onSubmit {
                            submitManualTask()
                        }
                    }

                    if canSubmit {
                        Button {
                            submitManualTask()
                        } label: {
                            Text("↩")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(ReceiptTheme.ink)
                                .cornerRadius(4)
                        }
                        .buttonStyle(.plain)
                        .help("添加待办 (Enter)")
                    }

                    Button {
                        store.toggleVoiceRecording()
                    } label: {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(ReceiptTheme.inkSecondary)
                            .frame(width: 24, height: 24)
                            .background(Color.black.opacity(0.04))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isParsingVoice || store.isPrinting)
                    .help(store.isViewingTomorrow ? "语音输入明日待办" : "点击语音输入今日待办")
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isComposerFocused ? Color.black.opacity(0.03) : Color.clear)
                )
            }
        }
    }

    private func aiErrorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("AI 整理未成功")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(ReceiptTheme.stampRed)
                Spacer()
                Button("关闭") {
                    store.dismissAIError()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(ReceiptTheme.inkMuted)
            }

            Text(message)
                .font(.system(size: 10.5))
                .foregroundColor(ReceiptTheme.ink)
                .fixedSize(horizontal: false, vertical: true)

            if let raw = store.lastFailedTranscript, !raw.isEmpty {
                Text("已保留原文：\(raw)")
                    .font(.system(size: 10))
                    .foregroundColor(ReceiptTheme.inkSecondary)
                    .lineLimit(2)
            }

            HStack(spacing: 10) {
                Button("去设置检查") {
                    store.openSettings()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(ReceiptTheme.ink)
                .cornerRadius(4)

                if store.lastFailedTranscript != nil {
                    Button("重试 AI 整理") {
                        Task { await store.retryLastFailedTranscript() }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(ReceiptTheme.ink)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.9))
                    .cornerRadius(4)
                }
            }
            .padding(.top, 2)
        }
        .padding(10)
        .background(ReceiptTheme.stampRed.opacity(0.06))
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .stroke(ReceiptTheme.stampRed.opacity(0.35), lineWidth: 1)
        )
        .cornerRadius(5)
    }

    private func toastBanner(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(ReceiptTheme.ink)
            .lineLimit(2)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ReceiptTheme.highlightBg)
            .cornerRadius(5)
    }

    // MARK: - Editorial Airy Footer (Condensed Bottom-Right Frosted ··· Menu)

    private var footerSection: some View {
        VStack(spacing: 12) {
            // Totals row + optional retro thermal progress bar & PAID closure stamp
            VStack(spacing: 7) {
                HStack {
                    Text("TOTAL")
                        .font(.system(size: 11.5, weight: .black, design: .monospaced))
                        .foregroundColor(ReceiptTheme.ink)
                    Spacer()
                    Text("\(store.receipt.doneCount) / \(store.receipt.totalCount) DONE")
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundColor(store.receipt.isAllDone ? ReceiptTheme.ink : ReceiptTheme.inkSecondary)
                }

                if store.settings.pushUrgeEnabled && store.isViewingActiveDay && !store.receipt.items.isEmpty {
                    ThermalProgressBarView(done: store.receipt.doneCount, total: store.receipt.totalCount)
                }
            }

            // Side-by-side Barcode + Condensed ··· Frosted Menu & Editorial Tagline
            HStack(alignment: .bottom, spacing: 10) {
                VStack(spacing: 3) {
                    DecorativeBarcodeView(
                        seed: "\(store.receipt.dateString)-\(store.receipt.totalCount)-\(store.receipt.doneCount)",
                        height: 32,
                        barCount: 32
                    )
                    .frame(width: 102)

                    Text(store.receipt.dateString.replacingOccurrences(of: "-", with: " "))
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .tracking(1.2)
                        .foregroundColor(ReceiptTheme.inkSecondary)
                        .fixedSize()
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 6) {
                    // Single discreet ··· frosted macOS native Menu (zero clutter!)
                    if store.isRenderingStaticPreview {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(ReceiptTheme.inkSecondary)
                            .frame(width: 28, height: 22)
                            .background(Color.black.opacity(0.04))
                            .cornerRadius(6)
                    } else {
                        Menu {
                            if store.isViewingActiveDay && store.receipt.items.contains(where: { !$0.isDone }) {
                                Button {
                                    Task { await store.reorganizePendingWithAI() }
                                } label: {
                                    Label("AI 一键整理待办", systemImage: "sparkles")
                                }
                                .disabled(store.isParsingVoice || store.isPrinting)
                            }

                            if store.isViewingActiveDay {
                                Button {
                                    beginCreateGroup()
                                } label: {
                                    Label("新建自定义分组...", systemImage: "circle.grid.2x1")
                                }
                            }

                            if store.receipt.items.count > 1 {
                                Button {
                                    store.sortItemsByTime()
                                } label: {
                                    Label("按时间重新排序", systemImage: "clock.arrow.circlepath")
                                }
                            }

                            if store.receipt.doneCount > 0 {
                                Button {
                                    store.copyCompletedToClipboard()
                                } label: {
                                    Label("复制已完成 (\(store.receipt.doneCount))", systemImage: "doc.on.doc")
                                }
                            }

                            if !store.receipt.items.isEmpty {
                                Button {
                                    store.openShareCardForCurrentReceipt()
                                } label: {
                                    Label("生成打卡分享图...", systemImage: "square.and.arrow.up")
                                }

                                Button {
                                    store.replayPrintAnimation()
                                } label: {
                                    Label("重播吐纸打印动效", systemImage: "printer")
                                }
                            }

                            if store.isViewingActiveDay && store.receipt.doneCount > 0 {
                                Divider()
                                Button(role: .destructive) {
                                    store.clearCompleted()
                                } label: {
                                    Label("清理已完成事项", systemImage: "trash")
                                }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                if store.isParsingVoice {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .scaleEffect(0.75)
                                } else {
                                    Image(systemName: "ellipsis")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(ReceiptTheme.inkSecondary)
                                }
                            }
                            .frame(width: 28, height: 22)
                            .background(Color.black.opacity(0.04))
                            .cornerRadius(6)
                            .contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("更多功能（整理 / 分组 / 排序 / 复制 / 分享 / 清理）")
                    }

                    Text("HAVE A GOOD DAY")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .tracking(0.9)
                        .foregroundColor(ReceiptTheme.inkMuted)
                        .fixedSize()
                }
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Actions & Drag Helpers

    private func beginCreateGroup() {
        NSApp.activate(ignoringOtherApps: true)
        let palette = TodoColorTag.selectableColors
        newGroupColor = palette[store.settings.customGroups.count % palette.count]
        newGroupName = ""
        withAnimation(.spring(response: 0.25, dampingFraction: 0.84)) {
            isCreatingGroup = true
        }
        DispatchQueue.main.async {
            isNewGroupFieldFocused = true
        }
    }

    private func commitNewGroup() {
        let trimmed = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addCustomGroup(name: trimmed, dotColor: newGroupColor)
        withAnimation(.easeOut(duration: 0.18)) {
            isCreatingGroup = false
            newGroupName = ""
        }
    }

    private func cancelCreateGroup() {
        withAnimation(.easeOut(duration: 0.18)) {
            isCreatingGroup = false
            newGroupName = ""
        }
    }

    private func handleRowDragStart(itemID: UUID) {
        draggingItemID = itemID
        dragOffsetY = 0
        dropTarget = nil
    }

    private func handleRowDragChanged(itemID: UUID, deltaY: CGFloat) {
        dragOffsetY = deltaY
        guard let sourceFrame = dragSlotFrames.first(where: {
            if case .item(let id, _) = $0.kind { return id == itemID }
            return false
        })?.frame else { return }

        let pointerY = sourceFrame.midY + deltaY
        let sortedSlots = dragSlotFrames.sorted { $0.frame.minY < $1.frame.minY }

        // Find the closest slot that the dragged row's center is hovering over
        var bestTarget: DropTargetState?
        for slot in sortedSlots {
            switch slot.kind {
            case .groupHeader(let gid):
                if pointerY >= slot.frame.minY - 6 && pointerY <= slot.frame.maxY + 4 {
                    bestTarget = DropTargetState(targetID: nil, insertAfter: false, targetGroupID: gid)
                }
            case .item(let tid, let gid):
                if tid == itemID { continue }
                if pointerY >= slot.frame.minY - 4 && pointerY <= slot.frame.maxY + 4 {
                    bestTarget = DropTargetState(
                        targetID: tid,
                        insertAfter: pointerY > slot.frame.midY,
                        targetGroupID: gid
                    )
                }
            }
        }

        // Handle dragging above the very first slot or below the very last slot
        if bestTarget == nil, let first = sortedSlots.first, pointerY < first.frame.minY {
            switch first.kind {
            case .item(let tid, let gid) where tid != itemID:
                bestTarget = DropTargetState(targetID: tid, insertAfter: false, targetGroupID: gid)
            case .groupHeader(let gid):
                bestTarget = DropTargetState(targetID: nil, insertAfter: false, targetGroupID: gid)
            default:
                break
            }
        } else if bestTarget == nil, let last = sortedSlots.last, pointerY > last.frame.maxY {
            switch last.kind {
            case .item(let tid, let gid) where tid != itemID:
                bestTarget = DropTargetState(targetID: tid, insertAfter: true, targetGroupID: gid)
            case .groupHeader(let gid):
                bestTarget = DropTargetState(targetID: nil, insertAfter: false, targetGroupID: gid)
            default:
                break
            }
        }

        if dropTarget != bestTarget {
            withAnimation(.easeOut(duration: 0.12)) {
                dropTarget = bestTarget
            }
        }
    }

    private func handleRowDragEnded(itemID: UUID) {
        let finalTarget = dropTarget
        draggingItemID = nil
        dragOffsetY = 0
        dropTarget = nil

        if let finalTarget {
            store.moveItem(
                sourceID: itemID,
                relativeTo: finalTarget.targetID,
                insertAfter: finalTarget.insertAfter,
                targetGroupID: finalTarget.targetGroupID
            )
        }
    }

    /// Compact AI-Auto / Plan-B manual group selector pill shown in the composer only when custom groups exist.
    private var composerGroupPickerPill: some View {
        let resolvedSelection: ComposerGroupSelection = {
            if case .group(let gid) = composerGroupSelection,
               !store.settings.customGroups.contains(where: { $0.id == gid }) {
                return .auto
            }
            return composerGroupSelection
        }()

        return Menu {
            Button {
                composerGroupSelection = .auto
            } label: {
                HStack {
                    Text(store.settings.hasAPIKey ? "✨ AI 自动归类（推荐）" : "⚡ 智能匹配（Plan B）")
                    if resolvedSelection == .auto {
                        Image(systemName: "checkmark")
                    }
                }
            }
            Divider()
            ForEach(store.settings.customGroups) { g in
                Button {
                    composerGroupSelection = .group(g.id)
                } label: {
                    HStack {
                        Text(g.name)
                        if resolvedSelection == .group(g.id) {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
            Button {
                composerGroupSelection = .other
            } label: {
                HStack {
                    Text("其他")
                    if resolvedSelection == .other {
                        Image(systemName: "checkmark")
                    }
                }
            }
        } label: {
            HStack(spacing: 3.5) {
                switch resolvedSelection {
                case .auto:
                    if store.settings.hasAPIKey {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(Color(red: 0.43, green: 0.24, blue: 0.78))
                        Text("自动")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(ReceiptTheme.inkSecondary)
                    } else {
                        Circle()
                            .fill(ReceiptTheme.inkMuted.opacity(0.65))
                            .frame(width: 6, height: 6)
                        Text("自动")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(ReceiptTheme.inkSecondary)
                    }
                case .group(let gid):
                    if let g = store.settings.customGroups.first(where: { $0.id == gid }) {
                        Circle()
                            .fill(g.dotColor.dotColor)
                            .frame(width: 6.5, height: 6.5)
                        Text(g.name)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(ReceiptTheme.ink)
                            .lineLimit(1)
                    }
                case .other:
                    Circle()
                        .fill(TodoColorTag.none.dotColor)
                        .frame(width: 6.5, height: 6.5)
                    Text("其他")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(ReceiptTheme.inkSecondary)
                }
            }
            .padding(.horizontal, 6.5)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.055))
            .clipShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(store.settings.hasAPIKey
              ? "默认由 AI 自动判断归入对应分组（点击可手动指定分组）"
              : "未配置 AI Key 时启用本地智能归类，也可点击直接指定目标分组")
    }

    private func updateGroupDropTarget(for groupID: UUID, offsetY: CGFloat) {
        guard let originFrame = groupSectionFrames[groupID] else { return }
        let pointerY = originFrame.midY + offsetY
        let groups = store.settings.customGroups
        var targetIdx = groups.count

        for (idx, g) in groups.enumerated() {
            if let f = groupSectionFrames[g.id], pointerY < f.midY {
                targetIdx = idx
                break
            }
        }

        if groupDropTargetIndex != targetIdx {
            withAnimation(.easeOut(duration: 0.12)) {
                groupDropTargetIndex = targetIdx
            }
        }
    }

    private func handleGroupDragEnded(groupID: UUID) {
        let finalIndex = groupDropTargetIndex
        let oldIndex = store.settings.customGroups.firstIndex(where: { $0.id == groupID })
        draggingGroupID = nil
        groupDragOffsetY = 0
        groupDropTargetIndex = nil

        if let finalIndex, let oldIndex {
            let adjusted = finalIndex > oldIndex ? finalIndex - 1 : finalIndex
            store.moveCustomGroup(sourceID: groupID, toIndex: adjusted)
        }
    }

    private func submitManualTask() {
        let trimmed = newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch composerGroupSelection {
        case .auto:
            store.addManualItem(title: trimmed, preferredGroupID: nil, useAutoGrouping: true)
        case .group(let gid):
            store.addManualItem(title: trimmed, preferredGroupID: gid, useAutoGrouping: false)
        case .other:
            store.addManualItem(title: trimmed, preferredGroupID: nil, useAutoGrouping: false)
        }
        newTaskTitle = ""
    }
}

// MARK: - Design A: Inverted Carbon-Black Thermal Reminder Strip

private struct InvertedThermalReminderStrip: View {
    let item: TodoItem
    let onComplete: () -> Void
    let onSnooze: () -> Void
    let onDismiss: () -> Void

    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Circle()
                    .fill(Color(red: 0.88, green: 0.22, blue: 0.18))
                    .frame(width: 6.5, height: 6.5)
                    .opacity(pulse ? 1.0 : 0.30)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) {
                            pulse = true
                        }
                    }

                Text("\(item.displayTimeLabel ?? "") NOW")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundColor(.white)

                Spacer()

                Text("REMINDER")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .tracking(0.8)
                    .foregroundColor(Color.white.opacity(0.55))
            }

            Text(item.title)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.white)
                .lineLimit(2)
                .padding(.top, 7)

            Rectangle()
                .fill(Color.white.opacity(0.16))
                .frame(height: 1)
                .padding(.vertical, 9)

            HStack(spacing: 14) {
                Button(action: onComplete) {
                    Text("[ 划掉 ]")
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                }
                .buttonStyle(.plain)

                Button(action: onSnooze) {
                    Text("+10m")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundColor(Color.white.opacity(0.82))
                }
                .buttonStyle(.plain)

                Spacer()

                Button(action: onDismiss) {
                    Text("忽略")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.55))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .background(Color(red: 0.08, green: 0.08, blue: 0.08))
        .cornerRadius(2)
        .padding(.horizontal, -4)
    }
}

// MARK: - Drag Drop Insertion Indicator

private struct DropInsertionLine: View {
    var body: some View {
        HStack(spacing: 0) {
            Circle()
                .fill(ReceiptTheme.ink)
                .frame(width: 6, height: 6)
            Rectangle()
                .fill(ReceiptTheme.ink)
                .frame(height: 1.8)
        }
        .padding(.horizontal, 2)
    }
}

// MARK: - Breathable Todo Row (Whole-Block Color, Subtasks, Hover Edit/Delete/Color, Smooth Drag)

private struct TodoRowView: View {
    let item: TodoItem
    let isDue: Bool
    let overdueLabel: String?
    let emphasizeCarryOver: Bool
    let isViewingToday: Bool
    let isHighlighted: Bool
    let isJustColored: Bool
    let isJustDropped: Bool
    let isDragging: Bool
    let isAnyRowDragging: Bool
    let isStaticPreview: Bool
    let customGroups: [TodoGroup]
    let pinnedRowActions: [RowHoverAction]
    let isEditing: Bool
    @Binding var editingDraft: String
    let isAddingSubtask: Bool
    @Binding var newSubtaskDraft: String

    let onToggle: () -> Void
    let onFocus: () -> Void
    let onBeginEdit: () -> Void
    let onCommitEdit: () -> Void
    let onCancelEdit: () -> Void
    let onSetColor: (TodoColorTag) -> Void
    let onAssignGroup: (UUID?) -> Void
    let onTogglePinnedAction: (RowHoverAction) -> Void
    let onCreateGroup: () -> Void
    let onToggleSubtasksCollapsed: () -> Void
    let onBeginAddSubtask: () -> Void
    let onCommitAddSubtask: () -> Void
    let onCancelAddSubtask: () -> Void
    let onToggleSubtask: (UUID) -> Void
    let onUpdateSubtask: (UUID, String) -> Void
    let onDeleteSubtask: (UUID) -> Void
    let onClearTime: () -> Void
    let onBringToToday: () -> Void
    let onDelete: () -> Void
    let onDragStart: () -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void

    @State private var isHovering = false
    @State private var isColorPopoverOpen = false
    @State private var isMorePopoverOpen = false
    @State private var colorSweepProgress: CGFloat = 1.0
    @State private var dropBounceScale: CGFloat = 1.0
    @State private var editingSubtaskID: UUID?
    @State private var editingSubtaskDraft: String = ""
    @State private var hoveringSubtaskID: UUID?

    @FocusState private var isEditFieldFocused: Bool
    @FocusState private var isNewSubtaskFieldFocused: Bool
    @FocusState private var isSubtaskEditFocused: Bool

    private var hasSubtasks: Bool {
        !item.subtasks.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Main Parent Todo Row
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                // Subtle hover-only grip handle indicating drag-to-reorder
                if !isEditing && !isStaticPreview {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(ReceiptTheme.inkMuted)
                        .frame(width: 9)
                        .opacity((isHovering || isDragging) ? 0.58 : 0.0)
                        .animation(.easeOut(duration: 0.14), value: isHovering)
                }

                Button(action: onToggle) {
                    Text(item.isDone ? "[×]" : "[ ]")
                        .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                        .foregroundColor(item.isDone ? ReceiptTheme.stampRed : ReceiptTheme.ink)
                }
                .buttonStyle(.plain)

                if isEditing {
                    HStack(spacing: 5) {
                        TextField("修改待办内容或时间...", text: $editingDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .foregroundColor(ReceiptTheme.ink)
                            .focused($isEditFieldFocused)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3.5)
                            .background(Color.white)
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(ReceiptTheme.ink.opacity(0.32), lineWidth: 0.9)
                            )
                            .cornerRadius(4)
                            .onSubmit(onCommitEdit)
                            .onExitCommand(perform: onCancelEdit)
                            .onAppear {
                                DispatchQueue.main.async {
                                    isEditFieldFocused = true
                                }
                            }

                        Button(action: onCommitEdit) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 20, height: 20)
                                .background(ReceiptTheme.ink)
                                .cornerRadius(4)
                        }
                        .buttonStyle(.plain)
                        .help("保存修改 (Enter)")

                        Button(action: onCancelEdit) {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(ReceiptTheme.inkMuted)
                                .frame(width: 18, height: 20)
                        }
                        .buttonStyle(.plain)
                        .help("取消 (Esc)")
                    }
                } else {
                    ZStack(alignment: .trailing) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            // Draggable + Clickable Title & Time Area (Zero NSPanel Drag Conflict!)
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(item.title)
                                    .font(.system(size: 13, weight: item.isDone ? .regular : .medium))
                                    .foregroundColor(item.isDone ? ReceiptTheme.inkMuted : ReceiptTheme.ink)
                                    .strikethrough(item.isDone, color: ReceiptTheme.stampRed.opacity(0.88))
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .layoutPriority(1)

                                if let timeLabel = item.displayTimeLabel {
                                    DottedLeaderLine()
                                        .layoutPriority(0)
                                    HStack(spacing: 3) {
                                        Text(timeLabel)
                                            .font(.system(size: 11, weight: (isDue && !item.isDone) ? .bold : .medium, design: .monospaced))
                                            .foregroundColor(
                                                item.isDone
                                                    ? ReceiptTheme.inkMuted
                                                    : (isDue ? ReceiptTheme.stampRed : ReceiptTheme.inkSecondary)
                                            )
                                        if let overdue = overdueLabel, !item.isDone {
                                            Text(overdue)
                                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                                .foregroundColor(ReceiptTheme.stampRed)
                                        }
                                    }
                                    .fixedSize()
                                    .layoutPriority(2)
                                } else if item.carryOverDays > 0 && !item.isDone {
                                    Spacer(minLength: 4)
                                    Text("+\(item.carryOverDays)D")
                                        .font(.system(size: 9.5, weight: emphasizeCarryOver ? .bold : .semibold, design: .monospaced))
                                        .foregroundColor(emphasizeCarryOver ? ReceiptTheme.accentWarm : ReceiptTheme.inkMuted)
                                        .help("从前 \(item.carryOverDays) 天顺延过来的待办")
                                } else {
                                    Spacer(minLength: 4)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay {
                                if !isStaticPreview && isViewingToday {
                                    RowDragMouseCaptureView(
                                        onSingleClick: onToggle,
                                        onDoubleClick: onBeginEdit,
                                        onDragStart: onDragStart,
                                        onDragChanged: onDragChanged,
                                        onDragEnded: onDragEnded
                                    )
                                } else {
                                    Color.clear
                                        .contentShape(Rectangle())
                                        .onTapGesture(count: 2) { onBeginEdit() }
                                        .onTapGesture(count: 1) { onToggle() }
                                }
                            }

                            // Compact subtask counter badge sits OUTSIDE drag overlay so 1-click collapse/expand always works!
                            if hasSubtasks {
                                Button(action: onToggleSubtasksCollapsed) {
                                    HStack(spacing: 2) {
                                        Text("\(item.completedSubtaskCount)/\(item.subtasks.count)")
                                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        Image(systemName: item.isSubtasksCollapsed ? "chevron.right" : "chevron.down")
                                            .font(.system(size: 7.5, weight: .bold))
                                    }
                                    .foregroundColor(ReceiptTheme.inkSecondary)
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 1.5)
                                    .background(Color.black.opacity(0.055))
                                    .cornerRadius(4)
                                }
                                .buttonStyle(.plain)
                                .fixedSize()
                                .help(item.isSubtasksCollapsed ? "展开小待办" : "收起小待办")
                            }
                        }

                        // Hover Action Pill: [Optional Pinned Extensions] | Edit + Delete + More (···)
                        if (isHovering || isColorPopoverOpen || isMorePopoverOpen) && !isAnyRowDragging && !isStaticPreview {
                            rowHoverActionPill
                                .transition(.opacity)
                        }
                    }
                }
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 7.5)

            // Nested Subtasks Rail ("大待办下面套小待办")
            if (hasSubtasks && !item.isSubtasksCollapsed) || isAddingSubtask {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(item.subtasks) { sub in
                        subtaskRow(sub)
                    }

                    if isAddingSubtask {
                        HStack(spacing: 5) {
                            Text("[ ]")
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundColor(ReceiptTheme.inkMuted.opacity(0.6))
                            TextField("输入小待办，回车添加...", text: $newSubtaskDraft)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                                .foregroundColor(ReceiptTheme.ink)
                                .focused($isNewSubtaskFieldFocused)
                                .onSubmit(onCommitAddSubtask)
                                .onExitCommand(perform: onCancelAddSubtask)
                                .onAppear {
                                    DispatchQueue.main.async {
                                        isNewSubtaskFieldFocused = true
                                    }
                                }
                            Button(action: onCommitAddSubtask) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 17, height: 17)
                                    .background(ReceiptTheme.ink)
                                    .cornerRadius(3.5)
                            }
                            .buttonStyle(.plain)
                            Button(action: onCancelAddSubtask) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(ReceiptTheme.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 2.5)
                        .padding(.horizontal, 4)
                        .background(Color.white.opacity(0.85))
                        .cornerRadius(4)
                    }
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.black.opacity(0.14))
                        .frame(width: 1.5)
                        .padding(.vertical, 2)
                }
                .padding(.leading, 22)
                .padding(.trailing, 8)
                .padding(.bottom, 7)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background {
            ZStack {
                // Solid lifted paper under dragged row so it glides cleanly over others
                if isDragging && item.colorTag == .none {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white)
                }

                // Whole-row highlighter color block (covers parent + nested subtasks!)
                if item.colorTag != .none {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(item.colorTag.fillColor)
                        .mask(
                            GeometryReader { geo in
                                Rectangle()
                                    .frame(width: max(0, geo.size.width * colorSweepProgress))
                            }
                        )
                }

                // Subtle newly-added / hover highlight overlay
                if isHighlighted {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ReceiptTheme.highlightBg.opacity(item.colorTag == .none ? 1.0 : 0.45))
                } else if isHovering && !isDragging {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.black.opacity(0.03))
                }
            }
        }
        .scaleEffect(dropBounceScale)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .onChange(of: isJustColored) { _, triggered in
            if triggered {
                colorSweepProgress = 0.0
                withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.34)) {
                    colorSweepProgress = 1.0
                }
            }
        }
        .onChange(of: isJustDropped) { _, dropped in
            if dropped {
                dropBounceScale = 1.032
                withAnimation(.spring(response: 0.30, dampingFraction: 0.56)) {
                    dropBounceScale = 1.0
                }
            }
        }
        .contextMenu {
            rowContextMenuItems
        }
    }

    // MARK: - Compact Frosted Hover Action Pill (Global Pinned Extensions | Fixed Edit + Delete + ··· Menu)

    private var hasVisiblePinnedExtensions: Bool {
        pinnedRowActions.contains(.focus)
            || pinnedRowActions.contains(.color)
            || (pinnedRowActions.contains(.subtask) && isViewingToday)
    }

    private var rowHoverActionPill: some View {
        HStack(spacing: 3.5) {
            // Globally-Pinned Extensions (toggled globally via the tiny ○/● circle in ··· menu!)
            if pinnedRowActions.contains(.focus) {
                Button(action: onFocus) {
                    Image(systemName: "timer")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(item.isDone ? ReceiptTheme.inkMuted : ReceiptTheme.ink)
                        .frame(width: 19, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("专注倒计时（单条执行）")
            }

            if pinnedRowActions.contains(.color) {
                Button {
                    isColorPopoverOpen.toggle()
                } label: {
                    Circle()
                        .fill(item.colorTag.dotColor)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().stroke(Color.black.opacity(0.18), lineWidth: 0.6))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("整块标色")
                .popover(isPresented: $isColorPopoverOpen, arrowEdge: .top) {
                    colorSwatchStripContent(closeAfterPick: { isColorPopoverOpen = false })
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                }
            }

            if pinnedRowActions.contains(.subtask) && isViewingToday {
                Button(action: onBeginAddSubtask) {
                    Image(systemName: "text.badge.plus")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(ReceiptTheme.inkSecondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("添加小待办")
            }

            if hasVisiblePinnedExtensions {
                Rectangle()
                    .fill(Color.black.opacity(0.10))
                    .frame(width: 1, height: 11)
                    .padding(.horizontal, 1)
            }

            // Always-Visible Core Actions: Edit + Delete + ···
            Button(action: onBeginEdit) {
                Image(systemName: "pencil")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(ReceiptTheme.inkSecondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("编辑此项内容或时间")

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(ReceiptTheme.inkSecondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("删除此项")

            Button {
                isMorePopoverOpen.toggle()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(isMorePopoverOpen ? ReceiptTheme.ink : ReceiptTheme.inkSecondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("更多操作（点右侧小圆圈可全局外显）")
            .popover(isPresented: $isMorePopoverOpen, arrowEdge: .bottom) {
                rowMorePopoverContent
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(
                    item.colorTag == .none
                        ? Color(red: 0.975, green: 0.975, blue: 0.972).opacity(0.95)
                        : item.colorTag.fillColor.opacity(0.96)
                )
                .overlay(Capsule().stroke(Color.black.opacity(0.08), lineWidth: 0.6))
                .shadow(color: Color.black.opacity(0.06), radius: 3, x: 0, y: 1)
        )
    }

    private func colorSwatchStripContent(closeAfterPick: @escaping () -> Void) -> some View {
        HStack(spacing: 7) {
            Button {
                onSetColor(.none)
                closeAfterPick()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 15, height: 15)
                        .overlay(Circle().stroke(Color.black.opacity(0.22), lineWidth: 0.9))
                    Rectangle()
                        .fill(ReceiptTheme.stampRed.opacity(0.75))
                        .frame(width: 12, height: 1.2)
                        .rotationEffect(.degrees(-45))
                }
            }
            .buttonStyle(.plain)
            .help("取消颜色")

            ForEach(TodoColorTag.selectableColors) { tag in
                Button {
                    onSetColor(tag)
                    closeAfterPick()
                } label: {
                    Circle()
                        .fill(tag.dotColor)
                        .frame(width: 15, height: 15)
                        .overlay(
                            Circle()
                                .stroke(item.colorTag == tag ? ReceiptTheme.ink : Color.black.opacity(0.12), lineWidth: item.colorTag == tag ? 1.8 : 0.6)
                        )
                }
                .buttonStyle(.plain)
                .help(tag.displayName)
            }
        }
    }

    /// Minimalist global outer-pin circle beside extensible menu rows (○ = inside menu, ● = shown globally on all rows).
    private func pinCircleToggle(for action: RowHoverAction) -> some View {
        let isPinned = pinnedRowActions.contains(action)
        return Button {
            onTogglePinnedAction(action)
        } label: {
            ZStack {
                Circle()
                    .fill(isPinned ? ReceiptTheme.ink : Color.clear)
                    .frame(width: 13.5, height: 13.5)
                Circle()
                    .stroke(isPinned ? ReceiptTheme.ink : Color.black.opacity(0.26), lineWidth: 1.25)
                    .frame(width: 13.5, height: 13.5)
                if isPinned {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 4.5, height: 4.5)
                }
            }
            .frame(width: 24, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isPinned ? "已全局外显（点击取消外显）" : "点击全局外显到每条待办右侧")
    }

    /// Crisp, native-style clean white menu matching the original ··· layout,
    /// simply adding a tiny global pin circle (○ / ●) beside extensible features.
    private var rowMorePopoverContent: some View {
        VStack(alignment: .leading, spacing: 1) {
            // 1. Add Subtask + global pin circle
            if isViewingToday {
                HStack(spacing: 4) {
                    Button {
                        isMorePopoverOpen = false
                        onBeginAddSubtask()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "text.badge.plus")
                                .font(.system(size: 12, weight: .regular))
                                .foregroundColor(ReceiptTheme.ink)
                                .frame(width: 16)
                            Text("添加小待办")
                                .font(.system(size: 12.5))
                                .foregroundColor(ReceiptTheme.ink)
                            Spacer(minLength: 4)
                        }
                        .padding(.vertical, 5)
                        .padding(.leading, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    pinCircleToggle(for: .subtask)
                }
            }

            // 2. Focus Countdown (ALWAYS visible — never hidden!) + global pin circle
            HStack(spacing: 4) {
                Button {
                    isMorePopoverOpen = false
                    onFocus()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "timer")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundColor(ReceiptTheme.ink)
                            .frame(width: 16)
                        Text("专注倒计时（单条执行）")
                            .font(.system(size: 12.5))
                            .foregroundColor(ReceiptTheme.ink)
                        Spacer(minLength: 4)
                    }
                    .padding(.vertical, 5)
                    .padding(.leading, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                pinCircleToggle(for: .focus)
            }

            // 3. Whole-Row Color Tag + global pin circle
            HStack(spacing: 4) {
                Menu {
                    ForEach(TodoColorTag.allCases) { tag in
                        Button {
                            onSetColor(tag)
                            isMorePopoverOpen = false
                        } label: {
                            HStack {
                                Text(tag.displayName)
                                if item.colorTag == tag {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(item.colorTag.dotColor)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color.black.opacity(0.18), lineWidth: 0.6))
                            .frame(width: 16)
                        Text("整块标色")
                            .font(.system(size: 12.5))
                            .foregroundColor(ReceiptTheme.ink)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(ReceiptTheme.inkMuted)
                    }
                    .padding(.vertical, 5)
                    .padding(.leading, 8)
                    .padding(.trailing, 2)
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)

                pinCircleToggle(for: .color)
            }

            // 4. Move to Group
            if isViewingToday {
                Menu {
                    ForEach(customGroups) { g in
                        Button {
                            onAssignGroup(g.id)
                            isMorePopoverOpen = false
                        } label: {
                            HStack {
                                Text(g.name)
                                if item.groupID == g.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    if !customGroups.isEmpty {
                        Button {
                            onAssignGroup(nil)
                            isMorePopoverOpen = false
                        } label: {
                            HStack {
                                Text("其他")
                                if item.groupID == nil {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        Divider()
                    }
                    Button("+ 新建自定义分组...") {
                        isMorePopoverOpen = false
                        onCreateGroup()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Color.clear.frame(width: 16, height: 1)
                        Text("移动到分组")
                            .font(.system(size: 12.5))
                            .foregroundColor(ReceiptTheme.ink)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(ReceiptTheme.inkMuted)
                    }
                    .padding(.vertical, 5)
                    .padding(.leading, 8)
                    .padding(.trailing, 8)
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
            }

            if !isViewingToday && !item.isDone {
                Button {
                    isMorePopoverOpen = false
                    onBringToToday()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.uturn.right")
                            .font(.system(size: 11.5))
                            .foregroundColor(ReceiptTheme.ink)
                            .frame(width: 16)
                        Text("顺延到今日小票")
                            .font(.system(size: 12.5))
                            .foregroundColor(ReceiptTheme.ink)
                        Spacer()
                    }
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if item.displayTimeLabel != nil {
                Button {
                    isMorePopoverOpen = false
                    onClearTime()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.badge.xmark")
                            .font(.system(size: 11.5))
                            .foregroundColor(ReceiptTheme.ink)
                            .frame(width: 16)
                        Text("移除该条时间")
                            .font(.system(size: 12.5))
                            .foregroundColor(ReceiptTheme.ink)
                        Spacer()
                    }
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Divider()
                .padding(.vertical, 4)
                .padding(.horizontal, 6)

            // 5. Edit & Delete (kept clean like native menu)
            Button {
                isMorePopoverOpen = false
                onBeginEdit()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "pencil")
                        .font(.system(size: 11.5))
                        .foregroundColor(ReceiptTheme.ink)
                        .frame(width: 16)
                    Text("编辑内容或时间")
                        .font(.system(size: 12.5))
                        .foregroundColor(ReceiptTheme.ink)
                    Spacer()
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                isMorePopoverOpen = false
                onDelete()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundColor(ReceiptTheme.ink)
                        .frame(width: 16)
                    Text("删除此项")
                        .font(.system(size: 12.5))
                        .foregroundColor(ReceiptTheme.ink)
                    Spacer()
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(width: 222)
    }

    @ViewBuilder
    private var rowContextMenuItems: some View {
        if isViewingToday {
            Button {
                onBeginAddSubtask()
            } label: {
                Label("添加小待办", systemImage: "text.badge.plus")
            }
        }

        Button(action: onFocus) {
            Label("专注倒计时（单条执行）", systemImage: "timer")
        }

        if !isViewingToday && !item.isDone {
            Button(action: onBringToToday) {
                Label("顺延到今日小票", systemImage: "arrow.uturn.right")
            }
        }

        Menu("整块标色") {
            ForEach(TodoColorTag.allCases) { tag in
                Button {
                    onSetColor(tag)
                } label: {
                    HStack {
                        Text(tag.displayName)
                        if item.colorTag == tag {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        }

        if isViewingToday {
            Menu("移动到分组") {
                ForEach(customGroups) { g in
                    Button {
                        onAssignGroup(g.id)
                    } label: {
                        HStack {
                            Text(g.name)
                            if item.groupID == g.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                if !customGroups.isEmpty {
                    Button {
                        onAssignGroup(nil)
                    } label: {
                        HStack {
                            Text("其他")
                            if item.groupID == nil {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    Divider()
                }
                Button("+ 新建自定义分组...") {
                    onCreateGroup()
                }
            }
        }

        if item.displayTimeLabel != nil {
            Button(action: onClearTime) {
                Label("移除该条时间", systemImage: "clock.badge.xmark")
            }
        }

        Divider()

        Button(action: onBeginEdit) {
            Label("编辑内容或时间", systemImage: "pencil")
        }

        Button(role: .destructive, action: onDelete) {
            Label("删除此项", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func subtaskRow(_ sub: TodoSubtask) -> some View {
        let isEditingSub = editingSubtaskID == sub.id
        let isHoveringSub = hoveringSubtaskID == sub.id

        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Button {
                onToggleSubtask(sub.id)
            } label: {
                Text(sub.isDone ? "[×]" : "[ ]")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundColor(sub.isDone ? ReceiptTheme.stampRed : ReceiptTheme.inkSecondary)
            }
            .buttonStyle(.plain)

            if isEditingSub {
                TextField("修改小待办...", text: $editingSubtaskDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(ReceiptTheme.ink)
                    .focused($isSubtaskEditFocused)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.white)
                    .cornerRadius(3.5)
                    .onSubmit {
                        onUpdateSubtask(sub.id, editingSubtaskDraft)
                        editingSubtaskID = nil
                    }
                    .onExitCommand {
                        editingSubtaskID = nil
                    }
                    .onAppear {
                        DispatchQueue.main.async {
                            isSubtaskEditFocused = true
                        }
                    }
            } else {
                Text(sub.title)
                    .font(.system(size: 12, weight: sub.isDone ? .regular : .regular))
                    .foregroundColor(sub.isDone ? ReceiptTheme.inkMuted : ReceiptTheme.inkSecondary)
                    .strikethrough(sub.isDone, color: ReceiptTheme.stampRed.opacity(0.75))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        NSApp.activate(ignoringOtherApps: true)
                        editingSubtaskID = sub.id
                        editingSubtaskDraft = sub.title
                    }
                    .onTapGesture(count: 1) {
                        onToggleSubtask(sub.id)
                    }

                if isHoveringSub && !isStaticPreview {
                    HStack(spacing: 4) {
                        Button {
                            NSApp.activate(ignoringOtherApps: true)
                            editingSubtaskID = sub.id
                            editingSubtaskDraft = sub.title
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 9.5))
                                .foregroundColor(ReceiptTheme.inkMuted)
                        }
                        .buttonStyle(.plain)

                        Button {
                            onDeleteSubtask(sub.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(ReceiptTheme.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 3)
        .background(isHoveringSub ? Color.black.opacity(0.03) : Color.clear)
        .cornerRadius(4)
        .onHover { hovering in
            hoveringSubtaskID = hovering ? sub.id : (hoveringSubtaskID == sub.id ? nil : hoveringSubtaskID)
        }
    }
}

// MARK: - AppKit Row Drag & Click Capture (Zero Window-Drag Conflict!)

private struct RowDragMouseCaptureView: NSViewRepresentable {
    let onSingleClick: () -> Void
    let onDoubleClick: () -> Void
    let onDragStart: () -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void

    func makeNSView(context: Context) -> RowDragNSView {
        let view = RowDragNSView()
        update(view)
        return view
    }

    func updateNSView(_ nsView: RowDragNSView, context: Context) {
        update(nsView)
    }

    private func update(_ view: RowDragNSView) {
        view.onSingleClick = onSingleClick
        view.onDoubleClick = onDoubleClick
        view.onDragStart = onDragStart
        view.onDragChanged = onDragChanged
        view.onDragEnded = onDragEnded
    }
}

private final class RowDragNSView: NSView {
    var onSingleClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onDragStart: (() -> Void)?
    var onDragChanged: ((CGFloat) -> Void)?
    var onDragEnded: (() -> Void)?

    private var mouseDownScreenPoint: NSPoint = .zero
    private var didStartDragging: Bool = false
    private var clickCountOnDown: Int = 1

    /// Prevents NSPanel.isMovableByWindowBackground from dragging the floating receipt window!
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownScreenPoint = NSEvent.mouseLocation
        didStartDragging = false
        clickCountOnDown = event.clickCount
    }

    override func mouseDragged(with event: NSEvent) {
        let current = NSEvent.mouseLocation
        // macOS screen Y increases upward; SwiftUI offset Y increases downward
        let dy = mouseDownScreenPoint.y - current.y
        let dx = current.x - mouseDownScreenPoint.x

        if !didStartDragging {
            guard hypot(dx, dy) >= 5.0 else { return }
            didStartDragging = true
            NSCursor.closedHand.push()
            onDragStart?()
        }
        onDragChanged?(dy)
    }

    override func mouseUp(with event: NSEvent) {
        if didStartDragging {
            didStartDragging = false
            NSCursor.pop()
            onDragEnded?()
        } else {
            if clickCountOnDown >= 2 {
                onDoubleClick?()
            } else {
                onSingleClick?()
            }
        }
    }
}

// MARK: - AppKit Pull-to-Tear Capture Layer (Zero Window-Drag Conflict)

private struct PullToTearMouseCaptureView: NSViewRepresentable {
    let isEnabled: Bool
    let onHoverChanged: (Bool) -> Void
    let onActiveChanged: (Bool) -> Void
    let onPullChanged: (CGFloat) -> Void
    let onPullEnded: (CGFloat) -> Void

    func makeNSView(context: Context) -> TearPullHandleNSView {
        let view = TearPullHandleNSView()
        updateCallbacks(on: view)
        return view
    }

    func updateNSView(_ nsView: TearPullHandleNSView, context: Context) {
        updateCallbacks(on: nsView)
    }

    private func updateCallbacks(on view: TearPullHandleNSView) {
        view.isTearEnabled = isEnabled
        view.onHoverChanged = onHoverChanged
        view.onActiveChanged = onActiveChanged
        view.onPullChanged = onPullChanged
        view.onPullEnded = onPullEnded
    }
}

private final class TearPullHandleNSView: NSView {
    var isTearEnabled: Bool = true
    var onHoverChanged: ((Bool) -> Void)?
    var onActiveChanged: ((Bool) -> Void)?
    var onPullChanged: ((CGFloat) -> Void)?
    var onPullEnded: ((CGFloat) -> Void)?

    private var trackingArea: NSTrackingArea?
    private var isDragging = false
    private var dragStartScreenY: CGFloat = 0
    private var latestPullDistance: CGFloat = 0

    /// Crucial: prevents NSPanel.isMovableByWindowBackground from hijacking the downward tear pull!
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func resetCursorRects() {
        discardCursorRects()
        if isTearEnabled {
            addCursorRect(bounds, cursor: .openHand)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard isTearEnabled else { return }
        onHoverChanged?(true)
        if !isDragging {
            NSCursor.openHand.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
        if !isDragging {
            NSCursor.arrow.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isTearEnabled else {
            super.mouseDown(with: event)
            return
        }
        isDragging = true
        dragStartScreenY = NSEvent.mouseLocation.y
        latestPullDistance = 0
        NSCursor.closedHand.push()
        onActiveChanged?(true)
        onPullChanged?(0)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        // macOS screen Y grows upward, so pulling down lowers mouseLocation.y -> positive pullDistance
        let dy = max(0, dragStartScreenY - NSEvent.mouseLocation.y)
        latestPullDistance = dy
        onPullChanged?(dy)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        NSCursor.pop()
        let finalDy = max(0, dragStartScreenY - NSEvent.mouseLocation.y)
        latestPullDistance = finalDy
        onActiveChanged?(false)
        onPullEnded?(finalDy)
    }
}
