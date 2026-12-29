import AppKit
import CoreAudio
import Foundation
import MicAudio
import Observation

@Observable
final class SoftwareUpdate {
    enum Phase: Equatable {
        case idle, checking, current, found, waiting, synchronizing, building, finishing, restarting
        case failed(UpdateIssue)
    }
    private(set) var phase: Phase = .idle
    private(set) var candidate: Release?
    let current: StableVersion
    var releaseVersion: StableVersion { candidate?.version ?? current }
    var driverChanges: Bool { candidate.map { $0.driver.description != VM_DRIVER_VERSION } ?? false }
    var installing: Bool { [.waiting, .synchronizing, .building, .finishing, .restarting].contains(phase) }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var checkTask: Task<Void, Never>?
    @ObservationIgnored private var reportCheck = false
    @ObservationIgnored private var schedule: Task<Void, Never>?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var paused = false
    @ObservationIgnored var safeToReplace: () -> Bool = { false }
    @ObservationIgnored var showAfterRestart: () -> Bool = { false }
    @ObservationIgnored var willRestart: () -> Void = {}
    @ObservationIgnored private let fetch: @Sendable (Release?, String?) async throws -> ReleaseFeed.Response

    init(
        defaults: UserDefaults, version: StableVersion = .current,
        fetch: @escaping @Sendable (Release?, String?) async throws -> ReleaseFeed.Response = ReleaseFeed.fetch
    ) {
        self.defaults = defaults
        current = version
        self.fetch = fetch
        if let cached, cached.version > current { candidate = cached; phase = .found }
    }

    private var cached: Release? {
        guard let data = defaults.data(forKey: "releaseCache") else { return nil }
        return try? Release.parse(data)
    }

    private var nextCheck: TimeInterval {
        CheckSchedule.due(
            last: defaults.object(forKey: "releaseLastAttempt") as? Date,
            failures: defaults.integer(forKey: "releaseFailures"), now: .now)
    }

    func start(paused: Bool) {
        self.paused = paused
        running = true
        if nextCheck == 0 { check(manual: false) } else { planNextCheck() }
    }

    func setPaused(_ value: Bool) {
        paused = value
        planNextCheck()
    }

    private func planNextCheck() {
        schedule?.cancel()
        schedule = nil
        guard running, !paused, job == nil, checkTask == nil else { return }
        let wait = max(1, nextCheck)
        schedule = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(wait), tolerance: .seconds(min(600, wait / 10))) } catch {
                return
            }
            self?.check(manual: false)
        }
    }

    func stop() {
        running = false
        schedule?.cancel()
        checkTask?.cancel()
        job?.cancel()
    }

    func check(manual: Bool = true) {
        guard job == nil, !installing else { return }
        if checkTask != nil {
            // A click during the quiet launch check should show its result.
            // Join that request without issuing another one.
            if manual { reportCheck = true; phase = .checking }
            return
        }
        if !manual, nextCheck > 0 { planNextCheck(); return }
        reportCheck = manual
        schedule?.cancel()
        defaults.set(Date(), forKey: "releaseLastAttempt")
        if manual { phase = .checking }
        checkTask = Task { [weak self] in
            guard let self else { return }
            defer {
                checkTask = nil
                planNextCheck()
            }
            do {
                let response = try await fetch(cached, defaults.string(forKey: "releaseETag"))
                try Task.checkCancellation()
                defaults.set(try JSONEncoder().encode(response.release), forKey: "releaseCache")
                defaults.set(response.etag, forKey: "releaseETag")
                defaults.set(0, forKey: "releaseFailures")
                candidate = response.release.version > current ? response.release : nil
                phase = candidate == nil ? (reportCheck ? .current : .idle) : .found
            } catch {
                guard !Task.isCancelled else { return }
                defaults.set(min(4, defaults.integer(forKey: "releaseFailures") + 1), forKey: "releaseFailures")
                if reportCheck { phase = .failed(error as? UpdateIssue ?? .offline) }
            }
        }
    }

    private func idle() -> Bool {
        guard safeToReplace() else { return false }
        // Query only our input, including while monitoring is paused. A
        // failed query is not evidence that the device is idle.
        do {
            guard let device = try AudioHardwareSystem.shared.device(forUID: VM_DEVICE_UID) else { return true }
            return try device.uid == VM_DEVICE_UID && !device.isRunningInAProcess
        } catch {
            return false
        }
    }

    private func awaitIdle(afterInstall: Bool = false) async throws {
        while !idle() {
            phase = afterInstall ? .finishing : .waiting
            try await Task.sleep(for: .seconds(2), tolerance: .milliseconds(300))
        }
        try Task.checkCancellation()
    }

    func cancelWaiting() {
        if phase == .waiting { job?.cancel() }
    }

    func install() {
        guard let release = candidate, release.version > current, job == nil, !installing else { return }
        // A cached, validated candidate is actionable while the automatic
        // refresh is pending. Never install as a side effect of checking.
        checkTask?.cancel()
        schedule?.cancel()
        job = Task { [weak self] in
            guard let self else { return }
            defer { job = nil; planNextCheck() }
            do {
                try await awaitIdle()
                phase = .synchronizing
                try await Task.detached(priority: .utility) { try BrewUpgrade.prepare(release) }.value
                try await awaitIdle()
                phase = .building
                try await Task.detached(priority: .utility) { try BrewUpgrade.upgrade(release) }.value
                try await awaitIdle(afterInstall: true)
                phase = .restarting
                try BrewUpgrade.relaunch(release, visible: showAfterRestart())
                willRestart()
            } catch is CancellationError {
                phase = .found
            } catch {
                phase = .failed(error as? UpdateIssue ?? .upgrade)
            }
        }
    }
}
