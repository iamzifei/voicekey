import CoreAudio
import Foundation
import MicAudio
import RemoteCore

/// A hardware identity. Never resolve the receiver through the current default.
nonisolated struct Receiver: Equatable, Sendable {
    let uid: String
    let name: String

    static func matches(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return name == "wireless mic rx" || MiniName.matches(name)
    }
}

nonisolated struct AudioRoute: Equatable, Sendable {
    enum Source: Equatable, Sendable { case bluetooth, usb(Receiver) }
    let device: AudioDeviceID
    let source: Source
}

/// Only observes device inventory and whether the OS is actually running IO.
/// There are no default-device selectors, setters, or restore operations here.
final class AudioRoutes {
    private var component = ComponentCache()
    private let system = AudioHardwareSystem.shared
    private var observing: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var watched: Set<AudioObjectID> = []
    var onChange: () -> Void = {}
    var onRestart: () -> Void = {}
    var observingAll: Bool { observing.count == watched.count + 2 }

    nonisolated struct Snapshot: Equatable, Sendable {
        var virtualID: AudioDeviceID?
        var virtualWritable = false
        var virtualRunning = false
        var receiver: Receiver?
        var receiverRunning = false
        var hfpRunning = false
        var component: InputComponent = .missing
        var inputReady: Bool { component == .ready && virtualID != nil && virtualWritable }
        var bluetoothAvailable: Bool { inputReady && !hfpRunning }

        /// An open button channel is useful even with no audio client.
        /// An audio client conversely does not need HID or Accessibility access.
        func route(
            preference: Preference, bluetoothLive: Bool, usbAttached: Bool, microphoneAllowed: Bool,
            enabled: Bool
        ) -> AudioRoute? {
            guard enabled, virtualRunning, inputReady, let virtualID else { return nil }
            if preference != .usb, bluetoothLive, !hfpRunning {
                return AudioRoute(device: virtualID, source: .bluetooth)
            }
            if preference != .bluetooth, usbAttached, microphoneAllowed, let receiver {
                return AudioRoute(device: virtualID, source: .usb(receiver))
            }
            return nil
        }
    }

    private(set) var state = Snapshot()

    private func observe(_ id: AudioObjectID, selector: AudioObjectPropertySelector) {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, !self.observing.isEmpty else { return }
                if selector == kAudioHardwarePropertyServiceRestarted {
                    self.stop()
                    self.onRestart()
                } else {
                    self.onChange()
                }
            }
        }
        if AudioObjectAddPropertyListenerBlock(id, &address, .main, listener) == noErr {
            observing.append((id, address, listener))
        }
    }

    func stop() {
        for (id, var address, listener) in observing {
            AudioObjectRemovePropertyListenerBlock(id, &address, .main, listener)
        }
        observing.removeAll()
        watched = []
    }

    func update(observeChanges: Bool, force: Bool = false) {
        // Fail closed on loss of the audio service. An old route must not
        // retain a decoder or a capture session after its device disappears.
        let devices = (try? system.devices) ?? []
        let matches = devices.filter {
            (try? $0.transportType) == kAudioDeviceTransportTypeVirtual && (try? $0.uid) == VM_DEVICE_UID
        }
        let virtual = matches.count == 1 ? matches.first : nil
        let receivers: [(Receiver, AudioHardwareDevice)] = devices.compactMap { device in
            guard (try? device.transportType) == kAudioDeviceTransportTypeUSB,
                let name = try? device.name, Receiver.matches(name),
                let uid = try? device.uid, !uid.isEmpty,
                (try? device.inputStreamConfiguration.isEmpty) == false
            else { return nil }
            return (Receiver(uid: uid, name: name), device)
        }
        let hfp = devices.filter {
            guard let transport = try? $0.transportType,
                [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport),
                let name = try? $0.name
            else { return false }
            return MiniName.matches(name)
        }
        var updated = Snapshot()
        if let virtual {
            updated.virtualID = virtual.id
            let address = AudioObjectPropertyAddress(
                mSelector: AudioObjectPropertySelector(VM_PCM), mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            updated.virtualWritable = (try? virtual.isPropertySettable(address: address)) == true
            updated.virtualRunning = (try? virtual.isRunningInAProcess) == true
        }
        // Observe whether a client is using the receiver. No capture session,
        // level meter, or access to the transcribed audio is needed.
        let receiver = receivers.count == 1 ? receivers.first : nil
        updated.receiver = receiver?.0
        updated.receiverRunning = (try? receiver?.1.isRunningInAProcess) == true
        updated.hfpRunning = hfp.contains { (try? $0.isRunningInAProcess) == true }
        updated.component = InputComponent.resolve(
            disk: component.disk(force: force), loaded: virtual != nil,
            version: virtual.flatMap { InputComponent.loadedVersion($0.id) }, writable: updated.virtualWritable)
        let watch = Set(hfp.map(\.id) + [virtual?.id, receiver?.1.id].compactMap { $0 })
        if !observeChanges {
            stop()
        } else if !observingAll || watch != watched {
            stop()
            watched = watch
            observe(system.id, selector: kAudioHardwarePropertyDevices)
            observe(system.id, selector: kAudioHardwarePropertyServiceRestarted)
            for id in watch { observe(id, selector: kAudioDevicePropertyDeviceIsRunningSomewhere) }
        }
        state = updated
    }
}

nonisolated enum MiniName {
    static func matches(_ name: String) -> Bool {
        let label = name.lowercased().trimmingCharacters(in: .whitespaces)
        for prefix in ["dji mic mini", "djimicmini"] where label.hasPrefix(prefix) {
            let rest = label.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            return rest.isEmpty || rest.hasPrefix("-") || rest.hasPrefix("_") || rest.hasPrefix("(")
        }
        return false
    }
}
