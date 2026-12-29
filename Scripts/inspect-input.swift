import AVFoundation
import CoreAudio
import Foundation

// Read only the virtual input's public properties. This never starts IO.
let uid = "local.dji-vibe-mic.input.v2"
let name = "听写麦克风"
let devices = try AudioHardwareSystem.shared.devices.filter { (try? $0.uid) == uid }
guard let device = devices.first, devices.count == 1 else {
    print("No unique virtual input in Core Audio. Check installation and loading.")
    exit(2)
}
func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress
{
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}
func flag(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32? {
    var key = address(selector, scope)
    var result: UInt32 = 0
    var bytes = UInt32(MemoryLayout<UInt32>.size)
    guard AudioObjectGetPropertyData(device.id, &key, 0, nil, &bytes, &result) == noErr else { return nil }
    return result
}
var versionKey = address(0x766d7672, kAudioObjectPropertyScopeGlobal)
var versionValue: Unmanaged<CFString>?
var versionSize = UInt32(MemoryLayout.size(ofValue: versionValue))
var version: String?
if AudioObjectHasProperty(device.id, &versionKey),
    AudioObjectGetPropertyData(device.id, &versionKey, 0, nil, &versionSize, &versionValue) == noErr
{
    version = versionValue?.takeRetainedValue() as String?
}
print("Loaded driver: " + (version ?? "unknown"))
let input = try device.inputStreamConfiguration
let output = try device.outputStreamConfiguration
let mode = try device.transportType
let writable = try device.isPropertySettable(address: address(0x70636d32, kAudioObjectPropertyScopeGlobal))
let canBeInput = flag(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeInput)
let canBeOutput = flag(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput)
let canBeSystem = flag(kAudioDevicePropertyDeviceCanBeDefaultSystemDevice, kAudioObjectPropertyScopeOutput)
let running = try device.isRunningInAProcess
let rate = try device.nominalSampleRate
let displayed = try device.name
print("\(displayed) · \(Int(rate)) Hz · \(input.count) input / \(output.count) output · running \(running)")
print("PCM property settable: \(writable)")
print(
    "Eligible as default input / output / system: \(canBeInput as Any) / \(canBeOutput as Any) / \(canBeSystem as Any)"
)
// Resolve just this UID. Do not select it, open the input or enumerate other microphones.
let captureVisible = AVCaptureDevice(uniqueID: uid)?.hasMediaType(.audio) == true
print("AVFoundation can resolve the input: \(captureVisible)")
if let target = CommandLine.arguments.dropFirst().first, version != target {
    print("Loaded version differs. Restart your Mac when convenient.")
    exit(3)
}
guard captureVisible, displayed == name, input.count == 1, output.isEmpty, rate == 48000,
    mode == kAudioDeviceTransportTypeVirtual, writable, canBeInput == 0,
    canBeOutput == 0, canBeSystem == 0
else { exit(1) }
