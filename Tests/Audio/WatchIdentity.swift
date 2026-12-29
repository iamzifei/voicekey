// Observe default selections by UID across a planned OS audio service
// transition. UIDs are compared in memory only. No device names or IO.
import CoreAudio
import Foundation

private let system = AudioHardwareSystem.shared
private func identities() -> [String]? {
    guard let input = try? system.defaultInputDevice?.uid,
        let output = try? system.defaultOutputDevice?.uid,
        let sound = try? system.defaultSoundEffectsDevice?.uid
    else { return nil }
    return [input, output, sound]
}

guard let seconds = Int(CommandLine.arguments.dropFirst().first ?? "60"),
    (1...3600).contains(seconds), let baseline = identities()
else { exit(2) }
print("Observing the three default device UIDs in memory")
var unavailable = 0
var changes = Set<Int>()
for _ in 0..<(seconds * 4) {
    Thread.sleep(forTimeInterval: 0.25)
    if let current = identities() {
        for i in baseline.indices where baseline[i] != current[i] { changes.insert(i) }
    } else {
        unavailable += 1
    }
}
let stable = identities() == baseline
print("Unavailable samples: \(unavailable). Changed selections: \(changes.count). Final selection matches: \(stable)")
if !changes.isEmpty || !stable { exit(1) }
