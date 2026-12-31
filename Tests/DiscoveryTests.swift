@testable import TailRoveCore
import Foundation
import Darwin

func checkDiscovery() async throws {
    let mine = try Endpoint("mine.example.ts.net")
    let tail = try Endpoint("studio.example.ts.net")
    let other = try Endpoint("second.example.ts.net")
    let subnet = LocalSubnet(interface: "en0", address: 0x0a000001, mask: 0xffffff00)
    let networks = [subnet]
    func candidate(_ ip: String, _ port: Int = 7444) -> LANAddress? {
        LANAddress(ip, port: port, networks: networks)
    }
    guard let lan = candidate("10.0.0.2"), candidate("10.0.0.2", 0) == nil,
          candidate("10.0.0.2", 65536) == nil else { throw ViewerError("Private LAN validation failed") }
    for invalid in ["10.0.0.0", "10.0.0.255", "10.0.0.1", "10.0.1.1", "127.0.0.1", "100.64.0.1",
                    "203.0.113.7", "bad.example", "10.0.0.2\u{0}.example", "10.0.0.2/path"] {
        if candidate(invalid) != nil { throw ViewerError("Unsafe LAN address accepted") }
    }
    let origin = lan.url.absoluteString
    let token = "Ab2Xy9"
    for value in ["\(origin)/T/\(token)", token, " \(token)\n", "\(origin)/t/\(token)", "\n\(origin)/t/\(token)/  "] {
        guard try lan.pairingPasscode(from: value) == token else { throw ViewerError("LAN token changed") }
    }
    guard lan.requestsApproval(from: "\(origin)/T/pair"),
          lan.requestsApproval(from: "\(origin)/t/pair"),
          !lan.requestsApproval(from: "pair"), !lan.requestsApproval(from: "\(origin)/T/pair?a=1"),
          !lan.requestsApproval(from: "http://10.0.0.3:7444/T/pair"),
          let custom = candidate(lan.ip, 8999),
          try custom.pairingPasscode(from: "\(custom.url)/t/a-B_23") == "a-B_23" else {
        throw ViewerError("Custom port link rejected")
    }
    for invalid in ["", "  ", "pair", "\(origin)/T/pair", "\(origin)/t/pair", origin, "\(origin)/t/", "\(origin)/t//", "\(origin)/other/\(token)",
                    "\(origin)/t/\(token)/extra", "\(origin)/t/\(token)?next=1", "\(origin)/t/\(token)#more",
                    "\(origin)/t/a%2Fb", "\(origin)/t/\(token)\nother", "\(custom.url)/t/\(token)",
                    "http://10.0.0.3:7444/t/\(token)", "http://user@10.0.0.2:7444/t/\(token)",
                    "https://10.0.0.2:7444/t/\(token)", "http://example.org:7444/t/\(token)"] {
        do {
            _ = try lan.pairingPasscode(from: invalid)
        } catch {
            guard !error.message.contains(token) else { throw ViewerError("LAN error disclosed a token") }
            continue
        }
        throw ViewerError("Invalid LAN pairing input accepted")
    }
    print("Direct Network links, plain passcodes, address binding and private error messages passed")
    let config = Data(#"{"direct":{"enabled":true,"listening":true,"port":7444,"addresses":[{"address":"10.0.0.2"}]},"lan":[{"ip":"10.0.0.2"}],"displays":[]}"#.utf8)
    var host = try JSONDecoder().decode(Host.self, from: config)
    guard LANAddress.preferred(for: host, networks: networks) == lan,
          LANAddress.preferred(for: host, networks: []) == nil else { throw ViewerError("LAN preference failed") }
    let legacy = Data(#"{"id":7,"name":"Studio","address":"https://studio.example.ts.net:7443"}"#.utf8)
    let original = try JSONDecoder().decode(Computer.self, from: legacy)
    host.lan = [.init(ip: lan.ip, mac: "02:01:00:03:0b:0c")]
    let neighbor = "? (10.0.0.2) at 2:1:0:3:b:c on en0 ifscope [ethernet]"
    guard original.lanAddress == nil,
          let (updated, destination) = original.verified(with: host, networks: networks),
          destination == lan, updated.id == original.id, updated.tail == tail,
          updated.lanAddress == lan.url.absoluteString,
          updated.matchesNeighbor(neighbor, address: lan),
          !updated.matchesNeighbor(neighbor.replacingOccurrences(of: "b:c", with: "b:d"), address: lan),
          !updated.matchesNeighbor(neighbor.replacingOccurrences(of: "en0", with: "en1"), address: lan),
          !updated.matchesNeighbor("incomplete", address: lan),
          updated.verified(with: host, networks: []) == nil,
          try JSONDecoder().decode(Computer.self, from: JSONEncoder().encode(updated)) == updated,
          try Computer.localURL(" 10.0.0.2 ") == updated.lanAddress,
          try Computer.localURL("http://10.0.0.2:8444/") == "http://10.0.0.2:8444",
          try Computer.localURL("") == nil else { throw ViewerError("Saved route upgrade failed") }
    for bad in ["http://", "/", "http://user@10.0.0.2", "10.0.0.2:0", "10.0.0.2:65536", "10.0.0.2:",
                "10.0.0.2:7444:x", "10.0.0.2/path", "10.0.0.2?token", "203.0.113.7", "127.0.0.1",
                "100.64.0.1", "https://10.0.0.2", "10.0.0.2#fragment"] {
        if (try? Computer.localURL(bad)) != nil { throw ViewerError("Invalid saved LAN route accepted") }
    }
    let manual = updated.edited(name: "Studio", address: updated.address, local: "http://10.0.0.3:7444")
    let replaced = updated.edited(name: "Studio", address: other.url.absoluteString, local: updated.lanAddress)
    guard manual.fingerprint == nil, replaced.fingerprint == nil,
          manual.verified(with: host, networks: networks) == nil else {
        throw ViewerError("Edited address retained a different endpoint's trust")
    }
    host.url = tail.url.absoluteString
    host.lan = [.init(ip: "10.0.0.3", mac: "02:01:00:03:0b:0c")]
    host.direct = .init(enabled: true, listening: true, port: 7444, addresses: [.init(address: "10.0.0.3")])
    guard updated.verified(with: host, networks: networks)?.0.lanAddress == manual.lanAddress,
          manual.verified(with: host, networks: networks)?.1.ip == "10.0.0.3",
          replaced.verified(with: host, networks: networks) == nil else {
        throw ViewerError("DHCP refresh or Tailscale identity check failed")
    }
    print("Saved route migration, validation, host and interface checks, manual overrides and DHCP refresh passed")
    host = try JSONDecoder().decode(Host.self, from: config)
    host.lan = [.init(ip: "10.0.0.3")]
    guard LANAddress.preferred(for: host, networks: networks) == nil else {
        throw ViewerError("Address mismatch did not fall back to Tailscale")
    }
    host.lan = [.init(ip: lan.ip)]
    host.direct = nil
    guard LANAddress.preferred(for: host, networks: networks) == nil else { throw ViewerError("Disabled LAN selected") }
    func local(_ endpoint: Endpoint?) -> FoundComputer {
        FoundComputer(name: "Studio", system: "macOS", tail: endpoint, direct: endpoint == nil ? lan : nil,
                      nearby: true)
    }
    let localOnly = Computer(id: 8, name: "Studio", address: "", lanAddress: lan.url.absoluteString)
    let savedLAN = localOnly.destination(networks: networks)
    let savedDual = updated.destination(networks: networks)
    let alias = original.edited(name: "Other label", address: original.address, local: nil)
    guard localOnly.matches(local(nil)), !localOnly.matches(local(tail)),
          updated.matches(local(tail)), !updated.matches(local(nil)), !updated.matches(local(other)),
          savedLAN.tail == nil, savedLAN.direct == lan, savedLAN.profile == localOnly,
          localOnly.destination(networks: []).direct == nil,
          savedDual.tail == tail, savedDual.direct == nil, savedDual.profile == updated,
          updated.sameEntry(as: original), !updated.sameEntry(as: alias),
          !updated.sameEntry(as: manual), !updated.sameEntry(as: localOnly) else {
        throw ViewerError("Discovery saving or saved computer routing failed")
    }
    print("LAN-only and dual-route destinations, discovery matching, aliases and duplicate checks passed")
    try await checkAvailability(updated, localOnly, lan, networks, config, neighbor)
    try checkSidebarStatus(original: original, learned: updated, local: localOnly, replacement: replaced)
    func peer(_ endpoint: Endpoint, available: Bool) -> TailPeer {
        TailPeer(url: endpoint.url.absoluteString, name: "Studio", os: "macOS", available: available)
    }
    let stale = try Endpoint("stale.example.ts.net")
    let peers = NetworkPeers.directory(own: mine, peers: [
        peer(tail, available: true), peer(mine, available: true), peer(other, available: false),
        peer(stale, available: true)
    ])
    let nearby = [local(mine), local(try Endpoint("STUDIO.example.ts.net:7443")), local(nil)]
    let entries = await peers.listening(with: nearby, resolve: { _ in (lan,nil) }) { $0.tail != stale }
    let noDirect = await peers.listening(with: nearby, resolve: { _ in (lan,nil) }) {
        $0.tail == tail
    }
    guard noDirect.count == 1, noDirect.first?.route == "Tailscale" else {
        throw ViewerError("Bonjour advertised a stopped LAN listener")
    }
    guard entries.count == 2, entries.filter({ $0.tail == tail }).count == 1,
          entries.first(where: { $0.tail == tail })?.route == "LAN + Tailscale",
          entries.contains(where: { $0.route == "LAN" && $0.direct == lan }),
          peers.merged(with: []).allSatisfy({ $0.route == "Tailscale" }) else {
        throw ViewerError("Unavailable, duplicate or non-listening computers appeared in Discover")
    }
    let key = "0123456789abcdef"
    var socket = sockaddr_in()
    socket.sin_family = sa_family_t(AF_INET)
    socket.sin_addr.s_addr = inet_addr(lan.ip)
    let bytes = withUnsafeBytes(of: socket) { Data($0) }
    let record = ["name": "Studio", "id": key, "scheme": "http", "host": lan.ip,
                  "port": "7444", "url": tail.url.absoluteString].mapValues { Data($0.utf8) }
    let info = BonjourRoutes(txt: record, addresses: [Data(),bytes], port: lan.port, networks: networks)
    let wrongPort = BonjourRoutes(txt: record, addresses: [bytes], port: 8444, networks: networks)
    let oldTail = BonjourRoutes(txt: ["url":record["url"]!], addresses: [bytes], port: 7443, networks: networks)
    let oldLAN = BonjourRoutes(txt: ["scheme":Data("http".utf8)], addresses: [bytes], port: 7444, networks: networks)
    let fake = BonjourRoutes(txt: record, addresses: [], port: 7444, networks: networks)
    guard info.deviceId == key, info.tail == tail, info.direct == lan, wrongPort.direct == nil,
          oldTail.direct == nil, oldTail.tail == tail, oldLAN.direct == lan, oldLAN.tail == nil, fake.direct == nil
    else { throw ViewerError("Bonjour route or SRV validation failed") }
    let both = FoundComputer(name: "A", system: "Mac", tail: tail, direct: lan, nearby: true, deviceId: key)
    let aliasLAN = FoundComputer(name: "B", system: "Mac", tail: nil, direct: lan, nearby: true, deviceId: key)
    let verified = await NetworkPeers().listening(with: [both,aliasLAN], resolve: { _ in (lan,key) }) { _ in true }
    let lanOnly = await NetworkPeers().listening(with: [both]) { $0.tail == nil }
    let conflict = await NetworkPeers().listening(with: [both,aliasLAN], resolve: { _ in (lan,"different-device") }) { _ in true }
    guard verified.count == 1, verified.first?.direct == lan, verified.first?.confirmedIdentity == true,
          lanOnly.count == 1, lanOnly.first?.tail == nil, lanOnly.first?.profile == nil,
          conflict.count == 2 else { throw ViewerError("Unsafe identity merge or unavailable LAN fallback") }
    try checkDiscoveryRefresh(verified[0], lanOnly[0], local(other), peers)
    var known = updated
    known.deviceId = key
    var replacement = try JSONDecoder().decode(Host.self, from: config)
    replacement.deviceId = "other-computer-id"
    let missing = try JSONDecoder().decode(Host.self, from: config)
    var recognized = missing
    recognized.deviceId = key
    let saved = known.destination(networks: networks)
    let availability = await known.availability(networks: networks, status: { _ in missing }, listening: { _ in .confirmed })
    guard availability == .offline, original.destination().matchesIdentity(missing),
          !saved.matchesIdentity(missing), !saved.matchesIdentity(replacement), saved.matchesIdentity(recognized),
          known.verified(with: missing, networks: networks) == nil,
          known.edited(name: "Renamed", address: known.address, local: nil).deviceId == key,
          both.identityForSave(at: known.address) == nil,
          verified.first?.identityForSave(at: known.address) == key,
          verified.first?.identityForSave(at: other.url.absoluteString) == nil,
          known.verified(with: replacement, networks: networks) == nil,
          known.edited(name: "Studio", address: other.url.absoluteString, local: nil).deviceId == nil
    else { throw ViewerError("Identity survived a computer replacement") }
    print("Dual Bonjour, verified device identity, offline Tailscale and legacy routes passed")
    let stopped = await peers.listening(with: nearby) { _ in false }
    let service = Data(#"{"service":"tailremote","name":"Studio"}"#.utf8)
    let challenge = Data(#"{"authRequired":true}"#.utf8)
    guard stopped.isEmpty,
          Signaling.service(service, status: 200, direct: false) == .confirmed,
          Signaling.service(service, status: 302, direct: false) == .unavailable,
          Signaling.service(Data(#"{"service":"other"}"#.utf8), status: 200, direct: false) == .unavailable,
          Signaling.service(Data(), status: 401, direct: true) == .unavailable,
          Signaling.service(challenge, status: 401, direct: false) == .unavailable,
          Signaling.service(challenge, status: 401, direct: true) == .needsEvidence else {
        throw ViewerError("Invalid TailRemote service detection")
    }
    let pair = LANPair(address: lan, tail: tail, networkID: "network A")
    guard pair.id != LANPair(address: lan, tail: other, networkID: "network A").id,
          pair.id != LANPair(address: lan, tail: tail, networkID: "network B").id,
          LANPair(address: lan, tail: tail, networkID: nil).savedPasscode() == nil else {
        throw ViewerError("LAN trust was shared across different computers or networks")
    }
    print("TailRemote-only discovery, stopped listeners, service identity, self filtering, duplicate names, paired LAN scope and Tailscale fallback passed")
}

private func checkAvailability(_ dual: Computer, _ local: Computer, _ lan: LANAddress,
                               _ networks: [LocalSubnet], _ data: Data, _ neighbor: String) async throws {
    let host = try JSONDecoder().decode(Host.self, from: data)
    func check(_ profile: Computer, _ response: Host?, _ listening: Bool, _ expected: ComputerAvailability,
               attached: Bool = true, correctNeighbor: Bool = true) async throws {
        var probes = [FoundComputer]()
        let result = await profile.availability(networks: attached ? networks : [], status: { endpoint in
            precondition(profile.tail == endpoint)
            return response
        }, listening: { device in
            probes.append(device)
            return listening ? .confirmed : .unavailable
        }, neighbor: { _ in correctNeighbor ? neighbor : "unknown" })
        guard result == expected, result.online == (expected != .offline),
              probes.allSatisfy({ $0.tail == nil && $0.direct == lan }),
              attached || probes.isEmpty else {
            throw ViewerError("Expected \(expected.rawValue), got \(result.rawValue) for a saved computer")
        }
    }
    try await check(dual, host, true, .both)
    try await check(dual, host, false, .tail)
    try await check(dual, host, true, .tail, attached: false)
    try await check(dual, nil, true, .lan)
    try await check(dual, nil, true, .offline, correctNeighbor: false)
    try await check(dual, nil, false, .offline)
    try await check(dual, nil, true, .offline, attached: false)
    let challenged = await local.availability(networks: networks, status: { _ in nil },
                                              listening: { _ in .needsEvidence })
    guard challenged == .unverified, !challenged.online else {
        throw ViewerError("An anonymous LAN challenge appeared online")
    }
    try await check(local, nil, true, .lan)
    try await check(local, nil, false, .offline)
    try await check(local, nil, true, .offline, attached: false)
    var disabled = host
    disabled.direct = nil
    try await check(dual, disabled, true, .tail)
    var wrong = host
    wrong.url = "https://other.example.ts.net:7443"
    try await check(dual, wrong, true, .offline)
    print("Sidebar LAN, Tail, dual, offline, moved network, disabled listener and mismatched host checks passed")
}

private func checkDiscoveryRefresh(_ dual: FoundComputer, _ lan: FoundComputer, _ other: FoundComputer,
                                   _ peers: NetworkPeers) throws {
    let start = ContinuousClock.now
    let expiry = start + DiscoveryChecks.lifetime
    var deadlines = [String: ContinuousClock.Instant]()
    var directory = peers
    directory.details[dual.id]?.latencyMs = 42
    var visible = DiscoverySnapshot([dual, other], peers: directory)
    let original = visible
    func scan(_ rows: [FoundComputer], _ at: ContinuousClock.Instant,
              _ directory: NetworkPeers = NetworkPeers()) -> ContinuousClock.Instant? {
        var next = DiscoverySnapshot(rows, peers: directory)
        let retry = next.reconcile(previous: visible, deadlines: &deadlines, now: at)
        visible = next
        return retry
    }
    guard original.summaries[dual.id] == "Discovery 42 ms",
          scan([], start) == expiry, visible == original,
          scan([other], start + .seconds(1)) == expiry, visible == original,
          scan([dual, other], start + .seconds(2), directory) == nil,
          deadlines.isEmpty, visible == original else {
        throw ViewerError("Discovery blinked or lost metadata while a host returned")
    }
    let tailOnly = FoundComputer(name: "Renamed", system: dual.system, tail: dual.tail,
                                 direct: nil, nearby: false)
    guard scan([tailOnly], expiry) == expiry + DiscoveryChecks.lifetime,
          visible.computers == [tailOnly, other], visible.computers.first?.id == dual.id,
          scan([tailOnly], expiry + DiscoveryChecks.lifetime) == nil,
          visible.computers == [tailOnly], deadlines.isEmpty,
          scan([dual, other], expiry + .seconds(7)) == nil, visible.computers == [dual, other],
          scan([lan, other], expiry + .seconds(8)) == nil, visible.computers == [lan, other],
          scan([dual, other], expiry + .seconds(9)) == nil, visible.computers == [dual, other] else {
        throw ViewerError("Discovery did not apply route changes, arrivals, expiry or LAN fallback correctly")
    }
    let last = expiry + .seconds(10)
    guard scan([], last) == last + DiscoveryChecks.lifetime,
          scan([], last + .seconds(5)) == last + DiscoveryChecks.lifetime,
          scan([], last + DiscoveryChecks.lifetime) == nil,
          visible.computers.isEmpty, visible.summaries.isEmpty, deadlines.isEmpty else {
        throw ViewerError("Repeated discovery updates kept departed hosts indefinitely")
    }
    print("Stable discovery rows, transient misses, metadata, route replacements and confirmed departures passed")
}

private func checkSidebarStatus(original: Computer, learned: Computer, local: Computer,
                                replacement: Computer) throws {
    var renamed = learned
    renamed.name = "Renamed"
    var identified = learned
    identified.deviceId = "first"
    var different = identified
    different.deviceId = "second"
    var moved = local
    moved.lanAddress = "http://10.0.0.3:7444"
    guard SidebarStatus.sameTarget(original, learned), SidebarStatus.sameTarget(learned, renamed),
          SidebarStatus.sameTarget(learned, identified), !SidebarStatus.sameTarget(identified, different),
          !SidebarStatus.sameTarget(learned, replacement), !SidebarStatus.sameTarget(local, moved) else {
        throw ViewerError("Sidebar failed to distinguish a rename from a changed destination")
    }

    let start = ContinuousClock.now
    let retry = start + DiscoveryChecks.lifetime
    for route in [ComputerAvailability.both, .lan, .tail] {
        for loss in [ComputerAvailability.offline, .lan, .tail] where loss != route {
            var state = SidebarStatus()
            guard state.value == .checking, state.observe(route, at: start) == nil,
                  state.value == route, state.observe(loss, at: start) == retry,
                  state.observe(loss, at: start + .seconds(2)) == retry, state.value == route,
                  state.observe(route, at: retry) == nil, state.value == route else {
                throw ViewerError("A missed or cached sidebar probe caused a status blink")
            }
            let confirmation = retry + DiscoveryChecks.lifetime
            guard state.observe(loss, at: retry) == confirmation, state.value == route,
                  state.observe(loss, at: confirmation) == nil, state.value == loss,
                  state.observe(.both, at: confirmation) == nil, state.value == .both else {
                throw ViewerError("Sidebar lost a confirmed route change or delayed recovery")
            }
        }
    }
    var state = SidebarStatus()
    guard state.observe(.offline, at: start) == nil, state.value == .offline,
          state.observe(.both, at: start) == nil, state.value.online,
          state.observe(.tail, at: start) == retry,
          state.observe(.offline, at: retry) == retry + DiscoveryChecks.lifetime,
          state.value == .both, state.observe(.unverified, at: retry) == nil,
          state.value == .unverified, !state.value.online else {
        throw ViewerError("Sidebar treated a partial miss as proof of offline or masked a pairing warning")
    }
    print("Stable saved computer indicators, cached misses, route loss, recovery, renames and pairing warnings passed")
}
