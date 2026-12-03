import AppKit
import Carbon
import Foundation
import SwiftUI

enum TodoSource: String, Codable {
    case voice
    case manual
    case rollover
}

enum TodoColorTag: String, Codable, CaseIterable, Identifiable {
    case none
    case red
    case amber
    case blue
    case green
    case purple

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "无色"
        case .red: return "珊瑚红"
        case .amber: return "奶油黄"
        case .blue: return "雾霾蓝"
        case .green: return "薄荷绿"
        case .purple: return "淡芋紫"
        }
    }

    /// Soft highlighter whole-row background fill on off-white thermal paper
    var fillColor: Color {
        switch self {
        case .none: return .clear
        case .red: return Color(red: 0.992, green: 0.902, blue: 0.894)
        case .amber: return Color(red: 0.996, green: 0.953, blue: 0.800)
        case .blue: return Color(red: 0.894, green: 0.937, blue: 0.984)
        case .green: return Color(red: 0.890, green: 0.957, blue: 0.918)
        case .purple: return Color(red: 0.937, green: 0.910, blue: 0.984)
        }
    }

    /// Crisp saturated swatch / group-header dot color
    var dotColor: Color {
        switch self {
        case .none: return Color(red: 0.74, green: 0.74, blue: 0.76)
        case .red: return Color(red: 0.85, green: 0.22, blue: 0.16)
        case .amber: return Color(red: 0.85, green: 0.61, blue: 0.03)
        case .blue: return Color(red: 0.23, green: 0.51, blue: 0.96)
        case .green: return Color(red: 0.13, green: 0.72, blue: 0.39)
        case .purple: return Color(red: 0.54, green: 0.36, blue: 0.96)
        }
    }

    static var selectableColors: [TodoColorTag] {
        [.red, .amber, .blue, .green, .purple]
    }
}

struct TodoSubtask: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var isDone: Bool = false

    init(id: UUID = UUID(), title: String, isDone: Bool = false) {
        self.id = id
        self.title = title
        self.isDone = isDone
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        isDone = try c.decodeIfPresent(Bool.self, forKey: .isDone) ?? false
    }
}

struct TodoGroup: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var dotColor: TodoColorTag = .red
    var isCollapsed: Bool = false

    init(id: UUID = UUID(), name: String, dotColor: TodoColorTag = .red, isCollapsed: Bool = false) {
        self.id = id
        self.name = name
        self.dotColor = dotColor
        self.isCollapsed = isCollapsed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        dotColor = try c.decodeIfPresent(TodoColorTag.self, forKey: .dotColor) ?? .red
        isCollapsed = try c.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
    }
}

struct TodoItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var timeHint: String?
    /// Minutes since midnight (0...1439) for exact timed tasks, e.g. 12:00 -> 720.
    var scheduledMinutes: Int?
    var reminderDismissed: Bool = false
    /// How many days this item has been carried over from previous receipts (0 = created today, 1 = +1D, etc.)
    var carryOverDays: Int = 0
    var isDone: Bool = false
    var createdAt: Date = Date()
    var doneAt: Date?
    var source: TodoSource = .manual
    /// Whole-row pastel highlighter color block
    var colorTag: TodoColorTag = .none
    /// Optional custom group assignment (nil = 未分组)
    var groupID: UUID? = nil
    /// Optional nested sub-todos under this parent todo
    var subtasks: [TodoSubtask] = []
    var isSubtasksCollapsed: Bool = false

    var displayTimeLabel: String? {
        if let mins = scheduledMinutes {
            return Self.formatMinutes(mins)
        }
        if let hint = timeHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
            return hint
        }
        return nil
    }

    var completedSubtaskCount: Int {
        subtasks.filter(\.isDone).count
    }

    static func formatMinutes(_ minutes: Int) -> String {
        let clamped = max(0, min(1439, minutes))
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    init(
        id: UUID = UUID(),
        title: String,
        timeHint: String? = nil,
        scheduledMinutes: Int? = nil,
        reminderDismissed: Bool = false,
        carryOverDays: Int = 0,
        isDone: Bool = false,
        createdAt: Date = Date(),
        doneAt: Date? = nil,
        source: TodoSource = .manual,
        colorTag: TodoColorTag = .none,
        groupID: UUID? = nil,
        subtasks: [TodoSubtask] = [],
        isSubtasksCollapsed: Bool = false
    ) {
        self.id = id
        self.title = title
        self.timeHint = timeHint
        self.scheduledMinutes = scheduledMinutes
        self.reminderDismissed = reminderDismissed
        self.carryOverDays = carryOverDays
        self.isDone = isDone
        self.createdAt = createdAt
        self.doneAt = doneAt
        self.source = source
        self.colorTag = colorTag
        self.groupID = groupID
        self.subtasks = subtasks
        self.isSubtasksCollapsed = isSubtasksCollapsed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decode(String.self, forKey: .title)
        timeHint = try c.decodeIfPresent(String.self, forKey: .timeHint)
        scheduledMinutes = try c.decodeIfPresent(Int.self, forKey: .scheduledMinutes)
        reminderDismissed = try c.decodeIfPresent(Bool.self, forKey: .reminderDismissed) ?? false
        carryOverDays = try c.decodeIfPresent(Int.self, forKey: .carryOverDays) ?? 0
        isDone = try c.decodeIfPresent(Bool.self, forKey: .isDone) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        doneAt = try c.decodeIfPresent(Date.self, forKey: .doneAt)
        source = try c.decodeIfPresent(TodoSource.self, forKey: .source) ?? .manual
        colorTag = try c.decodeIfPresent(TodoColorTag.self, forKey: .colorTag) ?? .none
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
        subtasks = try c.decodeIfPresent([TodoSubtask].self, forKey: .subtasks) ?? []
        isSubtasksCollapsed = try c.decodeIfPresent(Bool.self, forKey: .isSubtasksCollapsed) ?? false
    }
}

