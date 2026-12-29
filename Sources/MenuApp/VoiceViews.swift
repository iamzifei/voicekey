import AppKit
import RemoteCore
import SwiftUI

/// Both setup pages should open the same input method's own settings. The
/// receiver name comes from Core Audio and is never an input source to select.
private struct InputSettingsButton: View {
    let profile: VoiceProfile

    var body: some View {
        if let base = profile.installation {
            let relative = profile == .doubao
                ? "Contents/Applications/DoubaoImeSettings.app" : "Contents/MacOS/WeTypeSettings.app"
            let url = base.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: url.path) {
                Button("输入法设置…") {
                    NSWorkspace.shared.openApplication(at: url, configuration: .init())
                }
            }
        }
    }
}

/// A keyboard-accessible row with a visible label and a separate shortcut.
/// VoiceOver reads the actual mapped action, including inherited settings.
private struct GestureRow: View {
    let gesture: TapAction
    let binding: VoiceBinding
    let speech: Shortcut
    var active = false

    var body: some View {
        HStack(spacing: 8) {
            Text(gesture.pressLabel)
                .accessibilityLabel(gesture.spokenPress)
                .foregroundStyle(active ? Color.accentColor : .secondary)
                .frame(minWidth: 60, alignment: .leading)
            Text(binding.action.rawValue)
            Spacer(minLength: 12)
            if let key = binding.key(for: speech) { Keycaps(shortcut: key) }
        }
        .accessibilityElement(children: .combine)
    }
}

struct VoiceMenu: View {
    let hub: Hub
    let voice: VoiceBridge
    let open: (Hub.Section) -> Void
    @ViewState private var target = VoiceScope.general

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(voice.profile.name).font(.headline)
                Spacer()
                Text(target.rawValue).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            ForEach(hub.controlMode == .keyboard ? TapAction.allCases : [.dictate], id: \.self) { gesture in
                Button {
                    voice.scope = target
                    open(.shortcuts)
                } label: {
                    GestureRow(
                        gesture: gesture, binding: voice.mapping.binding(gesture, in: target),
                        speech: voice.shortcut, active: hub.taps == gesture.rawValue
                    )
                    .frame(minHeight: 27).contentShape(.rect)
                }
                .buttonStyle(HoverStyle())
                .help("编辑" + gesture.spokenPress + "动作")
            }
            if !hub.paused, let note = hub.voiceBlocker ?? voice.issue ?? voice.lastEvent {
                Text(note).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("试按…") {
                    voice.scope = target; open(.practice)
                }
                Spacer()
                Button("快捷键…") {
                    voice.scope = target; open(.shortcuts)
                }
            }
            .padding(.top, 4)
        }
        .frame(width: 252)
        .padding(8)
        .onAppear { target = VoiceScope(bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) }
    }
}

struct VoiceOverview: View {
    let hub: Hub
    let voice: VoiceBridge

    var body: some View {
        Section {
            HStack(spacing: 12) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().frame(width: 58, height: 58).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    // USB identifiers do not identify the transmitter generation.
                    Text(hub.preference == .usb ? "DJI Mic Mini 2" : "DJI Mic Mini")
                        .font(.title2.weight(.semibold))
                        .help("USB 版使用 Mic Mini 2 示意图，接收器无法报告发射器代际。")
                    if let reason = hub.voiceBlocker ?? voice.issue {
                        Label(reason, systemImage: hub.paused ? "pause.circle" : "exclamationmark.circle")
                            .foregroundStyle(.secondary).font(.callout)
                    } else {
                        Label(hub.link == .usb ? "正在监听 USB 按键" : "正在监听蓝牙按键",
                              systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green).font(.callout)
                    }
                }
                Spacer()
                Button("试按…") { hub.section = .practice }
            }
            .padding(.vertical, 3)
            LabeledContent("语音输入") {
                Text(voice.profile.name)
                Keycaps(shortcut: voice.shortcut)
                Button("更改…") { hub.section = .shortcuts }
            }
        }
    }
}

struct VoiceAudio: View {
    @Bindable var hub: Hub
    let voice: VoiceBridge

    /// Finder reveals only the bundled HAL component. The user chooses
    /// whether to copy it to the system plug-in folder. USB never needs it.
    static func driver(in directory: URL?) -> URL? {
        guard let url = directory?.appendingPathComponent("DictationInput.driver"),
            FileManager.default.isExecutableFile(atPath:
                url.appendingPathComponent("Contents/MacOS/DictationInput").path)
        else { return nil }
        return url
    }

