// One-shot installer. Homebrew runs this as the invoking user, after a
// sandboxed build. No privileged helper or launch service remains installed.
import AppKit
import CoreAudio
import CryptoKit
import Darwin
import Foundation
import Security

private let files = FileManager.default
private let bundleID = "local.dji-vibe-mic"
private let inputID = "local.dji-vibe-mic.input"
private let inputUID = "local.dji-vibe-mic.input.v2"
private let name = "dji-vibe-mic.app"
private let driver = URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL/DictationInput.driver")
private let resources = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()
private let home = files.homeDirectoryForCurrentUser
private let localApp = home.appendingPathComponent("Applications/" + name)

// Deploy runs outside the bundle. Keep text in its native authorization
// sheet local to the signed executable, separate from the fixed command.
private enum InputMessage {
    case busy, install, remove

    var text: String {
        let languages = ["en", "zh-Hans", "ja", "ko"]
        return switch (self, Bundle.preferredLocalizations(from: languages).first) {
        case (.busy, "zh-Hans"): "停止使用「听写麦克风」后再试。"
        case (.busy, "ja"): "「听写麦克风」の使用を終了してから、もう一度お試しください。"
        case (.busy, "ko"): "‘听写麦克风’ 사용을 중지한 후 다시 시도하세요."
        case (.busy, _): "Stop using “听写麦克风” and try again."
        case (.install, "zh-Hans"): "安装或更新「听写麦克风」。不会重启音频服务，系统可能需要稍后重启 Mac。"
        case (.install, "ja"): "「听写麦克风」をインストールまたは更新します。オーディオサービスは再起動しません。後で Mac の再起動が必要な場合があります。"
        case (.install, "ko"): "‘听写麦克风’을 설치하거나 업데이트합니다. 오디오 서비스는 재시작하지 않습니다. 나중에 Mac을 재시동해야 할 수 있습니다."
        case (.install, _):
            "Install or update “听写麦克风” without restarting audio services. You may need to restart your Mac later."
        case (.remove, "zh-Hans"): "移除「听写麦克风」和安装收据。不会重启音频服务。"
        case (.remove, "ja"): "「听写麦克风」とインストール記録を削除します。オーディオサービスは再起動しません。"
        case (.remove, "ko"): "‘听写麦克风’ 및 설치 기록을 삭제합니다. 오디오 서비스는 재시작하지 않습니다."
        case (.remove, _): "Remove “听写麦克风” and its installation receipt without restarting audio services."
        }
    }
}

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

@MainActor private func status(_ message: String) {
    print(message)
    fflush(stdout)
}
@MainActor private func present(_ item: URL) -> Bool {
    var info = stat()
    return lstat(item.path, &info) == 0
}

@MainActor private func check(_ item: URL, id: String, version: String? = nil) throws {
    guard item.standardizedFileURL.path == item.resolvingSymlinksInPath().path,
        let data = try? Data(contentsOf: item.appendingPathComponent("Contents/Info.plist")),
        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
        plist["CFBundleIdentifier"] as? String == id,
        let release = plist["CFBundleShortVersionString"] as? String,
        version == nil || release == version
    else {
        throw Failure("Unexpected component or version at " + item.lastPathComponent)
    }
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(item as CFURL, [], &code) == errSecSuccess, let code,
        SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess
    else { throw Failure("Signature check failed for " + item.lastPathComponent) }
}

@discardableResult
@MainActor private func run(_ binary: String, _ arguments: [String], quiet: Bool = false) throws -> String {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: binary)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    if quiet { process.standardError = FileHandle.nullDevice }
    try process.run()
    let bytes = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw Failure(
            binary == "/usr/bin/osascript"
                ? "Authorization cancelled or system installation failed."
                : "Operation failed: " + URL(fileURLWithPath: binary).lastPathComponent)
    }
    return String(decoding: bytes, as: UTF8.self)
}

@MainActor private func verifyIdle() throws {
    guard let input = try AudioHardwareSystem.shared.device(forUID: inputUID) else { return }
    guard try input.uid == inputUID else { throw Failure("Could not identify the dictation input.") }
    if try input.isRunningInAProcess {
        throw Failure("INPUT_BUSY: " + InputMessage.busy.text)
    }
}

@MainActor private func permission(_ prompt: String, command: String) throws {
    // No Apple event goes to another app. macOS handles authentication.
    // Only fixed system operations are authorized. No password crosses this process.
    let program = """
        on run values
            do shell script (item 2 of values) with prompt (item 1 of values) with administrator privileges
        end run
        """
    try run("/usr/bin/osascript", ["-e", program, prompt, command])
}

@MainActor private func digest(_ url: URL) throws -> String {
    let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
    return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
}

