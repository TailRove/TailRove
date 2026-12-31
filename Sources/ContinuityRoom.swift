import Foundation

/// One room per remote Mac. Only the companion owns the roster. Each seat is
/// bound to its TCP connection and a distinct authenticated Tailscale node.
struct ContinuityRoom {
    typealias Time = ContinuousClock.Instant
    struct Seat {
        let name, node: String
        let deadline: Time
        var seen: Time
        var session: String?
        var extras = Set<String>()
    }
    let group = UUID().uuidString
    private(set) var epoch = 1
    private(set) var seats = [UUID:Seat]()
    private(set) var controller: UUID?
    private(set) var switching: (next: UUID, deadline: Time)?
    private(set) var recovery: Time?
    private(set) var kicked: UUID?
    private(set) var retired = Set<String>()
    private(set) var ended = false
    private(set) var expansion: (owner: UUID, deadline: Time)?
    var members: Set<String> {
        seats.values.reduce(into:Set<String>()) { ids, seat in
            if let primary = seat.session { ids.insert(primary) }
            ids.formUnion(seat.extras)
        }
    }
    var joining: Bool { expansion != nil || seats.values.contains { $0.session == nil } }
    var panes: [String:[String]] {
        var result = [String:[String]]()
        for seat in seats.values {
            if let id = seat.session, !seat.extras.isEmpty { result[id] = seat.extras.sorted() }
        }
        return result
    }

    // One pending offer across all devices. The approval expires with its socket.
    mutating func expand(_ id: UUID, expected: Int?, at now: Time) {
        guard stable, epoch == expected, let seat = seats[id], seat.session != nil,
              seat.extras.count < 7 else { return }
        expansion = (id, now + .seconds(30))
        epoch += 1
    }
    mutating func expanded(_ id: UUID, session: String?, live: Set<String>, at now: Time) -> Bool {
        guard let expansion, expansion.owner == id, now < expansion.deadline,
              seats[id]?.session != nil, !ended else { return false }
        if let session {
            guard !session.isEmpty, !members.contains(session), live == members.union([session]) else { return false }
            seats[id]?.extras.insert(session)
        } else if live != members { return false }
        self.expansion = nil
        epoch += 1
        return true
    }
    var names: [String:String] {
        var result = [String:String]()
        for seat in seats.values { if let id = seat.session { result[id] = seat.name } }
        return result
    }
    var label: String {
        guard !ended, switching == nil, let controller else { return "" }
        return seats[controller]?.name ?? ""
    }
    var stable: Bool { !ended && switching == nil && !joining && retired.isEmpty && kicked == nil && recovery == nil }
    mutating func admit(_ id: UUID, node: String, name: String, live: Set<String>, at now: Time) -> Bool {
        guard stable, !node.isEmpty, seats[id] == nil, live == members,
              ["Mac","iPhone","iPad"].contains(name),
              !seats.values.contains(where:{ $0.node == node || $0.name == name }) else { return false }
        seats[id] = Seat(name:name,node:node,deadline:now + .seconds(60),seen:now)
        epoch += 1
        return true
    }
    mutating func ready(_ id: UUID, session: String, live: Set<String>, at now: Time) -> Bool {
        guard !ended, let seat = seats[id], seat.session == nil, now < seat.deadline,
              !session.isEmpty, !members.contains(session), live == members.union([session]) else { return false }
        if members.isEmpty && recovery == nil { controller = id }
        seats[id]?.session = session
        epoch += 1
        return true
    }
    mutating func leave(_ id: UUID, at now: Time) {
        guard let seat = seats.removeValue(forKey:id) else { return }
        if let session = seat.session { retired.insert(session) }
        retired.formUnion(seat.extras)
        if expansion?.owner == id { expansion = nil }
        if kicked == id { kicked = nil }
        if controller == id || switching?.next == id {
            // A socket closing cannot prove that a previously issued lease expired.
            controller = nil
            switching = nil
            recovery = now + .seconds(2)
        }
        epoch += 1
    }
    mutating func reconcile(_ ids: Set<String>, at now: Time) -> Bool {
        guard !ended else { return false }
        if let expansion, now >= expansion.deadline { leave(expansion.owner, at: now) }
        if let switching, now >= switching.deadline { ended = true; return false }
        for (id,seat) in seats where now - seat.seen >= .seconds(4) ||
            (seat.session == nil && now >= seat.deadline) { leave(id,at:now) }
        for (id,seat) in seats {
            if let session = seat.session, !ids.contains(session) { leave(id,at:now) }
            else if !seat.extras.isSubset(of:ids) {
                seats[id]?.extras.formIntersection(ids)
                epoch += 1
            }
        }
        retired.formIntersection(ids)
        let unknown = ids.subtracting(retired).subtracting(members)
        if !unknown.isEmpty && !(joining && unknown.count == 1) { ended = true; return false }
        if let recovery, now >= recovery, ids == members { self.recovery = nil }
        return true
    }
    mutating func ping(_ id: UUID, at now: Time) -> Bool {
        guard let seat = seats[id], !ended, now - seat.seen < .seconds(4),
              seat.session != nil || now < seat.deadline else { return false }
        seats[id]?.seen = now
        return true
    }
    mutating func action(_ request: ContinuityRequest, from id: UUID, at now: Time) {
        guard !ended, request.epoch == epoch, seats[id]?.session != nil else { return }
        if request.op == "released", let change = switching, controller == id,
           now < change.deadline, seats[change.next]?.session != nil {
            controller = change.next
            switching = nil
            epoch += 1
            return
        }
        guard stable else { return }
        if request.op == "kick" {
            guard controller == id, let target = request.session,
                  let other = seats.first(where:{ $0.value.session == target })?.key, other != id else { return }
            kicked = other
            epoch += 1
            return
        }
        let next: UUID
        if request.op == "take" { next = id }
        else if request.op == "return", controller == id, let mac = seats.first(where:{ $0.value.name == "Mac" }) {
            next = mac.key
        } else { return }
        guard next != controller else { return }
        if controller == nil { controller = next }
        else { switching = (next, now + .seconds(4)) }
        epoch += 1
    }
    func reply(_ id: UUID) -> ContinuityReply {
        let state: String
        if ended || seats[id] == nil { state = "end" }
        else if kicked == id { state = "kicked" }
        else if seats[id]?.session == nil { state = "joining" }
        else if id != controller { state = "viewer" }
        else { state = switching == nil ? "control" : "release" }
        return .init(state:state,epoch:epoch,controller:label,members:members.sorted(),names:names,joining:joining,
                     panes:panes,expanding:expansion.flatMap { seats[$0.owner]?.session })
    }
}
