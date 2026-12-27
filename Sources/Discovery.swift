import TailRoveCore
import SwiftUI
import Darwin
import Network

// Keep UI-only results separate from login, session liveness and audio leases.
actor DiscoveryChecks {
    static let shared = DiscoveryChecks()
    static let lifetime: Duration = .seconds(6)
    private let monitor: NWPathMonitor?
    init(watchNetwork: Bool = true) { monitor = watchNetwork ? NWPathMonitor() : nil }
    deinit { monitor?.cancel() }
    private var started = false
    private var receivedInitialPath = false
    static let pathChange = Notification.Name("ViewerNetworkChanged")
    private var debounce: Task<Void, Never>?
    private(set) var generation = 0
    private var active = 0
    private var queued = [CheckedContinuation<Void, Never>]()

    private func limited(_ load: @Sendable () async -> Result) async -> Result {
        if active >= 6 { await withCheckedContinuation { queued.append($0) } }
        else { active += 1 }
        defer {
            if queued.isEmpty { active -= 1 }
            else { queued.removeFirst().resume() }
        }
        guard !Task.isCancelled else { return .invalidated }
        return await load()
    }

    private func pathUpdated() {
        Task { await CompanionEndpoint.shared.invalidate() }
        if receivedInitialPath {
            invalidate()
            debounce?.cancel()
            debounce = Task { @MainActor in
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                NotificationCenter.default.post(name: DiscoveryChecks.pathChange, object: nil)
            }
        }
        receivedInitialPath = true
    }
    private var networks = [LocalSubnet]()
    private var results = [String: (ContinuousClock.Instant, Task<Result, Never>)]()
    enum Result: Sendable {
        case status(Host?), service(Signaling.Service), directory(NetworkPeers), invalidated
    }

    func invalidate() {
        generation &+= 1
        for (_, task) in results.values { task.cancel() }
        results.removeAll()
    }

    func value(_ key: String, load: @escaping @Sendable () async -> Result) async -> Result {
        if !started, let monitor {
            started = true
            monitor.pathUpdateHandler = { [weak self] _ in Task { await self?.pathUpdated() } }
            monitor.start(queue: DispatchQueue(label: "viewer.discovery.path"))
        }
        let current = LocalSubnet.current
        if networks != current { invalidate(); networks = current }
        let now = ContinuousClock.now
        let epoch = generation
        let task: Task<Result, Never>
        if let (expires, cached) = results[key], expires > now {
            task = cached
        } else {
            if results.count >= 128 { results = results.filter { $0.value.0 > now } }
            task = Task { await limited(load) }
            results[key] = (now + Self.lifetime, task)
        }
        let result = await task.value
        guard generation == epoch, !Task.isCancelled, results[key]?.1 == task else { return .invalidated }
        return result
    }

    func status(_ endpoint: Endpoint) async -> Host? {
        let result = await value("status:" + endpoint.url.absoluteString) {
            .status(await Signaling.discoveryStatus(endpoint))
        }
        guard case .status(let host) = result else { return nil }
        return host
    }

    func service(_ device: FoundComputer) async -> Signaling.Service {
        let result = await value("device:" + device.id) { .service(await Signaling.probe(device)) }
        guard case .service(let service) = result else { return .unavailable }
        return service
    }

    func directory(force: Bool = false) async -> NetworkPeers {
        if force { results.removeValue(forKey: "directory")?.1.cancel() }
        let result = await value("directory") { .directory(await NetworkPeers.read(force: force)) }
        guard case .directory(let peers) = result else { return NetworkPeers() }
        return peers
    }
}

extension TailPeer {
    var summary: String {
        var fields = [String]()
        if let type = deviceType, ["desktop","laptop","phone","tablet"].contains(type) { fields.append(type.capitalized) }
        if available {
            if let latencyMs, (0...60000).contains(latencyMs) { fields.append("Discovery \(latencyMs) ms") }
            if let path = EncoderStats(networkPath: networkPath).route { fields.append(path) }
            if viewing == true { fields.append("Viewing from this Mac") }
        } else {
            if let lastSeen {
                let normalized = lastSeen.replacingOccurrences(of: #"\.[0-9]+"#, with: "", options: .regularExpression)
                if let date = ISO8601DateFormatter().date(from: normalized), date.timeIntervalSince1970 > 0 {
                    fields.append("Last seen " + date.formatted(date: .abbreviated, time: .shortened))
                }
            }
            if wakeID != nil { fields.append("Wake available") }
        }
        return fields.joined(separator: " · ")
    }
}

struct FoundComputer: Identifiable, Equatable {
    let name: String
    let system: String
    let tail: Endpoint?
    let direct: LANAddress?
    let nearby: Bool
    var profile: Computer?
    // Bonjour IDs are hints. Only status from the matching HTTPS endpoint verifies one.
    var deviceId: String?
    var confirmedIdentity = false
    var id: String { tail?.url.absoluteString ?? direct?.url.absoluteString ?? "" }
    var expectedDeviceID: String? { profile?.deviceId ?? (confirmedIdentity ? deviceId : nil) }

