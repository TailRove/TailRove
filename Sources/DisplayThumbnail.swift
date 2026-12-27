import CoreImage
import SwiftUI
import WebRTC

// A local sink on an existing track. Only decoded frames are sampled. Neither
// the decoder nor the presentation queue waits for a thumbnail to finish.
final class ThumbnailSink: NSObject, RTCVideoRenderer, @unchecked Sendable {
    private static let worker = DispatchQueue(label: "TailRove.displayThumbnails", qos: .utility)
    // Keep thumbnail work off the GPU used for desktop presentation. At this
    // size, a linear sample is cheaper than a full-resolution filter pass.
    private static let context = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: true,
                                                      .highQualityDownsample: false])
    private let lock = NSLock()
    private var last: ContinuousClock.Instant?
    private var interval: Duration = .milliseconds(500)
    private var busy = false
    private var stopped = false
    private let deliver: @MainActor @Sendable (CGImage) -> Void

    init(deliver: @escaping @MainActor @Sendable (CGImage) -> Void) { self.deliver = deliver }

    func stop() { lock.withLock { stopped = true } }
    func reduceRate(_ reduced: Bool) {
        lock.withLock { interval = reduced ? .seconds(2) : .milliseconds(500) }
    }
    func setSize(_ size: CGSize) {}

    // Keep one read-only decoded buffer alive while scaling. Drop incoming
    // samples under load instead of building a queue of full-size frames.
    private struct Sample: @unchecked Sendable {
        let buffer: RTCVideoFrameBuffer
        let rotation: RTCVideoRotation
    }

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame, lock.withLock({
            let now = ContinuousClock.now
            guard !stopped, !busy, last.map({ now - $0 >= interval }) ?? true else { return false }
            busy = true
            last = now
            return true
        }) else { return }
        let sample = Sample(buffer: frame.buffer, rotation: frame.rotation)
        Self.worker.async { [weak self] in
            guard let self, !lock.withLock({ self.stopped }) else { return }
            let result = autoreleasepool { Self.image(from: sample.buffer, rotation: sample.rotation) }
            DispatchQueue.main.async { [weak self] in
                guard let self, lock.withLock({ self.busy = false; return !self.stopped }), let result else { return }
                deliver(result)
            }
        }
    }

    static func image(from buffer: RTCVideoFrameBuffer, rotation: RTCVideoRotation) -> CGImage? {
        guard let surface = StreamColor.surface(buffer) ?? (buffer as? RTCCVPixelBuffer)?.pixelBuffer else { return nil }
        var source = CIImage(cvPixelBuffer: surface, options: [.toneMapHDRtoSDR: true])
        if let cv = buffer as? RTCCVPixelBuffer, cv.requiresCropping() {
            let crop = CGRect(x: CGFloat(cv.cropX), y: source.extent.height - CGFloat(cv.cropY) - CGFloat(cv.cropHeight),
                              width: CGFloat(cv.cropWidth), height: CGFloat(cv.cropHeight))
            guard source.extent.contains(crop) else { return nil }
            source = source.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        }
        let oriented: CIImage
        switch rotation {
        case ._0: oriented = source
        case ._90: oriented = source.oriented(.right)
        case ._180: oriented = source.oriented(.down)
        case ._270: oriented = source.oriented(.left)
        @unknown default: return nil
        }
        let size = oriented.extent.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, 196 / size.width, 118 / size.height)
        let small = oriented.samplingLinear().transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let bounds = CGRect(x: 0, y: 0, width: max(1, (size.width * scale).rounded(.down)),
                            height: max(1, (size.height * scale).rounded(.down)))
        // Materialize only the small sRGB result. A deferred image could
        // retain the decoder surface and perform the draw on the UI thread.
        return context.createCGImage(small, from: bounds, format: .RGBA8,
                                     colorSpace: CGColorSpace(name: CGColorSpace.sRGB), deferred: false)
    }
}

@MainActor final class DisplayThumbnail: ObservableObject {
    @Published private(set) var image: CGImage?
    private var subscription: (RTCVideoTrack, ThumbnailSink)?

