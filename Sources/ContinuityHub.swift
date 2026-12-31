import Combine
import Foundation
import TailRoveCore

@MainActor protocol ContinuityChannel: AnyObject {
    func send(_ request: ContinuityRequest) async throws -> ContinuityReply
    func close()
}

extension ContinuityLink: ContinuityChannel {}

/// The Mac is a peer, not the owner of the remote desktop. Losing the link
/// invalidates its input lease, even if the media connection is still alive.
@MainActor final class ContinuityHub: ObservableObject {
    @Published private(set) var names = [String:String]()
    @Published private(set) var controller = ""
    @Published private(set) var busy = true
    @Published private(set) var recovering = false
    private(set) var session: String?
    let group: String
    let original: Set<String>
    private let link: any ContinuityChannel
    private var epoch: Int
    private(set) var members = Set<String>()
    private var expanding: String?
    private var reservation: UUID?
    private var awaitingPane = false
    var admitted: Bool { ready && !stopped }
    var paneAuthorized: Bool { admitted && session != nil && expanding == session && reservation != nil }

    private var worker: Task<Void,Never>?
    private var recovery: Task<Void,Never>?
    private var lease: ContinuousClock.Instant?
    private var action: ContinuityRequest?
    private var requested = false
    private var stopped = false
    private var ready = false
    private var controlling = false
    var changed: ((Bool, Bool) -> Void)?
    var drained: (() -> Bool)?
    var ended: ((Bool) -> Void)?
    var multiple: Bool { names.count > 1 }
    var local: Bool { controlling && !stopped && lease.map { .now < $0 } == true }
    var canTake: Bool { ready && !busy && !recovering && !stopped && !controlling && !requested }

    init(_ connection: any ContinuityChannel, _ reply: ContinuityReply, group: String) {
        self.group = group
        original = Set(reply.members)
        link = connection
        epoch = reply.epoch
        names = reply.names ?? [:]
        controller = reply.controller
    }
    static func join(_ endpoint: Endpoint, host: Host) async throws -> ContinuityHub? {
        guard host.platform == "macos", let device = host.deviceId, !device.isEmpty,
              host.sameDevice == false, !host.displays.isEmpty,
              let sessions = host.sessions, let version = host.update?.current.flatMap({ ReleaseVersion($0) }),
              let minimum = ReleaseVersion("2.5.1"), version >= minimum,
              let link = await ContinuityLink.connect(endpoint) else { return nil }
        do {
            let ids = sessions.map(\.id).sorted()
            let proof = try await SignalingClient(endpoint:endpoint).status(timeout:3)
            guard !proof.invalidOwnership, proof.sameDevice == false, proof.sessionLocked != true,
                  proof.deviceId == device, proof.url.flatMap({ try? Endpoint($0) }) == endpoint,
                  proof.displays.map(\.id) == host.displays.map(\.id),
                  proof.sessions?.map(\.id).sorted() == ids else { throw Failure.changed }
            let reply = try await link.send(.init(op:"join", name:"Mac", host:endpoint.url.absoluteString,
                                                  deviceId:device, members:ids))
            guard reply.state == "joining", reply.host == endpoint.url.absoluteString, reply.deviceId == device,
                  host.displays.contains(where: { $0.id == reply.displayID }), let group = reply.clientId, UUID(uuidString:group) != nil,
                  reply.members.sorted() == ids, reply.joining == true, reply.epoch > 0,
                  Self.valid(reply), reply.names?.values.contains("Mac") == false else { throw Failure.changed }
            return ContinuityHub(link,reply,group:group)
        } catch { link.close(); throw Failure.changed }
    }

    static func valid(_ reply: ContinuityReply) -> Bool {
        let panes = reply.panes ?? [:]
        guard let names = reply.names,
              panes.allSatisfy({ names[$0.key] != nil && $0.value.count <= 7 }),
              (Array(names.keys) + panes.values.flatMap { $0 }).sorted() == reply.members.sorted(),
              Set(reply.members).count == reply.members.count, !reply.members.contains(""),
              reply.expanding.map({ names[$0] != nil && reply.joining == true }) ?? true,
              names.count == Set(names.values).count, !names.keys.contains(""),
              Set(names.values).isSubset(of:["Mac","iPad","iPhone"]) else { return false }
        return reply.controller.isEmpty || names.values.contains(reply.controller)
    }

