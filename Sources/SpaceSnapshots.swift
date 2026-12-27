import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// ScreenCaptureKit has no Space selector. This optional, read-only operation
// requires macOS screen recording consent AND the explicit per-peer grant.
// Only the host sees WindowServer IDs and full-size images.
struct SnapshotPlan: Sendable {
    let connection: Int32
    let slots: [Int: UInt64]

    static var available: Bool {
        let system = ProcessInfo.processInfo
        return (26...27).contains(system.operatingSystemVersion.majorVersion) &&
            system.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue &&
            !system.isLowPowerModeEnabled && CGPreflightScreenCaptureAccess()
    }
}

actor SpaceCamera {
    static let shared = SpaceCamera()
    typealias Capture = @Sendable @convention(c) (Int32, UInt64, UInt32) -> Unmanaged<CFTypeRef>?
    private let capture: Capture? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let symbol = dlsym(library, "SLSHWCaptureSpace") else { return nil }
        return unsafeBitCast(symbol, to: Capture.self)
    }()
    private let context = CIContext(options: [.cacheIntermediates: false, .highQualityDownsample: false])
    private var cursor = 0
    private var last: ContinuousClock.Instant?

    func take(_ plan: SnapshotPlan) -> [Int: Data] {
        let start = ContinuousClock.now
        let keys = plan.slots.keys.sorted()
        guard let capture, !keys.isEmpty, last.map({ start - $0 >= .milliseconds(950) }) ?? true,
              SnapshotPlan.available else { return [:] }
        last = start
        var result = [Int: Data]()
        for _ in 0..<min(keys.count, 4) {
            guard !Task.isCancelled, ContinuousClock.now - start < .milliseconds(180) else { break }
            let index = keys[cursor % keys.count]
            cursor = (cursor + 1) % keys.count
            guard let space = plan.slots[index] else { continue }
            result[index] = autoreleasepool {
                guard let value = capture(plan.connection, space, 0)?.takeRetainedValue(),
                      CFGetTypeID(value) == CFArrayGetTypeID(), let images = value as? [CGImage],
                      images.count == 1, let frame = images.first else { return nil }
                return Self.encode(frame, context: context)
            }
        }
        return result
    }

    static func encode(_ frame: CGImage, context: CIContext) -> Data? {
        guard frame.width > 0, frame.height > 0, let color = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let scale = min(1, 116 / CGFloat(frame.width), 72 / CGFloat(frame.height))
        let small = CIImage(cgImage: frame).samplingLinear().transformed(by: .init(scaleX: scale, y: scale))
        let rect = CGRect(x: 0, y: 0, width: max(1, floor(small.extent.width)), height: max(1, floor(small.extent.height)))
        guard let data = context.jpegRepresentation(of: small.cropped(to: rect), colorSpace: color,
            options: [.init(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.57]),
              data.count <= SnapshotPart.limit else { return nil }
        return data
    }
}

// Each JPEG travels in small, independent datagrams on the existing Tailscale
// socket. No retransmission queue. A lost part costs one refresh of one tile.
struct SnapshotPart: Codable, Sendable {
    static let bytes = 640
    static let limit = 10 * bytes
    let nonce: UUID
    let slot: Int
    let index: Int
    let count: Int
    let bytes: Data

    static func split(_ data: Data, slot: Int, nonce: UUID) -> [Self] {
        guard !data.isEmpty, data.count <= limit else { return [] }
        let count = (data.count + bytes - 1) / bytes
        return (0..<count).map { index in
            let start = index * bytes
            return Self(nonce: nonce, slot: slot, index: index, count: count,
                        bytes: data.subdata(in: start..<min(data.count, start + bytes)))
        }
    }

    static func end(_ nonce: UUID) -> Self {
        Self(nonce: nonce, slot: -1, index: 0, count: 0, bytes: Data())
    }
}

struct SnapshotBatch {
    let nonce: UUID
    let inventory: SpaceInventory
    private var pending = [Int: [Data?]]()
    private(set) var pictures = [Int: CGImage]()
    init(nonce: UUID, inventory: SpaceInventory) {
        self.nonce = nonce
        self.inventory = inventory
    }

    // Return true on the end marker for this request only.
    mutating func accept(_ part: SnapshotPart) -> Bool {
        guard nonce == part.nonce else { return false }
        if part.slot == -1 { return part.count == 0 && part.bytes.isEmpty }
        guard inventory.desktops.contains(part.slot), part.slot != inventory.active,
              (1...10).contains(part.count), (0..<part.count).contains(part.index),
              !part.bytes.isEmpty, part.bytes.count <= SnapshotPart.bytes,
              pending[part.slot] != nil || pending.count < 4 else { return false }
        if pending[part.slot] == nil { pending[part.slot] = Array(repeating: nil, count: part.count) }
        guard pending[part.slot]?.count == part.count, pending[part.slot]?[part.index] == nil else { return false }
        pending[part.slot]?[part.index] = part.bytes
        guard let fragments = pending[part.slot], !fragments.contains(nil) else { return false }
        let data = fragments.compactMap { $0 }.reduce(into: Data()) { $0.append($1) }
        guard data.starts(with: [0xff, 0xd8]), let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Int, (1...116).contains(w),
              let h = properties[kCGImagePropertyPixelHeight] as? Int, (1...72).contains(h),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return false }
        pictures[part.slot] = image
        return false
    }
}
