import AppKit
import Carbon.HIToolbox
import Observation
import RemoteCore

/// Each profile stores an independent, momentary shortcut. The IME owns the
/// recording state, including any cancellation by the mouse, Escape or timeout.
enum VoiceProfile: String, CaseIterable {
    case doubao, weType, custom

    var name: String {
        switch self {
        case .doubao: "豆包输入法"
        case .weType: "微信输入法"
        case .custom: "自定义"
        }
    }

    var preset: Shortcut {
        switch self {
        case .doubao: Shortcut(61)  // Right Option, as configured in hands-free mode.
        case .weType: Shortcut(49, .maskSecondaryFn)  // Fn + Space.
        case .custom: Shortcut.standard(.dictate)
        }
    }

    var bundleID: String? {
        switch self {
        case .doubao: "com.bytedance.inputmethod.doubaoime"
        case .weType: "com.tencent.inputmethod.wetype"
        case .custom: nil
        }
    }

    var installation: URL? {
        guard let bundleID else { return nil }
        let filename = self == .doubao ? "DoubaoIme.app" : "WeType.app"
        for base in [FileManager.default.homeDirectoryForCurrentUser.path, ""] {
            let url = URL(fileURLWithPath: base + "/Library/Input Methods/" + filename)
            if Bundle(url: url)?.bundleIdentifier == bundleID { return url }
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    var installedVersion: String? {
        guard let url = installation?.appendingPathComponent("Contents/Info.plist"),
            let data = try? Data(contentsOf: url),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return info["CFBundleShortVersionString"] as? String
    }

    /// A plain space landing in a terminal is undesirable. Only allow the
    /// WeType mapping in a WeType input context, including its Pinyin mode.
    func issue(version: String?, sourceID: String?) -> String? {
        guard self != .custom else { return nil }
        guard let version else { return "请先安装" + name }
        if self == .weType {
            guard let major = Int(version.prefix(while: \.isNumber)), major >= 2 else {
                return "微信输入法 " + version + " 需要升级到 2.0 或更高版本"
            }
            guard let bundleID, let sourceID,
                sourceID == bundleID || sourceID.hasPrefix(bundleID + ".")
            else { return "请在输入框中先切到微信输入法" }
        }
        return nil
    }

    var instructions: String {
        switch self {
        case .doubao: "与豆包的免按模式保持一致。开启「全局唤起语音」后，可跨输入法使用。"
        case .weType: "在微信输入法中开启语音免提，切到微信输入法再按键。如已自定义快捷键，请在这里同步修改。"
        case .custom: "将这里的按键设为语音应用的全局快捷键，选择按一次开始、再按一次结束。"
        }
    }

    func microphoneInstructions(_ device: String?) -> String {
        guard let device else { return "请用 USB 数据线连接接收器，确认发射器绿灯常亮。" }
        switch self {
        case .doubao: return "在豆包输入法设置的「语音输入 → 麦克风选择」中选取 " + device + "。"
        case .weType: return "在微信输入法的语音设置中，将麦克风选为 " + device + "。"
        case .custom: return "在语音应用的麦克风列表中选取 " + device + "。"
        }
    }
}

@Observable
final class VoiceBridge {
    static let identifier = "local.dji.voicekey"
    static var isApp: Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        return id == identifier || id.hasPrefix(identifier + ".voice-")
    }

    private let defaults: UserDefaults
    private(set) var profile: VoiceProfile
    private(set) var shortcut: Shortcut
    private(set) var version: String?
    private(set) var sourceID: String?
    private(set) var lastEvent: String?
    private(set) var count = 0
    private var savedMapping: VoiceMap
    private(set) var singleSpeech: Bool
    private(set) var preferHardware: Bool
    var offerUndo: Bool {
        didSet { defaults.set(offerUndo, forKey: "voice.offerUndo") }
    }
    private(set) var hardwarePresses = 0
    var mapping: VoiceMap { singleSpeech ? .singleSpeech : savedMapping }
    private(set) var lastHardwareTest: String?
    private(set) var practiceOrigin: String?
    var scope = VoiceScope.general
    var recordingAction = false
    var issue: String? { profile.issue(version: version, sourceID: sourceID) }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        singleSpeech = defaults.bool(forKey: "voice.singleSpeech")
        preferHardware = defaults.object(forKey: "voice.hardwareOnly") as? Bool ?? true
        // Enable the prompt on first use and on upgrades from versions without
        // this setting. An explicit opt-out must survive every later launch.
        offerUndo = defaults.object(forKey: "voice.offerUndo") as? Bool ?? true
        func loadMap(_ key: String) -> VoiceMap? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(VoiceMap.self, from: $0) }
        }
        savedMapping = loadMap("voice.chords") ?? loadMap("voice.map")?.migratingPlainPress ?? VoiceMap()
        let selected = VoiceProfile(rawValue: defaults.string(forKey: "voice.profile") ?? "") ?? .doubao
        profile = selected
        shortcut = Self.load(selected, from: defaults)
        refresh()
    }

    static func permitted(_ key: Shortcut) -> Bool {
        guard key.valid else { return false }
        // The free-form recorder must not bypass the app-specific Return or
        // interrupt actions. Reject plain printable keys and Shift+text too.
        if [36, 48, 51, 53, 76, 117].contains(key.key) { return false }
        if key == Shortcut(8, .maskControl) { return false }
        if key.standalone != nil { return true }
        if key == Shortcut(49, .maskSecondaryFn) { return true }
        if key.flags.isEmpty {
            return [64, 79, 80, 90, 96, 97, 98, 99, 100, 101, 103, 105, 106, 107, 109, 111, 113, 118, 120, 122]
                .contains(key.key)
        }
        return !key.flags.intersection([.maskControl, .maskAlternate, .maskCommand]).isEmpty
    }

    private static func load(_ profile: VoiceProfile, from defaults: UserDefaults) -> Shortcut {
        if let data = defaults.data(forKey: "voice.key." + profile.rawValue),
            let key = try? JSONDecoder().decode(Shortcut.self, from: data), permitted(key)
        {
            return key
        }
        return profile.preset
    }

    func select(_ next: VoiceProfile) {
        defaults.set(next.rawValue, forKey: "voice.profile")
        profile = next
        shortcut = Self.load(next, from: defaults)
        lastEvent = nil
        refresh()
    }

    func save(_ key: Shortcut) -> Bool {
        guard Self.permitted(key), let data = try? JSONEncoder().encode(key) else { return false }
        defaults.set(data, forKey: "voice.key." + profile.rawValue)
        shortcut = key
        lastEvent = nil
        return true
    }

    /// Read the public input-source identifier, never the composing text.
    static func currentSource() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
            let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
        else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    func refresh() {
        version = profile.installedVersion
        sourceID = Self.currentSource()
    }

    func assign(_ binding: VoiceBinding?, to gesture: TapAction) {
        guard !singleSpeech else { return }
        savedMapping.set(binding, for: gesture, in: scope)
        defaults.set(try? JSONEncoder().encode(savedMapping), forKey: "voice.chords")
    }

    func setSingleSpeech(_ enabled: Bool) {
        singleSpeech = enabled
        defaults.set(enabled, forKey: "voice.singleSpeech")
    }

    func preferHardware(_ enabled: Bool) {
        preferHardware = enabled
        defaults.set(enabled, forKey: "voice.hardwareOnly")
    }

    func recordUndo(sent: Bool) {
        lastEvent = sent ? "已发送撤销快捷键 ⌘Z" : "输入状态已改变，已取消撤销"
    }

    /// A screen tap is useful for exploring the UI but never proves the radio
    /// works. Retain the last real test only for this connection, in memory.
    func recordPractice(_ gesture: TapAction, from source: Interaction.Source) {
        switch source {
        case .preview:
            practiceOrigin = "屏幕模拟"
        case .usb, .bluetooth:
            let origin = source == .usb ? "USB 实体键" : "蓝牙实体键"
            hardwarePresses += 1
            practiceOrigin = origin
            lastHardwareTest = origin + " · " + gesture.pressLabel
        }
    }

    func clearPracticeFeedback() {
        practiceOrigin = nil
    }

    func resetPractice(disconnected: Bool = false) {
        hardwarePresses = 0
        clearPracticeFeedback()
        if disconnected { lastHardwareTest = nil }
    }

    /// Select only an existing enabled keyboard mode. Never install or enable
    /// an input method or silently send Fn+Space to another keyboard source.
    static func selectSource(_ next: VoiceProfile) -> Bool {
        guard let id = next.bundleID else { return false }
        let filter = [kTISPropertyInputSourceID as String: id + ".pinyin"] as CFDictionary
        guard let sources = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
            let source = sources.first
        else { return false }
        return TISSelectInputSource(source) == noErr
    }

    /// The actual post is injected so tests never type into a real application.
    /// Input-source selection must pass the very same final focus check as a key.
    func handle(
        _ gesture: TapAction, target: VoiceScope, blocked: String?,
        switchSource: (VoiceProfile) -> Bool, post: (Shortcut) -> Bool
    ) {
        count += 1
        let binding = mapping.binding(gesture, in: target)
        if let blocked {
            lastEvent = blocked
            return
        }
        let prefix = gesture.pressLabel + " · "
        switch binding.action {
        case .disabled:
            lastEvent = prefix + "已忽略"
            return
        case .cycle:
            let next: VoiceProfile = profile == .doubao ? .weType : .doubao
            let installed = next.installedVersion
            if let reason = next.issue(version: installed, sourceID: next.bundleID) {
                lastEvent = reason
            } else if switchSource(next) {
                select(next)
                lastEvent = "已切至" + next.name
            } else {
                lastEvent = "请先添加" + next.name + "并保持输入焦点"
            }
            return
        case .voice:
            sourceID = Self.currentSource()
            if let issue {
                lastEvent = issue
                return
            }
        default: break
        }
        if let key = binding.key(for: shortcut), post(key) {
            lastEvent = prefix + "已发出 " + key.keycaps.joined(separator: " ")
        } else {
            lastEvent = "焦点不可用或已改变，未发出快捷键"
        }
    }
}