    func matchesIdentity(_ host: Host) -> Bool {
        guard host.sameDevice != true,
              expectedDeviceID == nil || host.deviceId == expectedDeviceID else { return false }
        if let tail, let url = host.url, !url.isEmpty { return (try? Endpoint(url)) == tail }
        return true
    }

    func identityForSave(at address: String) -> String? {
        guard confirmedIdentity, let tail, (try? Endpoint(address)) == tail else { return nil }
        return deviceId
    }

    var route: String {
        if nearby && tail != nil { return "LAN + Tailscale" }
        return nearby ? "LAN" : "Tailscale"
    }
}

struct NetworkPeers {
    var own: Endpoint?
    var devices = [FoundComputer]()
    var hasDirectory = false
    var details = [String: TailPeer]()

    func metadata(_ endpoint: Endpoint?) -> TailPeer? {
        endpoint.flatMap { details[$0.url.absoluteString] }
    }

    static func wake(_ endpoint: Endpoint, expected: String) async throws -> String {
        let directory = await read(force: true)
        guard !Task.isCancelled, let id = directory.metadata(endpoint)?.wakeID, id == expected else {
            throw ViewerError("The computer changed or is no longer eligible for wake.")
        }
        // The local host chooses the adapter or a relay. Never use a fuzzy device name.
        guard let output = LocalCommand.output("/Applications/TailRemote.app/Contents/MacOS/TailRemote",
                                               ["wake", id], timeout: 15),
              output.hasPrefix("Wake packet sent via "), let end = output.range(of: " (", options: .backwards) else {
            throw ViewerError("Wake delivery unconfirmed. Check the saved computer before retrying.")
        }
        return String(output[..<end.lowerBound].prefix(120)) + ". Waiting for the computer to respond."
    }

    static func read(force: Bool = false) async -> Self {
        // TailRemote already maintains a directory of hosts running its service.
        // Never query or contact every node in the Tailscale network.
        guard let url = LocalCommand.output("/Applications/TailRemote.app/Contents/MacOS/TailRemote", ["url"]),
              let own = try? Endpoint(url) else { return Self() }
        let api = Signaling(endpoint: own)
        guard let peers = try? await api.peers(force: force) else { return Self(own: own) }
        return directory(own: own, peers: peers)
    }

    static func directory(own: Endpoint, peers: [TailPeer]) -> Self {
        let byURL = Dictionary(grouping: peers, by: { (try? Endpoint($0.url))?.url.absoluteString ?? "" })
        let metadata = byURL.compactMapValues { $0.count == 1 ? $0.first : nil }
        return Self(own: own, devices: peers.compactMap { peer in
            guard peer.available, let endpoint = try? Endpoint(peer.url) else { return nil }
            return FoundComputer(name: peer.name, system: peer.os ?? "", tail: endpoint,
                                 direct: nil, nearby: false, deviceId: peer.deviceId)
        }, hasDirectory: true, details: metadata)
    }

