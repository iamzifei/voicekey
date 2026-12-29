import CoreAudio
import Foundation
import MicAudio
import Security

/// Disk and Core Audio are separate sources of truth. The system may still
/// have the previous plug-in mapped after an upgrade, or none after setup.
nonisolated enum InputComponent: String, Sendable {
    case missing = "组件缺失"
    case damaged = "组件损坏"
    case mismatch = "版本不匹配"
    case unloaded = "待加载"
    case stale = "待重新加载"
    case unavailable = "不可用"
    case ready = "待机"

    enum Disk: Equatable { case missing, damaged, mismatch, installed }

    static func resolve(disk: Disk, loaded: Bool, version: String?, writable: Bool) -> Self {
        switch disk {
        case .missing: return .missing
        case .damaged: return .damaged
        case .mismatch: return .mismatch
        case .installed:
            guard loaded else { return .unloaded }
            guard version == VM_DRIVER_VERSION else { return .stale }
            return writable ? .ready : .unavailable
        }
    }

    static func loadedVersion(_ id: AudioObjectID) -> String? {
        var key = AudioObjectPropertyAddress(
            mSelector: AudioObjectPropertySelector(VM_VERSION), mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var count = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectHasProperty(id, &key),
            AudioObjectGetPropertyData(id, &key, 0, nil, &count, &value) == noErr,
            count == MemoryLayout.size(ofValue: value)
        else { return nil }
        return value?.takeRetainedValue() as String?
    }

    static func inspect(_ root: URL) -> Disk {
        guard FileManager.default.fileExists(atPath: root.path) else { return .missing }
        var code: SecStaticCode?
        guard root.resolvingSymlinksInPath().path == root.standardizedFileURL.path,
            let data = try? Data(contentsOf: root.appendingPathComponent("Contents/Info.plist")),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            info["CFBundleIdentifier"] as? String == "local.dji-vibe-mic.input",
            info["CFBundleExecutable"] as? String == "DictationInput",
            let version = info["CFBundleShortVersionString"] as? String,
            SecStaticCodeCreateWithPath(root as CFURL, [], &code) == errSecSuccess, let code,
            SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess
        else { return .damaged }
        return version == VM_DRIVER_VERSION ? .installed : .mismatch
    }
}

/// No recurring signature work. Refresh on a change to any signed file or an
/// explicit user retry, even when the audio server hasn't reloaded yet.
struct ComponentCache {
    static let root = URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL/DictationInput.driver", isDirectory: true)
    private var stamp: [Date?] = []
    private var status = InputComponent.Disk.missing
    mutating func disk(force: Bool = false) -> InputComponent.Disk {
        let next = ["Info.plist", "MacOS/DictationInput", "_CodeSignature/CodeResources"].map { name in
            try? Self.root.appendingPathComponent("Contents/" + name)
                .resourceValues(forKeys: [.attributeModificationDateKey]).attributeModificationDate
        }
        if force || next != stamp {
            stamp = next
            status = InputComponent.inspect(Self.root)
        }
        return status
    }
}