struct DailyReceipt: Codable, Equatable {
    var dateString: String
    var receiptNo: String
    var items: [TodoItem]
    /// Optional creator-selected override for this specific day's completion stamp (`nil` = daily blind-box).
    var customStampID: String? = nil

    var totalCount: Int { items.count }
    var doneCount: Int { items.filter(\.isDone).count }
    var isAllDone: Bool { !items.isEmpty && doneCount == totalCount }

    init(
        dateString: String,
        receiptNo: String,
        items: [TodoItem],
        customStampID: String? = nil
    ) {
        self.dateString = dateString
        self.receiptNo = receiptNo
        self.items = items
        self.customStampID = customStampID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dateString = try c.decode(String.self, forKey: .dateString)
        receiptNo = try c.decode(String.self, forKey: .receiptNo)
        items = try c.decode([TodoItem].self, forKey: .items)
        customStampID = try c.decodeIfPresent(String.self, forKey: .customStampID)
    }

    static func empty(for date: Date = Date()) -> DailyReceipt {
        let dateStr = Self.dateKey(for: date)
        let compact = dateStr.replacingOccurrences(of: "-", with: "")
        return DailyReceipt(
            dateString: dateStr,
            receiptNo: "NO.\(compact)",
            items: []
        )
    }

    static func dateKey(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func displayDate(for dateString: String) -> String {
        let inFmt = DateFormatter()
        inFmt.locale = Locale(identifier: "en_US_POSIX")
        inFmt.dateFormat = "yyyy-MM-dd"
        guard let date = inFmt.date(from: dateString) else { return dateString }

        let outFmt = DateFormatter()
        outFmt.locale = Locale(identifier: "zh_CN")
        outFmt.dateFormat = "yyyy.MM.dd EEE"
        return outFmt.string(from: date)
    }
}

enum SpeechEngineType: String, Codable, CaseIterable, Identifiable {
    case macOS
    case doubao

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .macOS: return "macOS 系统语音"
        case .doubao: return "豆包语音"
        }
    }
}

enum LLMProviderPreset: String, Codable, CaseIterable, Identifiable {
    case deepseek
    case volcengine
    case qwen
    case gemini
    case openai
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .volcengine: return "火山方舟"
        case .qwen: return "通义千问"
        case .gemini: return "Gemini"
        case .openai: return "OpenAI"
        case .custom: return "自定义"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .deepseek:
            return "https://api.deepseek.com/v1/chat/completions"
        case .volcengine:
            return "https://ark.cn-beijing.volces.com/api/v3/chat/completions"
        case .qwen:
            return "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions"
        case .gemini:
            return "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
        case .openai:
            return "https://api.openai.com/v1/chat/completions"
        case .custom:
            return "https://api.openai.com/v1/chat/completions"
        }
    }

    var defaultModel: String {
        switch self {
        case .deepseek: return "deepseek-chat"
        case .volcengine: return "doubao-seed-2-1-lite-260915"
        case .qwen: return "qwen-plus"
        case .gemini: return "gemini-2.5-flash"
        case .openai: return "gpt-4o-mini"
        case .custom: return "gpt-4o-mini"
        }
    }
}

