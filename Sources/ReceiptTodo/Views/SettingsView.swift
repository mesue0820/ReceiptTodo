import AppKit
import Carbon
import SwiftUI

private enum SettingsTab: String, CaseIterable, Identifiable {
    case voice = "语音"
    case ai = "AI 整理"
    case prefs = "偏好"
    case groups = "分组"

    var id: String { rawValue }
}

private enum SettingsPalette {
    static let cardBg = Color(red: 0.961, green: 0.957, blue: 0.941)       // #F5F4F0 warm alabaster
    static let recessedBg = Color(red: 0.918, green: 0.910, blue: 0.886)   // #EAE8E2 soft recessed strip
    static let fieldBg = Color(red: 0.976, green: 0.973, blue: 0.961)      // #F9F8F5 crisp field fill
    static let ink = Color(red: 0.086, green: 0.086, blue: 0.082)          // #161615 carbon ink
    static let inkMuted = Color(red: 0.45, green: 0.44, blue: 0.42)
    static let hairline = Color.black.opacity(0.10)
    static let innerDivider = Color.black.opacity(0.08)
    static let buttonBlack = Color(red: 0.055, green: 0.055, blue: 0.051)  // #0E0E0D matte black hero
}

struct SettingsView: View {
    @ObservedObject var store: TodoStore
    let onClose: () -> Void

    @State private var draft: AppSettings
    @State private var activeTab: SettingsTab = .ai
    @State private var showDoubaoKey: Bool = false
    @State private var showAPIKey: Bool = false

    @State private var isTestingASR: Bool = false
    @State private var asrTestResult: String?
    @State private var asrTestSucceeded: Bool = false

    @State private var isTestingLLM: Bool = false
    @State private var llmTestResult: String?
    @State private var llmTestSucceeded: Bool = false
    @State private var showClearAllConfirm: Bool = false
    @State private var launchAtLogin: Bool
    @State private var loginStatusNote: String?

    @State private var newGroupName: String = ""
    @State private var newGroupColor: TodoColorTag = .red
    @State private var secretLogoTapCount: Int = 0
    @State private var lastSecretLogoTapAt: Date = .distantPast

    init(store: TodoStore, onClose: @escaping () -> Void) {
        self.store = store
        self.onClose = onClose
        self._draft = State(initialValue: store.settings)
        self._launchAtLogin = State(initialValue: store.isLaunchAtLoginEnabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Top Minimalist Header (Image 1: tiny matte-black square badge + brand name + crisp X)
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(SettingsPalette.buttonBlack)
                        .frame(width: 28, height: 28)
                    MakerMiniMark(color: .white, size: 18, isLineStyle: true)
                }
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onTapGesture {
                    handleSecretLogoTap()
                }

                Text("receipt todo")
                    .font(.system(size: 15, weight: .semibold))
                    .tracking(-0.2)
                    .foregroundColor(SettingsPalette.ink)

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(SettingsPalette.inkMuted)
                        .frame(width: 28, height: 28)
                        .background(Color.black.opacity(0.04))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("关闭设置 (Esc)")
            }

