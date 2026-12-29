import Foundation
import MicAudio
import RemoteCore
import os

nonisolated func uptimeMS() -> Int { Int(ProcessInfo.processInfo.systemUptime * 1000) }

/// Keep parsing the interleaved button stream for the life of the connection.
/// No decoder or decoded samples exist between audio requests.
nonisolated final class StreamWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.dji-vibe-mic.radio", qos: .userInitiated)
    private let capacity = DispatchSemaphore(value: 32)
    private let overloaded = OSAllocatedUnfairLock(initialState: false)
    static let maxPacket = 65536
    private var radio = Radio()
    private var codec: VoiceDecoder?
    private var feed: PCMFeed?
    private var lastPacket: Int?
    private var pending: [Float] = []
    private var firstSample: UInt64 = 0
    private let makeDecoder: @Sendable () -> VoiceDecoder?
    private let deliver: @MainActor @Sendable (Event) -> Void
    enum Event: Sendable {
        case signal(Radio.Signal, arrived: Int)
        case audioError(Int32)
        case stalled
    }

    init(
        makeDecoder: @escaping @Sendable () -> VoiceDecoder? = { VoiceDecoder() },
        deliver: @escaping @MainActor @Sendable (Event) -> Void
    ) {
        self.makeDecoder = makeDecoder
        self.deliver = deliver
    }

    private func publish(_ event: Event) {
        DispatchQueue.main.async { [deliver] in deliver(event) }
    }

    func configure(_ output: PCMFeed?) {
        queue.async { [self] in
            radio.markAudioBoundary()
            pending = []
            feed = output
            codec = nil
        }
    }

    func receive(_ data: Data, at time: Int) {
        let stamp = mach_absolute_time()
        guard !data.isEmpty, data.count <= Self.maxPacket, capacity.wait(timeout: .now()) == .success else {
            // One discontinuity replaces an unbounded backlog. Retire all
            // already queued audio and buttons until the worker catches up.
            let notify = overloaded.withLock { flag in defer { flag = true }; return !flag }
            if notify {
                publish(.stalled)
                queue.async { [self] in
                    radio = Radio()
                    pending = []
                    codec = nil
                    feed = nil
                    lastPacket = nil
                    overloaded.withLock { $0 = false }
                }
            }
            return
        }
        queue.async { [self] in
            defer { capacity.signal() }
            guard !overloaded.withLock({ $0 }) else { return }
            let late = abs(uptimeMS() - time) >= 170
            if late || lastPacket.map({ time - $0 > 260 }) == true {
                publish(.stalled)
                radio = Radio()
                pending = []
                codec = nil
                feed = nil
            }
            lastPacket = time
            guard !late else { return }
            var samples: [Float] = []
            radio.ingest(
                data,
                audio: { sequence, payload in
                    guard feed != nil else { return }
                    if codec == nil {
                        codec = makeDecoder()
                        if codec == nil { feed = nil; publish(.audioError(-1)); return }
                    }
                    codec?.decode(sequence: sequence, payload: payload, into: &samples)
                },
                signal: { signal in
                    publish(.signal(signal, arrived: time))
                })
            guard let feed, !samples.isEmpty else { return }
            if pending.isEmpty { firstSample = stamp }
            pending.append(contentsOf: samples)
            while pending.count >= 960 {
                let count = min(Int(VM_MAX_SAMPLES), pending.count)
                feed(Array(pending.prefix(count)), firstSample)
                pending.removeFirst(count)
                firstSample = stamp
            }
        }
    }
}