// The driver path is never provided by a caller. Refuse foreign bundles or
// redirects. A damaged copy with a matching receipt can be repaired.
@MainActor private func ownedDriver() throws {
    if !present(driver) { return }
    let info = driver.appendingPathComponent("Contents/Info.plist")
    guard driver.resolvingSymlinksInPath().path == driver.path else {
        throw Failure("Refusing a redirected HAL path.")
    }
    if present(info),
        let id = try? run("/usr/bin/plutil", ["-extract", "CFBundleIdentifier", "raw", info.path], quiet: true)
    {
        guard id.trimmingCharacters(in: .whitespacesAndNewlines) == inputID else {
            throw Failure("A different driver owns the destination. No changes made.")
        }
    } else if (try? run("/usr/sbin/pkgutil", ["--pkg-info", inputID + ".pkg"], quiet: true)) == nil {
        throw Failure("Unknown item at the driver destination. No changes made.")
    }
}

@MainActor private func installDriver(_ expected: String) throws {
    try ownedDriver()
    if (try? check(driver, id: inputID, version: expected)) != nil {
        status("HAL unchanged · " + expected)
        return
    }
    let pkg = resources.appendingPathComponent("DictationInput.pkg")
    let hash = try digest(pkg)
    guard
        try String(contentsOf: resources.appendingPathComponent("Package.sha256"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines) == hash
    else { throw Failure("Local package checksum mismatch.") }
    let package = "'" + pkg.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    // Recheck the exact package bytes in a private, root-owned directory.
    // The package has a single HAL bundle, with no install or restart scripts.
    try verifyIdle()
    status("Installing audio component · " + expected)
    try permission(
        InputMessage.install.text,
        command: """
            set -eu
            export PATH=/usr/bin:/bin:/usr/sbin:/sbin
            d=$(/usr/bin/mktemp -d /tmp/dji-input.XXXXXXXX)
            trap '/bin/rm -rf "$d"' EXIT
            /bin/cp \(package) "$d/input.pkg"
            actual=$(/usr/bin/shasum -a 256 "$d/input.pkg")
            test "${actual%% *}" = '\(hash)'
            /usr/sbin/installer -pkg "$d/input.pkg" -target /
            """)
    try check(driver, id: inputID, version: expected)
}

@MainActor private func removeDriver() throws {
    try ownedDriver()
    let receipt = (try? run("/usr/sbin/pkgutil", ["--pkg-info", inputID + ".pkg"], quiet: true)) != nil
    if !present(driver) && !receipt { return }
    try verifyIdle()
    try permission(
        InputMessage.remove.text,
        command: """
            set -eu
            target=/Library/Audio/Plug-Ins/HAL/DictationInput.driver
            test ! -L "$target"
            if id=$(/usr/bin/plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist" 2>/dev/null); then
                test "$id" = local.dji-vibe-mic.input
            elif [ -e "$target" ]; then
                /usr/sbin/pkgutil --pkg-info local.dji-vibe-mic.input.pkg >/dev/null
            fi
            /bin/rm -rf "$target"
            if /usr/sbin/pkgutil --pkg-info local.dji-vibe-mic.input.pkg >/dev/null 2>&1; then
                /usr/sbin/pkgutil --forget local.dji-vibe-mic.input.pkg
            fi
            """)
    guard !present(driver) else { throw Failure("The driver could not be removed.") }
    status("HAL removed. If still listed, restart your Mac when convenient.")
}

@MainActor private func stopIfRunning(_ paths: [String], installing: Bool = false) throws -> URL? {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .filter { paths.contains($0.bundleURL?.path ?? "") && !$0.isTerminated }
    guard let app = apps.first, let url = app.bundleURL else { return nil }
    if apps.count == 1, UpdateLease.owner() == app.processIdentifier {
        guard installing else { throw Failure("Wait for the running application to finish updating.") }
        status("In-app update · keeping current process until verification")
        return nil
    }
    guard apps.count == 1, app.terminate() else { throw Failure("Please quit the app before continuing.") }
    for _ in 0..<100 {
        if app.isTerminated { return url }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    throw Failure("The app is busy. Please try again when idle.")
}

@MainActor private func reopen(_ url: URL) {
    do { try run("/usr/bin/open", ["-g", url.path, "--args", "--background"]) } catch {
        status("Open the application from Finder to resume.")
    }
}

@MainActor func install(_ app: URL, version: String, applyDriver: @MainActor (String) throws -> Void = installDriver)
    throws
{
    let inputVersion = try String(contentsOf: resources.appendingPathComponent("Driver.version"), encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let folder = app.deletingLastPathComponent()
    let stage = folder.appendingPathComponent(".dji-install-" + UUID().uuidString + ".noindex")
    try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    var preserveBackup = false
    defer { if !preserveBackup { try? files.removeItem(at: stage) } }
    let prepared = stage.appendingPathComponent(name)
    try run("/usr/bin/ditto", ["-x", "-k", resources.appendingPathComponent("Application.zip").path, stage.path])
    try check(prepared, id: bundleID, version: version)
    let replace = present(app)
    if replace { try check(app, id: bundleID) }
    let migrate = app.path == "/Applications/" + name && present(localApp)
    if migrate { try check(localApp, id: bundleID) }
    // Brew may re-run the previous installer to recover from a failed
    // upgrade. Leave an identical, verified installation completely alone,
    // including when a client began recording while the new build ran.
    if replace && !migrate, (try? check(driver, id: inputID, version: inputVersion)) != nil,
        files.contentsEqual(atPath: app.path, andPath: prepared.path)
    {
        status("Application and HAL already verified · " + version)
        return
    }
    try verifyIdle()
    let running = try stopIfRunning(migrate ? [app.path, localApp.path] : [app.path], installing: true)
    var committed = false
    defer { if let running { reopen(committed ? app : running) } }
    try verifyIdle()
    let flags = UInt32(replace ? RENAME_SWAP : RENAME_EXCL)
    guard renamex_np(prepared.path, app.path, flags) == 0 else {
        throw Failure("Could not replace app. Check Applications permissions and disk space.")
    }
    do {
        try check(app, id: bundleID, version: version)
        try applyDriver(inputVersion)
    } catch {
        // Roll back the app on cancellation, disk failure or rejected package.
        let recovered =
            replace ? renamex_np(prepared.path, app.path, UInt32(RENAME_SWAP)) : rename(app.path, prepared.path)
        if recovered != 0 {
            preserveBackup = true
            throw Failure("The system could not restore the previous application. Check Applications permissions.")
        }
        throw error
    }
    committed = true
    if migrate {
        do { try files.removeItem(at: localApp) } catch {
            status("Please remove the older copy in your user Applications folder.")
        }
    }
    status("Application verified · " + version)
    if let device = try? AudioHardwareSystem.shared.device(forUID: inputUID), (try? device.uid) == inputUID {
        var key = AudioObjectPropertyAddress(
            mSelector: 0x766d7672, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var len = UInt32(MemoryLayout.size(ofValue: value))
        if AudioObjectHasProperty(device.id, &key),
            AudioObjectGetPropertyData(device.id, &key, 0, nil, &len, &value) == noErr,
            let loaded = value?.takeRetainedValue(), loaded as String == inputVersion
        {
            status("Core Audio loaded · " + inputVersion)
            return
        }
    }
    status("Installed on disk. Restart your Mac when convenient to load the audio component.")
}

// Homebrew runs the same uninstall script before upgrades and reinstalls.
// Its script artifact has no successor flag. Restrict cleanup to the
// immediate brew.rb parent's explicit uninstall command. No argv is logged.
@MainActor func explicitRemoval(_ invocation: String) throws -> Bool {
    let words = invocation.split(whereSeparator: { $0.isWhitespace })
    guard let index = words.firstIndex(where: { $0.hasSuffix("/Homebrew/brew.rb") }),
        words.indices.contains(index + 1)
    else { throw Failure("Cannot identify the Homebrew operation. No files removed.") }
    switch words[index + 1] {
    case "uninstall", "rm", "remove": return true
    case "upgrade", "reinstall", "install", "bundle", "cleanup", "migrate": return false
    default: throw Failure("Unrecognized Homebrew operation. No files removed.")
    }
}

@MainActor private func removeLogin(_ binary: URL) {
    _ = try? run(binary.path, ["--remove-login"], quiet: true)
}

@MainActor func uninstall(
    _ app: URL, removeInput: @MainActor () throws -> Void = removeDriver,
    unregister: @MainActor (URL) -> Void = removeLogin
) throws {
    if present(app) { try check(app, id: bundleID) }
    try verifyIdle()
    let running = try stopIfRunning([app.path])
    do {
        try removeInput()
        if present(app) {
            let binary = app.appendingPathComponent("Contents/MacOS/dji-vibe-mic")
            unregister(binary)
            try files.removeItem(at: app)
        }
    } catch {
        if let running { reopen(running) }
        throw error
    }
}

@MainActor private func main() throws {
    guard getuid() != 0, geteuid() != 0 else { throw Failure("Run installation as a normal user.") }
    let args = CommandLine.arguments
    guard args.count >= 3 else { throw Failure("Missing deployment arguments.") }
    let folder = URL(fileURLWithPath: args[2], isDirectory: true).standardizedFileURL
    let app = folder.appendingPathComponent(name)
    switch args[1] {
    case "install" where args.count == 4: try install(app, version: args[3])
    case "relaunch" where args.count == 5 && folder.path == "/Applications":
        guard let pid = pid_t(args[3]), pid > 1 else { throw Failure("Missing app PID.") }
        for _ in 0..<200 {
            if kill(pid, 0) != 0 {
                try check(app, id: bundleID)
                if args[4] == "show" {
                    try run("/usr/bin/open", [app.path, "--args", "--settings"])
                } else {
                    reopen(app)
                }
                return
            }
            usleep(50_000)
        }
        throw Failure("The previous application did not exit.")
    case "uninstall" where args.count == 3:
        let invocation = try run("/bin/ps", ["-ww", "-p", String(getppid()), "-o", "command="])
        if try explicitRemoval(invocation) { try uninstall(app) }
    case "remove-source" where args.count == 3 && folder.path == "/Applications": try uninstall(app)
    default: throw Failure("Invalid deployment operation.")
    }
}

do {
    #if DEPLOYMENT_TEST
        try exerciseDeployment()
    #else
        try main()
    #endif
} catch {
    FileHandle.standardError.write(Data(("Installation error: " + String(describing: error) + "\n").utf8))
    exit(1)
}
