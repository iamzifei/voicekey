import CryptoKit
import Foundation
import Testing
import os
@testable import MenuApp

private func stable(_ value: String) -> StableVersion { StableVersion(value)! }
private let checked = String(repeating: "a", count: 64)
private func sample(
    version: String = "0.4.0", draft: Bool = false, prerelease: Bool = false,
    checksum: String = checked, recipe: String = checked
) -> Data {
    Data(
        """
        {"version":"\(version)","driver":"2.1.0","sourceSHA256":"\(checksum)","caskSHA256":"\(recipe)",
         "draft":\(draft),"prerelease":\(prerelease)}
        """.utf8)
}

@Test func numericVersionsAndStableReleasesOnly() throws {
    #expect(stable("0.10.0") > stable("0.9.999"))
    #expect(stable("1.0.0") > stable("0.100.100"))
    #expect(stable("0.2.11") > stable("0.2.2"))
    #expect(stable("0.2.0") == stable("0.2.0"))
    for bad in [
        "-1.0.0", "v1.2.3", "1.0", "2..1", "01.02.3", "2.3.4.0", "0.1.2-rc.1", "0.1.2+2",
        "1.2.3 ", "１２.１.０", "1.2.3/..", "1.2.3; echo", "999999999999999999999.0.0",
    ] {
        #expect(StableVersion(bad) == nil)
        #expect(throws: UpdateIssue.manifest) { try Release.parse(sample(version: bad)) }
    }
    #expect(throws: UpdateIssue.manifest) { try Release.parse(sample(draft: true)) }
    #expect(throws: UpdateIssue.manifest) { try Release.parse(sample(prerelease: true)) }
    #expect(throws: UpdateIssue.manifest) { try Release.parse(sample(checksum: String(repeating: "g", count: 64))) }
    #expect(throws: UpdateIssue.manifest) { try Release.parse(sample(recipe: "abc")) }
    #expect(throws: UpdateIssue.manifest) { try Release.parse(Data(repeating: 32, count: 4097)) }
    #expect(try Release.parse(sample()).version == stable("0.4.0"))
}

@Test func onlyGitHubReleaseAssetRedirects() {
    #expect(
        ReleaseFeed.accepts(
            URL(string: "https://github.com/Misakago/dji-vibe-mic/releases/download/v0.3.1/update.json")!))
    #expect(ReleaseFeed.accepts(URL(string: "https://release-assets.githubusercontent.com/assets/1")!))
    for url in [
        "https://github.com/Misakago/other/releases/download/v1.2.3/update.json",
        "https://github.com/Misakago/dji-vibe-mic/releases/download/v1.2.3-beta/update.json",
        "https://github.com/Misakago/dji-vibe-mic/releases/download/v1.2.3/update.json?other=1",
        "https://github.com.invalid/Misakago/dji-vibe-mic/releases/download/v1.2.3/update.json",
        "http://objects.githubusercontent.com/1", "https://release-assets.githubusercontent.com:8080/1",
        "https://github.com@untrusted.invalid/1", "https://api.github.com/latest",
    ] {
        #expect(!ReleaseFeed.accepts(URL(string: url)!))
    }
}

@Test func releaseAndTagMustMatchEvenWhenRevalidatingCachedMetadata() throws {
    let cached = try Release.parse(sample())
    #expect(throws: UpdateIssue.manifest) { try ReleaseFeed.verified(cached, tag: nil, etag: "old") }
    #expect(throws: UpdateIssue.manifest) {
        try ReleaseFeed.verified(cached, tag: stable("0.4.1"), etag: "old")
    }
    let result = try ReleaseFeed.verified(cached, tag: stable("0.4.0"), etag: "ok")
    #expect(result.release == cached && result.etag == "ok")
    let longTag = String(repeating: "a", count: 201)
    #expect(try ReleaseFeed.verified(cached, tag: stable("0.4.0"), etag: longTag).etag == nil)
}

@Test func upgradesRequireOfficialOriginAndValidReceiptAndOnlyTargetOneApp() throws {
    #expect(BrewUpgrade.officialOrigin("https://github.com/Misakago/homebrew-tap.git"))
    #expect(!BrewUpgrade.officialOrigin("https://github.com/another/homebrew-tap.git"))
    #expect(!BrewUpgrade.officialOrigin("file:///tmp/some-tap"))
    let version = stable("1.2.3")
    let receipt: (String) -> Data = { name in
        Data(
            """
            {"source":{"tap":"\(name)","version":"1.2.3","path":"\(BrewUpgrade.tap)/\(BrewUpgrade.recipe)"}}
            """.utf8)
    }
    #expect(BrewUpgrade.receiptMatches(receipt("misakago/tap"), version: version))
    #expect(!BrewUpgrade.receiptMatches(receipt("another/tap"), version: version))
    #expect(!BrewUpgrade.receiptMatches(receipt("misakago/tap"), version: stable("0.2.3")))
    #expect(BrewUpgrade.arguments == ["upgrade", "--cask", "misakago/tap/dji-vibe-mic"])
    #expect(BrewUpgrade.environment["HOMEBREW_NO_AUTO_UPDATE"] == "1")
    #expect(BrewUpgrade.environment["HOMEBREW_NO_ANALYTICS"] == "1")
    #expect(BrewUpgrade.environment["SUDO_ASKPASS"] == nil)
    #expect(BrewUpgrade.environment["GITHUB_TOKEN"] == nil)
}

