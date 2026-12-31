import Foundation
import TailRoveCore

@main struct DirectApproval {
    static func main() async throws {
        let port = UInt16(CommandLine.arguments[1])!
        let key = CommandLine.arguments[2]
        func fresh() -> SignalingClient { SignalingClient(loopback: port, hostKey: key) }
        let wrong = SignalingClient(loopback: port, hostKey: String(repeating: "a", count: 43))
        guard (try? await wrong.directIdentity()) == nil,
              try await fresh().directIdentity()?.methods.contains("approval") == true else { fatalError("pin") }
        for (code, expected) in [("400", "unsupported"), ("401", "code"), ("403", "blocked"),
                                 ("429", "limited"), ("empty", "unavailable")] {
            do { try await fresh().authenticate(code); fatalError("accepted \(code)") }
            catch is SignalingClient.InvalidPasscode { precondition(expected == "code") }
            catch let e as SignalingClient.PairingFailure { precondition(String(describing: e) == expected) }
        }
        let manual = fresh()
        try await manual.authenticate("sample")
        _ = try await manual.status()
        guard (try? await fresh().status()) == nil else { fatalError("cookie leak") }
        let once = fresh()
        guard try await once.requestApproval(name: "once", platform: "macOS") == nil else { fatalError("one time") }
        _ = try await once.status()
        let persistent = fresh()
        guard let grant = try await persistent.requestApproval(name: "persistent", platform: "macOS") else { fatalError("credential") }
        _ = try await persistent.status()
        let next = fresh()
        try await next.authenticate(credential: grant)
        _ = try await next.status()
        do { try await fresh().authenticate(credential: grant); fatalError("revoked") }
        catch is SignalingClient.InvalidPasscode {}
        for (name, expected) in [("denied", "blocked"), ("expired", "expired"), ("disabled", "unavailable")] {
            do { _ = try await fresh().requestApproval(name: name, platform: "macOS"); fatalError(name) }
            catch let e as SignalingClient.PairingFailure { precondition(String(describing: e) == expected) }
        }
        let cancel = Task { try await fresh().requestApproval(name:"cancel",platform:"macOS") }
        try await Task.sleep(for:.milliseconds(350))
        cancel.cancel()
        do { _ = try await cancel.value; fatalError("cancelled") } catch is CancellationError {}
        print("Pinned TLS, dual-format code, approval, expiry, revocation and cookie isolation passed")
    }
}
