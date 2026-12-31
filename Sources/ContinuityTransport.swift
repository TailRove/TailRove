import Foundation
import Network
import Darwin

/// Network.framework owns TCP framing and flow control. Accept only peers on
/// the same Tailscale tunnel. Bind neither the LAN nor a wildcard address.
@MainActor final class ContinuityTransport {
    private let listener: NWListener
    let address: String
    private let interface: String
    private var sockets = [UUID:NWConnection]()
    var started: (() -> Void)?
    var failed: (() -> Void)?
    var receive: ((UUID, ContinuityRequest) async -> ContinuityReply)?
    var departed: ((UUID) -> Void)?

    static func overlay(_ ip: IPv4Address) -> Bool {
        ip.rawValue[0] == 100 && (64...127).contains(ip.rawValue[1])
    }
    static func tunnel() throws -> (IPv4Address,String) {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { throw Failure.unavailable }
        defer { freeifaddrs(list) }
        var candidates = [(IPv4Address,String)]()
        var item = list
        while let entry = item {
            defer { item = entry.pointee.ifa_next }
            let name = String(cString: entry.pointee.ifa_name)
            guard name.hasPrefix("utun"), let p = entry.pointee.ifa_addr, p.pointee.sa_family == AF_INET else { continue }
            var raw = p.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            if let ip = IPv4Address(Data(bytes: &raw, count: 4)), Self.overlay(ip) { candidates.append((ip,name)) }
        }
        guard candidates.count == 1, let (ip,name) = candidates.first else { throw Failure.unavailable }
        return (ip,name)
    }
    var boundToCurrentTunnel: Bool {
        Self.matches(try? Self.tunnel(), address: address, interface: interface)
    }
    static func matches(_ tunnel: (IPv4Address, String)?, address: String, interface: String) -> Bool {
        guard let (ip, name) = tunnel else { return false }
        return name == interface && ip.rawValue.map(String.init).joined(separator: ".") == address
    }
    func address(of id:UUID) -> String? {
        guard boundToCurrentTunnel, let socket = sockets[id], case .hostPort(.ipv4(let ip), _) = socket.endpoint,
              socket.currentPath?.availableInterfaces.contains(where: { $0.name == interface }) == true else { return nil }
        return ip.rawValue.map(String.init).joined(separator: ".")
    }
    init() throws {
        let (ip,name) = try Self.tunnel()
        interface = name
        address = ip.rawValue.map(String.init).joined(separator: ".")
        let config = NWParameters.tcp
        config.requiredLocalEndpoint = .hostPort(host: .ipv4(ip), port: 37448)
        listener = try NWListener(using: config)
    }
    enum Failure: Error { case unavailable }
    func start() {
        listener.newConnectionHandler = { [weak self] socket in
            Task { @MainActor in
                guard let self else { socket.cancel(); return }
                self.accept(socket)
            }
        }
        listener.stateUpdateHandler = { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                switch status {
                case .ready:
                    self.started?()
                case .failed, .waiting: self.failed?()
                default: break
                }
            }
        }
        listener.start(queue: .main)
    }
    private func accept(_ socket: NWConnection) {
        guard sockets.count < 6, receive != nil, case .hostPort(.ipv4(let ip), _) = socket.endpoint,
              Self.overlay(ip) else { socket.cancel(); return }
        let id = UUID()
        sockets[id] = socket
        socket.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, let link = self.sockets[id] else { return }
                switch state {
                case .ready:
                    guard link.currentPath?.availableInterfaces.contains(where: { $0.name == self.interface }) == true
                    else { self.close(id); return }
                    self.read(id)
                case .failed, .cancelled, .waiting: self.close(id)
                default: break
                }
            }
        }
        socket.start(queue: .main)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if self?.confirmed.contains(id) != true { self?.close(id) }
        }
    }
    private var confirmed = Set<UUID>()
    private func read(_ id: UUID, prefix: Data = Data()) {
        guard let socket = sockets[id] else { return }
        socket.receive(minimumIncompleteLength: 1, maximumLength: 8192 - prefix.count) { [weak self] data,_,done,error in
            Task { @MainActor in
                guard let self, let link = self.sockets[id] else { return }
                guard error == nil, !done, let data, !data.isEmpty else { self.close(id); return }
                let line = prefix + data
                guard line.count < 8192 else { self.close(id); return }
                guard let newline = line.firstIndex(of: 10) else { self.read(id,prefix:line); return }
                guard newline == line.count - 1,
                      let request = try? JSONDecoder().decode(ContinuityRequest.self,from:line.prefix(newline)),
                      let reply = await self.receive?(id,request),
                      var encoded = try? JSONEncoder().encode(reply), self.sockets[id] != nil else { self.close(id); return }
                encoded.append(10)
                self.confirmed.insert(id)
                link.send(content: encoded,completion:.contentProcessed { [weak self] error in
                    Task { @MainActor in
                        if error != nil || ["end","kicked"].contains(reply.state) { self?.close(id) } else { self?.read(id) }
                    }
                })
            }
        }
    }
    func close(_ id: UUID) {
        confirmed.remove(id)
        guard let socket = sockets.removeValue(forKey:id) else { return }
        socket.cancel()
        departed?(id)
    }
    func stop() {
        receive = nil
        started = nil
        departed = nil
        failed = nil
        listener.cancel()
        for id in Array(sockets.keys) { close(id) }
    }
}
