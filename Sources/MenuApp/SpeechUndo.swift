import AppKit
import RemoteCore
import SwiftUI

/// Require two successful voice toggles around a complete USB audio session.
/// A click or a change in device state alone never schedules an undo.
struct SpeechUndoGate {
    enum Phase: Equatable {
        case idle, starting(Int), recording(Int), ending(Int), checking(Int), offered(Int, Int)
    }
    private(set) var phase: Phase = .idle
    private var original = 0

    mutating func start(length: Int, at time: Int) {
        original = length
        phase = .starting(time + 3500)
    }

    mutating func audio(_ active: Bool, at time: Int) {
        switch phase {
        case .starting(let deadline) where active && time <= deadline:
            phase = .recording(time + 300_000)
        case .ending(let deadline) where !active && time <= deadline:
            phase = .checking(time + 2200)
        default: phase = .idle
        }
    }

    mutating func end(at time: Int) {
        guard case .recording(let deadline) = phase, time <= deadline else { phase = .idle; return }
        phase = .ending(time + 3000)
    }

    mutating func check(length: Int?, at time: Int) -> Bool {
        guard case .checking(let deadline) = phase, time <= deadline, let length else {
            phase = .idle
            return false
        }
        guard length > original else { return false }
        phase = .offered(time + 3000, length)
        return true
    }

    mutating func consume(length: Int?, at time: Int) -> Bool {
        defer { phase = .idle }
        guard case .offered(let deadline, let expected) = phase else { return false }
        return time < deadline && length == expected
    }
}

/// A passive, short-lived prompt. No event tap, no clipboard access and no
/// change to the active editor. A real second confirmation is mandatory.
final class SpeechUndo {
    private var gate = SpeechUndoGate()
    private var field: Focus?
    private var timeout: Task<Void, Never>?
    private var panel: NSPanel?

    func reset() {
        timeout?.cancel()
        timeout = nil
        panel?.orderOut(nil)
        gate = SpeechUndoGate()
        field = nil
    }

    private func expire(after milliseconds: Int) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(milliseconds)) } catch { return }
            self?.reset()
        }
    }

    func didToggle(_ focus: Focus, running: Bool, length: Int?) {
        if running {
            guard field?.sameField(as: focus) == true else { reset(); return }
            gate.end(at: uptimeMS())
            if gate.phase == .idle { reset() } else { expire(after: 3000) }
        } else {
            reset()
            guard let length else { return }
            gate.start(length: length, at: uptimeMS())
            field = focus
            expire(after: 3500)
        }
    }

    func audioChanged(_ running: Bool) {
        guard field != nil else { return }
        gate.audio(running, at: uptimeMS())
        switch gate.phase {
        case .recording: expire(after: 300_000)
        case .checking: checkInsertion()
        default: reset()
        }
    }

    private func checkInsertion() {
        timeout?.cancel()
        timeout = Task { [weak self] in
            // The IME may finish asynchronously. Read only length, at most
            // eight times, after the receiver stopped. No polling while idle.
            for sample in 0..<8 {
                // Wait out the receiver's duplicate-pulse filter before
                // inviting another press. Do not ask for a fast double tap.
                do { try await Task.sleep(for: .milliseconds(sample == 0 ? 650 : 185)) } catch { return }
                guard let self, let field = self.field else { return }
                guard let current = Focus.current(), field.sameField(as: current) else { self.reset(); return }
                if self.gate.check(length: current.editableLength(), at: uptimeMS()) {
                    guard current.unchangedInput else { self.reset(); return }
                    self.field = current
                    self.show()
                    for _ in 0..<30 {
                        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                        if !current.unchangedInput { break }
                    }
                    self.reset()
                    return
                }
                if self.gate.phase == .idle { self.reset(); return }
            }
            self?.reset()
        }
    }

    /// nil means normal voice operation. A stale prompt consumes the tap
    /// without falling through to an unexpected recording or another app.
    func confirm(_ focus: Focus) -> Bool? {
        guard case .offered = gate.phase else { return nil }
        defer { reset() }
        guard panel?.isVisible == true, let field, field.sameField(as: focus),
            field.unchangedInput, gate.consume(length: focus.editableLength(), at: uptimeMS()),
            let undo = VoiceAction.undo.key else { return false }
        return focus.send(undo, deviceFlags: true)
    }

    private func show() {
        guard let screen = NSScreen.main else { reset(); return }
        let window: NSPanel
        if let panel {
            window = panel
        } else {
            let content = NSHostingView(rootView: UndoPrompt())
            let size = content.fittingSize
            window = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.contentView = content
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.hidesOnDeactivate = false
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
            panel = window
        }
        let area = screen.visibleFrame
        window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.minY + 54))
        window.orderFrontRegardless()
    }
}

struct UndoPrompt: View {
    var body: some View {
        Label("3 秒内再按配对键撤销", systemImage: "arrow.uturn.backward")
            .font(.body.weight(.medium))
            .padding(.horizontal, 18).padding(.vertical, 11)
            .glassEffect(.regular, in: .capsule)
            .padding(12)
    }
}