struct GlobalHotkeyConfig: Codable, Equatable {
    enum TriggerKind: String, Codable, Equatable {
        case keyCombo       // Combination (e.g. ⌥ Space) OR single regular key (e.g. F5, `)
        case singleModifier // Single tap-and-release of a modifier key (e.g. 右 ⌥, Fn 🌐)
    }

    var kind: TriggerKind
    var keyCode: UInt32
    var modifiers: UInt32

    init(kind: TriggerKind = .keyCombo, keyCode: UInt32, modifiers: UInt32) {
        self.kind = kind
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(TriggerKind.self, forKey: .kind) ?? .keyCombo
        keyCode = try c.decode(UInt32.self, forKey: .keyCode)
        modifiers = try c.decode(UInt32.self, forKey: .modifiers)
    }

    static let defaultOptionSpace = GlobalHotkeyConfig(
        kind: .keyCombo,
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(optionKey)
    )

    static let presets: [(label: String, config: GlobalHotkeyConfig)] = [
        ("⌥ Space（默认组合键）", .defaultOptionSpace),
        ("⌃ Space（组合键）", GlobalHotkeyConfig(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey))),
        ("⌥ V（组合键）", GlobalHotkeyConfig(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(optionKey))),
        ("⌘ ⇧ Space（组合键）", GlobalHotkeyConfig(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey | shiftKey))),
        ("F5（单键 · 无需权限）", GlobalHotkeyConfig(keyCode: UInt32(kVK_F5), modifiers: 0)),
        ("右 ⌥（单键轻按）", GlobalHotkeyConfig(kind: .singleModifier, keyCode: UInt32(kVK_RightOption), modifiers: 0)),
        ("Fn 🌐（单键轻按）", GlobalHotkeyConfig(kind: .singleModifier, keyCode: UInt32(kVK_Function), modifiers: 0))
    ]

    var isSingleModifier: Bool {
        kind == .singleModifier
    }

    /// True if user bound a bare typing key (letter, digit, space, punctuation) with no modifier.
    var isPlainTypingSingleKey: Bool {
        guard kind == .keyCombo && modifiers == 0 else { return false }
        return !Self.functionKeyCodes.contains(keyCode)
    }

    var displaySymbols: String {
        if kind == .singleModifier {
            return Self.modifierKeyName(for: keyCode)
        }
        var parts: [String] = []
        if (modifiers & UInt32(controlKey)) != 0 { parts.append("⌃") }
        if (modifiers & UInt32(optionKey)) != 0 { parts.append("⌥") }
        if (modifiers & UInt32(shiftKey)) != 0 { parts.append("⇧") }
        if (modifiers & UInt32(cmdKey)) != 0 { parts.append("⌘") }
        parts.append(Self.keyName(for: keyCode))
        return parts.joined(separator: " ")
    }

    /// Captures either a key combination OR a single non-modifier key (e.g. F5, `, etc.).
    static func from(keyDownEvent event: NSEvent) -> GlobalHotkeyConfig? {
        let code = UInt32(event.keyCode)
        if code == UInt32(kVK_Escape) || isModifierOnlyKeyCode(code) {
            return nil
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbonMods: UInt32 = 0
        if flags.contains(.command) { carbonMods |= UInt32(cmdKey) }
        if flags.contains(.option) { carbonMods |= UInt32(optionKey) }
        if flags.contains(.control) { carbonMods |= UInt32(controlKey) }
        if flags.contains(.shift) { carbonMods |= UInt32(shiftKey) }

        return GlobalHotkeyConfig(kind: .keyCombo, keyCode: code, modifiers: carbonMods)
    }

    static func modifierFlag(for modifierKeyCode: UInt32) -> NSEvent.ModifierFlags? {
        switch Int(modifierKeyCode) {
        case kVK_Option, kVK_RightOption: return .option
        case kVK_Command, kVK_RightCommand: return .command
        case kVK_Control, kVK_RightControl: return .control
        case kVK_Shift, kVK_RightShift: return .shift
        case kVK_Function: return .function
        default: return nil
        }
    }

    static func modifierKeyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_RightOption: return "右 ⌥"
        case kVK_Option: return "左 ⌥"
        case kVK_RightCommand: return "右 ⌘"
        case kVK_Command: return "左 ⌘"
        case kVK_RightControl: return "右 ⌃"
        case kVK_Control: return "左 ⌃"
        case kVK_RightShift: return "右 ⇧"
        case kVK_Shift: return "左 ⇧"
        case kVK_Function: return "Fn 🌐"
        default: return "Modifier"
        }
    }

    private static let functionKeyCodes: Set<UInt32> = [
        UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4),
        UInt32(kVK_F5), UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8),
        UInt32(kVK_F9), UInt32(kVK_F10), UInt32(kVK_F11), UInt32(kVK_F12),
        UInt32(kVK_F13), UInt32(kVK_F14), UInt32(kVK_F15), UInt32(kVK_F16),
        UInt32(kVK_F17), UInt32(kVK_F18), UInt32(kVK_F19), UInt32(kVK_F20)
    ]

    static func isModifierOnlyKeyCode(_ code: UInt32) -> Bool {
        switch Int(code) {
        case kVK_Command, kVK_RightCommand, kVK_Shift, kVK_RightShift,
             kVK_Option, kVK_RightOption, kVK_Control, kVK_RightControl,
             kVK_CapsLock, kVK_Function:
            return true
        default:
            return false
        }
    }

    static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        default: return "Key(\(keyCode))"
        }
    }
}

