import TailRoveCore
import Foundation
import Darwin
import CryptoKit
import SystemConfiguration

extension LocalSubnet {
    // Scope saved trust to this gateway and subnet, not just a reused private IP.
    // macOS supplies the gateway identity as part of the active DHCP service.
    func networkID() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "TailRove" as CFString, nil, nil),
              let services = SCDynamicStoreCopyMultiple(store, nil, ["State:/Network/Service/[^/]+/IPv4"] as CFArray)
                as? [String: [String: Any]] else { return nil }
        for service in services.values {
            guard service["InterfaceName"] as? String == interface,
                  let gateway = service["Router"] as? String,
                  let hardware = service["ARPResolvedHardwareAddress"] as? String, !hardware.isEmpty,
                  service["ARPResolvedIPAddress"] as? String == gateway else { continue }
            let key = "\(gateway)|\(hardware)|\(address & mask)|\(mask)"
            return Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
        }
        return nil
    }
}

enum LocalCommand {
    static func output(_ executable: String, _ arguments: [String], timeout: Int = 5) -> String? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let reader = pipe.fileHandleForReading
        let deadline = ContinuousClock.now + .seconds(timeout)
        var result = Data()
        var slot = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        // Poll in short intervals so cancellation, oversized output and a
        // subprocess holding a pipe open cannot block window restoration.
        defer {
            try? reader.close()
            if process.isRunning { process.terminate() }
        }
        while !Task.isCancelled && ContinuousClock.now < deadline {
            let ready = poll(&slot, 1, 50)
            if ready < 0 { if errno == EINTR { continue }; return nil }
            if ready == 0 { continue }
            var chunk = [UInt8](repeating: 0, count: 4096)
            let count = Darwin.read(reader.fileDescriptor, &chunk, 4096)
            if count < 0 { if errno == EINTR { continue }; return nil }
            if count == 0 {
                while process.isRunning && !Task.isCancelled && ContinuousClock.now < deadline { usleep(1000) }
                guard !process.isRunning, process.terminationStatus == 0 else { return nil }
                return String(data: result, encoding: .utf8)
            }
            guard result.count + count <= 65536 else { return nil }
            result.append(contentsOf: chunk.prefix(count))
        }
        return nil
    }
}

struct LANPair: Identifiable, Equatable {
    let address: LANAddress
    let tail: Endpoint?
    let networkID: String?
    var destination: String { tail?.url.absoluteString ?? address.url.absoluteString }
    var id: String { destination + "|" + (networkID ?? "") }

    static func resolve(_ address: LANAddress, tail: Endpoint?) async -> Self? {
        guard let fresh = LANAddress(address.ip, port: address.port), fresh == address else { return nil }
        let key = await Task.detached { fresh.subnet.networkID() }.value
        return LANPair(address: fresh, tail: tail, networkID: key)
    }

    func savedLogin() -> String? { LANPasscodes.local.read(self) }
    func savedPasscode() -> String? {
        guard let raw = savedLogin(), !raw.hasPrefix("{") else { return nil }
        return raw
    }
    func save(_ passcode: String) throws { try LANPasscodes.local.save(passcode, for: self) }
    func forget() { LANPasscodes.local.forget(self) }
}

// Store the pin and authentication material together inside the existing
// network-scoped Secure Enclave envelope. Never persist a session cookie.
struct LANLogin: Codable, Sendable {
    let identity: DirectIdentity?
    var code: String?
    var credential: DirectCredential?

    init(identity: DirectIdentity?, code: String? = nil, credential: DirectCredential? = nil) {
        self.identity = identity
        self.code = code
        self.credential = credential
    }

    static func decode(_ value: String) throws -> Self {
        if !value.hasPrefix("{") { return Self(identity: nil, code: value) }
        let login = try JSONDecoder().decode(Self.self, from: Data(value.utf8))
        guard login.identity?.valid == true, login.code == nil || login.credential == nil else {
            throw SignalingClient.PairingFailure.identity
        }
        return login
    }

    func encoded() throws -> String {
        if identity == nil, let code { return code }
        return String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
    }

    func check(_ discovered: DirectIdentity?, expected: String?) throws {
        if let identity {
            guard discovered?.deviceId == identity.deviceId, discovered?.hostKey == identity.hostKey else {
                throw SignalingClient.PairingFailure.identity
            }
        }
        if let discovered, let expected, discovered.deviceId != expected { throw SignalingClient.PairingFailure.identity }
    }
}