    func start(_ track: RTCVideoTrack, reduced: Bool = false,
               sample: (@MainActor @Sendable (CGImage) -> Void)? = nil) {
        guard subscription?.0 !== track else { return }
        stop()
        let sink = ThumbnailSink { [weak self] image in
            self?.image = image
            sample?(image)
        }
        sink.reduceRate(reduced)
        subscription = (track, sink)
        track.add(sink)
    }

    func reduceRate(_ reduced: Bool) { subscription?.1.reduceRate(reduced) }

    func stop() {
        guard let (track, sink) = subscription else { return }
        sink.stop()
        track.remove(sink)
        subscription = nil
        image = nil
    }
}

struct PreviewSource: View {
    @ObservedObject var stream: VideoReadout
    let display: String
    let number: Int

    var body: some View {
        if stream.activeDisplay == display, !stream.inputBlocked, !stream.preparing,
           let desktop = stream.desktop, let track = desktop.thumbnailTrack {
            LivePreviewImage(desktop: desktop, track: track, number: number, reduced: (stream.value.rendererDrops ?? 0) > 0 ||
                ProcessInfo.processInfo.isLowPowerModeEnabled).id(ObjectIdentifier(track))
        }
    }
}

// The image updates only this view, not the session toolbar or video surface.
private struct LivePreviewImage: View {
    let desktop: DesktopView
    let track: RTCVideoTrack
    let number: Int
    let reduced: Bool
    @StateObject private var thumbnail = DisplayThumbnail()
    var body: some View {
        ZStack {
            if let image = thumbnail.image {
                Image(decorative: image, scale: 2)
                    .resizable().scaledToFit()
                    .frame(width: 98, height: 59)
                    .background(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(alignment: .bottomLeading) {
                        Text(String(number)).font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.white).frame(width: 16, height: 16)
                            .background(.black.opacity(0.75), in: Circle()).padding(3)
                    }
            }
        }
        .frame(width: 98, height: 59)
        .onAppear {
            thumbnail.start(track, reduced: reduced) { [weak desktop = desktop, weak track = track] image in
                guard let desktop, let track, desktop.thumbnailTrack === track,
                      let query = desktop.spaceQuery else { return }
                desktop.spacePreviews.offer(image, for: query)
            }
        }
        .onChange(of: reduced) { _, value in thumbnail.reduceRate(value) }
        .onDisappear {
            thumbnail.stop()
            desktop.spacePreviews.discardPending()
        }
    }
}

// Reuse only the display card's tiny sRGB images. A desktop may be inactive
// for hours, so store just its last confirmed view for this connection.
@MainActor final class SpacePreviews {
    private var scope: SpaceQuery?
    private var inventory: SpaceInventory?
    private var images = [Int: CGImage]()
    private var pending: (image: CGImage, time: ContinuousClock.Instant)?
    private var earliest: ContinuousClock.Instant?

    func reset() {
        scope = nil
        inventory = nil
        images.removeAll()
        pending = nil
        earliest = nil
    }

    func offer(_ image: CGImage, for query: SpaceQuery, now: ContinuousClock.Instant = .now) {
        guard image.width <= 196, image.height <= 118 else { return }
        if query != scope { reset(); scope = query }
        guard earliest.map({ now >= $0 }) ?? true else { return }
        pending = (image, now)
    }

    // Consume at the existing one-second Space check. Discard the frame that
    // straddled a desktop switch, including transitions into full-screen apps.
    func confirm(_ list: SpaceInventory?, for query: SpaceQuery,
                 now: ContinuousClock.Instant = .now) -> [Int: CGImage] {
        guard let list, list.offersShortcuts else { reset(); return [:] }
        if scope != query { reset(); scope = query }
        if let previous = inventory, previous != list {
            if !previous.matchesOrder(list) { images.removeAll() }
            pending = nil
            earliest = now + .milliseconds(350)
        }
        inventory = list
        defer { pending = nil }
        if let pending, now - pending.time <= .seconds(1), list.desktops.contains(list.active) {
            images[list.active] = pending.image
        }
        return images
    }

    func discardPending() { pending = nil }
}
