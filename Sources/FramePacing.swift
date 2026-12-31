import TailRoveCore
import Foundation

final class RenderMeter: @unchecked Sendable {
    private let lock = NSLock()
    #if os(macOS)
    private var pacing = FramePacing(extendedReserve: true)
    #else
    private var pacing = FramePacing()
    #endif
    private var mode = PlaybackMode.interactive
    private var jitter = 0.0
    private var synchronizedAudio = false
    private var skips = 0
    private var delay = 0.0
    private var scheduled = FrameIntervals()
    func takeIntervals() -> (Double, Double)? { lock.withLock { scheduled.take() } }
    func takeSummary() -> FrameIntervals.Summary? { lock.withLock { scheduled.takeSummary() } }
    var snapshot: (skips: Int, delay: Double) { lock.withLock { (skips, delay) } }
    var needsExtendedBarrier: Bool { lock.withLock { mode == .smooth || delay > FramePacing.maxDelay } }
    func configure(mode: PlaybackMode, jitter: Double) {
        lock.withLock { self.mode = mode; self.jitter = jitter.isFinite ? max(0, jitter) : 0 }
    }
    func setRate(_ fps: Int) { lock.withLock { pacing.rate(fps) } }
    func setSynchronizedAudio(_ value: Bool) {
        lock.withLock { synchronizedAudio = value }
    }
    func pathChanged() { lock.withLock { pacing.pathChanged() } }
    func skip() {
        lock.withLock {
            skips += 1
            pacing.rendererFull()
        }
    }
    func schedule(source: Double, now: Double, queueCapacity: Int? = nil) -> Double {
        lock.withLock {
            // WebRTC schedules synchronized playout against the audio clock.
            // Drain the extra video-only queue smoothly when audio starts.
            let due = pacing.schedule(source: source, now: now,
                                      mode: synchronizedAudio ? .interactive : mode, jitter: jitter,
                                      queueCapacity: queueCapacity)
            scheduled.record(due)
            delay = due - now
            return due
        }
    }
}
