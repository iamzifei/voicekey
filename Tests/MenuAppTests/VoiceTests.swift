import AppKit
import CoreGraphics
import Foundation
import RemoteCore
import Testing
@testable import MenuApp

/// Isolate preferences and never post synthesized keys, change the input source
/// or start the hardware during unit tests.
@MainActor
private func withVoice(_ body: (Hub, VoiceBridge, UserDefaults) throws -> Void) throws {
    let name = "test.voice." + UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: name))
    defer { prefs.removePersistentDomain(forName: name) }
    let hub = Hub(defaults: prefs, voiceMode: true)
    try body(hub, #require(hub.voice), prefs)
}

@MainActor @Test func voiceDefaultsAreDirectUSBAndNeverSubmit() throws {
    try withVoice { hub, voice, _ in
        #expect(hub.preference == .usb)
        #expect(hub.pace == .fast)
        #expect(voice.profile == .doubao)
        #expect(voice.shortcut == Shortcut(61))
        for scope in VoiceScope.allCases {
            let actions = TapAction.allCases.map { voice.mapping.binding($0, in: scope).action }
            #expect(actions == [.voice, .undo, .cancel])
            #expect(!actions.contains(.submit))
        }
    }
}

@MainActor @Test func nativeSettingsToolbarTracksThePaneAndCancelsRecording() throws {
    try withVoice { hub, _, _ in
        // Exercise the real selectors without activating a window or
        // installing an event monitor in another application.
        _ = NSApplication.shared
        let toolbar = VoiceSettingsToolbar(hub: hub)
        let window = NSWindow(contentRect: .init(origin: .zero, size: hub.settingsSize),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        toolbar.install(on: window)
        #expect(!toolbar.allowsUserCustomization && !toolbar.allowsDisplayModeCustomization)
        #expect(window.toolbarStyle == .preference)
        #expect(toolbar.toolbarImmovableItemIdentifiers(toolbar) == Set(toolbar.items.map(\.itemIdentifier)))
        #expect(toolbar.items.map(\.label) == Hub.Section.allCases.map(\.title))
        #expect(toolbar.items.allSatisfy { $0.image != nil })
        for (pane, item) in zip(Hub.Section.allCases, toolbar.items) {
            if pane == .practice { hub.editing = .dictate }
            let action = try #require(item.action)
            let handled = NSApp.sendAction(action, to: item.target, from: item)
            #expect(handled && hub.section == pane)
            toolbar.selectCurrentPane()
            #expect(toolbar.selectedItemIdentifier == item.itemIdentifier)
            #expect(window.title == pane.title)
        }
        #expect(hub.editing == nil && hub.practicing)
    }
}

@MainActor @Test func practiceReturnsToLastSettingsPaneEvenAfterRelaunch() throws {
    try withVoice { hub, _, defaults in
        for section in [Hub.Section.shortcuts, .device] {
            hub.section = section
            hub.section = .practice
            #expect(hub.practicing && hub.settingsSection == section)
            let restored = Hub(defaults: defaults, voiceMode: true)
            #expect(restored.section == section && !restored.practicing)
            hub.section = hub.settingsSection
            #expect(!hub.practicing && hub.section == section)
        }
    }
}

@MainActor @Test func practiceScopeDoesNotRelabelAnEarlierPress() throws {
    try withVoice { hub, voice, _ in
        hub.prepareControls { [] }
        hub.section = .practice
        hub.tap(simulating: [])
        #expect(voice.practiceOrigin == "屏幕模拟")
        hub.selectPracticeScope(.general)
        #expect(hub.result == .dictate)
        voice.recordPractice(.dictate, from: .usb)
        hub.selectPracticeScope(.rex)
        #expect(voice.scope == .rex && hub.result == nil && voice.practiceOrigin == nil)
        #expect(voice.hardwarePresses == 1 && voice.lastHardwareTest == "USB 实体键 · 单击")
        hub.section = .shortcuts
        hub.selectPracticeScope(.wechat)
        #expect(voice.scope == .rex && voice.count == 0)
    }
}

@MainActor @Test func shortcutWarningsFollowOnlyAvailableActions() throws {
    try withVoice { hub, voice, _ in
        for (scope, action) in [(VoiceScope.wechat, VoiceAction.submit), (.codex, .newLine), (.rex, .interrupt)] {
            voice.scope = scope
            voice.assign(.init(action: action), to: .dictate)
            #expect(hub.visibleGestures == [.dictate])
            #expect(hub.shortcutWarning != nil)
            voice.assign(nil, to: .dictate)
            voice.assign(.init(action: action), to: .send)
            #expect(hub.shortcutWarning == nil)
            hub.controlMode = .keyboard
            #expect(hub.visibleGestures == TapAction.allCases)
            #expect(hub.shortcutWarning != nil)
            hub.controlMode = .speech
            #expect(hub.visibleGestures == [.dictate])
            #expect(hub.shortcutWarning == nil)
            hub.controlMode = .physical
        }
        #expect(voice.count == 0)
    }
}

@MainActor @Test func practiceDoesNotShowHiddenModifierActions() throws {
    try withVoice { hub, voice, _ in
        hub.prepareControls { [] }
        hub.section = .practice
        for mode in [Hub.ControlMode.physical, .speech, .keyboard] {
            hub.controlMode = mode
            hub.tap(simulating: .maskCommand)
            #expect(hub.result == (mode == .keyboard ? .send : nil))
        }
        #expect(voice.count == 0 && voice.hardwarePresses == 0)
    }
}

@MainActor @Test func rightOptionEventsDistinguishBothSides() throws {
    for (key, bit) in [(61, 0x40), (58, 0x20)] {
        let sequence = Focus.events(for: Shortcut(CGKeyCode(key)), deviceFlags: true)
        try #require(sequence.count == 2)
        #expect(sequence.allSatisfy { $0.type == .flagsChanged })
        #expect(sequence[0].flags.rawValue == (CGEventFlags.maskAlternate.rawValue | UInt64(bit)))
        #expect(sequence[0].getIntegerValueField(.keyboardEventKeycode) == Int64(key))
        #expect(sequence[1].flags.isEmpty)
    }
}

@MainActor @Test func weTypeShortcutPreservesFnAndBalancesSpace() {
    let shortcut = VoiceProfile.weType.preset
    #expect(shortcut.keycaps == ["fn", "空格"])
    let sequence = Focus.events(for: shortcut, deviceFlags: true)
    #expect(sequence.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [63, 49, 49, 63])
    #expect(sequence.map(\.type) == [.flagsChanged, .keyDown, .keyUp, .flagsChanged])
    #expect(sequence.map(\.flags) == [.maskSecondaryFn, .maskSecondaryFn, .maskSecondaryFn, []])
    #expect(Shortcut(122, .maskSecondaryFn) == Shortcut(122))
}

@MainActor @Test func weTypeVersionAndInputSourceMustMatch() {
    let app = VoiceProfile.weType
    let id = "com.tencent.inputmethod.wetype.pinyin"
    for version: String? in [nil, "invalid", "1.4.3", "0.2"] {
        #expect(app.issue(version: version, sourceID: id) != nil)
    }
    for version in ["2.0.0", "2.2.3", "3.0.5"] {
        #expect(app.issue(version: version, sourceID: id) == nil)
        for other: String? in [nil, "com.apple.keylayout.US", "com.tencent.inputmethod.wetypetest"] {
            #expect(app.issue(version: version, sourceID: other) != nil)
        }
    }
    #expect(VoiceProfile.doubao.issue(version: "1.2.1", sourceID: "com.apple.keylayout.US") == nil)
}

@MainActor @Test func unsafeRecordedVoiceKeysDoNotReplaceThePreset() throws {
    try withVoice { hub, voice, defaults in
        for unsafe in [
            Shortcut(0), Shortcut(0, .maskShift), Shortcut(49), Shortcut(36), Shortcut(76),
            Shortcut(36, .maskCommand), Shortcut(8, .maskControl), Shortcut(51), Shortcut(53),
        ] {
            hub.save(unsafe, for: .dictate)
            #expect(hub.shortcutIssue != nil)
            #expect(voice.shortcut == .init(61))
        }
        defaults.set(try JSONEncoder().encode(Shortcut(36)), forKey: "voice.key.doubao")
        #expect(VoiceBridge(defaults: defaults).shortcut == .init(61))
    }
}

@MainActor @Test func independentProfilePersistenceAndActionRecording() throws {
    try withVoice { hub, voice, defaults in
        hub.save(Shortcut(54), for: .dictate)
        hub.selectVoice(.weType)
        #expect(voice.shortcut == .init(49, .maskSecondaryFn))
        hub.save(Shortcut(2, [.maskControl, .maskAlternate]), for: .dictate)
        voice.scope = .rex
        voice.recordingAction = true
        hub.save(Shortcut(13, [.maskControl, .maskShift]), for: .send)
        let restored = VoiceBridge(defaults: defaults)
        #expect(restored.profile == .weType)
        #expect(restored.shortcut == Shortcut(2, [.maskControl, .maskAlternate]))
        #expect(restored.mapping.binding(.send, in: .rex).custom == Shortcut(13, [.maskControl, .maskShift]))
        #expect(restored.mapping.binding(.send, in: .codex).action == .undo)
        restored.select(.doubao)
        #expect(restored.shortcut == .init(54))
    }
}

@MainActor @Test func appBoundariesAndInheritedActions() {
    #expect(VoiceScope(bundleID: "com.openai.codex") == .codex)
    #expect(VoiceScope(bundleID: "com.superlogical.rex") == .rex)
    #expect(VoiceScope(bundleID: "com.tencent.xinWeChatDual") == .wechat)
    #expect(VoiceScope(bundleID: "com.openai.codex.helper") == .general)
    #expect(VoiceScope(bundleID: nil) == .general)
    var mapping = VoiceMap()
    mapping.set(.init(action: .submit), for: .send, in: .general)
    #expect(mapping.binding(.send, in: .general).action == .undo)
    mapping.set(.init(action: .submit), for: .send, in: .codex)
    mapping.set(.init(action: .cancel), for: .send, in: .general)
    #expect(mapping.binding(.send, in: .wechat).action == .cancel)
    #expect(mapping.binding(.send, in: .codex).action == .submit)
    mapping.set(nil, for: .send, in: .codex)
    #expect(mapping.binding(.send, in: .codex).action == .cancel)
    mapping.set(.init(action: .interrupt), for: .undo, in: .wechat)
    #expect(mapping.binding(.undo, in: .wechat).action == .cancel)
    mapping.set(.init(action: .custom, custom: .init(36)), for: .undo, in: .rex)
    #expect(mapping.binding(.undo, in: .rex).action == .cancel)
}

@MainActor @Test func dispatchHonorsScopeMuteAndPermissionGuards() throws {
    try withVoice { _, voice, _ in
        voice.select(.custom)
        voice.scope = .codex
        voice.assign(.init(action: .submit), to: .send)
        voice.assign(.init(action: .disabled), to: .undo)
        var posted = [Shortcut]()
        @MainActor func run(_ gesture: TapAction, _ scope: VoiceScope, blocked: String? = nil) {
            voice.handle(
                gesture, target: scope, blocked: blocked,
                switchSource: { _ in
                    Issue.record("Unexpected input source switch")
                    return false
                }
            ) {
                posted.append($0); return true
            }
        }
        run(.dictate, .rex)
        run(.send, .rex)
        run(.send, .codex, blocked: "权限未就绪")
        run(.undo, .codex)
        run(.send, .codex)
        #expect(posted == [Shortcut.standard(.dictate), .init(6, .maskCommand), .init(36)])
        #expect(voice.count == 5)
    }
}

@MainActor @Test func practiceNeverDispatchesAnAssignedReturn() async throws {
    let name = "test.voice." + UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: name))
    defer { prefs.removePersistentDomain(forName: name) }
    let hub = Hub(defaults: prefs, voiceMode: true)
    let voice = try #require(hub.voice)
    hub.prepareControls { [] }
    hub.section = .practice
    voice.scope = .wechat
    voice.assign(.init(action: .submit), to: .dictate)
    hub.tap()
    try await Task.sleep(for: .milliseconds(470))
    #expect(hub.result == .dictate)
    #expect(voice.count == 0)
    #expect(voice.lastEvent == nil)
}

