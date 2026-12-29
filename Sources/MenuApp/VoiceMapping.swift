import Foundation
import RemoteCore

/// Keep the three storage slots for compatibility with the upstream shortcut
/// recorder. In VoiceKey they identify modifier choices, never press counts.
extension TapAction {
    var pressLabel: String {
        switch self {
        case .dictate: "单击"
        case .send: "⌘ + 单击"
        case .undo: "⇧ + 单击"
        }
    }

    var spokenPress: String {
        switch self {
        case .dictate: "单击"
        case .send: "Command 加单击"
        case .undo: "Shift 加单击"
        }
    }
}

/// Resolve the actual foreground process. A CLI running in Rex belongs to Rex,
/// even if its prompt contains the name of another app.
enum VoiceScope: String, Codable, CaseIterable {
    case general = "通用", codex = "Codex", rex = "Rex", wechat = "微信"

    init(bundleID: String?) {
        switch bundleID {
        case "com.openai.codex": self = .codex
        case "com.superlogical.rex": self = .rex
        case "com.tencent.xinWeChat", "com.tencent.xinWeChatDual": self = .wechat
        default: self = .general
        }
    }
}

enum VoiceAction: String, Codable, CaseIterable {
    case voice = "语音开关", undo = "撤销", cancel = "取消 / 停止", cycle = "切换输入法"
    case redo = "重做", newLine = "Shift + 回车", submit = "回车发送", interrupt = "中断进程"
    case custom = "自定快捷键", disabled = "不执行"

    var key: Shortcut? {
        switch self {
        case .voice, .cycle, .custom, .disabled: nil
        case .undo: Shortcut(6, .maskCommand)
        case .cancel: Shortcut(53)
        case .redo: Shortcut(6, [.maskCommand, .maskShift])
        case .newLine: Shortcut(36, .maskShift)
        case .submit: Shortcut(36)
        case .interrupt: Shortcut(8, .maskControl)
        }
    }

    func allowed(in scope: VoiceScope) -> Bool {
        switch self {
        case .submit, .newLine: scope == .codex || scope == .wechat
        case .interrupt: scope == .rex
        default: true
        }
    }
}

struct VoiceBinding: Codable, Equatable {
    var action: VoiceAction
    var custom: Shortcut?

    func key(for speech: Shortcut) -> Shortcut? {
        switch action {
        case .voice: speech
        case .custom: custom
        default: action.key
        }
    }

    func valid(in scope: VoiceScope) -> Bool {
        guard action.allowed(in: scope) else { return false }
        if action == .custom {
            guard let custom else { return false }
            return VoiceBridge.permitted(custom)
        }
        return custom == nil
    }
}

/// Preserve a sparse set of overrides. Changing a global mapping updates
/// every app that has not opted out of that particular gesture.
struct VoiceMap: Codable {
    private var overrides: [VoiceScope: [TapAction: VoiceBinding]] = [:]

    /// Never silently move a former double/triple-click submission or
    /// interrupt onto a modifier. Only the unchanged physical press migrates.
    var migratingPlainPress: VoiceMap {
        var result = VoiceMap()
        for scope in VoiceScope.allCases {
            if let old = override(.dictate, in: scope) {
                result.set(old, for: .dictate, in: scope)
            }
        }
        return result
    }

    /// One immutable map covers all foreground apps in single-press mode.
    /// Keep it separate from the editable map so toggling back restores even
    /// app-specific shortcuts without reconstructing the user's preferences.
    static let singleSpeech: VoiceMap = {
        var map = VoiceMap()
        map.set(.init(action: .disabled), for: .send, in: .general)
        map.set(.init(action: .disabled), for: .undo, in: .general)
        return map
    }()

    func override(_ gesture: TapAction, in scope: VoiceScope) -> VoiceBinding? {
        guard let value = overrides[scope]?[gesture], value.valid(in: scope) else { return nil }
        return value
    }

    func binding(_ gesture: TapAction, in scope: VoiceScope) -> VoiceBinding {
        if let selected = override(gesture, in: scope) ?? override(gesture, in: .general) { return selected }
        switch gesture {
        case .dictate: return VoiceBinding(action: .voice)
        case .send: return VoiceBinding(action: .undo)
        case .undo: return VoiceBinding(action: .cancel)
        }
    }

    func voiceOnly(in scope: VoiceScope) -> Bool {
        binding(.dictate, in: scope).action == .voice
            && binding(.send, in: scope).action == .disabled
            && binding(.undo, in: scope).action == .disabled
    }

    mutating func set(_ binding: VoiceBinding?, for gesture: TapAction, in scope: VoiceScope) {
        guard binding?.valid(in: scope) != false else { return }
        overrides[scope, default: [:]][gesture] = binding
    }
}
