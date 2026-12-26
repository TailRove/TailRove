import Foundation
import Darwin

/// Unauthenticated discovery hints. Recheck status and pairing before using a passcode.
public struct BonjourRoutes: Sendable {
    public let tail: Endpoint?
    public let direct: LANAddress?
    public let deviceId: String?

    static func identifier(_ value: String?) -> String? {
        guard let value, (16...64).contains(value.utf8.count),
              value.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                  (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        return value
    }

    public init(txt: [String: Data], addresses: [Data], port: Int, networks: [LocalSubnet] = LocalSubnet.current) {
        func field(_ key: String) -> String? { txt[key].flatMap { String(data: $0, encoding: .utf8) } }
        deviceId = Self.identifier(field("id"))
        tail = field("url").flatMap { try? Endpoint($0) }
        // Old HTTPS advertisements used the HTTPS port. Never treat it as a LAN port.
        guard field("scheme") == "http", txt["url"] == nil || tail != nil,
              txt["port"] == nil || field("port") == String(port),
              tail == nil || (field("host") != nil && txt["port"] != nil && tail?.url.port != port)
        else { direct = nil; return }
        let candidates = addresses.compactMap { bytes -> LANAddress? in
            guard bytes.count >= MemoryLayout<sockaddr_in>.size else { return nil }
            var addr = bytes.withUnsafeBytes { $0.loadUnaligned(as: sockaddr_in.self) }
            guard addr.sin_family == AF_INET else { return nil }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &addr.sin_addr, &buffer, socklen_t(buffer.count)) != nil else { return nil }
            let ip = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            return LANAddress(ip, port: port, networks: networks)
        }
        // A TXT host can rank resolved addresses, never supply an address.
        direct = candidates.first { $0.ip == field("host") } ?? candidates.first
    }
}