@MainActor @Test func voiceOnlyLabelReflectsEffectiveScope() {
    var mapping = VoiceMap()
    mapping.set(.init(action: .disabled), for: .send, in: .general)
    #expect(!mapping.voiceOnly(in: .rex))
    mapping.set(.init(action: .disabled), for: .undo, in: .rex)
    #expect(mapping.voiceOnly(in: .rex))
    #expect(!mapping.voiceOnly(in: .codex))
    mapping.set(.init(action: .cancel), for: .dictate, in: .rex)
    #expect(!mapping.voiceOnly(in: .rex))
}

@MainActor @Test func microphoneHelpIdentifiesTheDeviceAndCorrectSettingsPage() {
    let rx = "Wireless Mic Rx"
    let path = VoiceProfile.doubao.microphoneInstructions(rx)
    #expect(path.contains("语音输入 → 麦克风选择"))
    #expect(path.contains(rx))
    for profile in VoiceProfile.allCases {
        #expect(profile.microphoneInstructions(nil).contains("USB"))
        #expect(profile.microphoneInstructions("Receiver A").contains("Receiver A"))
    }
}

@MainActor @Test func singleSpeechOverridesEveryScopeWithoutRewritingSavedGestures() throws {
    try withVoice { hub, voice, defaults in
        #expect(!hub.singleSpeech)
        voice.scope = .codex
        voice.assign(.init(action: .submit), to: .send)
        voice.scope = .rex
        voice.assign(.init(action: .cancel), to: .dictate)
        let original = try #require(defaults.data(forKey: "voice.chords"))
        hub.singleSpeech = true
        voice.assign(.init(action: .redo), to: .dictate)
        for scope in VoiceScope.allCases {
            #expect(voice.mapping.voiceOnly(in: scope))
        }
        #expect(defaults.data(forKey: "voice.chords") == original)
        let reopened = Hub(defaults: defaults, voiceMode: true)
        #expect(reopened.singleSpeech)
        reopened.singleSpeech = false
        let restored = VoiceBridge(defaults: defaults)
        #expect(restored.mapping.binding(.send, in: .codex).action == .submit)
        #expect(restored.mapping.binding(.dictate, in: .rex).action == .cancel)
        #expect(restored.mapping.binding(.send, in: .wechat).action == .undo)
    }
}

