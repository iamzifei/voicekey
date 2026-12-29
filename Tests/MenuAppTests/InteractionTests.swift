import Foundation
import Testing
import RemoteCore
@testable import MenuApp

@Test func originalTransmitterNamesOnly() {
    #expect(MiniName.matches("DJI Mic Mini - 82C069"))
    #expect(MiniName.matches("DJIMicMini-123ABC"))
    #expect(MiniName.matches("DJI Mic Mini"))
    #expect(!MiniName.matches("DJI Mic Mini 2 - 123456"))
    #expect(!MiniName.matches("DJI Mic Mini 2S - 123456"))
    #expect(!MiniName.matches("other DJI Mic Mini"))
}

@MainActor @Test func offlinePracticeRemainsIsolated() async throws {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { action, focus in
        #expect(focus == nil)
        fired.append(action)
    }
    control.canSend = { true }  // Synthetic clicks never take a real snapshot.
    for index in 1...3 {
        control.previewTap()
        control.receive(.button(pressed: false, milliseconds: index * 110), arrived: uptimeMS())
        try await Task.sleep(for: .milliseconds(124))
    }
    try await Task.sleep(for: .milliseconds(360))
    #expect(fired == [.undo])
}

@MainActor @Test func usbCancelWhileAwaitingThirdTap() async throws {
    let control = Interaction()
    var fired = false
    control.onResult = { _, _ in fired = true }
    for _ in 0..<2 {
        control.usb(true, at: uptimeMS())
        control.usb(false, at: uptimeMS())
        try await Task.sleep(for: .milliseconds(142))
    }
    control.cancel()
    try await Task.sleep(for: .milliseconds(580))
    #expect(!fired)
}

@MainActor @Test func switchingTransportsDropsPendingSequence() async throws {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { action, _ in fired.append(action) }
    control.receive(.button(pressed: false, milliseconds: 110), arrived: uptimeMS())
    control.receive(.button(pressed: true, milliseconds: 220), arrived: uptimeMS())
    control.receive(.button(pressed: false, milliseconds: 330), arrived: uptimeMS())
    control.reset(.normal)
    for _ in 0..<2 {
        control.usb(true, at: uptimeMS())
        control.usb(false, at: uptimeMS())
        try await Task.sleep(for: .milliseconds(112))
    }
    try await Task.sleep(for: .milliseconds(550))
    #expect(fired.isEmpty)
}

@MainActor @Test func timeoutsNeverPlayBackActions() {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { action, _ in fired.append(action) }
    for (index, bit) in "010010000000".enumerated() {
        let signal = Radio.Signal.button(pressed: bit == "1", milliseconds: 110 * (index + 1))
        control.receive(signal, arrived: uptimeMS() - (index == 5 ? 300 : 0))
    }
    #expect(fired.isEmpty)
}

@MainActor @Test func reconnectionAtTheTailOfATriple() {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { gesture, _ in fired.append(gesture) }
    control.reset(.normal, changedDevice: true)
    for (index, bit) in "010010000000".enumerated() {
        let signal = Radio.Signal.button(pressed: bit == "1", milliseconds: 110 * (index + 1))
        control.receive(signal, arrived: uptimeMS())
    }
    #expect(fired.isEmpty)
}

@MainActor @Test func staleFirstPressCannotBecomeDouble() {
    let control = Interaction()
    var fired: [TapAction] = []
    control.onResult = { gesture, _ in fired.append(gesture) }
    for (index, bit) in "100100100000000".enumerated() {
        // The radio clock may have been running for minutes before the app
        // became active. Don't compare it directly to the host's uptime.
        let signal = Radio.Signal.button(pressed: bit == "1", milliseconds: 400_000 + 110 * index)
        control.receive(signal, arrived: uptimeMS() - (index == 0 ? 600 : 0))
    }
    #expect(fired.isEmpty)
}

@MainActor @Test func bluetoothRequiresWritableVirtualInputAndFreeRadio() {
    var route = AudioRoutes.Snapshot()
    route.virtualID = 37
    #expect(!route.bluetoothAvailable)
    route.virtualWritable = true
    #expect(!route.bluetoothAvailable)
    route.component = .ready
    #expect(route.bluetoothAvailable)
    route.hfpRunning = true
    #expect(!route.bluetoothAvailable)
    route.hfpRunning = false
    route.virtualID = nil
    #expect(!route.bluetoothAvailable)
}