    func merged(with local: [FoundComputer]) -> [FoundComputer] {
        var index = [String: FoundComputer]()
        // Bonjour entries come last so a matching HTTPS identity retains its LAN badge.
        for entry in devices + local {
            guard !entry.id.isEmpty, own == nil || entry.tail != own else { continue }
            index[entry.id] = entry
        }
        return index.values.sorted { a, b in
            if a.nearby != b.nearby { return a.nearby }
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }

    func listening(with local: [FoundComputer],
                   resolve: @escaping @Sendable (FoundComputer) async -> (LANAddress?, String?) = { item in
                       guard let tail = item.tail, let host = await DiscoveryChecks.shared.status(tail),
                             host.sameDevice != true, host.url.flatMap({ try? Endpoint($0) }) == tail else { return (nil,nil) }
                       let matched = item.direct.flatMap { LANAddress.preferred(for: host, matching: $0.url.absoluteString) }
                       return (matched ?? LANAddress.preferred(for: host), host.deviceId)
                   },
                   progress: (@MainActor @Sendable ([FoundComputer]) -> Void)? = nil,
                   check: @escaping @Sendable (FoundComputer) async -> Bool) async -> [FoundComputer] {
        let candidates = merged(with: local)
        return await withTaskGroup(of: FoundComputer?.self) { group in
            var remaining = candidates.makeIterator()
            func enqueue(_ device: FoundComputer) {
                group.addTask {
                    guard !Task.isCancelled else { return nil }
                    guard let tail = device.tail else { return await check(device) ? device : nil }
                    func candidate(_ address: LANAddress) -> FoundComputer {
                        FoundComputer(name: device.name, system: device.system, tail: nil, direct: address,
                                      nearby: true, deviceId: device.deviceId)
                    }
                    guard await check(device) else {
                        // A reachable local listener can still be paired separately. Never copy
                        // an HTTPS profile or secret to a destination learned from Bonjour.
                        guard !Task.isCancelled, let lan = device.direct, await check(candidate(lan)) else { return nil }
                        return candidate(lan)
                    }
                    guard device.nearby || device.deviceId != nil else { return device }
                    let (address, identity) = await resolve(device)
                    var verified: LANAddress?
                    if let address, !Task.isCancelled, await check(candidate(address)) { verified = address }
                    return FoundComputer(name: device.name, system: device.system, tail: tail,
                                         direct: verified, nearby: verified != nil,
                                         deviceId: identity, confirmedIdentity: identity != nil)
                }
            }
            for _ in 0..<6 { if let device = remaining.next() { enqueue(device) } }
            var live = [String: FoundComputer]()
            func rows() -> [FoundComputer] {
                // Collapse a local alias only when the responding HTTPS host also
                // confirms the exact listener. Cloned IDs never join different hosts.
                let ordered = live.values.sorted { a, b in
                    if a.nearby != b.nearby { return a.nearby }
                    let order = a.name.localizedStandardCompare(b.name)
                    return order == .orderedSame ? a.id < b.id : order == .orderedAscending
                }
                let known = Set(ordered.compactMap { item -> String? in
                    guard item.confirmedIdentity, let id = item.deviceId, let lan = item.direct else { return nil }
                    return id + "|" + lan.url.absoluteString
                })
                return ordered.filter { item in
                    guard item.tail == nil, let id = item.deviceId else { return true }
                    return !known.contains(id + "|" + item.id)
                }
            }
            var nextPublish = ContinuousClock.now
            var published = 0
            while let response = await group.next() {
                if Task.isCancelled { group.cancelAll(); return [] }
                if let device = response {
                    live[device.id] = device
                    if ContinuousClock.now >= nextPublish {
                        await progress?(rows())
                        nextPublish = .now + .milliseconds(75)
                        published = live.count
                    }
                }
                if let device = remaining.next() { enqueue(device) }
            }
            let final = rows()
            if published != live.count { await progress?(final) }
            return final
        }
    }
}

// Keep the visible rows and their metadata together. Resetting a Bonjour browser
// or receiving only the first few probe responses is not evidence of a removal.
struct DiscoverySnapshot: Equatable {
    private(set) var computers: [FoundComputer]
    private(set) var summaries: [String: String]
    private(set) var warning: String

    init(_ rows: [FoundComputer] = [], peers: NetworkPeers = NetworkPeers(), warning: String = "") {
        computers = rows
        summaries = Dictionary(uniqueKeysWithValues: rows.compactMap { row in
            guard let summary = peers.metadata(row.tail)?.summary, !summary.isEmpty else { return nil }
            return (row.id, summary)
        })
        self.warning = warning
    }

    // Preserve a missing row for one cache lifetime. Repeated Bonjour events
    // must not extend the deadline, or a departed host could stay indefinitely.
    mutating func reconcile(previous: Self, deadlines: inout [String: ContinuousClock.Instant],
                            now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        let live = computers
        let ids = Set(live.map(\.id))
        let addresses = Set(live.compactMap { $0.direct?.url })
        // A LAN-only result can replace a dual-route result and vice versa.
        // Never carry a previous identity or pairing into its replacement.
        var pending = [String: ContinuousClock.Instant]()
        for (index, row) in previous.computers.enumerated() {
            guard !ids.contains(row.id) else { continue }
            if let address = row.direct?.url, addresses.contains(address) { continue }
            let deadline = deadlines[row.id] ?? now + DiscoveryChecks.lifetime
            guard deadline > now else { continue }
            pending[row.id] = deadline
            computers.insert(row, at: min(index, computers.count))
            summaries[row.id] = previous.summaries[row.id]
        }
        // A brief directory failure should not insert a banner above retained rows.
        if !pending.isEmpty { warning = previous.warning }
        deadlines = pending
        return pending.values.min()
    }
}

@MainActor final class Discovery: NSObject, ObservableObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
    @Published private(set) var snapshot = DiscoverySnapshot()
    @Published private(set) var loading = true
    var computers: [FoundComputer] { snapshot.computers }
    var warning: String { snapshot.warning }
    private var peers = NetworkPeers()
    private var local = [String: FoundComputer]()
    private var services = [String: NetService]()
    private var browser: NetServiceBrowser?
    private var lanError = false
    private var verification: Task<Void, Never>?
    private var reading: UUID?
    private var deadlines = [String: ContinuousClock.Instant]()

