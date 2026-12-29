import Darwin
import Foundation

// Compiled only for verification. Use real, signed apps in a temporary
// directory. Fault injection replaces privileged operations and login items.
@MainActor func exerciseDeployment() throws {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    let lease = root.appendingPathComponent("test-lease")
    if CommandLine.arguments.count == 3 {
        let expected = pid_t(CommandLine.arguments[2]) ?? 0
        exit((UpdateLease.owner(at: lease) ?? 0) == expected ? 0 : 1)
    }
    func checkOwner(_ pid: pid_t) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["probe", String(pid)]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
    }
    try UpdateLease.held(at: lease) { try checkOwner(getpid()) }
    try checkOwner(0)
    let previous = root.appendingPathComponent("fixture.noindex/dji-vibe-mic.app")
    let target = root.appendingPathComponent("example.noindex/dji-vibe-mic.app")
    let version = CommandLine.arguments[1]
    enum Failure: Error { case cancelled, unexpected }

    let command = "/bin/ruby /opt/homebrew/Library/Homebrew/brew.rb "
    for item in ["install", "upgrade", "reinstall", "cleanup", "bundle"] {
        guard try !explicitRemoval(command + item + " --cask dji-vibe-mic") else { throw Failure.unexpected }
    }
    for item in ["uninstall", "rm", "remove"] {
        guard try explicitRemoval(command + item + " --cask dji-vibe-mic") else { throw Failure.unexpected }
    }
    for bad in ["uninstall", command + "unknown uninstall", "/usr/bin/tool --uninstall"] {
        guard (try? explicitRemoval(bad)) == nil else { throw Failure.unexpected }
    }

    // Failed first install leaves no app. A failed upgrade restores the old
    // version byte-for-byte. Authorization denial on removal leaves it intact.
    func fail(_ version: String) throws { throw Failure.cancelled }
    do { try install(target, version: version, applyDriver: fail); throw Failure.unexpected } catch Failure.cancelled
    {}
    guard !fm.fileExists(atPath: target.path) else { throw Failure.unexpected }
    try fm.copyItem(at: previous, to: target)
    do { try install(target, version: version, applyDriver: fail); throw Failure.unexpected } catch Failure.cancelled
    {}
    guard fm.contentsEqual(atPath: previous.path, andPath: target.path) else { throw Failure.unexpected }
    try install(target, version: version, applyDriver: { _ in })
    guard !fm.contentsEqual(atPath: previous.path, andPath: target.path) else { throw Failure.unexpected }
    var loginRemoved = false
    do {
        try uninstall(target, removeInput: { throw Failure.cancelled }, unregister: { _ in loginRemoved = true })
        throw Failure.unexpected
    } catch Failure.cancelled {}
    guard !loginRemoved && fm.fileExists(atPath: target.path) else { throw Failure.unexpected }
    try uninstall(target, removeInput: {}, unregister: { _ in loginRemoved = true })
    guard loginRemoved, !fm.fileExists(atPath: target.path) else { throw Failure.unexpected }
    print("PASS: app deployment, rollback, uninstall and Homebrew operation selection")
}