            // Soft Recessed 4-Tab Pill Strip (echoes Image 1's warm recessed summary block!)
            HStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    let selected = activeTab == tab
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                            activeTab = tab
                        }
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            .foregroundColor(selected ? SettingsPalette.ink : SettingsPalette.inkMuted)
                            .frame(maxWidth: .infinity)
                            .frame(height: 31)
                            .background(
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .fill(selected ? Color.white : Color.clear)
                                    .shadow(color: selected ? Color.black.opacity(0.07) : Color.clear, radius: 3, x: 0, y: 1)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(SettingsPalette.recessedBg)
            )

            // Tab Body (clean, spacious, zero unnecessary scroll rubber-banding)
            VStack(alignment: .leading, spacing: 14) {
                switch activeTab {
                case .voice:
                    ScrollView(.vertical, showsIndicators: false) {
                        voiceTabContent
                            .padding(.bottom, 4)
                    }
                case .ai:
                    aiTabContent
                case .prefs:
                    prefsTabContent
                case .groups:
                    ScrollView(.vertical, showsIndicators: false) {
                        groupsTabContent
                            .padding(.bottom, 4)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            // Hero Matte-Black Save Button + Discreet Bottom Caption Links (Exact Image-1 Signature!)
            VStack(spacing: 10) {
                Button {
                    store.updateSettings(draft)
                    store.showToast("设置已保存", duration: 1.8)
                    onClose()
                } label: {
                    Text("保存设置")
                        .font(.system(size: 13.5, weight: .semibold))
                        .tracking(0.3)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(SettingsPalette.buttonBlack)
                        )
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)

                HStack(spacing: 10) {
                    Button("重置小票位置") {
                        store.resetWindowPosition()
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(SettingsPalette.inkMuted)

                    Text("·")
                        .foregroundColor(SettingsPalette.inkMuted.opacity(0.5))

                    Button("清空今日待办") {
                        showClearAllConfirm = true
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(store.receipt.items.isEmpty ? SettingsPalette.inkMuted.opacity(0.45) : SettingsPalette.inkMuted)
                    .disabled(store.receipt.items.isEmpty)

                    Text("·")
                        .foregroundColor(SettingsPalette.inkMuted.opacity(0.5))

                    Button("退出小票待办") {
                        NSApp.terminate(nil)
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(ReceiptTheme.stampRed.opacity(0.85))
                }
                .font(.system(size: 11, weight: .medium))
                .frame(maxWidth: .infinity)
            }
        }
        .padding(24)
        .frame(width: 444, height: 606)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(SettingsPalette.cardBg)
                .shadow(color: Color.black.opacity(0.24), radius: 26, x: 0, y: 14)
                .shadow(color: Color.black.opacity(0.08), radius: 5, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.black.opacity(0.08), lineWidth: 1)
        )
        .padding(24) // Transparent margin so card drop shadow never clips inside frameless SettingsCardPanel
        .alert("确认清空今日全部待办？", isPresented: $showClearAllConfirm) {
            Button("取消", role: .cancel) {}
            Button("全部清除", role: .destructive) {
                store.clearAllItems()
            }
        } message: {
            Text("将清除今天小票上的全部 \(store.receipt.totalCount) 条待办（包含未完成与已完成项），清除后无法撤销。")
        }
    }

    // MARK: - Tab 1: Voice (ASR)

    private var voiceTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            fieldSection(label: "语音识别引擎") {
                HStack(spacing: 0) {
                    ForEach(Array(SpeechEngineType.allCases.enumerated()), id: \.element.id) { idx, engine in
                        let selected = draft.speechEngine == engine
                        Button {
                            draft.speechEngine = engine
                            asrTestResult = nil
                        } label: {
                            HStack(spacing: 5) {
                                Text(engine.displayName)
                                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                }
                            }
                            .foregroundColor(selected ? SettingsPalette.ink : SettingsPalette.inkMuted)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(selected ? Color.black.opacity(0.045) : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if idx == 0 {
                            Rectangle()
                                .fill(SettingsPalette.innerDivider)
                                .frame(width: 1, height: 38)
                        }
                    }
                }
            }

            if draft.speechEngine == .doubao {
                fieldSection(label: "豆包语音凭据") {
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Group {
                                if showDoubaoKey {
                                    TextField("填入豆包语音 API Key", text: $draft.doubaoAPIKey)
                                } else {
                                    SecureField("填入豆包语音 API Key", text: $draft.doubaoAPIKey)
                                }
                            }
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundColor(SettingsPalette.ink)

                            Button {
                                showDoubaoKey.toggle()
                            } label: {
                                Image(systemName: showDoubaoKey ? "eye.slash" : "eye")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(SettingsPalette.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 13)
                        .frame(height: 38)

                        hairlineDivider

                        HStack(spacing: 0) {
                            TextField(AppSettings.defaultDoubaoResourceID, text: $draft.doubaoResourceID)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(SettingsPalette.inkMuted)
                                .padding(.horizontal, 13)
                                .frame(height: 36)

                            Rectangle()
                                .fill(SettingsPalette.innerDivider)
                                .frame(width: 1, height: 36)

                            TextField(AppSettings.defaultDoubaoWSURL, text: $draft.doubaoWebSocketURL)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(SettingsPalette.inkMuted)
                                .padding(.horizontal, 13)
                                .frame(height: 36)
                        }
                    }
                }

                recessedActionBar(
                    subtitle: asrTestResult ?? "验证豆包语音实时识别连通性",
                    subtitleColor: asrTestResult == nil ? SettingsPalette.inkMuted : (asrTestSucceeded ? Color(red: 0.12, green: 0.56, blue: 0.30) : ReceiptTheme.stampRed),
                    actionTitle: isTestingASR ? "测试中..." : "测试连接 →",
                    isLoading: isTestingASR,
                    disabled: isTestingASR || !draft.hasDoubaoAPIKey
                ) {
                    runASRConnectionTest()
                }
            } else {
                fieldSection(label: "系统听写偏好") {
                    minimalToggleRow(
                        title: "优先使用 macOS 本地离线识别",
                        subtitle: "如当前设备支持离线听写",
                        isOn: $draft.preferOnDeviceSpeech
                    )
                }
            }

            fieldSection(label: "专有名词 / 热词（防同音误识别）") {
                TextField("例如：智谱, GLM, 鸿蒙, 小红书（逗号或空格分隔）", text: $draft.customHotwords)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundColor(SettingsPalette.ink)
                    .padding(.horizontal, 13)
                    .frame(height: 36)
            }

            fieldSection(label: "全局唤醒快捷键") {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("随时轻按开始语音记录")
                            .font(.system(size: 12.5))
                            .foregroundColor(SettingsPalette.ink)
                        Spacer()
                        MinimalBlackSwitch(isOn: $draft.globalHotkeyEnabled)
                    }
                    .padding(.horizontal, 13)
                    .frame(height: 38)

                    if draft.globalHotkeyEnabled {
                        hairlineDivider

                        HStack {
                            Text("触发按键")
                                .font(.system(size: 11.5))
                                .foregroundColor(SettingsPalette.inkMuted)
                            Spacer()
                            ShortcutRecorderControl(hotkey: $draft.globalHotkey)
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                    }
                }
            }

            if draft.globalHotkeyEnabled {
                if draft.globalHotkey.isPlainTypingSingleKey {
                    Text("⚠️ 单按常用字母/空格可能影响打字，推荐 F5、单按右 ⌥ / Fn 或组合键。")
                        .font(.system(size: 10.5))
                        .foregroundColor(ReceiptTheme.accentWarm)
                        .padding(.horizontal, 2)
                } else if draft.globalHotkey.isSingleModifier && !AXIsProcessTrusted() {
                    HStack(spacing: 6) {
                        Text("单修饰键全局响应需开启「辅助功能」权限")
                            .font(.system(size: 10.5))
                            .foregroundColor(ReceiptTheme.accentWarm)
                        Button("去开启 →") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(SettingsPalette.ink)
                    }
                    .padding(.horizontal, 2)
                }
            }
        }
    }

    // MARK: - Tab 2: AI Structuring (LLM)

    private var aiTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                Text("大模型服务商")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(SettingsPalette.inkMuted)
                    .padding(.leading, 2)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
                    ForEach(LLMProviderPreset.allCases) { preset in
                        let selected = draft.provider == preset
                        Button {
                            draft.provider = preset
                            if preset != .custom {
                                draft.baseURL = preset.defaultBaseURL
                                draft.modelName = preset.defaultModel
                            }
                            llmTestResult = nil
                        } label: {
                            Text(preset.displayName)
                                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                .foregroundColor(selected ? .white : SettingsPalette.inkMuted)
                                .frame(maxWidth: .infinity)
                                .frame(height: 32)
                                .background(
                                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                        .fill(selected ? SettingsPalette.buttonBlack : SettingsPalette.fieldBg)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                        .stroke(selected ? Color.clear : SettingsPalette.hairline, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Image-1 signature combined input block (API Key on top, BaseURL | Model split on bottom)
            fieldSection(label: "接口配置") {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Group {
                            if showAPIKey {
                                TextField("填入大模型 API Key（用于去水话、拆任务、纠错）", text: $draft.apiKey)
                            } else {
                                SecureField("填入大模型 API Key（用于去水话、拆任务、纠错）", text: $draft.apiKey)
                            }
                        }
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundColor(SettingsPalette.ink)

                        Button {
                            showAPIKey.toggle()
                        } label: {
                            Image(systemName: showAPIKey ? "eye.slash" : "eye")
                                .font(.system(size: 11.5))
                                .foregroundColor(SettingsPalette.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 13)
                    .frame(height: 40)

                    hairlineDivider

                    HStack(spacing: 0) {
                        TextField("https://.../chat/completions", text: $draft.baseURL)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(SettingsPalette.inkMuted)
                            .padding(.horizontal, 13)
                            .frame(height: 38)

                        Rectangle()
                            .fill(SettingsPalette.innerDivider)
                            .frame(width: 1, height: 38)

                        TextField("模型名", text: $draft.modelName)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(SettingsPalette.ink)
                            .padding(.horizontal, 12)
                            .frame(width: 138, height: 38)
                    }
                }
            }

            recessedActionBar(
                subtitle: llmTestResult ?? "验证当前模型能否正常整理语音待办",
                subtitleColor: llmTestResult == nil ? SettingsPalette.inkMuted : (llmTestSucceeded ? Color(red: 0.12, green: 0.56, blue: 0.30) : ReceiptTheme.stampRed),
                actionTitle: isTestingLLM ? "测试中..." : "测试接口 →",
                isLoading: isTestingLLM,
                disabled: isTestingLLM || !draft.hasAPIKey
            ) {
                runLLMConnectionTest()
            }

            Text("配置任意文本大模型 API Key 后，语音输入与「一键整理」会自动帮你去水话、纠正同音字并拆分多条待办。")
                .font(.system(size: 11))
                .foregroundColor(SettingsPalette.inkMuted)
                .lineSpacing(3)
                .padding(.horizontal, 2)
        }
    }

    // MARK: - Tab 3: Ultra-Clean Preferences (Single Dock-Style Auto-Hide Toggle)

    private var prefsTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            fieldSection(label: "窗口") {
                VStack(spacing: 0) {
                    minimalToggleRow(
                        title: "自动收起小票",
                        subtitle: "像 Mac 程序坞一样：鼠标移到金属槽自动展开，移开自动收回",
                        isOn: Binding(
                            get: { draft.hoverAutoExpand },
                            set: { enabled in
                                draft.hoverAutoExpand = enabled
                                // Unified Dock-style behavior (zero confusing sub-modes!)
                                draft.hoverPinOnClick = false
                            }
                        )
                    )
                    hairlineDivider
                    minimalToggleRow(title: "始终置顶悬浮", isOn: $draft.alwaysOnTop)
                    hairlineDivider
                    minimalToggleRow(
                        title: "登录 Mac 时自动启动",
                        subtitle: loginStatusNote,
                        isOn: Binding(
                            get: { launchAtLogin },
                            set: { newValue in
                                let err = store.setLaunchAtLogin(newValue)
                                if let err {
                                    loginStatusNote = err
                                    launchAtLogin = store.isLaunchAtLoginEnabled
                                } else {
                                    launchAtLogin = newValue
                                    loginStatusNote = newValue ? "已开启开机自启" : "已关闭开机自启"
                                }
                            }
                        )
                    )
                }
            }

            fieldSection(label: "提示与音效") {
                VStack(spacing: 0) {
                    minimalToggleRow(title: "操作音效", isOn: $draft.soundEnabled)
                    hairlineDivider
                    minimalToggleRow(
                        title: "进度条与逾期轻提醒",
                        subtitle: "底部显示当日进度，逾期时顶部红灯轻提示",
                        isOn: $draft.pushUrgeEnabled
                    )
                }
            }

            if draft.makerStudioUnlocked {
                secretMakerStampBoxSection
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }

    private func handleSecretLogoTap() {
        let now = Date()
        if now.timeIntervalSince(lastSecretLogoTapAt) > 2.2 {
            secretLogoTapCount = 1
        } else {
            secretLogoTapCount += 1
        }
        lastSecretLogoTapAt = now

        if secretLogoTapCount >= 5 {
            secretLogoTapCount = 0
            let nextState = !draft.makerStudioUnlocked
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                draft.makerStudioUnlocked = nextState
                if nextState {
                    activeTab = .prefs
                }
            }
            store.setMakerStudioUnlocked(nextState)
        }
    }

    private var secretMakerStampBoxSection: some View {
        let currentOverride = store.receipt.customStampID
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("作者印章盒 · 当日核销章（\(store.receipt.dateString.suffix(5))）")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(SettingsPalette.inkMuted)
                    .padding(.leading, 2)
                Spacer()
                Button("隐藏") {
                    withAnimation(.easeOut(duration: 0.18)) {
                        draft.makerStudioUnlocked = false
                    }
                    store.setMakerStudioUnlocked(false)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(SettingsPalette.inkMuted)
                .help("隐藏作者印章盒（再连点左上角图标 5 次可重新打开）")
            }

            HStack(spacing: 6) {
                // Option 0: Daily Blind-Box
                let isRandom = (currentOverride == nil)
                Button {
                    store.setCustomStampForCurrentReceipt(nil)
                } label: {
                    VStack(spacing: 4) {
                        ZStack {
                            Circle()
                                .strokeBorder(
                                    isRandom ? SettingsPalette.ink : Color.black.opacity(0.18),
                                    style: StrokeStyle(lineWidth: 1.4, dash: [3, 2.5])
                                )
                                .frame(width: 34, height: 34)
                            Image(systemName: "dice.fill")
                                .font(.system(size: 13))
                                .foregroundColor(isRandom ? SettingsPalette.ink : SettingsPalette.inkMuted)
                        }
                        Text("盲盒")
                            .font(.system(size: 10.5, weight: isRandom ? .bold : .medium))
                            .foregroundColor(isRandom ? SettingsPalette.ink : SettingsPalette.inkMuted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isRandom ? Color.white : Color.clear)
                            .shadow(color: isRandom ? Color.black.opacity(0.06) : .clear, radius: 2, y: 1)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(isRandom ? SettingsPalette.ink.opacity(0.28) : Color.clear, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // Options 1..4: Each real crimson stamp preview
                ForEach(MakerStampVariant.allCases) { variant in
                    let selected = (currentOverride == variant.rawValue)
                    Button {
                        store.setCustomStampForCurrentReceipt(variant.rawValue)
                    } label: {
                        VStack(spacing: 4) {
                            ZStack(alignment: .topTrailing) {
                                if let img = MakerBrand.stampImage(for: variant) {
                                    Image(nsImage: img)
                                        .resizable()
                                        .interpolation(.high)
                                        .scaledToFit()
                                        .frame(width: 34, height: 34)
                                } else {
                                    Circle()
                                        .stroke(MakerBrand.stampCrimson, lineWidth: 1.5)
                                        .frame(width: 34, height: 34)
                                }

                                if variant.isRareEasterEgg {
                                    Circle()
                                        .fill(MakerBrand.stampCrimson)
                                        .frame(width: 6, height: 6)
                                        .offset(x: 2, y: -1)
                                }
                            }

                            Text(variant.shortLabel)
                                .font(.system(size: 10.5, weight: selected ? .bold : .medium))
                                .foregroundColor(selected ? MakerBrand.stampCrimson : SettingsPalette.inkMuted)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selected ? Color.white : Color.clear)
                                .shadow(color: selected ? Color.black.opacity(0.06) : .clear, radius: 2, y: 1)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(selected ? MakerBrand.stampCrimson.opacity(0.45) : Color.clear, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(variant.menuTitle)
                }
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(SettingsPalette.fieldBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(SettingsPalette.hairline, lineWidth: 1)
            )
        }
    }

    // MARK: - Tab 4: Custom Groups (Image-2 Style)

    private var groupsTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            fieldSection(label: "自定义分组（小票上显示为 ● 组名 0/2 ─── ›）") {
                VStack(spacing: 0) {
                    if draft.customGroups.isEmpty {
                        Text("暂无自定义分组，小票保持纯净无分组模式")
                            .font(.system(size: 12))
                            .foregroundColor(SettingsPalette.inkMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                    } else {
                        ForEach(Array(draft.customGroups.enumerated()), id: \.element.id) { idx, group in
                            HStack(spacing: 10) {
                                // Click dot to cycle color smoothly
                                Button {
                                    let colors = TodoColorTag.selectableColors
                                    if let cur = colors.firstIndex(of: group.dotColor) {
                                        draft.customGroups[idx].dotColor = colors[(cur + 1) % colors.count]
                                    } else {
                                        draft.customGroups[idx].dotColor = .red
                                    }
                                } label: {
                                    Circle()
                                        .fill(group.dotColor.dotColor)
                                        .frame(width: 10, height: 10)
                                        .padding(4)
                                        .background(Color.black.opacity(0.04))
                                        .clipShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .help("点击切换圆点颜色")

                                TextField("分组名", text: Binding(
                                    get: { draft.customGroups[idx].name },
                                    set: { draft.customGroups[idx].name = $0 }
                                ))
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(SettingsPalette.ink)

                                Spacer()

                                if draft.customGroups.count > 1 {
                                    HStack(spacing: 2) {
                                        Button {
                                            guard idx > 0 else { return }
                                            withAnimation(.easeOut(duration: 0.18)) {
                                                draft.customGroups.swapAt(idx, idx - 1)
                                            }
                                        } label: {
                                            Image(systemName: "arrow.up")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundColor(idx == 0 ? SettingsPalette.inkMuted.opacity(0.32) : SettingsPalette.inkMuted)
                                                .frame(width: 20, height: 22)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(idx == 0)
                                        .help("提高分组优先级")

                                        Button {
                                            guard idx < draft.customGroups.count - 1 else { return }
                                            withAnimation(.easeOut(duration: 0.18)) {
                                                draft.customGroups.swapAt(idx, idx + 1)
                                            }
                                        } label: {
                                            Image(systemName: "arrow.down")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundColor(idx == draft.customGroups.count - 1 ? SettingsPalette.inkMuted.opacity(0.32) : SettingsPalette.inkMuted)
                                                .frame(width: 20, height: 22)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(idx == draft.customGroups.count - 1)
                                        .help("降低分组优先级")
                                    }
                                }

                                Button {
                                    draft.customGroups.removeAll { $0.id == group.id }
                                } label: {
                                    Text("移除")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(SettingsPalette.inkMuted)
                                }
                                .buttonStyle(.plain)
                                .help("删除分组（不会删除里面的待办）")
                            }
                            .padding(.horizontal, 13)
                            .frame(height: 40)

                            if idx < draft.customGroups.count - 1 {
                                hairlineDivider
                            }
                        }
                    }

                    hairlineDivider

                    // Inline add new group row
                    HStack(spacing: 9) {
                        Button {
                            let colors = TodoColorTag.selectableColors
                            if let cur = colors.firstIndex(of: newGroupColor) {
                                newGroupColor = colors[(cur + 1) % colors.count]
                            } else {
                                newGroupColor = .red
                            }
                        } label: {
                            Circle()
                                .fill(newGroupColor.dotColor)
                                .frame(width: 10, height: 10)
                                .padding(4)
                                .background(Color.black.opacity(0.05))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("点击切换新分组圆点颜色")

                        TextField("输入新分组名称（如 优先 / 工作 / 生活）...", text: $newGroupName)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundColor(SettingsPalette.ink)
                            .onSubmit {
                                appendDraftGroup()
                            }

                        Button {
                            appendDraftGroup()
                        } label: {
                            Text("添加")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? SettingsPalette.inkMuted : SettingsPalette.ink)
                        }
                        .buttonStyle(.plain)
                        .disabled(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.horizontal, 13)
                    .frame(height: 40)
                    .background(Color.black.opacity(0.02))
                }
            }

            Text("提示：如果不需要分组，保持列表为空即可；建好分组后，可以直接在小票上拖动任意待办跨组归类，删除分组也不会丢失待办。")
                .font(.system(size: 11))
                .foregroundColor(SettingsPalette.inkMuted)
                .lineSpacing(3)
                .padding(.horizontal, 2)
        }
    }

    private func appendDraftGroup() {
        let trimmed = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        draft.customGroups.append(TodoGroup(name: trimmed, dotColor: newGroupColor, isCollapsed: false))
        newGroupName = ""
        let colors = TodoColorTag.selectableColors
        newGroupColor = colors[draft.customGroups.count % colors.count]
    }

    // MARK: - Reusable Image-1 Building Blocks

    @ViewBuilder
    private func fieldSection<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(SettingsPalette.inkMuted)
                .padding(.leading, 2)

            content()
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(SettingsPalette.fieldBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(SettingsPalette.hairline, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(SettingsPalette.innerDivider)
            .frame(height: 1)
    }

    private func minimalToggleRow(title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundColor(SettingsPalette.ink)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundColor(SettingsPalette.inkMuted)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            MinimalBlackSwitch(isOn: isOn)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, subtitle == nil ? 10 : 9)
    }

    private func recessedActionBar(
        subtitle: String,
        subtitleColor: Color,
        actionTitle: String,
        isLoading: Bool,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundColor(subtitleColor)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: action) {
                HStack(spacing: 5) {
                    if isLoading {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.75)
                    }
                    Text(actionTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(disabled ? SettingsPalette.inkMuted : SettingsPalette.ink)
                }
            }
            .buttonStyle(.plain)
            .disabled(disabled)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(SettingsPalette.recessedBg)
        )
    }

    // MARK: - Connection Tests

    private func runASRConnectionTest() {
        isTestingASR = true
        asrTestResult = nil
        Task {
            do {
                let msg = try await DoubaoASRClient.testConnection(settings: draft)
                await MainActor.run {
                    isTestingASR = false
                    asrTestSucceeded = true
                    asrTestResult = msg
                }
            } catch {
                await MainActor.run {
                    isTestingASR = false
                    asrTestSucceeded = false
                    asrTestResult = error.localizedDescription
                }
            }
        }
    }

    private func runLLMConnectionTest() {
        isTestingLLM = true
        llmTestResult = nil
        Task {
            do {
                let msg = try await LLMPlannerService.shared.testConnection(settings: draft)
                await MainActor.run {
                    isTestingLLM = false
                    llmTestSucceeded = true
                    llmTestResult = msg
                }
            } catch {
                await MainActor.run {
                    isTestingLLM = false
                    llmTestSucceeded = false
                    llmTestResult = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - Custom Matte-Black Minimalist Toggle Switch (Matches Image 1 Aesthetic)

private struct MinimalBlackSwitch: View {
    @Binding var isOn: Bool

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.78)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? SettingsPalette.buttonBlack : Color.black.opacity(0.16))
                    .frame(width: 34, height: 19)

                Circle()
                    .fill(Color.white)
                    .frame(width: 15, height: 15)
                    .shadow(color: Color.black.opacity(0.16), radius: 1.5, x: 0, y: 1)
                    .padding(2)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Interactive Global Shortcut Recorder (Click to Record Any Key Combo + Presets)

private struct ShortcutRecorderControl: View {
    @Binding var hotkey: GlobalHotkeyConfig

    @State private var isRecording = false
    @State private var keyDownMonitor: Any?
    @State private var flagsMonitor: Any?
    @State private var pendingModifierKeyCode: UInt32?
    @State private var pendingModifierInvalidated = false

    var body: some View {
        HStack(spacing: 5) {
            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            } label: {
                Text(isRecording ? "按下按键..." : hotkey.displaySymbols)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(isRecording ? .white : SettingsPalette.ink)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 96)
                    .frame(height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isRecording ? SettingsPalette.buttonBlack : SettingsPalette.recessedBg)
                    )
            }
            .buttonStyle(.plain)
            .help(isRecording ? "按下单键（如 F5、右 ⌥、Fn）或组合键，按 Esc 取消" : "点击后按下自定义单键或组合键")

            Menu {
                ForEach(GlobalHotkeyConfig.presets, id: \.label) { preset in
                    Button {
                        stopRecording()
                        hotkey = preset.config
                    } label: {
                        HStack {
                            Text(preset.label)
                            if hotkey == preset.config {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(SettingsPalette.inkMuted)
                    .frame(width: 24, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(SettingsPalette.recessedBg)
                    )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 24)
            .help("选择常用快捷键预设")

            if hotkey != .defaultOptionSpace && !isRecording {
                Button {
                    hotkey = .defaultOptionSpace
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(SettingsPalette.inkMuted)
                        .frame(width: 22, height: 26)
                }
                .buttonStyle(.plain)
                .help("恢复默认 ⌥ Space")
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        pendingModifierKeyCode = nil
        pendingModifierInvalidated = false
        GlobalHotkeyManager.shared.pauseTemporarily()

        let relevantMask: NSEvent.ModifierFlags = [.command, .option, .control, .shift, .function]

        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            pendingModifierInvalidated = true
            if event.keyCode == UInt16(kVK_Escape) {
                Task { @MainActor in
                    stopRecording()
                }
                return nil
            }
            if let captured = GlobalHotkeyConfig.from(keyDownEvent: event) {
                Task { @MainActor in
                    hotkey = captured
                    stopRecording()
                }
            }
            return nil
        }

        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            let code = UInt32(event.keyCode)
            guard let flag = GlobalHotkeyConfig.modifierFlag(for: code) else { return event }
            let active = event.modifierFlags.intersection(relevantMask)

            if active.contains(flag) {
                if active == flag {
                    pendingModifierKeyCode = code
                    pendingModifierInvalidated = false
                } else {
                    pendingModifierInvalidated = true
                }
            } else {
                if pendingModifierKeyCode == code && !pendingModifierInvalidated {
                    let captured = GlobalHotkeyConfig(kind: .singleModifier, keyCode: code, modifiers: 0)
                    Task { @MainActor in
                        hotkey = captured
                        stopRecording()
                    }
                }
                pendingModifierKeyCode = nil
                pendingModifierInvalidated = false
            }
            return event
        }
    }

    private func stopRecording() {
        if let monitor = keyDownMonitor {
            NSEvent.removeMonitor(monitor)
            keyDownMonitor = nil
        }
        if let monitor = flagsMonitor {
            NSEvent.removeMonitor(monitor)
            flagsMonitor = nil
        }
        pendingModifierKeyCode = nil
        pendingModifierInvalidated = false
        if isRecording {
            isRecording = false
            GlobalHotkeyManager.shared.resumeIfNeeded()
        }
    }
}