    var body: some View {
        Section {
            if hub.preference == .usb {
                LabeledContent("USB 麦克风") {
                    Text(hub.audio.receiver?.name ?? "未检测到")
                    InputSettingsButton(profile: voice.profile)
                }
            } else {
                LabeledContent("听写麦克风") {
                    Text(hub.streamLabel).foregroundStyle(.secondary)
                    if !hub.audio.inputReady {
                        Button("重新检查") { hub.refresh(force: true) }
                        if hub.audio.component == .missing,
                            let driver = Self.driver(in: Bundle.main.builtInPlugInsURL)
                        {
                            Button("显示驱动…") {
                                NSWorkspace.shared.activateFileViewerSelecting([driver])
                            }
                        }
                    }
                }
            }
            Toggle("在程序坞中显示", isOn: $hub.showInDock)
                .help("打开后也可在 Dock 右键选择设置。菜单栏的麦克风会一直保留。")
            Toggle("登录时打开", isOn: $hub.openAtLogin)
            if let test = voice.lastHardwareTest {
                LabeledContent("最近实体试按", value: test)
            }
            if let event = voice.lastEvent {
                LabeledContent("最近操作", value: event)
            }
        } footer: {
            if hub.preference == .usb {
                Text(voice.profile.microphoneInstructions(hub.audio.receiver?.name))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(
                    hub.audio.inputReady
                        ? "请在输入法中选择「听写麦克风」，保持系统默认音源不变。"
                        : "蓝牙直连需要驱动。将 DictationInput.driver 复制到 /Library/Audio/Plug-Ins/HAL/，如未加载请重启 Mac。")
            }
        }
    }
}

struct VoiceShortcuts: View {
    @Bindable var hub: Hub
    @Bindable var voice: VoiceBridge

    private var source: Binding<VoiceProfile> {
        Binding(get: { voice.profile }, set: { hub.selectVoice($0) })
    }

    private func record(_ gesture: TapAction, action: Bool) {
        let cancel = hub.editing == gesture && voice.recordingAction == action
        hub.shortcutIssue = nil
        voice.recordingAction = action
        hub.editing = cancel ? nil : gesture
    }