@MainActor @Test func settingsPersistIndependently() throws {
    let domain = "test.dji-vibe-mic." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let first = Hub(defaults: defaults)
    first.pace = .fast
    first.preference = .usb
    first.save(Shortcut(13, [.maskControl, .maskShift]), for: .send)
    let second = Hub(defaults: defaults)
    #expect(second.pace == .fast)
    #expect(second.preference == .usb)
    #expect(second.bindings[.send].key == 13)
    #expect(second.bindings[.undo] == Shortcut.standard(.undo))
    #expect(second.bindings[.dictate] == Shortcut.standard(.dictate))
    second.resetBindings()
    #expect(Hub(defaults: defaults).bindings[.send] == Shortcut.standard(.send))
}

@MainActor @Test func reopeningSettingsRestoresPaneWithoutArmingTheTestButton() throws {
    let domain = "test.dji-vibe-mic." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    defaults.set(true, forKey: "paused")
    let hub = Hub(defaults: defaults)
    #expect(hub.paused)
    #expect(hub.status == "已暂停")
    #expect(hub.hint == nil)
    #expect(!hub.showUSB && !hub.showTransmitterPicker)
    let height = hub.settingsSize.height
    hub.preference = .usb
    #expect(hub.showUSB && hub.settingsSize.height > height)
    hub.section = .shortcuts
    hub.editing = .send
    hub.section = .practice
    #expect(hub.editing == nil && hub.practicing)
    let reopened = Hub(defaults: defaults)
    #expect(reopened.section == .practice)
    #expect(!reopened.practicing)
    #expect(reopened.paused && !reopened.ready)
    #expect(reopened.stream == nil)
}

@MainActor @Test func validButBackloggedBluetoothCannotSend() {
    let control = Interaction()
    var results = [TapAction]()
    control.onResult = { action, _ in results.append(action) }
    // Every report is logically valid, but a half-second sequence arrived
    // in one scheduler turn. Do not replay the past as a fresh double.
    let stamp = uptimeMS()
    for (index, bit) in "0100100000000".enumerated() {
        control.receive(.button(pressed:bit == "1",milliseconds:110*(index+1)),arrived:stamp)
    }
    #expect(results.isEmpty)
    #expect(!control.isPending)
}

@MainActor @Test func ambiguousTransmittersDoNotTakeControl() {
    #expect(Bluetooth.choose(connected:["a","b"],preferred:"",pinned:nil) == nil)
    #expect(Bluetooth.choose(connected:["a"],preferred:"",pinned:nil) == "a")
    #expect(Bluetooth.choose(connected:["b"],preferred:"",pinned:"a") == nil)
    #expect(Bluetooth.choose(connected:["b","a"],preferred:"",pinned:"a") == "a")
    #expect(Bluetooth.choose(connected:["b","a"],preferred:"b",pinned:"a") == "b")
    #expect(Bluetooth.choose(connected:["a"],preferred:"b",pinned:nil) == nil)
}

@MainActor @Test func instanceLockHasOneOwnerAndSurvivesRelaunch() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:folder) }
    var first:Instance? = Instance(directory:folder)
    let second = Instance(directory:folder)
    #expect(first?.acquire() == true)
    #expect(!second.acquire())
    first = nil
    #expect(second.acquire())
}

@MainActor @Test func diagnosticsContainNoPersonalOrHardwareIdentifiers() {
    let domain = "test.safe."+UUID().uuidString
    let prefs = UserDefaults(suiteName:domain)!
    defer { prefs.removePersistentDomain(forName:domain) }
    prefs.set("PRIVATE_IDENTIFIER",forKey:"transmitter")
    let hub = Hub(defaults:prefs)
    let report = hub.diagnosticSummary
    #expect(report.contains("Retries 0"))
    #expect(!report.contains("PRIVATE_IDENTIFIER"))
    #expect(!report.contains("/Users/"))
    #expect(!report.contains("http"))
    #expect(report.split(separator:"\n").count == 5)
}
