import AVFoundation
import WebRTC
import Foundation

// Holding the entire reserve in AVFoundation can exhaust its short queue.
// Retain the original surfaces, sending only the next few deadlines to it.
private final class PresentationQueue: @unchecked Sendable {
    private struct Frame {
        let sample: CMSampleBuffer
        let due: Double
        let bytes: Int
    }
    private let lock = NSLock()
    private let output: AVSampleBufferVideoRenderer
    private let meter: RenderMeter
    private let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(
        label: "TailRove.Presentation", qos: .userInteractive))
    private var pending = [Frame]()
    private var retained = 0
    private static let lead = 0.018
    private static let maxFrames = 16
    private static let maxBytes = 128 * 1024 * 1024

    static func capacity(bytes: Int) -> Int {
        max(1, min(maxFrames, maxBytes / max(1, bytes)))
    }

    init(_ output: AVSampleBufferVideoRenderer, meter: RenderMeter) {
        self.output = output
        self.meter = meter
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.drain() }
        }
        timer.activate()
    }
    deinit { timer.cancel() }

    func reset() {
        lock.withLock {
            timer.schedule(deadline: .distantFuture)
            pending.removeAll()
            retained = 0
        }
    }

    func submit(_ sample: CMSampleBuffer, due: Double, bytes: Int) {
        lock.withLock {
            let first = pending.isEmpty
            pending.append(Frame(sample: sample, due: due, bytes: bytes))
            retained += bytes
            // Bound both frame count and memory on high-resolution HDR streams.
            while pending.count > 1 && (pending.count > Self.maxFrames || retained > Self.maxBytes) {
                discard()
            }
            if first { drain() }
        }
    }

    private func discard() {
        retained -= pending.removeFirst().bytes
        meter.skip()
    }

    private func drain() {
        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        while pending.count > 1 && pending[1].due <= now { discard() }
        while let next = pending.first {
            let wait = next.due - now - Self.lead
            if wait > 0 {
                timer.schedule(deadline: .now() + wait, leeway: .milliseconds(1))
                return
            }
            guard output.isReadyForMoreMediaData else {
                if next.due <= now { discard(); continue }
                timer.schedule(deadline: .now() + .milliseconds(2))
                return
            }
            retained -= pending.removeFirst().bytes
            output.enqueue(next.sample)
        }
    }
}

// WebRTC already schedules decoded frames. Pass VideoToolbox surfaces straight
// to AVFoundation instead of converting each frame to I420 and uploading it.
final class DesktopRenderer: NSObject, RTCVideoRenderer {
    private let output: AVSampleBufferVideoRenderer
    private let meter: RenderMeter
    private let queue: PresentationQueue
    private var format: CMVideoFormatDescription?
    private var fallback: ((RTCVideoFrame) -> Void)?

    init(output: AVSampleBufferVideoRenderer, meter: RenderMeter = RenderMeter(), fallback: @escaping (RTCVideoFrame) -> Void) {
        self.output = output
        self.meter = meter
        self.queue = PresentationQueue(output, meter: meter)
        self.fallback = fallback
    }

    func setSize(_ size: CGSize) {}
    func reset() { queue.reset() }

    // A single video track delivers frames serially, outside the main thread.
    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame, let fallback else { return }
        guard frame.rotation == ._0, let image = StreamColor.surface(frame.buffer),
              frame.width == CVPixelBufferGetWidth(image),
              frame.height == CVPixelBufferGetHeight(image),
              output.status != .failed else {
            queue.reset()
            self.fallback = nil
            fallback(frame)
            return
        }
        do {
            let description: CMVideoFormatDescription
            if let format, format.matchesImageBuffer(image) {
                description = format
            } else {
                description = try CMVideoFormatDescription(imageBuffer: image)
                format = description
            }
            let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            let source = frame.timeStamp == 0 ? Double(frame.timeStampNs) / 1e9 :
                Double(UInt32(bitPattern: frame.timeStamp)) / 90_000
            let bytes = CVPixelBufferGetDataSize(image)
            let due = meter.schedule(source: source, now: now,
                                     queueCapacity: PresentationQueue.capacity(bytes: bytes))
            let timing = CMSampleTimingInfo(duration: .invalid,
                presentationTimeStamp: CMTime(seconds: due, preferredTimescale: 1_000_000), decodeTimeStamp: .invalid)
            let sample = try CMSampleBuffer(imageBuffer: image, formatDescription: description, sampleTiming: timing)
            if due <= now { sample.sampleAttachments[0][.displayImmediately] = true }
            queue.submit(sample, due: due, bytes: bytes)
        } catch {
            queue.reset()
            self.fallback = nil
            fallback(frame)
        }
    }
}