enum RowHoverAction: String, Codable, CaseIterable, Identifiable {
    case focus = "focus"
    case color = "color"
    case subtask = "subtask"

    var id: String { rawValue }

    var menuTitle: String {
        switch self {
        case .focus: return "专注倒计时"
        case .color: return "整块标色"
        case .subtask: return "添加小待办"
        }
    }

    var systemImage: String {
        switch self {
        case .focus: return "timer"
        case .color: return "paintpalette"
        case .subtask: return "text.badge.plus"
        }
    }

    static let defaultPinned: [RowHoverAction] = [.focus, .color]
}

struct AppSettings: Codable, Equatable {
    static let defaultDoubaoWSURL = "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async"
    static let defaultDoubaoResourceID = "volc.seedasr.sauc.duration"

    // Speech recognition (ASR)
    var speechEngine: SpeechEngineType = .macOS
    var doubaoAPIKey: String = ""
    var doubaoWebSocketURL: String = AppSettings.defaultDoubaoWSURL
    var doubaoResourceID: String = AppSettings.defaultDoubaoResourceID
    var customHotwords: String = ""

    // LLM todo structuring
    var provider: LLMProviderPreset = .deepseek
    var apiKey: String = ""
    var baseURL: String = LLMProviderPreset.deepseek.defaultBaseURL
    var modelName: String = LLMProviderPreset.deepseek.defaultModel

    // Widget preferences
    var alwaysOnTop: Bool = true
    var soundEnabled: Bool = true
    var globalHotkeyEnabled: Bool = true
    var globalHotkey: GlobalHotkeyConfig = .defaultOptionSpace
    var preferOnDeviceSpeech: Bool = false
    var hoverAutoExpand: Bool = false
    /// When true (H1), clicking inside the hover-expanded receipt pins it open until collapsed or switched away;
    /// when false (H3), it always auto-collapses smoothly after the pointer leaves the safety cushion.
    var hoverPinOnClick: Bool = true

    // Push / Accountability preferences (UNPAID stamp, progress bar, overdue nudge, closing-time lamp)
    var pushUrgeEnabled: Bool = true
    var closingCountdownEnabled: Bool = true
    var closingMinutesOfDay: Int = 21 * 60 // Default 21:00

    // Custom collapsible groups (Image-2 style: empty by default for a clean flat receipt)
    var customGroups: [TodoGroup] = []
    var isUngroupedCollapsed: Bool = false

    /// Hidden creator-only stamp box unlock (always false by default for external users; toggled via 5-tap secret gesture)
    var makerStudioUnlocked: Bool = false

    /// User-selected quick actions shown directly beside the ··· button when hovering a todo row (toggled right inside ··· menu!)
    var pinnedRowActions: [RowHoverAction] = RowHoverAction.defaultPinned

