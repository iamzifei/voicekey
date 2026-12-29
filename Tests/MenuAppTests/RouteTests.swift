import AVFoundation
import MicAudio
import RemoteCore
import Testing
@testable import MenuApp

private let receiver = Receiver(uid: "usb-fixture", name: "Wireless Mic Rx")
private let ready = AudioRoutes.Snapshot(
    virtualID: 17, virtualWritable: true, virtualRunning: true, receiver: receiver, component: .ready)

@Test func onlyAnExplicitReaderCanStartAudio() {
    for enabled in [true, false] {
        for running in [true, false] {
            for writable in [true, false] {
                for bt in [true, false] {
                    for attached in [true, false] {
                        for permitted in [true, false] {
                            for preference in Preference.allCases {
                                var snapshot = ready
                                snapshot.virtualRunning = running
                                snapshot.virtualWritable = writable
                                let route = snapshot.route(
                                    preference: preference, bluetoothLive: bt,
                                    usbAttached: attached, microphoneAllowed: permitted, enabled: enabled)
                                let demanded = enabled && running && writable
                                if !demanded { #expect(route == nil) }
                                if let route {
                                    #expect(route.device == 17)
                                    switch route.source {
                                    case .bluetooth:
                                        #expect(bt && preference != .usb)
                                    case .usb(let device):
                                        #expect(device == receiver)
                                        #expect(attached && permitted && preference != .bluetooth)
                                        #expect(!bt || preference == .usb)
                                    }
                                }
                                if demanded {
                                    let possible =
                                        (bt && preference != .usb)
                                        || (attached && permitted && preference != .bluetooth)
                                    #expect((route != nil) == possible)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Test func fallbackStaysOnTheSameVirtualDevice() {
    var route = ready
    let bt = AudioRoute(device: 17, source: .bluetooth)
    let usb = AudioRoute(device: 17, source: .usb(receiver))
    func current(_ online: Bool) -> AudioRoute? {
        route.route(
            preference: .automatic, bluetoothLive: online, usbAttached: true,
            microphoneAllowed: true, enabled: true)
    }
    #expect(current(true) == bt)
    route.hfpRunning = true
    #expect(current(true) == usb)
    route.hfpRunning = false
    #expect(current(false) == usb)
    route.receiver = nil
    #expect(current(false) == nil)
    route.receiver = receiver
    #expect(current(false) == usb)
    #expect(current(true) == bt)
    route.virtualRunning = false
    #expect(current(true) == nil)
    route.virtualRunning = true
    route.virtualID = nil
    #expect(current(true) == nil)
}

@Test func onlyReceiverNamesMatch() {
    #expect(Receiver.matches("Wireless Mic Rx"))
    #expect(Receiver.matches("DJI Mic Mini"))
    #expect(!Receiver.matches("MacBook Air Microphone"))
    #expect(!Receiver.matches("Virtual Wireless Mic Rx"))
    #expect(!Receiver.matches("听写麦克风"))
    #expect(!Receiver.matches("DJI Mic Mini 2 - 123"))
}

@Test func unknownOrStaleDriversFailClosedEvenIfCoreAudioHasTheUID() {
    let checks: [(InputComponent.Disk, Bool, String?, Bool, InputComponent)] = [
        (.missing, true, VM_DRIVER_VERSION, true, .missing),
        (.damaged, true, VM_DRIVER_VERSION, true, .damaged),
        (.mismatch, true, VM_DRIVER_VERSION, true, .mismatch),
        (.installed, false, nil, false, .unloaded),
        (.installed, true, "2.0.0", true, .stale),
        (.installed, true, nil, true, .stale),
        (.installed, true, VM_DRIVER_VERSION, false, .unavailable),
        (.installed, true, VM_DRIVER_VERSION, true, .ready),
    ]
    for (disk, loaded, version, writable, expected) in checks {
        var snapshot = ready
        snapshot.component = InputComponent.resolve(disk: disk, loaded: loaded, version: version, writable: writable)
        #expect(snapshot.component == expected)
        for bluetooth in [true,false] {
            let route = snapshot.route(preference: .automatic, bluetoothLive: bluetooth, usbAttached: true,
                                      microphoneAllowed: true, enabled: true)
            #expect((route != nil) == (expected == .ready))
        }
    }
}
