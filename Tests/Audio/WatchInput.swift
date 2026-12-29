// Read-only. Reports the aggregate running state of our input and elapsed
// time. Does not start IO, ask for TCC, inspect processes or read samples.
import CoreAudio
import Foundation

let uid = "local.dji-vibe-mic.input.v2"
guard let device = try AudioHardwareSystem.shared.devices.first(where: { (try? $0.uid) == uid }) else {
    print("The virtual input is not loaded.")
    exit(2)
}
let start = ProcessInfo.processInfo.systemUptime
let seconds = Double(CommandLine.arguments.dropFirst().first ?? "60") ?? 0
guard (1...3600).contains(seconds) else { exit(2) }
var key = AudioObjectPropertyAddress(
    mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
    mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
func report() {
    let elapsed = ProcessInfo.processInfo.systemUptime - start
    let running = (try? device.isRunningInAProcess).map { $0 ? "in use" : "idle" } ?? "unavailable"
    print(String(format: "%8.3f s   %@", elapsed, running))
    fflush(stdout)
}
let listener: AudioObjectPropertyListenerBlock = { _, _ in report() }
guard AudioObjectAddPropertyListenerBlock(device.id, &key, .main, listener) == noErr else { exit(1) }
report()
RunLoop.main.run(until: Date().addingTimeInterval(seconds))
report()
AudioObjectRemovePropertyListenerBlock(device.id, &key, .main, listener)
