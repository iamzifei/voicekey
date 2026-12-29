import CoreGraphics
import Foundation
import RemoteCore

/// The physical and practice paths share the recognizers. Only physical input
/// can take a snapshot, and a practice session can never use an old snapshot.
final class Interaction {
    private var radio = RadioClicks()
    private var timed = Clicks()
    private var pending: Task<Void, Never>?
    private var focus: Focus?
    private var previewOnly = false
    private(set) var lastSource: Source?
    private var pace = Pace.normal
    private var interruptedUntil = 0
    private var radioStart: (host: Int, device: Int)?
    var isPending: Bool { timed.deadline != nil || radio.clicks.deadline != nil || awaitingRelease }

    enum Source { case bluetooth, usb, preview }
    var canSend: () -> Bool = { false }
    // VoiceKey uses all three action slots with one physical press. The
    // upstream build keeps its original multi-click recognizer.
    var singlePress = false
    var modifiers: () -> CGEventFlags = { Focus.heldModifiers }
    private var initialFlags: CGEventFlags = []
    private var awaitingRelease = false
    var onProgress: (Int) -> Void = { _ in }
    var onResult: (TapAction, Focus?) -> Void = { _, _ in }

    func reset(_ pace: Pace, changedDevice: Bool = false) {
        // A new receiver or a wake-up may expose only the tail of a triple.
        // Wait out one quiet interval before arming a physical source.
        if changedDevice || timed.deadline != nil || radio.clicks.deadline != nil {
            interruptedUntil = uptimeMS() + max(self.pace.rawValue, pace.rawValue) + 110
        }
        self.pace = pace
        pending?.cancel()
        awaitingRelease = false
        focus = nil
        radioStart = nil
        lastSource = nil
        timed = Clicks(pace: pace)
        radio = RadioClicks(pace: pace)
        onProgress(0)
    }

    func cancel() {
        radioStart = nil
        if timed.deadline != nil { timed.interrupt(at: uptimeMS()) }
        if radio.clicks.deadline != nil { radio.interrupt() }
        pending?.cancel()
        awaitingRelease = false
        focus = nil
        onProgress(0)
    }

    private func begin(_ source: Source) {
        if lastSource != source {
            reset(pace)
            lastSource = source
        }
    }

    private func progress(_ clicks: Clicks, first: Bool, arrived: Int, simulated: CGEventFlags? = nil) {
        if first, clicks.isDown {
            if awaitingRelease { pending?.cancel(); awaitingRelease = false }
            initialFlags = singlePress ? (simulated ?? modifiers()) : []
            previewOnly = lastSource == .preview || !canSend()
            focus = previewOnly ? nil : Focus.current(since: arrived, holding: initialFlags)
        }
        let count = clicks.count + (clicks.isDown ? 1 : 0)
        // The highlighted row must match the modifier seen at button down.
        // A count of zero still means the visual feedback should stop.
        if singlePress && count != 0 {
            onProgress(Self.slot(for: initialFlags)?.rawValue ?? 0)
        } else {
            onProgress(count)
        }
        if clicks.deadline == nil { focus = nil }
    }

    private func finish(_ gesture: TapAction) {
        onProgress(0)
        onResult(gesture, previewOnly || !canSend() ? nil : focus)
        focus = nil
    }

    /// Reserve Option and Fn for the IMEs. Unsupported chords never turn
    /// into plain speech, even if the user subsequently releases every key.
    static func slot(for flags: CGEventFlags) -> TapAction? {
        switch flags {
        case []: .dictate
        case .maskCommand: .send
        case .maskShift: .undo
        default: nil
        }
    }

    private func finishPress() {
        guard let slot = Self.slot(for: initialFlags) else { cancel(); return }
        guard !initialFlags.isEmpty, !previewOnly, let captured = focus else {
            finish(slot)
            return
        }
        // Never synthesize a shortcut while the user's modifier is down.
        // Only poll during this explicit chord. There is no idle key monitor.
        let held = initialFlags
        let deadline = uptimeMS() + 1200
        awaitingRelease = true
        pending = Task { [weak self] in
            while !Task.isCancelled, let self, self.awaitingRelease {
                guard uptimeMS() < deadline, self.canSend() else { self.cancel(); return }
                let current = self.modifiers()
                if current.isEmpty {
                    self.awaitingRelease = false
                    self.focus = captured.afterModifierRelease()
                    self.finish(slot)
                    return
                }
                guard current == held else { self.cancel(); return }
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            }
        }
    }

    func receive(_ event: Radio.Signal, arrived: Int) {
        // Idle telemetry must not cancel clicks on the on-screen test button.
        if lastSource == .preview && timed.deadline != nil { return }
        begin(.bluetooth)
        if arrived < interruptedUntil {
            if case .button(true, _) = event { interruptedUntil = arrived + pace.rawValue + 110 }
            return
        }
        guard abs(uptimeMS() - arrived) < 170 else {
            reset(pace, changedDevice: true)
            return
        }
        let first = radio.clicks.deadline == nil
        if case .button(let pressed, let device) = event {
            if first && pressed { radioStart = (arrived, device) }
            // Even CRC-valid frames can arrive in a stale backlog. Do not
            // let a burst of old history stand in for a real quiet interval.
            if let start = radioStart, abs((arrived - start.host) - (device - start.device)) >= 170 {
                reset(pace, changedDevice: true)
                return
            }
        }
        if let result = radio.consume(event) {
            finish(result)
        } else if !radio.clicks.isDown, radio.clicks.count == 1, singlePress {
            // The first checked idle report confirms release. Quarantine
            // extra pulses so a double press cannot immediately stop speech.
            radio.interrupt()
            finishPress()
        } else {
            progress(radio.clicks, first: first, arrived: arrived)
        }
        if radio.clicks.deadline == nil { radioStart = nil }
    }

    func usb(_ pressed: Bool, at time: Int) {
        if lastSource == .preview && timed.deadline != nil { return }
        begin(.usb)
        if time < interruptedUntil {
            if pressed { interruptedUntil = time + pace.rawValue + 110 }
            return
        }
        guard abs(uptimeMS() - time) < 170 else { reset(pace, changedDevice: true); return }
        timedEdge(pressed, time)
    }

    func previewTap(simulating flags: CGEventFlags? = nil) {
        begin(.preview)
        // Explicit on-screen choices are already discrete controls. They
        // cannot be a duplicate HID report and should respond immediately.
        if singlePress && flags != nil { timed = Clicks(pace: pace) }
        let time = uptimeMS()
        timedEdge(true, time, simulated: flags)
        timedEdge(false, time)
    }

    private func timedEdge(_ pressed: Bool, _ time: Int, simulated: CGEventFlags? = nil) {
        pending?.cancel()
        if awaitingRelease { cancel() }
        let first = timed.deadline == nil
        timed.update(pressed: pressed, at: time)
        progress(timed, first: first, arrived: time, simulated: simulated)
        if !timed.isDown, timed.count == 1, singlePress {
            timed.interrupt(at: time)
            finishPress()
            return
        }
        guard let deadline = timed.deadline else { return }
        pending = Task { [weak self] in
            // Let queued USB input stamped just before the deadline run first.
            do {
                try await Task.sleep(
                    for: .milliseconds(max(1, deadline + 18 - uptimeMS())), tolerance: .milliseconds(1))
            } catch { return }
            guard let self, !Task.isCancelled else { return }
            if let result = self.timed.resolve(at: uptimeMS()) { self.finish(result) } else { self.cancel() }
        }
    }
}
