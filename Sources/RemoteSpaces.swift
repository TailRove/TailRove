import AppKit
import ColorSync
import TailRoveCore

// The indexes include full-screen apps because Control-Arrow traverses them.
// Only regular user desktops become shortcuts. Never send names or Space IDs.
struct SpaceInventory: Codable, Equatable, Sendable {
    let desktops: [Int]
    let active: Int
    let count: Int
    let revision: String

    var valid: Bool {
        (1...64).contains(count) && (0..<count).contains(active) && !desktops.isEmpty &&
        desktops.count <= count && desktops.allSatisfy { (0..<count).contains($0) } &&
        zip(desktops, desktops.dropFirst()).allSatisfy { $0 < $1 } && revision.utf8.count == 44
    }

    var offersShortcuts: Bool { valid && desktops.count > 1 }

    func matchesOrder(_ other: Self) -> Bool {
        other.valid && revision == other.revision && count == other.count && desktops == other.desktops
    }

    static func parse(_ row: [String: Any]) -> Self? {
        guard let spaces = row["Spaces"] as? [[String: Any]], (1...64).contains(spaces.count),
              let current = row["Current Space"] as? [String: Any],
              let selected = current["ManagedSpaceID"] as? UInt64 else { return nil }
        var ids = [UInt64](), desktops = [Int]()
        for (index, space) in spaces.enumerated() {
            guard let id = space["ManagedSpaceID"] as? UInt64, id > 0,
                  let type = space["type"] as? Int, type == 0 || type == 4 else { return nil }
            if type == 0 { desktops.append(index) }
            ids.append(id)
        }
        guard Set(ids).count == ids.count, let active = ids.firstIndex(of: selected), !desktops.isEmpty else { return nil }
        let revision = AudioLease.tag("spaces-order|" + ids.map(String.init).joined(separator: ","))
        return Self(desktops: desktops, active: active, count: ids.count, revision: revision)
    }
}

// Read only. WindowServer doesn't publish a stable API for enumerating inactive
// desktops. Resolve at runtime, and omit the row on unsupported system versions.
@MainActor enum LocalSpaces {
    private typealias Connection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let functions: (Connection, CopySpaces)? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connection = dlsym(handle, "CGSMainConnectionID"),
              let copy = dlsym(handle, "CGSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connection, to: Connection.self), unsafeBitCast(copy, to: CopySpaces.self))
    }()

    static func read(_ screen: CGDirectDisplayID) -> SpaceInventory? {
        guard let row = row(screen) else { return nil }
        return SpaceInventory.parse(row)
    }

    static func plan(_ screen: CGDirectDisplayID, inventory: SpaceInventory) -> SnapshotPlan? {
        guard inventory.offersShortcuts, let (connection, _) = functions,
              CGDisplayIsAsleep(screen) == 0,
              let login = CGSessionCopyCurrentDictionary() as? [String: Any],
              login["CGSSessionScreenIsLocked"] as? Bool != true,
              login["kCGSSessionOnConsoleKey"] as? Bool == true,
              NSScreen.screensHaveSeparateSpaces || NSScreen.screens.count == 1,
              let row = row(screen), SpaceInventory.parse(row) == inventory,
              let spaces = row["Spaces"] as? [[String: Any]] else { return nil }
        var slots = [Int: UInt64]()
        for index in inventory.desktops where index != inventory.active {
            guard let id = spaces[index]["ManagedSpaceID"] as? UInt64 else { return nil }
            slots[index] = id
        }
        return SnapshotPlan(connection: connection(), slots: slots)
    }

    private static func row(_ screen: CGDirectDisplayID) -> [String: Any]? {
        guard CGDisplayIsActive(screen) != 0, let (connection, copy) = functions,
              let rows = copy(connection())?.takeRetainedValue() as? [[String: Any]],
              let uuid = CGDisplayCreateUUIDFromDisplayID(screen)?.takeRetainedValue() else { return nil }
        let key = CFUUIDCreateString(nil, uuid) as String
        return matchingRow(rows, key: key, main: screen == CGMainDisplayID(), separate: NSScreen.screensHaveSeparateSpaces)
    }

    static func select(_ rows: [[String: Any]], key: String, main: Bool, separate: Bool) -> SpaceInventory? {
        matchingRow(rows, key: key, main: main, separate: separate).flatMap(SpaceInventory.parse)
    }