    func run() async {
        stop()
        reading = nil
        lanError = false
        peers = NetworkPeers()
        let scanner = NetServiceBrowser()
        browser = scanner
        scanner.delegate = self
        scanner.searchForServices(ofType: "_tailremote._tcp.", inDomain: "local.")
        defer {
            scanner.stop()
            if browser === scanner { stop() }
        }
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: .seconds(25)) } catch { return }
        }
    }

    private func stop() {
        verification?.cancel()
        verification = nil
        browser?.delegate = nil
        browser?.stop()
        browser = nil
        for service in services.values { service.delegate = nil; service.stop() }
        services.removeAll()
        local.removeAll()
    }

    func metadata(_ item: FoundComputer) -> String? {
        snapshot.summaries[item.id]
    }

    func refresh(force: Bool = false) async {
        guard (reading == nil || force), let active = browser, !Task.isCancelled else { return }
        verification?.cancel()
        let readID = UUID()
        reading = readID
        if force {
            loading = true
            await DiscoveryChecks.shared.invalidate()
        }
        let value = await DiscoveryChecks.shared.directory(force: force)
        guard browser === active, reading == readID else { return }
        reading = nil
        guard !Task.isCancelled else { return }
        peers = value
        publish()
    }

    private func display(_ next: DiscoverySnapshot) {
        if next != snapshot { snapshot = next }
    }

    private func publish() {
        guard reading == nil, browser != nil else { return }
        verification?.cancel()
        let nearby = Array(local.values)
        // Stream results on first discovery. On refresh, apply one complete
        // result so response order and transient LAN aliases cannot move rows.
        let incremental = computers.isEmpty
        verification = Task { [weak self, peers] in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            let live = await peers.listening(with: nearby, progress: { [weak self] partial in
                guard incremental, !Task.isCancelled, let self else { return }
                self.display(DiscoverySnapshot(partial, peers: peers, warning: self.warning))
            }) { device in
                let service = await DiscoveryChecks.shared.service(device)
                // A local candidate comes from TailRemote Bonjour or verified HTTPS status.
                return service == .confirmed || (service == .needsEvidence && device.direct != nil && device.nearby)
            }
            guard !Task.isCancelled, let self else { return }
            let warning = self.lanError ? "Allow Local Network access in System Settings to find nearby computers." :
                (!peers.hasDirectory ? "TailRemote’s peer list is unavailable. Showing nearby computers." : "")
            var next = DiscoverySnapshot(live, peers: peers, warning: warning)
            let recheck = next.reconcile(previous: self.snapshot, deadlines: &self.deadlines, now: .now)
            self.display(next)
            if self.loading { self.loading = false }
            if let recheck {
                do { try await Task.sleep(until: recheck, clock: .continuous) } catch { return }
                guard !Task.isCancelled else { return }
                self.verification = nil
                await self.refresh()
            }
        }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        guard browser === self.browser else { return }
        lanError = true
        publish()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard browser === self.browser else { return }
        lanError = false
        services[service.name] = service
        service.delegate = self
        service.resolve(withTimeout: 6)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        guard browser === self.browser else { return }
        services.removeValue(forKey: service.name)?.stop()
        local.removeValue(forKey: service.name)
        publish()
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard services[sender.name] === sender, let data = sender.txtRecordData() else { return }
        let record = NetService.dictionary(fromTXTRecord: data)
        func text(_ key: String) -> String? { record[key].flatMap { String(data: $0, encoding: .utf8) } }
        let routes = BonjourRoutes(txt: record, addresses: sender.addresses ?? [], port: sender.port)
        guard routes.tail != nil || routes.direct != nil else {
            local.removeValue(forKey: sender.name)
            publish()
            return
        }
        local[sender.name] = FoundComputer(name: text("name") ?? sender.name, system: text("os") ?? "",
            tail: routes.tail, direct: routes.direct, nearby: true, deviceId: routes.deviceId)
        publish()
    }
}