    @ViewBuilder private var speechControls: some View {
        Section {
            Picker("语音输入法", selection: source) {
                ForEach(VoiceProfile.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(hub.editing != nil)
            LabeledContent("免按快捷键") {
                Button {
                    record(.dictate, action: false)
                } label: {
                    if hub.editing != nil && !voice.recordingAction {
                        Text("按下快捷键…")
                    } else {
                        Keycaps(shortcut: voice.shortcut)
                    }
                }
                .accessibilityLabel("录入语音快捷键")
                .accessibilityValue(voice.shortcut.spoken)
                .help("点击录入，Esc 取消")
                .disabled(voice.recordingAction && hub.editing != nil)
                if voice.shortcut != voice.profile.preset {
                    Button("还原") {
                        hub.editing = nil; _ = voice.save(voice.profile.preset)
                    }
                }
                InputSettingsButton(profile: voice.profile)
            }
        } footer: {
            VStack(alignment: .leading, spacing: 5) {
                if let issue = voice.issue {
                    HStack {
                        Label(issue, systemImage: "exclamationmark.triangle")
                        if voice.profile == .weType {
                            Link("微信输入法官网", destination: URL(string: "https://z.weixin.qq.com/")!)
                        } else if voice.profile == .doubao {
                            Link("豆包官网", destination: URL(string: "https://shurufa.doubao.com/pc")!)
                        }
                    }
                }
                Text(voice.profile.instructions).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func editor(_ gesture: TapAction) -> some View {
        let selected = voice.mapping.binding(gesture, in: voice.scope)
        let own = voice.mapping.override(gesture, in: voice.scope)
        let recording = hub.editing == gesture && voice.recordingAction
        HStack(spacing: 8) {
            Text(hub.physical ? "配对键单击" : gesture.pressLabel)
                .accessibilityLabel(hub.physical ? "配对键单击" : gesture.spokenPress)
                .foregroundStyle(recording ? Color.accentColor : .primary)
            if own == nil && voice.scope != .general {
                Text("沿用通用").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if recording {
                Button("按下快捷键…") { record(gesture, action: true) }.foregroundStyle(.tint)
            } else if let key = selected.key(for: voice.shortcut) {
                Keycaps(shortcut: key)
            }
            Menu {
                Button(voice.scope == .general ? "恢复默认" : "沿用通用") {
                    voice.assign(nil, to: gesture)
                }
                Divider()
                ForEach(VoiceAction.allCases.filter { $0.allowed(in: voice.scope) }, id: \.self) { action in
                    Button {
                        if action == .custom {
                            record(gesture, action: true)
                        } else {
                            voice.assign(VoiceBinding(action: action), to: gesture)
                        }
                    } label: {
                        if action == selected.action {
                            Label(action.rawValue, systemImage: "checkmark")
                        } else {
                            Text(action.rawValue)
                        }
                    }
                }
            } label: {
                Text(selected.action.rawValue)
            }
            .frame(width: 142)
            .disabled(hub.editing != nil)
            .accessibilityLabel(gesture.spokenPress + "动作")
            .accessibilityValue(selected.action.rawValue)
        }
        .frame(minHeight: 26)
    }

    private var advice: String {
        if let issue = hub.shortcutIssue { return issue }
        if hub.editing != nil { return "请按下快捷键，或按 Esc 取消录入。" }
        if voice.singleSpeech { return "所有应用均用配对键开关语音。其他映射已保留。" }
        if hub.physical {
            if voice.offerUndo && voice.mapping.binding(.dictate, in: voice.scope).action == .voice {
                return "文字上屏后，看到提示可再按一次撤销。提示持续 3 秒。撤销范围由当前应用决定。"
            }
            return "轻按右侧上方的配对键。不要快速连按或长按。"
        }
        if voice.mapping.voiceOnly(in: voice.scope) { return "当前应用只使用配对键单击，松开即触发语音。" }
        let actions = TapAction.allCases.map { voice.mapping.binding($0, in: voice.scope).action }
        if actions.contains(.submit) || actions.contains(.newLine) {
            return "回车可能直接发送消息。请在空白输入框确认对应操作。"
        }
        if actions.contains(.interrupt) { return "Ctrl + C 可能立即中断 Rex 里的前台任务。" }
        if voice.scope == .rex { return "终端中的撤销效果取决于当前程序。在 Rex 运行的 Codex CLI 使用这组设置。" }
        return "按住 ⌘ 或 ⇧，轻按一次发射器的配对键，再松开键盘按键。"
    }

    var body: some View {
        Form {
            speechControls
            Section {
                Picker("操作方式", selection: $hub.controlMode) {
                    ForEach(Hub.ControlMode.allCases.filter { hub.preference == .usb || $0 != .physical }, id: \.self) {
                        Text($0.rawValue).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(hub.editing != nil)
                if voice.singleSpeech {
                    GestureRow(gesture: .dictate, binding: .init(action: .voice), speech: voice.shortcut)
                    Button("试按…") { hub.section = .practice }
                } else {
                    Picker("应用", selection: $voice.scope) {
                        ForEach(VoiceScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(hub.editing != nil)
                    if hub.physical {
                        editor(.dictate)
                        if voice.mapping.binding(.dictate, in: voice.scope).action == .voice {
                            Toggle("所有应用听写后提示撤销", isOn: $voice.offerUndo)
                                .help("仅在可确认语音结束和字数增加时显示提示。不会读取文字内容。")
                        }
                    } else {
                        ForEach(TapAction.allCases, id: \.self) { editor($0) }
                    }
                    LabeledContent(hub.physical ? "试按时不发送快捷键" : "发射器配对键") {
                        Button("试按…") { hub.section = .practice }
                    }
                }
            } footer: {
                Text(advice).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .scrollBounceBehavior(.basedOnSize)
        .background(KeyRecorder(hub: hub, recording: hub.editing))
        .onChange(of: hub.shortcutIssue) { _, issue in
            if let issue { AccessibilityNotification.Announcement(issue).post() }
        }
    }
}

struct VoicePractice: View {
    let hub: Hub
    @Bindable var voice: VoiceBridge
    var body: some View {
        VStack(spacing: 8) {
            Picker("模拟前台应用", selection: $voice.scope) {
                ForEach(VoiceScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            if hub.controlMode == .keyboard {
                HStack(spacing: 8) {
                    ForEach(TapAction.allCases, id: \.self) { gesture in
                        Button(gesture.pressLabel) {
                            switch gesture {
                            case .dictate: hub.tap(simulating: [])
                            case .send: hub.tap(simulating: .maskCommand)
                            case .undo: hub.tap(simulating: .maskShift)
                            }
                        }
                        .accessibilityLabel("模拟" + gesture.spokenPress)
                    }
                }
            }
            if let gesture = TapAction(rawValue: hub.taps) ?? hub.result {
                GestureRow(
                    gesture: gesture, binding: voice.mapping.binding(gesture, in: voice.scope),
                    speech: voice.shortcut, active: true
                )
                .frame(height: 26)
            } else {
                Text(hub.preference == .usb ? "轻按右侧上方的配对键" : "轻按发射器的配对键")
                    .font(.headline).frame(height: 26)
            }
            if hub.result != nil, let origin = voice.practiceOrigin {
                Text(origin + " · 未发送快捷键").foregroundStyle(.secondary)
            } else if hub.physical {
                Text("按一下立即松手。试按不会发送快捷键。").foregroundStyle(.secondary)
            } else {
                Text(voice.singleSpeech ? "点屏幕上的麦克风仅模拟单击。" : "可同时按住 ⌘ 或 ⇧。试按不会发送快捷键。").foregroundStyle(.secondary)
            }
        }
        .frame(width: 350)
    }
}
