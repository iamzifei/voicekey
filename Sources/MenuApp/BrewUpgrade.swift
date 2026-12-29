import CryptoKit
import Foundation
import Security

/// An explicit upgrade only. Homebrew owns the download, checksum, build,
/// installation, rollback and receipt. There is no second app installer.
nonisolated enum BrewUpgrade {
    static let prefix = "/opt/homebrew"
    static let brew = prefix + "/bin/brew"
    static let tap = prefix + "/Library/Taps/misakago/homebrew-tap"
    static let caskroom = prefix + "/Caskroom/dji-vibe-mic"
    static let recipe = "Casks/dji-vibe-mic.rb"
    static let target = "/Applications/dji-vibe-mic.app"
    static let token = "misakago/tap/dji-vibe-mic"
    static let arguments = ["upgrade", "--cask", token]

    static func receiptMatches(_ data: Data, version: StableVersion) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let source = object["source"] as? [String: Any],
            (source["tap"] as? String)?.lowercased() == "misakago/tap",
            source["version"] as? String == version.description,
            source["path"] as? String == tap + "/" + recipe
        else { return false }
        return true
    }
    static func installed(_ version: StableVersion) -> Bool {
        let url = URL(fileURLWithPath: caskroom + "/.metadata/INSTALL_RECEIPT.json")
        guard let data = try? Data(contentsOf: url), receiptMatches(data, version: version),
            FileManager.default.isExecutableFile(atPath: caskroom + "/\(version)/Delivery.noindex/Deploy")
        else { return false }
        return true
    }

    static func signed(_ url: URL) -> Bool {
        var code: SecStaticCode?
        return url.path == url.resolvingSymlinksInPath().path
            && SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess
            && code.map {
                SecStaticCodeCheckValidity($0, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess
            } == true
    }
    static var managed: Bool {
        Bundle.main.bundleURL.path == target && installed(.current)
    }

    static func officialOrigin(_ url: String) -> Bool {
        let canonical = "https://github.com/misakago/homebrew-tap"
        return [canonical, canonical + ".git"].contains(url.lowercased())
    }

    static func validate(_ cask: Data, _ release: Release) throws {
        let hash = SHA256.hash(data: cask).map { String(format: "%02x", $0) }.joined()
        guard hash == release.caskSHA256, let text = String(data: cask, encoding: .utf8),
            text.contains("  version \"\(release.version)\"\n"),
            text.contains("  sha256 \"\(release.sourceSHA256)\"\n"),
            text.contains(#"url "https://github.com/Misakago/dji-vibe-mic/archive/refs/tags/v#{version}.tar.gz""#)
        else { throw UpdateIssue.pending }
    }

    static var environment: [String: String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "PATH": "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": home, "USER": NSUserName(), "LOGNAME": NSUserName(), "TMPDIR": NSTemporaryDirectory(),
            "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8", "TERM": "dumb", "NONINTERACTIVE": "1",
            "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_INSTALL_CLEANUP": "1",
            "HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK": "1", "HOMEBREW_NO_ANALYTICS": "1",
            "HOMEBREW_NO_ENV_HINTS": "1", "GIT_TERMINAL_PROMPT": "0", "GIT_HTTP_LOW_SPEED_LIMIT": "1024",
            "GIT_HTTP_LOW_SPEED_TIME": "30",
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
        ]
    }

    /// Discard output except a bounded in-memory tail used for categorization.
    /// No launch shell, login profile, inherited credentials or output log.
    private static func run(_ path: String, _ arguments: [String], error: UpdateIssue) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = path == brew ? pipe : FileHandle.nullDevice
        do { try process.run() } catch { throw UpdateIssue.unavailable }
        var bytes = Data()
        while true {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            bytes.append(chunk)
            if bytes.count > 32768 { bytes = Data(bytes.suffix(32768)) }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            if path == brew { throw categorize(String(decoding: bytes, as: UTF8.self)) }
            throw error
        }
        return bytes
    }

    static func categorize(_ output: String) -> UpdateIssue {
        let text = output.lowercased()
        if text.contains("input_busy") { return .busy }
        if text.contains("authorization cancelled") || text.contains("permission denied") { return .denied }
        if text.contains("no space left") { return .space }
        if text.contains("checksum") || text.contains("sha256 mismatch") || text.contains("signature check") {
            return .integrity
        }
        if text.contains("failed to download") || text.contains("could not resolve") { return .offline }
        if text.contains("swift") || text.contains("command line tools") { return .build }
        return .upgrade
    }

    private static func git(_ args: [String], error: UpdateIssue = .local) throws -> Data {
        try run(
            "/usr/bin/git",
            [
                "-C", tap, "-c", "credential.helper=", "-c", "http.followRedirects=false",
                "-c", "core.hooksPath=/dev/null",
            ] + args, error: error)
    }

    private static func text(_ args: [String]) throws -> String {
        String(decoding: try git(args), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Fetch only this tap. A clean main branch may fast-forward to the
    /// exact recipe pinned in the release. Never reset a contributor's work.
    static func prepare(_ release: Release) throws {
        guard FileManager.default.isExecutableFile(atPath: brew) else { throw UpdateIssue.unavailable }
        guard managed, release.version > .current,
            URL(fileURLWithPath: tap).resolvingSymlinksInPath().path == tap,
            officialOrigin(try text(["remote", "get-url", "origin"]))
        else { throw UpdateIssue.local }
        if let free = try? URL(fileURLWithPath: prefix).resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey
        ])
        .volumeAvailableCapacityForImportantUsage, free < 600_000_000 {
            throw UpdateIssue.space
        }
        guard try text(["branch", "--show-current"]) == "main",
            try text(["status", "--porcelain", "--untracked-files=all"]).isEmpty
        else { throw UpdateIssue.changed }
        let file = URL(fileURLWithPath: tap + "/" + recipe)
        guard file.resolvingSymlinksInPath().path == file.path else { throw UpdateIssue.local }
        if let data = try? Data(contentsOf: file), (try? validate(data, release)) != nil { return }
        _ = try git(
            ["fetch", "--quiet", "--no-tags", "--no-recurse-submodules", "origin", "refs/heads/main"], error: .offline
        )
        let head = try text(["rev-parse", "--verify", "FETCH_HEAD^{commit}"])
        guard head.count == 40, head.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw UpdateIssue.integrity
        }
        try validate(git(["show", head + ":" + recipe], error: .pending), release)
        _ = try git(["merge", "--ff-only", "--no-edit", head], error: .changed)
        try validate(Data(contentsOf: file), release)
    }

    static func upgrade(_ release: Release) throws {
        try validate(Data(contentsOf: URL(fileURLWithPath: tap + "/" + recipe)), release)
        try UpdateLease.held { _ = try run(brew, arguments, error: .upgrade) }
        guard installed(release.version) else { throw UpdateIssue.pending }
        let bundle = URL(fileURLWithPath: target)
        let data = try Data(contentsOf: bundle.appendingPathComponent("Contents/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        guard info?["CFBundleIdentifier"] as? String == "local.dji-vibe-mic",
            info?["CFBundleShortVersionString"] as? String == release.version.description,
            signed(bundle)
        else { throw UpdateIssue.integrity }
    }

    /// The app stays alive through compilation. Only a verified installation
    /// starts the one-shot successor, which waits for this PID to disappear.
    static func relaunch(_ release: Release, visible: Bool) throws {
        let helper = caskroom + "/\(release.version)/Delivery.noindex/Deploy"
        guard signed(URL(fileURLWithPath: helper)) else { throw UpdateIssue.integrity }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = ["relaunch", "/Applications", String(getpid()), visible ? "show" : "background"]
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw UpdateIssue.relaunch }
    }
}
