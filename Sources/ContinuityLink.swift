import Foundation
import Network
import TailRoveCore

/// Use the authenticated MagicDNS name, never an address supplied by LAN discovery.
@MainActor final class ContinuityLink {
    private let connection: NWConnection
    private let local: IPv4Address
    private let interface: String

    private init(local: IPv4Address, interface: String, peer: IPv4Address) {
        self.local = local
        self.interface = interface
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(local), port: .any)
        connection = NWConnection(host: .ipv4(peer), port: 37448, using: params)
    }

    static func connect(_ endpoint: Endpoint) async -> ContinuityLink? {
        guard let (local, interface) = try? ContinuityTransport.tunnel(),
              let host = endpoint.url.host?.lowercased(),
              let directory = await ContinuityDirectory.read() else { return nil }
        let matches = directory.Peer.values.filter {
            $0.DNSName?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn:".")) == host
        }
        let source = local.rawValue.map(String.init).joined(separator: ".")
        guard matches.count == 1, let node = matches.first,
              let address = node.TailscaleIPs.first(where: { IPv4Address($0) != nil }),
              directory.member(localIP: source, remoteIP: address) == node.ID,
              let peer = IPv4Address(address), ContinuityTransport.overlay(peer), !Task.isCancelled else { return nil }
        let link = ContinuityLink(local: local, interface: interface, peer: peer)
        return await link.start() ? link : nil
    }

    private func start() async -> Bool {
        let events = AsyncStream<NWConnection.State>.makeStream()
        connection.stateUpdateHandler = { state in events.continuation.yield(state) }
        connection.start(queue: .global(qos: .userInitiated))
        let timer = timeout()
        defer { timer.cancel(); connection.stateUpdateHandler = nil; events.continuation.finish() }
        for await event in events.stream {
            switch event {
            case .ready: return true
            case .waiting, .failed, .cancelled: close(); return false
            default: break
            }
        }
        close()
        return false
    }
    private func timeout() -> Task<Void, Never> {
        Task { [connection] in
            do { try await Task.sleep(for: .seconds(2)); connection.cancel() } catch {}
        }
    }
    func close() { connection.cancel() }

    // Exactly one bounded line in each direction. A timeout always discards the
    // socket so a late response cannot acknowledge a different action.
    func send(_ request: ContinuityRequest) async throws -> ContinuityReply {
        let (source, name) = try ContinuityTransport.tunnel()
        guard source == local, name == interface,
              connection.currentPath?.availableInterfaces.contains(where: { $0.name == name }) == true
        else { throw Failure.invalid }
        try Task.checkCancellation()
        let timer = timeout()
        defer { timer.cancel() }
        var bytes = try JSONEncoder().encode(request)
        bytes.append(10)
        guard bytes.count < 8192 else { throw Failure.invalid }
        connection.send(content: bytes, completion: .contentProcessed { [connection] error in
            if error != nil { connection.cancel() }
        })
        var line = Data()
        repeat {
            let chunk: Data = try await withCheckedThrowingContinuation { result in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 8192 - line.count) { bytes, _, _, error in
                    if let bytes, !bytes.isEmpty, error == nil { result.resume(returning: bytes) }
                    else { result.resume(throwing: Failure.invalid) }
                }
            }
            line.append(chunk)
            guard line.count < 8192 else { throw Failure.invalid }
        } while !line.contains(10)
        guard line.firstIndex(of:10) == line.count - 1 else { throw Failure.invalid }
        return try JSONDecoder().decode(ContinuityReply.self, from:line)
    }
    enum Failure: Error { case invalid }
}