    // Only the polling task may write to the link. Queue one offer at a time,
    // including during a restore that opens several windows concurrently.
    func reservePane() async throws -> UUID {
        let limit = ContinuousClock.now + .seconds(25)
        while busy || reservation != nil {
            guard admitted, .now < limit else { throw Failure.changed }
            try await Task.sleep(for:.milliseconds(25))
        }
        try Task.checkCancellation()
        guard admitted, session != nil, action == nil else { throw Failure.changed }
        let ticket = UUID()
        reservation = ticket
        busy = true
        awaitingPane = true
        action = .init(op:"expand",epoch:epoch)
        do {
            try await waitForPaneReply()
            guard paneAuthorized else { throw Failure.changed }
            return ticket
        } catch {
            Task { try? await self.finishPane(ticket, id:nil) }
            throw error
        }
    }
    private func waitForPaneReply() async throws {
        let until = ContinuousClock.now + .seconds(4)
        while awaitingPane {
            guard admitted, .now < until else { throw Failure.changed }
            try await Task.sleep(for:.milliseconds(20))
        }
    }
    func finishPane(_ ticket:UUID, id:String?) async throws {
        guard reservation == ticket else { throw Failure.changed }
        defer { reservation = nil }
        try await waitForPaneReply()
        guard paneAuthorized, action == nil else { throw Failure.changed }
        awaitingPane = true
        action = .init(op:id == nil ? "cancelExpand" : "expanded", session:id, epoch:epoch)
        try await waitForPaneReply()
        guard admitted, expanding == nil, id.map({ members.contains($0) }) ?? true else { throw Failure.changed }
    }

    func start() {
        worker = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    guard let self, !stopped else { return }
                    try await step()
                    try await Task.sleep(for: .milliseconds(action == nil ? 400 : 25))
                }
            } catch { self?.finish(kicked:false) }
        }
    }
    func connected(_ id: String) { session = id }
    func take() {
        guard canTake else { return }
        busy = true
        action = .init(op:"take", epoch:epoch)
    }
    func canKick(_ target: String) -> Bool {
        local && !busy && multiple && target != session && names[target] != nil
    }
    func kick(_ target: String) {
        guard canKick(target) else { return }
        busy = true
        action = .init(op:"kick", session:target, epoch:epoch)
    }

    func step() async throws {
        let request: ContinuityRequest
        if !ready, let session { request = .init(op:"ready",session:session) }
        else { request = action ?? .init(op:"poll") }
        action = nil
        let sent = ContinuousClock.now
        let reply = try await link.send(request)
        guard !stopped, !Task.isCancelled else { return }
        if reply.state == "kicked" { finish(kicked:true); return }
        guard reply.epoch >= epoch, reply.epoch < Int.max, Self.valid(reply),
              let roster = reply.names, let joining = reply.joining,
              names.allSatisfy({ roster[$0.key] == nil || roster[$0.key] == $0.value }),
              lease.map({ ContinuousClock.now < $0 }) ?? true,
              ContinuousClock.now - sent < .seconds(2) else { throw Failure.changed }
        if !ready && request.op != "ready" {
            guard reply.state == "joining", reply.members.sorted() == original.sorted() else { throw Failure.changed }
            return
        }
        guard let session, roster[session] == "Mac",
              ["viewer","release","control"].contains(reply.state),
              (reply.state == "control") == (reply.controller == "Mac") else { throw Failure.changed }
        if !ready {
            guard reply.state == (original.isEmpty ? "control" : "viewer") else { throw Failure.changed }
            ready = true
        }
        if request.op == "take" { requested = request.epoch == epoch }
        if reply.state == "release" && (!controlling || !reply.controller.isEmpty) { throw Failure.changed }
        if reply.state == "control" {
            // An explicit mobile Return to Mac can also grant the Mac control.
            guard controlling || requested || request.op == "ready" || reply.epoch > epoch else { throw Failure.changed }
            requested = false
        } else if requested {
            // A pending take can survive polls only in the transfer epoch.
            if !reply.controller.isEmpty || (request.op == "take" ? reply.epoch - 1 != epoch : reply.epoch != epoch) {
                requested = false
            }
        }
        if reply.controller.isEmpty && reply.state == "viewer" && !requested && (controller != "" || epoch != reply.epoch) {
            recovering = true
            recovery?.cancel()
            recovery = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(2)); self?.recovering = false } catch {}
            }
        } else if !reply.controller.isEmpty { recovery?.cancel(); recovering = false }
        if request.op == "expand" || request.op == "expanded" || request.op == "cancelExpand" {
            if request.op == "expanded", let id = request.session, reply.panes?[session]?.contains(id) != true {
                throw Failure.changed
            }
            awaitingPane = false
        }
        expanding = reply.expanding
        members = Set(reply.members)
        epoch = reply.epoch
        if names != roster { names = roster }
        if controller != reply.controller { controller = reply.controller }
        controlling = reply.state == "control"
        lease = controlling && !joining ? sent + .seconds(2) : nil
        let waiting = action != nil || joining || requested || reply.state == "release"
        if busy != waiting { busy = waiting }
        changed?(multiple || joining || !local, !local)
        if reply.state == "release" {
            let until = ContinuousClock.now + .milliseconds(2450)
            while drained?() != true {
                guard .now < until else { throw Failure.changed }
                try await Task.sleep(for:.milliseconds(15))
            }
            action = .init(op:"released",epoch:epoch)
        }
    }
    private func finish(kicked:Bool) {
        guard !stopped else { return }
        shutdown()
        ended?(kicked)
    }
    func shutdown() {
        guard !stopped else { return }
        stopped = true
        worker?.cancel()
        recovery?.cancel()
        link.close()
    }
    enum Failure: Error { case changed }
}
