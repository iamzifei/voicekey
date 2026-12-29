import SwiftUI
import RemoteCore

extension Hub {
    // Use a writable key path. Swift 6.3 can fail in IR generation while
    // converting a main-actor method to Binding's isolated Bool setter.
    var openAtLogin: Bool {
        get { loginEnabled }
        set { setLogin(newValue) }
    }
    var showInDock: Bool {
        get { dockVisible }
        set { setDock(newValue) { NSApp.setActivationPolicy($0) } }
    }
    var showUSB: Bool { preference == .usb || (preference == .automatic && usbAttached) }
    var showTransmitterPicker: Bool {
        preference != .usb && (transmitters.count > 1 || !transmitter.isEmpty || radioState == .ambiguous)
    }
    var settingsSize: NSSize {
        if voice != nil {
            return NSSize(width: 530, height: 500)
        }
        let height: CGFloat =
            switch section {
            case .device:
                // A paused connection has no status footer. USB-only replaces
                // the Bluetooth row instead of adding a second connection.
                (paused ? 372 : 408) + (showUSB ? (preference == .usb ? 42 : 84) : 0)
                    + (showTransmitterPicker ? 42 : 0)
            case .shortcuts: 464
            case .practice: 424
            }
        return NSSize(width: 480, height: height)
    }
}

struct SettingsView: View {
    @Bindable var hub: Hub
    var updateWindow: (String, NSSize) -> Void = { _, _ in }

