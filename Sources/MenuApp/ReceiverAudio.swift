@preconcurrency import AVFoundation
import CoreAudio
import MicAudio
import os

/// A capture session with exactly one explicitly identified USB input. The
/// requested sample format is an output conversion local to this session.
nonisolated final class ReceiverAudio: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.dji-vibe-mic.receiver", qos: .userInitiated)
    private let samples = DispatchQueue(label: "local.dji-vibe-mic.samples", qos: .userInitiated)
    private let current = OSAllocatedUnfairLock(initialState: UInt64(0))
    private var session: AVCaptureSession?
    private var reader: Reader?
    private var output: AVCaptureAudioDataOutput?
    private var watchdog: DispatchSourceTimer?

    static var allowed: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    func configure(_ receiver: Receiver?, feed: PCMFeed?, failed: @escaping @MainActor @Sendable () -> Void = {}) {
        let token = current.withLock { value in
            value &+= 1; return value
        }
        queue.async { [self] in
            stop()
            guard let receiver, let feed, isCurrent(token) else { return }
            let report: @Sendable () -> Void = { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    if self?.isCurrent(token) == true { failed() }
                }
            }
            guard Self.allowed, let device = AVCaptureDevice(uniqueID: receiver.uid),
                device.isConnected, device.uniqueID == receiver.uid, device.hasMediaType(.audio),
                UInt32(bitPattern: device.transportType) == kAudioDeviceTransportTypeUSB,
                Receiver.matches(device.localizedName), let input = try? AVCaptureDeviceInput(device: device)
            else { report(); return }
            let capture = AVCaptureSession()
            let sink = AVCaptureAudioDataOutput()
            sink.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Int(VM_RATE),
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
            guard capture.canAddInput(input) else { report(); return }
            capture.addInput(input)
            guard capture.canAddOutput(sink) else { report(); return }
            capture.addOutput(sink)
            guard isCurrent(token) else { return }
            let reader = Reader(feed: feed)
            sink.setSampleBufferDelegate(reader, queue: samples)
            session = capture
            output = sink
            self.reader = reader
            capture.startRunning()
            guard isCurrent(token) else { stop(); return }
            guard capture.isRunning else { stop(); report(); return }

            // Only exists while this specific receiver is being read. A
            // detached, interrupted or silent callback queue must be released.
            let check = DispatchSource.makeTimerSource(queue: queue)
            check.schedule(deadline: .now() + 1, repeating: .milliseconds(500))
            check.setEventHandler { [weak self, weak reader] in
                guard let self, self.isCurrent(token), let reader else { return }
                if self.session?.isRunning != true || !reader.healthy {
                    self.stop()
                    report()
                }
            }
            watchdog = check
            check.resume()
        }
    }

    private func isCurrent(_ token: UInt64) -> Bool { current.withLock { $0 == token } }

    private func stop() {
        watchdog?.cancel()
        watchdog = nil
        output?.setSampleBufferDelegate(nil, queue: nil)
        session?.stopRunning()
        output = nil
        reader = nil
        session = nil
    }

    private final class Reader: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
        let feed: PCMFeed
        let last = OSAllocatedUnfairLock(initialState: uptimeMS())
        var healthy: Bool { uptimeMS() - last.withLock { $0 } < 950 }
        init(feed: @escaping PCMFeed) { self.feed = feed }

        func captureOutput(
            _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
            from connection: AVCaptureConnection
        ) {
            if ReceiverAudio.unpack(sampleBuffer, into: feed) {
                last.withLock { $0 = uptimeMS() }
            }
        }
    }

    /// Validate the complete buffer before publishing any packet. USB
    /// hardware can deliver a 4,096-frame block, larger than one HAL packet.
    static func unpack(_ buffer: CMSampleBuffer, into feed: PCMFeed) -> Bool {
        let stamp = mach_absolute_time()
        guard CMSampleBufferDataIsReady(buffer), let format = CMSampleBufferGetFormatDescription(buffer),
            let pcm = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
            pcm.mFormatID == kAudioFormatLinearPCM, pcm.mSampleRate == Double(VM_RATE),
            pcm.mChannelsPerFrame == 1, pcm.mBytesPerFrame == 4, pcm.mBitsPerChannel == 32,
            pcm.mFormatFlags & kAudioFormatFlagIsFloat != 0, pcm.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
            let data = CMSampleBufferGetDataBuffer(buffer)
        else { return false }
        let count = CMSampleBufferGetNumSamples(buffer)
        guard count > 0, count <= 8192, CMBlockBufferGetDataLength(data) == count * 4 else { return false }
        for offset in stride(from: 0, to: count, by: Int(VM_MAX_SAMPLES)) {
            let length = min(Int(VM_MAX_SAMPLES), count - offset)
            var samples = [Float](repeating: 0, count: length)
            let result = samples.withUnsafeMutableBytes { storage in
                CMBlockBufferCopyDataBytes(
                    data, atOffset: offset * 4, dataLength: storage.count, destination: storage.baseAddress!)
            }
            guard result == noErr else { return false }
            feed(samples, stamp)
        }
        return true
    }
}