    private static func matchingRow(_ rows: [[String: Any]], key: String, main: Bool, separate: Bool) -> [String: Any]? {
        let matches = rows.filter { row in
            guard let id = row["Display Identifier"] as? String else { return false }
            if !separate && rows.count == 1 && id == "Main" { return true }
            return id.caseInsensitiveCompare(key) == .orderedSame || (main && id == "Main")
        }
        guard matches.count == 1 else { return nil }
        return matches[0]
    }
}

extension CompanionPermissions {
    func allowsSnapshots(_ viewer: String) -> Bool { allowsSpaces(viewer) && snapshots }
    func allowsSpaces(_ viewer: String) -> Bool { !viewer.isEmpty && viewer == peer && spaces }
}

// A query is a read-only probe, scoped to this exact desktop connection. An
// older companion cannot match its domain-separated tag to an audio request.
struct SpaceQuery: Equatable, Sendable {
    let peer: Endpoint
    let display: String
    let scope: ViewerScope

    static func proof(device: String, display: String, sessions: [String]) -> String? {
        guard !device.isEmpty, !display.isEmpty, !sessions.isEmpty, !sessions.contains(""),
              Set(sessions).count == sessions.count else { return nil }
        return "spaces-v1|" + ([device, display] + sessions.sorted()).map { "\($0.utf8.count):\($0)" }.joined()
    }

    var identifier: String? {
        guard let device = scope.deviceID, !scope.legacy else { return nil }
        return Self.proof(device: device, display: display, sessions: Array(scope.sessions))
    }

    func packet() -> AudioLease? {
        guard let id = identifier else { return nil }
        var request = AudioLease(sessionID: id, grab: true, probe: true)
        request.inspect = true
        request.spaceDisplay = display
        return request
    }
}

extension AudioLease {
    var isSpaceQuery: Bool {
        spaceDisplay != nil && spaces == nil && probe && grab && inspect == true && features == nil &&
        layout == nil && drag == nil && workspace == nil && groupAudio == nil && origins == nil
    }

    func authorizedSpaceDisplay(_ host: Host) -> String? {
        guard isSpaceQuery, host.sameDevice == true, !host.invalidOwnership, host.sessionLocked != true,
              let device = host.deviceId, let ids = host.sessions?.map(\.id), let display = spaceDisplay,
              host.displays.contains(where: { $0.id == display }),
              let proof = SpaceQuery.proof(device: device, display: display, sessions: ids),
              session == Self.tag(proof) else { return nil }
        return display
    }

    func spaceReply(_ response: Self) -> SpaceInventory? {
        var copy = response
        copy.spaces = nil
        // A companion that doesn't implement previews omits this field.
        guard response.spacePictures == nil || spacePictures == true else { return nil }
        copy.spacePictures = spacePictures
        guard isSpaceQuery, copy == self, let result = response.spaces, result.valid else { return nil }
        return result
    }
}

extension DesktopView {
    var spaceQuery: SpaceQuery? {
        guard let session = stage?.session ?? tileSession, session.phase == .live,
              let peer = session.target?.tail, let display = session.readout.activeDisplay,
              let scope = session.scope(), scope.deviceID != nil, !session.readout.preparing,
              !session.readout.inputBlocked, inputReady else { return nil }
        return SpaceQuery(peer: peer, display: display, scope: scope)
    }
}

// Walk the actual Mission Control order using the existing ordered input channel.
// Verify each transition before sending another. Never guess a desktop count,
// send a burst of shortcuts or depend on optional Control-number bindings.
@MainActor enum SpaceNavigation {
    static func move(from original: SpaceInventory, to index: Int,
                     read: () async -> SpaceInventory?, send: (SpaceAction) -> Bool,
                     pause: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) async -> Bool {
        guard original.offersShortcuts, original.desktops.indices.contains(index),
              let start = await read(), start == original else { return false }
        let target = original.desktops[index]
        var position = start.active
        while position != target {
            let step = position < target ? 1 : -1
            guard !Task.isCancelled, send(step > 0 ? .next : .previous) else { return false }
            var arrived = false
            for attempt in 0..<5 {
                do { try await pause(attempt == 0 ? .milliseconds(400) : .milliseconds(160)) }
                catch { return false }
                guard !Task.isCancelled, let next = await read(), original.matchesOrder(next) else { return false }
                if next.active == position { continue }
                guard next.active == position + step else { return false }
                position = next.active
                arrived = true
                break
            }
            guard arrived else { return false }
        }
        return !Task.isCancelled
    }
}