@MainActor @Test func singleSpeechSuppressesEvenExplicitSubmissionAndInterruptBindings() throws {
    try withVoice { hub, voice, _ in
        voice.select(.custom)
        voice.scope = .codex
        voice.assign(.init(action: .submit), to: .send)
        voice.scope = .rex
        voice.assign(.init(action: .interrupt), to: .undo)
        hub.singleSpeech = true
        var posts = [Shortcut]()
        for (gesture, target) in [(TapAction.send, VoiceScope.codex), (.undo, .rex), (.dictate, .rex)] {
            voice.handle(gesture, target: target, blocked: nil, switchSource: { _ in false }) {
                posts.append($0)
                return true
            }
        }
        #expect(posts == [voice.shortcut])
    }
}

@MainActor @Test func practiceSeparatesSimulationFromHardwareAcrossPaneChanges() throws {
    try withVoice { hub, voice, defaults in
        hub.prepareControls { [] }
        hub.singleSpeech = true
        hub.section = .practice
        hub.tap()
        #expect(hub.result == .dictate)
        #expect(voice.practiceOrigin == "屏幕模拟")
        #expect(voice.lastHardwareTest == nil)
        voice.recordPractice(.dictate, from: .usb)
        #expect(voice.practiceOrigin == "USB 实体键")
        voice.recordPractice(.send, from: .preview)
        hub.section = .device
        #expect(voice.practiceOrigin == nil)
        #expect(voice.lastHardwareTest == "USB 实体键 · 单击")
        #expect(VoiceBridge(defaults: defaults).lastHardwareTest == nil)
        voice.resetPractice(disconnected: true)
        #expect(voice.lastHardwareTest == nil)
        #expect(voice.count == 0)
    }
}

