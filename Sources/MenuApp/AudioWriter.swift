import CoreAudio
import Foundation
import MicAudio
import os

/// PCM and the mach_absolute_time of the first sample, never wall time.
typealias PCMFeed = @Sendable ([Float], UInt64) -> Void

/// Both sources use one serialized writer. A switch retires the old generation
/// synchronously. Its last in-flight write, a flush, and the next source's PCM
/// always reach HAL in that order. Neither the radio nor the UI waits for IPC.
nonisolated final class AudioWriter: @unchecked Sendable {
    enum Event: Sendable {
        case level(Float)
        case error(Int32)
    }

    private let queue = DispatchQueue(label: "local.dji-vibe-mic.input", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 4)
    private let state = OSAllocatedUnfairLock(initialState: (generation: UInt64(0), meter: false))
    private let submit: @Sendable (UInt32, UInt64, [Float]) -> Int32
    private var lastMeter = 0  // accessed only on queue
    @MainActor private var destination: UInt32?

    init(submit: @escaping @Sendable (UInt32, UInt64, [Float]) -> Int32 = { VMDeliver($0, $1, $2, $2.count) }) {
        self.submit = submit
    }

    func showMeter(_ enabled: Bool) { state.withLock { $0.meter = enabled } }

    @MainActor func open(_ device: UInt32?, event: @escaping @MainActor @Sendable (Event) -> Void = { _ in })
        -> PCMFeed?
    {
        let token = state.withLock { state in
            state.generation &+= 1
            return state.generation
        }
        let boundary = mach_absolute_time()
        if let old = destination { queue.async { [submit] in _ = submit(old, boundary, []) } }
        destination = device
        guard let device else { return nil }
        return { [weak self] samples, stamp in
            guard let self, stamp >= boundary, !samples.isEmpty, samples.count <= VM_MAX_SAMPLES,
                self.current(token), self.slots.wait(timeout: .now()) == .success
            else { return }
            self.queue.async { [self] in
                defer { slots.signal() }
                let now = mach_absolute_time()
                guard current(token), stamp <= now, AudioConvertHostTimeToNanos(now - stamp) < 120_000_000 else {
                    return
                }
                let result = submit(device, stamp, samples)
                let feedback: Event
                if result != 0 {
                    feedback = .error(result)
                } else if state.withLock({ $0.meter }), uptimeMS() - lastMeter >= 66 {
                    lastMeter = uptimeMS()
                    let rms = sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count))
                    feedback = .level(min(1, max(0, (20 * log10(max(rms, 0.00001)) + 60) / 60)))
                } else {
                    return
                }
                DispatchQueue.main.async { [self] in if current(token) { event(feedback) } }
            }
        }
    }

    private func current(_ token: UInt64) -> Bool { state.withLock { $0.generation == token } }
}
