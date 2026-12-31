import CryptoKit
import Foundation
import Security

/// Discovery is unsigned. Require explicit confirmation before using a new key.
public struct DirectIdentity: Codable, Sendable, Equatable {
    public let deviceId, hostKey: String
    public let methods: [String]
    public var valid: Bool {
        BonjourRoutes.identifier(deviceId) != nil && hostKey.utf8.count == 43 &&
        hostKey.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 } &&
        methods.contains(where: { ["code", "credential", "approval"].contains($0) })
    }

    static func key(of certificate: SecCertificate) -> String? {
        guard let key = SecCertificateCopyKey(certificate),
              let bytes = SecKeyCopyExternalRepresentation(key, nil) as Data?,
              let p256 = try? P256.Signing.PublicKey(x963Representation: bytes) else { return nil }
        return Data(SHA256.hash(data: p256.derRepresentation)).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public struct DirectCredential: Codable, Sendable, Equatable {
    public let id, credential: String
    var valid: Bool { UUID(uuidString: id) != nil && Self.secret(credential) }
    static func secret(_ value: String) -> Bool {
        value.utf8.count == 64 && value.allSatisfy { $0.isASCII && $0.isHexDigit }
    }
}

extension SignalingClient {
    public enum PairingFailure: LocalizedError {
        case legacy, unsupported, blocked, unavailable, expired, limited, identity
        public var errorDescription: String? {
            switch self {
            case .legacy: "This server uses legacy LAN pairing."
            case .unsupported: "The host rejected this pairing method."
            case .blocked: "The remote Mac denied access. Check Direct Network on that Mac."
            case .unavailable: "Approval is unavailable. Enter the Direct Network passcode instead."
            case .expired: "The approval request expired. Request approval again."
            case .limited: "Too many requests. Wait before trying again."
            case .identity: "Cannot verify the LAN identity. Check the host key and pair again."
            }
        }
    }

    public func directIdentity() async throws -> DirectIdentity? {
        guard isLAN else { throw PairingFailure.identity }
        let data: Data
        do { data = try await request("api/auth-info", timeout: 3) }
        catch PairingFailure.legacy { return nil }
        guard let info = try? JSONDecoder().decode(DirectIdentity.self, from: data), info.valid,
              hostKey == nil || hostKey == info.hostKey else { throw PairingFailure.identity }
        return info
    }

    public func authenticate(credential: DirectCredential) async throws {
        guard hostKey != nil, credential.valid else { throw PairingFailure.identity }
        let payload = try JSONEncoder().encode(["method": "credential", "id": credential.id,
                                                 "credential": credential.credential])
        _ = try await request("api/auth", method: "POST", body: payload, timeout: 3)
    }

    /// A nil result indicates one-time access through this client's ephemeral cookie jar.
    public func requestApproval(name: String, platform: String) async throws -> DirectCredential? {
        guard hostKey != nil else { throw PairingFailure.identity }
        struct Start: Decodable { let request: String; let expiresIn: Int }
        struct Poll: Decodable {
            var ok: Bool?
            var status, scope, credentialId, credential: String?
        }
        let body = try JSONEncoder().encode(["name": name, "platform": platform])
        let start = ContinuousClock.now
        let data = try await request("api/pair-request", method: "POST", body: body, timeout: 5)
        let ticket = try JSONDecoder().decode(Start.self, from: data)
        guard DirectCredential.secret(ticket.request), (1...60).contains(ticket.expiresIn) else {
            throw PairingFailure.unavailable
        }
        let deadline = start + .seconds(ticket.expiresIn)
        let poll = try JSONEncoder().encode(["request": ticket.request])
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .seconds(1))
            guard ContinuousClock.now < deadline else { break }
            let data = try await request("api/pair-result", method: "POST", body: poll, timeout: 5)
            try Task.checkCancellation()
            let result = try JSONDecoder().decode(Poll.self, from: data)
            if result.status == "pending" { continue }
            guard result.ok == true else { throw PairingFailure.blocked }
            if result.scope == "once" { return nil }
            guard result.scope == "persistent", let id = result.credentialId, let secret = result.credential else {
                throw PairingFailure.unavailable
            }
            let credential = DirectCredential(id: id, credential: secret)
            guard credential.valid else { throw PairingFailure.identity }
            return credential
        }
        throw PairingFailure.expired
    }
}