@MainActor @Test func switchingToSingleSpeechClearsPracticeWithoutLateTimers() async throws {
    let name = "test.voice." + UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: name))
    defer { prefs.removePersistentDomain(forName: name) }
    let hub = Hub(defaults: prefs, voiceMode: true)
    hub.controlMode = .keyboard
    hub.prepareControls { .maskShift }
    hub.section = .practice
    hub.tap()
    #expect(hub.result == .undo)
    hub.singleSpeech = true
    #expect(hub.taps == 0)
    try await Task.sleep(for: .milliseconds(475))
    #expect(hub.result == nil)
    #expect(hub.voice?.count == 0)
}

@MainActor @Test func immediateUSBReleaseSwallowsExtraPulsesAndLateTimers() async throws {
    let input = Interaction()
    input.singlePress = true
    input.modifiers = { [] }
    var actions = [TapAction]()
    input.onResult = { action, focus in
        #expect(focus == nil)
        actions.append(action)
    }
    input.usb(true, at: uptimeMS())
    #expect(actions.isEmpty)
    input.usb(false, at: uptimeMS())
    #expect(actions == [.dictate])
    input.usb(true, at: uptimeMS())
    input.usb(false, at: uptimeMS())
    try await Task.sleep(for: .milliseconds(550))
    #expect(actions == [.dictate])
    #expect(!input.isPending)
}

