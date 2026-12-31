import Foundation
import TailRoveCore

// The local Tailscale client supplies account ownership. Never trust a
// viewer-provided account, display name, LAN address or group identifier.
struct ContinuityDirectory: Decodable, Sendable {
    struct Node: Decodable, Sendable {
        let ID: String
        let DNSName: String?
        let UserID: UInt64
        let TailscaleIPs: [String]
        let Tags: [String]?
        let Expired: Bool?
        let Online: Bool?
        var eligible: Bool {
            !ID.isEmpty && UserID > 0 && Tags?.isEmpty != false && Expired != true && Online == true
        }
    }
    let BackendState: String
    let local: Node
    let Peer: [String:Node]
    enum CodingKeys:String,CodingKey { case BackendState, local = "Self", Peer }
    func member(localIP: String, remoteIP: String) -> String? {
        guard BackendState == "Running", local.eligible, local.TailscaleIPs.contains(localIP),
              remoteIP != localIP else { return nil }
        let rows = Peer.values.filter { $0.TailscaleIPs.contains(remoteIP) }
        guard rows.count == 1, let peer = rows.first, peer.eligible, peer.ID != local.ID,
              peer.UserID == local.UserID else { return nil }
        return peer.ID
    }
    static func read() async -> Self? {
        await Task.detached(priority:.utility) {
            guard let json = LocalCommand.output("/Applications/Tailscale.app/Contents/MacOS/Tailscale",
                                                 ["status","--json"],timeout:2) else { return nil }
            return try? JSONDecoder().decode(Self.self,from:Data(json.utf8))
        }.value
    }
}

@MainActor final class ContinuityCompanion {
    static let shared = ContinuityCompanion()
    private var listener: ContinuityTransport?
    private var endpoint: Endpoint?
    private var api: SignalingClient?
    private var room = ContinuityRoom()
    private var device = ""
    private var display = ""
    private var service: Task<Void,Never>?
    private var directory: ContinuityDirectory?
    private var expires = ContinuousClock.now
    private var revision = 0
    private static var denied: ContinuityReply { .init(state:"end",epoch:0,controller:"",members:[]) }

    func start() {
        guard service == nil else { return }
        service = Task { [weak self] in
            while let self, !Task.isCancelled {
                // A tunnel can return with its original address on a new utun.
                // Invalidate the old room, sockets and cached peer authority together.
                if listener?.boundToCurrentTunnel == false { reset() }
                if listener == nil {
                    if let own = try? await CompanionEndpoint.shared.resolve(),
                       let transport = try? ContinuityTransport(), !Task.isCancelled {
                        endpoint = own
                        api = SignalingClient(endpoint:own)
                        transport.failed = { [weak self] in self?.reset() }
                        transport.departed = { [weak self] id in self?.remove(id) }
                        transport.receive = { [weak self] id, message in
                            guard let self else { return Self.denied }
                            return await process(id,message)
                        }
                        listener = transport
                        transport.start()
                    }
                } else if !room.seats.isEmpty {
                    let stamp = revision
                    let snapshot = await inspect()
                    if stamp == revision {
                        if let snapshot { _ = reconcile(snapshot) }
                        else { reset() }
                    }
                }
                try? await Task.sleep(for:.milliseconds(listener == nil ? 12000 : 800))
            }
        }
    }
    func stop() { service?.cancel(); service = nil; reset() }
    private func reset() {
        listener?.stop()
        listener = nil
        directory = nil
        room = ContinuityRoom()
        revision += 1
    }
    private func remove(_ id:UUID) {
        guard room.seats[id] != nil else { return }
        room.leave(id,at:.now)
        revision += 1
    }
    private struct Snapshot {
        var device, display: String
        var ids: Set<String>
        var directory: ContinuityDirectory
    }
    private func inspect() async -> Snapshot? {
        guard let listener, let endpoint, let api else { return nil }
        if directory == nil || .now >= expires {
            directory = await ContinuityDirectory.read()
            expires = .now + .seconds(10)
        }
        guard let directory, let h = try? await api.liveStatus(), listener === self.listener,
              h.sameDevice == true, !h.invalidOwnership, h.sessionLocked != true, h.platform == "macos",
              let identity = h.deviceId, let address = h.url, (try? Endpoint(address)) == endpoint,
              let sessions = h.sessions, let screen = h.displays.first(where: { $0.primary == true }) ?? h.displays.first,
              Set(h.displays.map(\.id)).count == h.displays.count else { return nil }
        return Snapshot(device:identity,display:screen.id,ids:Set(sessions.map(\.id)),directory:directory)
    }
    private func reconcile(_ snapshot: Snapshot) -> Bool {
        guard let listener else { return false }
        let before = room.seats
        guard snapshot.device == device,
              room.reconcile(snapshot.ids,at:.now) else { reset(); return false }
        display = snapshot.display
        for (id,seat) in before {
            if room.seats[id] == nil {
                revision += 1
                listener.close(id)
            } else if let ip = listener.address(of:id),
                      snapshot.directory.member(localIP:listener.address,remoteIP:ip) == seat.node { continue }
            else { listener.close(id) }
        }
        return true
    }
    private func process(_ id: UUID, _ request: ContinuityRequest) async -> ContinuityReply {
        guard let listener, let ip = listener.address(of:id), let endpoint else { return Self.denied }
        if request.op == "leave" { remove(id); return Self.denied }
        if request.op == "poll" {
            guard room.ping(id,at:.now) else { return Self.denied }
            return room.reply(id)
        }
        let stamp = revision
        guard let proof = await inspect(), listener === self.listener, listener.address(of:id) == ip,
              let node = proof.directory.member(localIP:listener.address,remoteIP:ip) else { return Self.denied }
        guard revision == stamp else { return room.reply(id) }
        if room.seats.isEmpty && proof.ids.isEmpty {
            room = ContinuityRoom()
            device = proof.device
            display = proof.display
        }
        guard reconcile(proof) else { return Self.denied }
        if request.op == "join" {
            guard let name = request.name, request.host == endpoint.url.absoluteString, request.deviceId == device,
                  let expected = request.members, expected.sorted() == proof.ids.sorted(),
                  room.admit(id,node:node,name:name,live:proof.ids,at:.now) else { return Self.denied }
            revision += 1
            var response = room.reply(id)
            response.host = endpoint.url.absoluteString
            response.deviceId = device
            response.clientId = room.group
            response.displayID = display
            return response
        }
        guard room.ping(id,at:.now), room.seats[id]?.node == node else { return Self.denied }
        if request.op == "ready" {
            guard let sid = request.session, room.ready(id,session:sid,live:proof.ids,at:.now) else { return Self.denied }
            revision += 1
        } else if request.op == "expanded" || request.op == "cancelExpand" {
            guard request.op == "cancelExpand" || request.session != nil,
                  room.expanded(id,session:request.op == "expanded" ? request.session : nil,live:proof.ids,at:.now)
            else { return Self.denied }
            revision += 1
        } else if proof.ids == room.members {
            let previous = room.epoch
            if request.op == "expand" { room.expand(id,expected:request.epoch,at:.now) }
            else { room.action(request,from:id,at:.now) }
            if previous != room.epoch { revision += 1 }
        }
        return room.reply(id)
    }
}