@Test func tapAndReleaseCannotDrift() throws {
    let cask = Data(
        """
        cask "dji-vibe-mic" do
          version "0.4.0"
          sha256 "\(checked)"
          url "https://github.com/Misakago/dji-vibe-mic/archive/refs/tags/v#{version}.tar.gz"
        end
        """.utf8)
    let hash = SHA256.hash(data: cask).map { String(format: "%02x", $0) }.joined()
    let release = try Release.parse(sample(recipe: hash))
    try BrewUpgrade.validate(cask, release)
    #expect(throws: UpdateIssue.pending) { try BrewUpgrade.validate(cask + Data([10]), release) }
    let other = try Release.parse(sample(version: "0.4.1", recipe: hash))
    #expect(throws: UpdateIssue.pending) { try BrewUpgrade.validate(cask, other) }
}

@Test func checksAreInfrequentAndBackOff() {
    let now = Date()
    let day = CheckSchedule.day
    #expect(CheckSchedule.due(last: nil, failures: 0, now: now) == 0)
    #expect(CheckSchedule.due(last: now, failures: 0, now: now) == day)
    #expect(CheckSchedule.due(last: now.addingTimeInterval(-day), failures: 1, now: now) == 0)
    #expect(CheckSchedule.due(last: now, failures: 2, now: now) == day * 2)
    #expect(CheckSchedule.due(last: now, failures: 50, now: now) == day * 8)
    #expect(CheckSchedule.due(last: now.addingTimeInterval(day * 5), failures: 0, now: now) == day)
}

@MainActor private func waitFor(_ condition: () -> Bool) async throws {
    for _ in 0..<120 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(12))
    }
    try #require(condition())
}

@MainActor @Test func manualCheckBypassesDailyCacheAndDoesNotAutoInstall() async throws {
    let domain = "test.update." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    let counter = OSAllocatedUnfairLock(initialState: 0)
    let update = SoftwareUpdate(defaults: prefs, version: stable("0.3.0")) { cached, etag in
        let count = counter.withLock {
            $0 += 1; return $0
        }
        if count > 1 {
            #expect(cached?.version == stable("0.4.0"))
            #expect(etag == "release")
        }
        return ReleaseFeed.Response(release: try Release.parse(sample()), etag: "release")
    }
    update.start(paused: true)
    try await waitFor { update.phase == .found }
    update.check(manual: false)
    #expect(counter.withLock { $0 } == 1)
    update.check()
    update.check()
    try await waitFor { update.phase == .found && counter.withLock { $0 } == 2 }
    #expect(!update.installing)
    update.safeToReplace = { false }
    update.install()
    update.install()
    try await waitFor { update.phase == .waiting }
    update.cancelWaiting()
    try await waitFor { update.phase == .found }
    update.stop()
    let restored = SoftwareUpdate(defaults: prefs, version: stable("0.3.0"))
    #expect(restored.phase == .found)
    #expect(SoftwareUpdate(defaults: prefs, version: stable("0.4.0")).phase == .idle)
}

@MainActor @Test func failedBackgroundCheckIsSilentAndManualFailureIsRetryable() async throws {
    let domain = "test.update." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    let update = SoftwareUpdate(defaults: prefs) { _, _ in throw UpdateIssue.offline }
    update.start(paused: true)
    try await waitFor { prefs.integer(forKey: "releaseFailures") == 1 }
    #expect(update.phase == .idle)
    update.check()
    try await waitFor { update.phase == .failed(.offline) }
    update.stop()
    #expect(BrewUpgrade.categorize("INPUT_BUSY") == .busy)
    #expect(BrewUpgrade.categorize("No space left on device") == .space)
    #expect(BrewUpgrade.categorize("SHA256 mismatch") == .integrity)
    #expect(BrewUpgrade.categorize("authorization cancelled") == .denied)
}

@MainActor @Test func clickingDuringAutomaticCheckJoinsItAndShowsItsOutcome() async throws {
    let domain = "test.update." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    let counter = OSAllocatedUnfairLock(initialState: 0)
    let update = SoftwareUpdate(defaults: prefs, version: stable("0.4.0")) { _, _ in
        let step = counter.withLock { value in value += 1; return value }
        if step == 2 { throw UpdateIssue.offline }
        return ReleaseFeed.Response(release: try Release.parse(sample()), etag: nil)
    }
    update.start(paused: false)
    update.check()
    update.check()
    #expect(update.phase == .checking)
    try await waitFor { update.phase == .current }
    #expect(counter.withLock { $0 } == 1)
    prefs.removeObject(forKey: "releaseLastAttempt")
    update.check(manual: false)
    update.check()
    try await waitFor { update.phase == .failed(.offline) }
    #expect(counter.withLock { $0 } == 2)
    update.stop()
}