@MainActor @Test func immediateBluetoothNeedsCheckedRelease() async throws {
    for interrupted in [false, true] {
        let input = Interaction()
        input.singlePress = true
        input.modifiers = { [] }
        var actions = [TapAction]()
        input.onResult = { action, _ in actions.append(action) }
        input.receive(.button(pressed: false, milliseconds: 110), arrived: uptimeMS())
        input.receive(.button(pressed: true, milliseconds: 220), arrived: uptimeMS())
        try await Task.sleep(for: .milliseconds(110))
        if interrupted {
            input.receive(.discontinuity(milliseconds: 330), arrived: uptimeMS())
        }
        input.receive(.button(pressed: false, milliseconds: 330), arrived: uptimeMS())
        #expect(actions == (interrupted ? [] : [.dictate]))
    }
}

@MainActor @Test func voiceActionPresetsAreBalancedAndScoped() {
    let scopes = VoiceScope.allCases
    #expect(scopes.filter { VoiceAction.submit.allowed(in: $0) } == [.codex, .wechat])
    #expect(scopes.filter { VoiceAction.interrupt.allowed(in: $0) } == [.rex])
    for action in VoiceAction.allCases {
        guard let key = action.key else { continue }
        let events = Focus.events(for: key, deviceFlags: true)
        #expect(!events.isEmpty)
        #expect(events.last?.flags.isEmpty == true)
        #expect(key.strokes.filter(\.pressed).map(\.key) == key.strokes.filter { !$0.pressed }.reversed().map(\.key))
    }
}

@MainActor @Test func mini2RecognizesOnlyPlainCommandAndShiftPress() {
    let cases: [(CGEventFlags, TapAction?)] = [
        ([], .dictate), (.maskCommand, .send), (.maskShift, .undo),
        (.maskControl, nil), (.maskAlternate, nil), (.maskSecondaryFn, nil),
        ([.maskCommand, .maskShift], nil), ([.maskAlternate, .maskCommand], nil),
    ]
    for (flags, expected) in cases {
        let input = Interaction()
        input.singlePress = true
        input.modifiers = { flags }
        var actions = [TapAction]()
        input.onResult = { slot, _ in actions.append(slot) }
        // A triple burst of USB edges must never be decoded as extra actions.
        for _ in 0..<3 {
            input.usb(true, at: uptimeMS())
            input.usb(false, at: uptimeMS())
        }
        #expect(actions == expected.map { [$0] } ?? [])
        #expect(!input.isPending)
    }
}

@MainActor @Test func mini2ReadsModifiersAtFirstEdgeAndIgnoresPartialPress() {
    let input = Interaction()
    input.singlePress = true
    var flags = CGEventFlags.maskCommand
    input.modifiers = { flags }
    var actions = [TapAction]()
    input.onResult = { slot, _ in actions.append(slot) }
    input.usb(false, at: uptimeMS())
    input.usb(true, at: uptimeMS())
    #expect(actions.isEmpty)
    flags = []
    input.usb(false, at: uptimeMS())
    #expect(actions == [.send])
    input.reset(.fast)
    input.usb(true, at: uptimeMS())
    input.cancel()
    input.usb(false, at: uptimeMS())
    #expect(actions == [.send])
}

@MainActor @Test func focusGuardAllowsOnlyOneModifierRelease() {
    let original = [UInt32](repeating: 1, count: 7)
    var released = original
    released[5] += 1
    #expect(Focus.isOnlyRelease(original, released))
    #expect(!Focus.isOnlyRelease(original, original))
    for index in released.indices {
        var changed = released
        changed[index] += 1
        #expect(!Focus.isOnlyRelease(original, changed))
    }
    #expect(!Focus.isOnlyRelease([], []))
}

