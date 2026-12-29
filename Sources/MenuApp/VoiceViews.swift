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
            Spacer(minLength: 4)
            if let key = binding.key(for: speech) { Keycaps(shortcut: key) }
        }
        .accessibilityRepresentation {
            let key = binding.key(for: speech).map { "，" + $0.spoken } ?? ""
            Text(gesture.spokenPress + "，" + binding.action.rawValue + key)
        }
    }
}

struct VoiceMenu: View {
    let hub: Hub
    let voice: VoiceBridge
    let open: (Hub.Section) -> Void
    @ViewState private var target = VoiceScope.general

    private func edit(_ pane: Hub.Section) {
        voice.scope = target
        open(pane)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: hub.paused ? "mic.slash" : "mic.fill")
                    .font(.title2)
                    .foregroundStyle(hub.ready ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(voice.profile.name).font(.headline)
                    Text(hub.practicing ? "试按中 · 不发送快捷键" : hub.status)
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(hub.paused ? "继续监听" : "暂停监听") { hub.paused.toggle() }
            }
            .padding(.horizontal, 6)
            if !hub.paused, let reason = hub.voiceBlocker ?? voice.issue {
                Button {
                    if hub.voiceBlocker != nil { open(.device) } else { edit(.shortcuts) }
                } label: {
                    HStack {
                        Label(reason, systemImage: "exclamationmark.circle")
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .padding(.horizontal, 6).frame(minHeight: 28)
                }
                .buttonStyle(HoverStyle())
                .accessibilityHint("打开对应的设置")
            }
            Divider()
            HStack {
                Text(voice.singleSpeech ? "所有应用" : target.rawValue)
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Button("快捷键…") { edit(.shortcuts) }.buttonStyle(.link)
            }
            .padding(.horizontal, 6)
            ForEach(hub.visibleGestures, id: \.self) { gesture in
                Button {
                    edit(.shortcuts)
                } label: {
                    GestureRow(
                        gesture: gesture, binding: voice.mapping.binding(gesture, in: target),
                        speech: voice.shortcut, active: hub.taps == gesture.rawValue
                    )
                    .padding(.horizontal, 6)
                    .frame(minHeight: 28)
                }
                .buttonStyle(HoverStyle())
                .help("编辑" + gesture.spokenPress + "动作")
            }
            if !hub.paused, hub.voiceBlocker == nil, voice.issue == nil, let event = voice.lastEvent {
                Text("最近操作 · " + event).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6)
            }
            Divider()
            HStack(spacing: 8) {
                if hub.practicing {
                    Button("结束试按") { open(hub.settingsSection) }
                } else {
                    Button("试按…") { edit(.practice) }
                }
                Button("设置…") { open(hub.settingsSection) }
                    .keyboardShortcut(",", modifiers: .command)
                    .help("打开设置 (⌘,)")
                Spacer()
                Button("退出") { NSApp.terminate(nil) }
                    .keyboardShortcut("q", modifiers: .command)
                    .help("退出 DJI VoiceKey (⌘Q)")
            }
            .padding(.horizontal, 4)
        }
        .frame(minWidth: 302, idealWidth: 318, maxWidth: 360)
        .padding(5)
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
                    .resizable().frame(width: 54, height: 54).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    // The Mini receiver cannot distinguish the two generations.
                    Text(hub.preference == .usb ? "DJI Mic 接收器" : "DJI Mic Mini")
                        .font(.title2.weight(.semibold))
                    if let reason = hub.voiceBlocker ?? voice.issue {
                        Label(reason, systemImage: hub.paused ? "pause.circle" : "exclamationmark.circle")
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(.secondary).font(.callout)
                    } else {
                        Label {
                            Text(hub.link == .usb ? "正在监听 USB 按键" : "正在监听蓝牙按键")
                        } icon: {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                        .font(.callout)
                    }
                }
                Spacer()
                Button("试按…") { hub.section = .practice }
                    .help("检查配对键，不发送快捷键")
            }
            if let test = voice.lastHardwareTest {
                LabeledContent("最近实体试按", value: test)
            }
            if let event = voice.lastEvent {
                LabeledContent("最近操作", value: event)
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
            LabeledContent("语音输入") {
                Text(voice.profile.name)
                Keycaps(shortcut: voice.shortcut)
                Button("更改…") { hub.section = .shortcuts }
                    .accessibilityLabel("更改输入法和语音快捷键")
            }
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
        } footer: {
            if hub.preference == .usb {
                Text(voice.profile.microphoneInstructions(hub.audio.receiver?.name))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(hub.audio.inputReady
                    ? "请在输入法中选择「听写麦克风」，保持系统默认音源不变。"
                    : "蓝牙直连需要驱动。将 DictationInput.driver 复制到 /Library/Audio/Plug-Ins/HAL/，如未加载请重启 Mac。")
            }
        }
        Section {
            Toggle("登录时打开", isOn: $hub.openAtLogin)
            Toggle("在程序坞中显示", isOn: $hub.showInDock)
                .help("打开后也可在 Dock 右键选择设置。菜单栏的麦克风会一直保留。")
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
            .disabled(hub.editing != nil)
            LabeledContent("语音快捷键") {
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
                .accessibilityValue(hub.editing != nil && !voice.recordingAction
                    ? "请按下快捷键，按 Esc 取消" : voice.shortcut.spoken)
                .help("点击录入，Esc 取消")
                .disabled(voice.recordingAction && hub.editing != nil)
                if voice.shortcut != voice.profile.preset {
                    Button("还原") {
                        hub.editing = nil
                        hub.shortcutIssue = nil
                        _ = voice.save(voice.profile.preset)
                    }
                    .disabled(hub.editing != nil)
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
                if hub.editing != nil && !voice.recordingAction {
                    recordingHint
                } else {
                    Text(voice.profile.instructions).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private func editor(_ gesture: TapAction) -> some View {
        let selected = voice.mapping.binding(gesture, in: voice.scope)
        let own = voice.mapping.override(gesture, in: voice.scope)
        let recording = hub.editing == gesture && voice.recordingAction
        HStack(spacing: 8) {
            Text(gesture == .dictate ? "配对键单击" : gesture.pressLabel)
                .accessibilityLabel(gesture == .dictate ? "配对键单击" : gesture.spokenPress)
                .foregroundStyle(recording ? Color.accentColor : .primary)
            if own == nil && voice.scope != .general {
                Text("沿用通用").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if recording {
                Button("取消录入") { record(gesture, action: true) }
            } else if let key = selected.key(for: voice.shortcut) {
                Keycaps(shortcut: key)
            }
            Menu {
                Button(voice.scope == .general ? "恢复默认" : "沿用通用") {
                    voice.assign(nil, to: gesture)
                }
                .disabled(own == nil)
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

    @ViewBuilder private var recordingHint: some View {
        if let issue = hub.shortcutIssue {
            Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.primary)
        } else {
            Text("请按下快捷键，或按 Esc 取消录入。")
        }
    }

    @ViewBuilder private var guidance: some View {
        if hub.editing != nil && voice.recordingAction {
            recordingHint
        } else if let warning = hub.shortcutWarning {
            Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.primary)
        } else if voice.singleSpeech {
            Text("所有应用都用配对键单击开关语音。切回其他方式可恢复原有设置。")
        } else if hub.physical {
            Text("轻按一次发射器的配对键。电源键保留设备原有功能。")
        } else if voice.mapping.voiceOnly(in: voice.scope) {
            Text("当前应用仅使用配对键单击开关语音。")
        } else {
            Text("按住 ⌘ 或 ⇧，单击配对键，再松开键盘按键。")
        }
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
                .disabled(hub.editing != nil)
                if voice.singleSpeech {
                    GestureRow(gesture: .dictate, binding: .init(action: .voice), speech: voice.shortcut)
                } else {
                    Picker("适用应用", selection: $voice.scope) {
                        ForEach(VoiceScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(hub.editing != nil)
                    ForEach(hub.visibleGestures, id: \.self) { editor($0) }
                }
            } footer: {
                guidance.fixedSize(horizontal: false, vertical: true)
            }
            if hub.physical {
                Section {
                    Toggle("听写后提示撤销", isOn: $voice.offerUndo)
                        .toggleStyle(.switch)
                        .help("仅在可确认语音结束和字数增加时显示提示。不会读取文字内容。")
                } footer: {
                    Text("适用于所有将单击设为「语音开关」的应用。提示出现后，3 秒内再按一次配对键可撤销。")
                        .fixedSize(horizontal: false, vertical: true)
                }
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
    let voice: VoiceBridge

    private var scope: Binding<VoiceScope> {
        Binding(get: { voice.scope }, set: { hub.selectPracticeScope($0) })
    }

    var body: some View {
        VStack(spacing: 10) {
            if !voice.singleSpeech {
                Picker("模拟应用", selection: scope) {
                    ForEach(VoiceScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if hub.controlMode == .keyboard {
                HStack(spacing: 8) {
                    ForEach(hub.visibleGestures, id: \.self) { gesture in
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
            GroupBox {
                VStack(spacing: 5) {
                    if let gesture = TapAction(rawValue: hub.taps) ?? hub.result {
                        GestureRow(
                            gesture: gesture, binding: voice.mapping.binding(gesture, in: voice.scope),
                            speech: voice.shortcut, active: true
                        )
                        .frame(minHeight: 24)
                    } else {
                        Text(hub.link == nil ? "点按图中上方的配对键模拟单击" : "轻按发射器的配对键，或点按图中的配对键")
                            .font(.headline).frame(minHeight: 24)
                    }
                    if hub.result != nil, let origin = voice.practiceOrigin {
                        Text(origin + " · 未发送快捷键").foregroundStyle(.secondary)
                    } else {
                        Text(hub.link == nil ? hub.status + " · 仅屏幕模拟" : "试按期间不会发送快捷键")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity).padding(6)
            }
        }
        .frame(width: 380)
    }
}
