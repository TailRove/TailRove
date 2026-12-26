import Foundation

/// TailRemote binary pen input. Send only after the host advertises stylus support.
public enum PenFrame {
    public enum Phase: UInt8, Sendable { case hover, down, move, up }

    /// Coordinates and pressure are fractions. Angles are in degrees.
    public static func encode(phase: Phase, x: Double, y: Double, pressure: Double,
                              tiltX: Double? = nil, tiltY: Double? = nil, azimuth: Double = 0,
                              roll: Double? = nil, barrel: Bool = false, eraser: Bool = false,
                              sequence: UInt32) -> Data {
        func unit(_ v: Double) -> UInt16 { v.isFinite ? UInt16((min(1, max(0, v)) * 65535).rounded()) : 0 }
        func tilt(_ v: Double?) -> UInt16 {
            guard let v, v.isFinite else { return 0 }
            return UInt16(bitPattern: Int16((min(90, max(-90, v)) * 100).rounded()))
        }
        func angle(_ v: Double) -> UInt16 {
            guard v.isFinite else { return 0 }
            let a = v.truncatingRemainder(dividingBy: 360)
            return UInt16(((a < 0 ? a + 360 : a) * 100).rounded()) % 36000
        }
        var flags = phase.rawValue
        if barrel { flags |= 4 }
        if eraser { flags |= 8 }
        if tiltX?.isFinite == true && tiltY?.isFinite == true { flags |= 16 }
        if roll?.isFinite == true { flags |= 32 }
        var data = Data(capacity: 20)
        data.append(9)
        data.append(flags)
        let force = phase == .down || phase == .move ? unit(pressure) : 0
        for value in [unit(x), unit(y), force, tilt(tiltX), tilt(tiltY), angle(azimuth), angle(roll ?? 0),
                      UInt16(truncatingIfNeeded: sequence), UInt16(sequence >> 16)] {
            data.append(UInt8(truncatingIfNeeded: value))
            data.append(UInt8(value >> 8))
        }
        return data
    }
}