    var body: some View {
        VStack(spacing: 0) {
            if hub.voice == nil {
                GlassTabs(selection: $hub.section)
                    .padding(.top, 10)
                    .padding(.bottom, 10)
                    .zIndex(1)
            }
            Group {
                if let voice = hub.voice {
                    // Keep the native forms alive and the toolbar stationary.
                    // Hidden panes must not intercept clicks or VoiceOver.
                    ZStack {
                        Devices(hub: hub).pane(hub.section == .device)
                        VoiceShortcuts(hub: hub, voice: voice).pane(hub.section == .shortcuts)
                        ScrollView {
                            Practice(hub: hub).frame(maxWidth: .infinity).padding(.vertical, 16)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .pane(hub.section == .practice)
                    }
                } else {
                    switch hub.section {
                    case .device: Devices(hub: hub)
                    case .shortcuts: Shortcuts(hub: hub)
                    case .practice:
                        ScrollView {
                            Practice(hub: hub).frame(maxWidth: .infinity).padding(.bottom, 18)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: hub.settingsSize.width, height: hub.settingsSize.height)
        .onChange(of: hub.section) { _, _ in
            if hub.voice != nil { updateWindow(hub.section.title, hub.settingsSize) }
        }
        .onChange(of: hub.settingsSize, initial: true) { _, size in
            updateWindow(hub.section.title, size)
        }
        .alert(item: $hub.notice) { issue in
            Alert(title: Text(issue.title), message: Text(issue.detail), dismissButton: .default(Text("好")))
        }
    }
}

private extension View {
    func pane(_ active: Bool) -> some View {
        // Avoid changing the enabled environment of every form control on
        // each pane switch. Bind the practice shortcut to its session below.
        opacity(active ? 1 : 0).allowsHitTesting(active).accessibilityHidden(!active)
    }
}

private struct Devices: View {
    @Bindable var hub: Hub

    @ViewBuilder private var bluetoothRow: some View {
        LabeledContent("蓝牙") {
            HStack(spacing: 9) {
                if hub.radioState == .live, !hub.paused {
                    Text(hub.deviceName).lineLimit(1).truncationMode(.middle)
                }
                Text(hub.bluetoothStatus)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                if hub.paused {
                    Button("启动监听") { hub.paused = false }
                } else if !hub.bluetoothAccess {
                    Button("允许访问…") { hub.grantBluetooth() }
                        .accessibilityLabel("允许蓝牙访问")
                } else if hub.radioState == .live || hub.radioState == .retrying || hub.radioState == .ambiguous {
                    Button {
                        hub.reconnect()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("重新连接")
                    .help("重新连接")
                } else if hub.radioState != .connecting {
                    Button("连接…") { hub.settings("com.apple.BluetoothSettings") }
                        .accessibilityLabel("打开蓝牙设置以连接发射器")
                }
            }
        }
    }

    var body: some View {
        Form {
            if let voice = hub.voice {
                VoiceOverview(hub: hub, voice: voice)
            }
            Section {
                Picker("连接方式", selection: $hub.preference) {
                    if hub.voice == nil { Text("蓝牙优先").tag(Preference.automatic) }
                    Text("仅蓝牙").tag(Preference.bluetooth)
                    Text("仅 USB").tag(Preference.usb)
                }
                if hub.preference != .usb {
                    if hub.showTransmitterPicker {
                        Picker("发射器", selection: $hub.transmitter) {
                            Text("自动选择").tag("")
                            if !hub.transmitter.isEmpty
                                && !hub.transmitters.contains(where: { $0.id == hub.transmitter })
                            {
                                Text("已选发射器不在附近").tag(hub.transmitter)
                            }
                            ForEach(hub.transmitters) { Text($0.name).tag($0.id) }
                        }
                    }
                    bluetoothRow
                }
                if hub.showUSB {
                    LabeledContent("USB 接收器") {
                        if hub.paused && hub.preference == .usb {
                            Text("已暂停").foregroundStyle(.secondary)
                            Button("启动监听") { hub.paused = false }
                        } else if !hub.usbAttached {
                            Text("未连接").foregroundStyle(.secondary)
                        } else if !hub.usbAccess {
                            Button("允许输入监控…") { hub.grantUSB() }
                        } else if hub.usbState == .busy {
                            Button("重试连接") { hub.reconnect() }
                        } else {
                            Text(hub.link == .usb ? String(localized: "已连接") : String(localized: "已接入"))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                LabeledContent("辅助功能") {
                    if hub.accessibility {
                        Granted()
                    } else {
                        Button("允许访问…") { hub.grantAccessibility() }
                            .accessibilityLabel("允许辅助功能访问")
                    }
                }
            } footer: {
                if hub.voice == nil, let hint = hub.hint {
                    Text(hint).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let voice = hub.voice {
                VoiceAudio(hub: hub, voice: voice)
            } else {
                Section {
                    LabeledContent("听写麦克风") {
                        Text(hub.streamLabel).foregroundStyle(.secondary)
                        if !hub.audio.inputReady {
                            Button("重新检查") { hub.refresh(force: true) }
                            if hub.audio.component != .unloaded && hub.audio.component != .stale {
                                Link("修复说明", destination: ProjectLinks.repair)
                            }
                        }
                    }
                    .help(hub.deviceNameHint)
                    if hub.showUSB {
                        LabeledContent("USB 音频转接") {
                            if hub.microphoneAllowed {
                                Granted()
                            } else {
                                Button("允许麦克风访问…") { hub.grantMicrophone() }
                            }
                        }
                    }
                    Toggle("登录时打开", isOn: $hub.openAtLogin)
                    UpdateRow(hub: hub)
                } footer: {
                    if hub.update.driverChanges && hub.update.phase == .found {
                        Text("更新音频组件需要管理员授权。系统可能要在下次重启后才能加载新版本。")
                    } else {
                        Text(hub.audioHint).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct Granted: View {
    var body: some View {
        Label("已允许", systemImage: "checkmark.circle.fill")
            .foregroundStyle(.secondary)
            .font(.callout)
            .labelStyle(.titleAndIcon)
    }
}

private struct Shortcuts: View {
    @Bindable var hub: Hub

    var body: some View {
        Form {
            Section {
                ForEach(TapAction.allCases, id: \.self) { gesture in
                    HStack {
                        ActionLabel(gesture: gesture)
                        Spacer()
                        Button {
                            hub.shortcutIssue = nil
                            hub.editing = hub.editing == gesture ? nil : gesture
                        } label: {
                            if hub.editing == gesture {
                                Text("按下快捷键…").foregroundStyle(.tint)
                                    .padding(.horizontal, 9).frame(height: 28)
                                    .background(Color.accentColor.opacity(0.10), in: .capsule)
                            } else {
                                Keycaps(shortcut: hub.bindings[gesture]).padding(.vertical, 4)
                            }
                        }
                        .accessibilityLabel(String(localized: "更改\(gesture.label)\(gesture.name)快捷键"))
                        .accessibilityValue(
                            hub.editing == gesture
                                ? String(localized: "请按下快捷键，按 Esc 取消") : hub.bindings[gesture].spoken
                        )
                        .help("点击录入，Esc 取消")
                        .buttonStyle(.plain)
                    }
                    .frame(minHeight: 34)
                }
            } header: {
                Text("配对键")
            } footer: {
                if let issue = hub.shortcutIssue {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.primary)
                } else if hub.editing != nil {
                    Text("按下组合键，或轻点一个修饰键。按 Esc 取消。")
                } else {
                    Text(
                        String(
                            localized:
                                "点击右侧按键更改。请将全局听写快捷键也设为 \(hub.bindings[.dictate].keycaps.joined())，选择按一次开始、再按一次结束。")
                    )
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section {
                Picker("连击间隔", selection: $hub.pace) {
                    Text("快 · 320 ms").tag(Pace.fast)
                    Text("标准 · 400 ms").tag(Pace.normal)
                    Text("慢 · 600 ms").tag(Pace.relaxed)
                }
                HStack {
                    Button("恢复默认快捷键") { hub.resetBindings() }
                        .disabled(hub.bindings == Bindings() || hub.editing != nil)
                    Spacer()
                    Button("试按…") { hub.section = .practice }
                }
            } footer: {
                Text("双击后会多等 110 毫秒，给第三击留出时间。听写结束后，等文字出现再双击发送。")
                    .fixedSize(horizontal: false, vertical: true)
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

private struct Practice: View {
    @ViewState private var graphics: MicGraphics?

    let hub: Hub
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        VStack(spacing: 12) {
            if let voice = hub.voice {
                Text("试按配对键").font(.title2.weight(.semibold))
                Text("实体按键已识别 \(voice.hardwarePresses) 次")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            if hub.practicing {
                PracticeMic(count: hub.taps, resultIndex: hub.resultIndex, graphics: graphics) {
                    // A click delivered by AppKit may carry event-local
                    // modifiers even after the global keyboard state changes.
                    let flags = NSApp.currentEvent?.modifierFlags.rawValue
                    let keys = flags.map { CGEventFlags(rawValue: UInt64($0))
                        .intersection(Shortcut.mask.union(.maskSecondaryFn)) }
                    hub.tap(simulating: keys)
                }
                    .id(graphics != nil)
                    .task {
                        guard hub.voice != nil, graphics == nil,
                            let url = Bundle.main.resourceURL?.appendingPathComponent("Practice")
                        else { return }
                        graphics = await Task.detached(priority: .userInitiated) {
                            try? MicGraphics(resources: url)
                        }.value
                    }
            }

            if let voice = hub.voice {
                VoicePractice(hub: hub, voice: voice)
            } else {
                HStack(spacing: 16) {
                    ForEach(TapAction.allCases, id: \.self) { gesture in
                        let selected = (hub.taps > 0 ? hub.taps : hub.result?.rawValue) == gesture.rawValue
                        VStack(spacing: 8) {
                            Dots(count: gesture.rawValue, highlighted: selected)
                            Text(gesture.label + " · " + gesture.name).fontWeight(.medium)
                            Keycaps(shortcut: hub.bindings[gesture])
                        }
                        .padding(.vertical, 12)
                        .frame(width: 122)
                        .background(selected ? Color.accentColor.opacity(0.09) : .clear, in: .rect(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16).strokeBorder(selected ? Color.accentColor : .clear)
                        )
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                    }
                }
                .animation(reduced ? nil : .snappy(duration: 0.14), value: hub.taps)
                .animation(reduced ? nil : .snappy(duration: 0.14), value: hub.resultIndex)
            }
            if hub.stream != nil {
                ProgressView(value: Double(hub.previewLevel))
                    .frame(width: 130).tint(.green)
                    .accessibilityLabel("听写麦克风电平")
            }
            if hub.voice != nil {
                Button("结束试按") { hub.section = hub.settingsSection }
                    .controlSize(.large)
                    .keyboardShortcut(hub.practicing ? .cancelAction : nil)
                    .help("返回" + hub.settingsSection.title + " (Esc)")
            } else {
                Button("结束试按") { hub.section = .shortcuts }.controlSize(.large)
            }
        }
        .padding(.top, 3)
        .onChange(of: hub.resultIndex) { _, _ in
            if let result = hub.result {
                let action = hub.voice.map { $0.mapping.binding(result, in: $0.scope).action.rawValue } ?? result.name
                let origin = hub.voice?.practiceOrigin.map { $0 + "，" } ?? ""
                let name = hub.voice == nil ? result.label : result.spokenPress
                AccessibilityNotification.Announcement(origin + String(localized: "识别为\(name)，\(action)")).post()
            }
        }
    }
}