    var hasAPIKey: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasDoubaoAPIKey: Bool {
        !doubaoAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Splits user's custom proper nouns / hotwords (comma, Chinese comma, dunhao, whitespace, newline).
    var parsedHotwords: [String] {
        let seps = CharacterSet(charactersIn: ",，、;；\n\t ")
        var seen = Set<String>()
        var result: [String] = []
        for raw in customHotwords.components(separatedBy: seps) {
            let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty, !seen.contains(word) else { continue }
            seen.insert(word)
            result.append(word)
        }
        return Array(result.prefix(100))
    }

    init(
        speechEngine: SpeechEngineType = .macOS,
        doubaoAPIKey: String = "",
        doubaoWebSocketURL: String = AppSettings.defaultDoubaoWSURL,
        doubaoResourceID: String = AppSettings.defaultDoubaoResourceID,
        customHotwords: String = "",
        provider: LLMProviderPreset = .deepseek,
        apiKey: String = "",
        baseURL: String = LLMProviderPreset.deepseek.defaultBaseURL,
        modelName: String = LLMProviderPreset.deepseek.defaultModel,
        alwaysOnTop: Bool = true,
        soundEnabled: Bool = true,
        globalHotkeyEnabled: Bool = true,
        globalHotkey: GlobalHotkeyConfig = .defaultOptionSpace,
        preferOnDeviceSpeech: Bool = false,
        hoverAutoExpand: Bool = false,
        hoverPinOnClick: Bool = true,
        pushUrgeEnabled: Bool = true,
        closingCountdownEnabled: Bool = true,
        closingMinutesOfDay: Int = 21 * 60,
        customGroups: [TodoGroup] = [],
        isUngroupedCollapsed: Bool = false,
        makerStudioUnlocked: Bool = false,
        pinnedRowActions: [RowHoverAction] = RowHoverAction.defaultPinned
    ) {
        self.speechEngine = speechEngine
        self.doubaoAPIKey = doubaoAPIKey
        self.doubaoWebSocketURL = doubaoWebSocketURL
        self.doubaoResourceID = doubaoResourceID
        self.customHotwords = customHotwords
        self.provider = provider
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.modelName = modelName
        self.alwaysOnTop = alwaysOnTop
        self.soundEnabled = soundEnabled
        self.globalHotkeyEnabled = globalHotkeyEnabled
        self.globalHotkey = globalHotkey
        self.preferOnDeviceSpeech = preferOnDeviceSpeech
        self.hoverAutoExpand = hoverAutoExpand
        self.hoverPinOnClick = hoverPinOnClick
        self.pushUrgeEnabled = pushUrgeEnabled
        self.closingCountdownEnabled = closingCountdownEnabled
        self.closingMinutesOfDay = closingMinutesOfDay
        self.customGroups = customGroups
        self.isUngroupedCollapsed = isUngroupedCollapsed
        self.makerStudioUnlocked = makerStudioUnlocked
        self.pinnedRowActions = pinnedRowActions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        speechEngine = try c.decodeIfPresent(SpeechEngineType.self, forKey: .speechEngine) ?? .macOS
        doubaoAPIKey = try c.decodeIfPresent(String.self, forKey: .doubaoAPIKey) ?? ""
        doubaoWebSocketURL = try c.decodeIfPresent(String.self, forKey: .doubaoWebSocketURL) ?? Self.defaultDoubaoWSURL
        doubaoResourceID = try c.decodeIfPresent(String.self, forKey: .doubaoResourceID) ?? Self.defaultDoubaoResourceID
        customHotwords = try c.decodeIfPresent(String.self, forKey: .customHotwords) ?? ""
        provider = try c.decodeIfPresent(LLMProviderPreset.self, forKey: .provider) ?? .deepseek
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? provider.defaultBaseURL
        modelName = try c.decodeIfPresent(String.self, forKey: .modelName) ?? provider.defaultModel
        alwaysOnTop = try c.decodeIfPresent(Bool.self, forKey: .alwaysOnTop) ?? true
        soundEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? true
        globalHotkeyEnabled = try c.decodeIfPresent(Bool.self, forKey: .globalHotkeyEnabled) ?? true
        globalHotkey = try c.decodeIfPresent(GlobalHotkeyConfig.self, forKey: .globalHotkey) ?? .defaultOptionSpace
        preferOnDeviceSpeech = try c.decodeIfPresent(Bool.self, forKey: .preferOnDeviceSpeech) ?? false
        hoverAutoExpand = try c.decodeIfPresent(Bool.self, forKey: .hoverAutoExpand) ?? false
        hoverPinOnClick = try c.decodeIfPresent(Bool.self, forKey: .hoverPinOnClick) ?? true
        pushUrgeEnabled = try c.decodeIfPresent(Bool.self, forKey: .pushUrgeEnabled) ?? true
        closingCountdownEnabled = try c.decodeIfPresent(Bool.self, forKey: .closingCountdownEnabled) ?? true
        closingMinutesOfDay = try c.decodeIfPresent(Int.self, forKey: .closingMinutesOfDay) ?? (21 * 60)
        customGroups = try c.decodeIfPresent([TodoGroup].self, forKey: .customGroups) ?? []
        isUngroupedCollapsed = try c.decodeIfPresent(Bool.self, forKey: .isUngroupedCollapsed) ?? false
        makerStudioUnlocked = try c.decodeIfPresent(Bool.self, forKey: .makerStudioUnlocked) ?? false
        if let rawActions = try c.decodeIfPresent([String].self, forKey: .pinnedRowActions) {
            pinnedRowActions = rawActions.compactMap(RowHoverAction.init(rawValue:))
        } else {
            pinnedRowActions = RowHoverAction.defaultPinned
        }
    }
}