@MainActor @Test func legacyMultiPressActionsDoNotBecomeModifierShortcuts() throws {
    try withVoice { _, _, defaults in
        var legacy = VoiceMap()
        legacy.set(.init(action: .redo), for: .dictate, in: .rex)
        legacy.set(.init(action: .submit), for: .send, in: .codex)
        legacy.set(.init(action: .interrupt), for: .undo, in: .rex)
        let data = try JSONEncoder().encode(legacy)
        defaults.set(data, forKey: "voice.map")
        let voice = VoiceBridge(defaults: defaults)
        #expect(voice.mapping.binding(.dictate, in: .rex).action == .redo)
        #expect(voice.mapping.binding(.send, in: .codex).action == .undo)
        #expect(voice.mapping.binding(.undo, in: .rex).action == .cancel)
        voice.assign(.init(action: .disabled), to: .send)
        #expect(defaults.data(forKey: "voice.map") == data)
        #expect(VoiceBridge(defaults: defaults).mapping.binding(.send, in: .codex).action == .disabled)
    }
}

@MainActor @Test func dockPreferenceAndPracticeSessionAreIndependent() throws {
    try withVoice { hub, _, defaults in
        #expect(!hub.dockVisible)
        hub.setDock(true) { $0 == .regular }
        #expect(hub.dockVisible)
        #expect(Hub(defaults: defaults, voiceMode: true).dockVisible)
        hub.setDock(false) { $0 == .accessory }
        hub.section = .practice
        let relaunched = Hub(defaults: defaults, voiceMode: true)
        #expect(!relaunched.dockVisible)
        #expect(relaunched.section == .device)
        #expect(!relaunched.practicing)
        relaunched.setDock(true) { _ in false }
        #expect(relaunched.notice != nil)
        #expect(!defaults.bool(forKey: "voice.dock"))
        relaunched.setDock(true) { $0 == .regular }
        #expect(defaults.bool(forKey: "voice.dock"))
        #expect(!Hub(defaults: defaults, voiceMode: false).dockVisible)
    }
}

@MainActor @Test func bluetoothDriverRequiresAnExecutableInTheBundledComponent() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let driver = root.appendingPathComponent("DictationInput.driver")
    let executable = driver.appendingPathComponent("Contents/MacOS/DictationInput")
    try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(VoiceAudio.driver(in: nil) == nil)
    #expect(VoiceAudio.driver(in: root) == nil)
    try Data().write(to: executable)
    #expect(VoiceAudio.driver(in: root) == nil)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    #expect(VoiceAudio.driver(in: root)?.path == driver.path)
}

@MainActor @Test func screenSimulationIsImmediateAndNeverChangesTheNextHardwarePress() throws {
    try withVoice { hub, voice, _ in
        hub.controlMode = .keyboard
        hub.prepareControls { .maskAlternate }
        hub.section = .practice
        hub.tap(simulating: .maskShift)
        #expect(hub.result == .undo)
        hub.tap(simulating: .maskCommand)
        #expect(hub.result == .send)
        hub.tap(simulating: [])
        #expect(hub.result == .dictate)
        #expect(voice.lastHardwareTest == nil)
        #expect(voice.count == 0)
        let control = Interaction()
        control.singlePress = true
        control.modifiers = { [] }
        var slots = [TapAction]()
        var progress = [Int]()
        control.onResult = { slot, _ in slots.append(slot) }
        control.onProgress = { progress.append($0) }
        control.previewTap(simulating: .maskCommand)
        control.usb(true, at: uptimeMS())
        control.usb(false, at: uptimeMS())
        #expect(slots == [.send, .dictate])
        #expect(progress.contains(TapAction.send.rawValue))
        #expect(progress.last == 0)
    }
}


@MainActor @Test func practiceDisplaysOnlyConfirmedHardwareTriggers() throws {
    try withVoice { hub, voice, _ in
        hub.prepareControls { [] }
        hub.section = .practice
        hub.tap(simulating: [])
        #expect(voice.hardwarePresses == 0)
        voice.recordPractice(.dictate, from: .usb)
        hub.tap(simulating: [])
        #expect(voice.hardwarePresses == 1)
        voice.recordPractice(.dictate, from: .usb)
        #expect(voice.hardwarePresses == 2)
        #expect(voice.count == 0)
        hub.section = .device
        #expect(voice.hardwarePresses == 0)
        #expect(voice.lastHardwareTest == "USB 实体键 · 单击")
    }
}

@MainActor @Test func keyboardModeAndHardwareModeHaveSeparateStoredPreferences() throws {
    try withVoice { hub, voice, preferences in
        #expect(hub.controlMode == .physical)
        hub.controlMode = .keyboard
        #expect(Hub(defaults: preferences, voiceMode: true).controlMode == .keyboard)
        hub.controlMode = .physical
        hub.preference = .bluetooth
        #expect(hub.controlMode == .keyboard)
        hub.preference = .usb
        #expect(hub.controlMode == .physical)
        hub.controlMode = .speech
        #expect(voice.singleSpeech)
        #expect(Hub(defaults: preferences, voiceMode: true).controlMode == .speech)
        hub.controlMode = .physical
        #expect(!voice.singleSpeech)
    }
}

@MainActor @Test func undoOfferRequiresBothAudioEdgesAndAnInsertion() {
    var gate = SpeechUndoGate()
    gate.start(length: 6, at: 0)
    gate.audio(true, at: 150)
    gate.end(at: 5100)
    gate.audio(false, at: 5200)
    let noGrowth = gate.check(length: 6, at: 5850)
    let available = gate.check(length: 15, at: 6060)
    let accepted = gate.consume(length: 15, at: 8400)
    let repeated = gate.consume(length: 15, at: 8401)
    #expect(!noGrowth && available)
    #expect(accepted && !repeated)
    #expect(gate.phase == .idle)
}

@MainActor @Test func undoOfferRejectsMissingAccessLateEventsAndChangedLength() {
    var gate = SpeechUndoGate()
    gate.start(length: 10, at: 0)
    gate.end(at: 200)
    #expect(gate.phase == .idle)
    gate.start(length: 10, at: 0)
    gate.audio(true, at: 3501)
    #expect(gate.phase == .idle)
    gate.start(length: 10, at: 0)
    gate.audio(true, at: 200)
    gate.audio(false, at: 500)
    #expect(gate.phase == .idle)
    for (length, time) in [(nil as Int?, 2500), (14, 2500), (15, 5000)] {
        gate.start(length: 10, at: 0)
        gate.audio(true, at: 25)
        gate.end(at: 1100)
        gate.audio(false, at: 1200)
        let available = gate.check(length: 15, at: 2000)
        let accepted = gate.consume(length: length, at: time)
        #expect(available && !accepted)
        #expect(gate.phase == .idle)
    }
}

@MainActor @Test func undoOfferDefaultsToPhysicalVoiceAndPreservesSpeechBindings() throws {
    try withVoice { hub, voice, preferences in
        #expect(hub.controlMode == .physical)
        #expect(voice.offerUndo)
        let restored = VoiceBridge(defaults: preferences)
        #expect(restored.offerUndo)
        #expect(restored.mapping.binding(.dictate, in: .general).action == .voice)
        hub.prepareControls { [] }
        hub.section = .practice
        hub.tap(simulating: [])
        hub.tap(simulating: [])
        #expect(voice.count == 0)
        #expect(voice.hardwarePresses == 0)
    }
}

@MainActor @Test func undoOfferRemembersExplicitOptOutAfterRelaunch() throws {
    try withVoice { _, voice, preferences in
        voice.offerUndo = false
        let restored = VoiceBridge(defaults: preferences)
        #expect(!restored.offerUndo)
        restored.offerUndo = true
        #expect(VoiceBridge(defaults: preferences).offerUndo)
    }
}

@MainActor @Test func mini2MeshIncludesMovingRightButtonAndAllLightingSamples() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let folder = root.appendingPathComponent("Resources/Mini2/Practice")
    let data = try Data(contentsOf: folder.appendingPathComponent("Transmitter.mesh"))
    let original = try Data(contentsOf: root.appendingPathComponent("Resources/Practice/Transmitter.mesh"))
    #expect(MicGraphics.rightButton(in: data))
    #expect(!MicGraphics.rightButton(in: original))
    #expect(!MicGraphics.rightButton(in: Data()))
    #expect(data.count.isMultiple(of: 24))
    #expect(data.count < 512 * 1024)
    let cap = data.withUnsafeBytes { raw in
        raw.bindMemory(to: SIMD4<Int16>.self).filter { $0.w != 0 }
    }
    #expect(!cap.isEmpty)
    #expect(cap.allSatisfy { $0.x > 0 && $0.w == 1 })
    for name in PracticePose.textures {
        let path = folder.appendingPathComponent(name + ".png")
        let bytes = try Data(contentsOf: path)
        #expect(bytes.starts(with: [137,80,78,71,13,10,26,10]))
    }
}
