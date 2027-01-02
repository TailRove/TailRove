@testable import TailRoveCore
import SwiftUI
import Network

func checkSignalingPrivacy() throws {
    let tail = SignalingClient.configuration(lan: false)
    let lan = SignalingClient.configuration(lan: true)
    guard tail.httpCookieStorage == nil, !tail.httpShouldSetCookies,
          let jar = lan.httpCookieStorage, jar !== SignalingClient.configuration(lan: true).httpCookieStorage,
          lan.urlCredentialStorage == nil, tail.urlCredentialStorage == nil,
          lan.urlCache == nil, tail.urlCache == nil,
          tail.requestCachePolicy == .reloadIgnoringLocalCacheData, lan.requestCachePolicy == .reloadIgnoringLocalCacheData,
          try SignalingClient.checkedID("ABC-xyz_123") == "ABC-xyz_123" else {
        throw ViewerError("Unexpected signaling storage policy")
    }
    for id in ["", "a/b", ".", "..", "a\n", "a b", "a?b", "Ø", String(repeating: "a", count: 129)] {
        guard (try? SignalingClient.checkedID(id)) == nil else { throw ViewerError("Invalid identifier accepted") }
    }
    print("Fresh signaling, isolated LAN cookies and strict session identifiers passed")
}

private actor ProbeCount {
    var active = 0
    var peak = 0
    func check() async -> Bool {
        active += 1
        peak = max(peak, active)
        try? await Task.sleep(for: .milliseconds(20))
        active -= 1
        return true
    }
}

@MainActor private func checkServerSetup() throws {
    typealias Server = TailRemoteServer
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent("TailRove-Setup-" + UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let app = root.appendingPathComponent("TailRemote.app", isDirectory: true)
    let executable = app.appendingPathComponent("Contents/MacOS/TailRemote")
    guard Server.find(in: [app]) == nil,
          Server.action(installed: nil, suggest: true) == .setup,
          Server.action(installed: nil, suggest: false) == nil,
          Server.website.absoluteString == "https://tailremote.com/" else {
        throw ViewerError("Missing server, dismissed suggestion or public link changed")
    }
    try files.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
    let info = ["CFBundleIdentifier": "com.reddawn.tailremote", "CFBundleExecutable": "TailRemote",
                "CFBundlePackageType": "APPL"]
    try PropertyListEncoder().encode(info).write(to: app.appendingPathComponent("Contents/Info.plist"))
    try Data().write(to: executable)
    try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    let trashed = root.appendingPathComponent(".Trash/TailRemote.app", isDirectory: true)
    try files.createDirectory(at: trashed.deletingLastPathComponent(), withIntermediateDirectories: true)
    try files.copyItem(at: app, to: trashed)
    guard let found = Server.find(in: [trashed, app]), found.path == app.resolvingSymlinksInPath().path,
          Server.action(installed: found, suggest: true) == .open,
          Server.action(installed: found, suggest: false) == .open,
          !Server.verified(found) else { throw ViewerError("Server detection or unsigned app protection failed") }
    try files.removeItem(at: app)
    guard Server.find(in: [app, trashed]) == nil else { throw ViewerError("Removed app still detected") }
    for serverAction in [Server.Action.setup, .open] {
        let footer = VStack(spacing: SidebarActionLabel.spacing) {
            Button {} label: { SidebarActionLabel(title: "Add Computer", icon: "plus.circle") }
            VStack(spacing: SidebarActionLabel.spacing) {
                SidebarActionLabel(title: "Set Up Another Mac", icon: "square.and.arrow.up")
                SidebarActionLabel(title: serverAction.title, icon: serverAction.icon)
            }
            SettingsLink { SidebarActionLabel(title: "Settings", icon: "gearshape") }
        }.buttonStyle(.plain).fixedSize()
        let size = NSHostingView(rootView: footer).fittingSize
        guard size.width <= 196, size.height == 4 * 32 + 3 * 12 else {
            throw ViewerError("Sidebar actions exceed the available width or use uneven spacing")
        }
    }
    for destination in [ServerSetupSheet.Destination.thisMac, .anotherMac] {
        let size = NSHostingView(rootView: ServerSetupSheet(destination: destination)).fittingSize
        guard size.width <= 490, size.height < 430 else { throw ViewerError("Setup sheet exceeds viewer") }
    }
    print("Server setup, dismissal, signed launch guard, sharing URL and sheet layouts passed")
}

private func checkRecurringPauses() throws {
    // Model a steady source and repeated delays with a faster catch-up batch.
    // Packet jitter remains low even when delivery stops for several frames.
    for rate in [30, 60, 90, 120] {
        let tick = 1.0 / Double(rate)
        for mode in PlaybackMode.allCases {
            var timing = FramePacing(extendedReserve: true)
            timing.rate(rate)
            var previous = 0.0, arrival = 0.0
            let pause = mode == .smooth ? 0.148 : 0.085
            let budget = mode == .smooth ? FramePacing.recoveryDelay : FramePacing.maxDelay
            for i in 0..<(rate * 18) {
                let pts = Double(i) * tick
                let late = i > 0 && i < rate * 6 && i % Int(0.524 * Double(rate)) == 0
                arrival = max(arrival + tick / 5, pts + (late ? pause : 0))
                let due = timing.schedule(source: pts, now: arrival, mode: mode, jitter: 0.006)
                guard due >= arrival, due > previous || i == 0, due <= arrival + budget + 0.00001,
                      mode != .interactive || due == arrival else { throw ViewerError("Playback timing exceeded its budget") }
                if mode != .interactive && i > rate * 2 && i < rate * 6 {
                    guard abs(due - previous - tick) < 0.20 * tick else {
                        throw ViewerError("Recurring delay disrupted scheduled cadence at \(rate) FPS")
                    }
                }
                previous = due
            }
            guard previous - arrival < (mode == .smooth ? 0.035 : 0.003) else {
                throw ViewerError("Reserve remained after the path stabilized")
            }
        }
    }
    // WebRTC sometimes returns a delayed burst at half the original interval.
    // Rebuild enough reserve before the next pause without double compression.
    for mode in [PlaybackMode.balanced, .smooth] {
        var timing = FramePacing(extendedReserve: true)
        var arrival = 0.0, previous = 0.0
        for i in 0...600 {
            let pts = Double(i) / 60
            let late = i > 0 && i % 31 == 0
            arrival = max(arrival + 0.0085, pts + (late ? 0.215 : 0))
            let due = timing.schedule(source: pts, now: arrival, mode: mode, jitter: 0.006)
            if i > 180 && due - previous > (mode == .smooth ? 0.060 : 0.130) {
                throw ViewerError("Partially spaced burst did not rebuild its reserve")
            }
            previous = due
        }
    }
    var highRate = FramePacing(extendedReserve: true)
    highRate.rate(120)
    for frame in 0...240 {
        let t = Double(frame) / 120
        let due = highRate.schedule(source: t, now: t, mode: .smooth, jitter: 0.050, queueCapacity: 6)
        guard due >= t, due - t <= 5.0 / 120 + 0.00001 else {
            throw ViewerError("Large video surfaces exceeded the high-rate queue budget")
        }
    }
    let sync = RenderMeter()
    sync.configure(mode: .smooth, jitter: 0.006)
    var t = 0.0
    for frame in 0..<360 {
        let source = Double(frame) / 60
        t = max(t + 0.005, source + (frame < 180 && frame % 31 == 30 ? 0.150 : 0))
        if frame == 180 { sync.setSynchronizedAudio(true) }
        let due = sync.schedule(source: source, now: t)
        if frame == 165 && due - t < 0.12 { throw ViewerError("No extended reserve before audio") }
        if frame > 250 && due != t { throw ViewerError("Audio did not drain the extended reserve") }
    }
    var gaps = FrameIntervals()
    for i in 0...240 { gaps.record(Double(i) * 0.016) }
    gaps.record(4.0)
    guard let full = gaps.takeSummary(), full.over80ms == 1, full.consistentPercent == nil else {
        throw ViewerError("Delivery gaps lost after sample capacity")
    }
    for i in 1...19 { gaps.record(4 + Double(i) * 0.016) }
    gaps.record(4.412)
    guard let burst = gaps.takeSummary(), burst.over80ms == 1, burst.consistentPercent == 95,
          gaps.takeSummary() == nil else { throw ViewerError("Inaccurate burst diagnostics") }
    var a = VideoSample(stream: "A", timestamp: 1, frames: 30, decodeSeconds: nil, freezes: 3)
    var b = VideoSample(stream: "A", timestamp: 2, frames: 90, decodeSeconds: nil, freezes: 5,
                        deliveryPauses: 2, scheduledPauses: 0, deliveryConsistency: 80, scheduledConsistency: 99)
    let stats = b.performance(since: a)
    guard stats.newFreezes == 2, stats.deliveryPauses == 2, stats.scheduledPauses == 0,
          stats.scheduledConsistency == 99 else { throw ViewerError("Missing cadence or freeze evidence") }
    a.freezes = 8
    b.metal = true
    guard b.performance(since: a).newFreezes == nil, b.performance(since: a).scheduledConsistency == nil else {
        throw ViewerError("Invalid renderer or reset freeze data")
    }
    var barrier = DisplayBarrier(count: 0, display: nil, extendedReserve: true)
    let now = ContinuousClock.now
    guard !barrier.ready(count: 1, size: .zero, now: now),
          !barrier.ready(count: 2, size: .zero, now: now + .milliseconds(175)),
          barrier.ready(count: 3, size: .zero, now: now + .milliseconds(195)) else {
        throw ViewerError("Input enabled while old frames may still be queued")
    }
    print("Recurring Wi-Fi delays, adaptive reserve, interval diagnostics and display input barrier passed")
}

@MainActor func checkImprovements() async throws {
    try checkServer261()
    try checkRecurringPauses()
    try checkContinuity()
    try await checkContinuityViewer()
    try checkServerSetup()
    try await checkNativeFeatures()
    try await checkTransferHTTP()
    try checkAdaptiveViewer()
    try await checkAuditFixes()
    try checkSpaceSwipes()
    try checkReleaseFeed()
    let suite = "test.viewer." + UUID().uuidString
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    let address = "https://studio.example.ts.net:7443"
    let key = ViewerOptions.key(address)
    let safe: [String: Any] = ["policy": "Tailscale only", "clipboardToRemote": false,
                               "clipboardFromRemote": false, "mode": "Unknown", "future": [1,2]]
    store.set(try JSONSerialization.data(withJSONObject: safe), forKey: key)
    var options = ViewerOptions.read(address, store: store)
    guard !options.clipboardFromRemote, !options.clipboardToRemote, options.policy == .tail else {
        throw ViewerError("Unknown playback value changed privacy")
    }
    guard options.allowHDR else { throw ViewerError("Older preferences disabled HDR") }
    options.allowHDR = false
    options.matchDisplay = false
    options.save(address, store: store)
    guard !ViewerOptions.read(address, store: store).allowHDR, ViewerOptions.read(store: store).allowHDR else {
        throw ViewerError("Per-computer HDR setting leaked into defaults")
    }
    let record = try JSONSerialization.jsonObject(with: store.data(forKey: key)!) as! [String: Any]
    guard record["future"] as? [Int] == [1,2], record["mode"] as? String == "Unknown" else {
        throw ViewerError("Future preferences lost on edit")
    }
    for broken in [Data("{".utf8), Data(#"{"clipboardToRemote":1}"#.utf8)] {
        store.set(broken, forKey: key)
        ViewerOptions.savePlayback(.smooth, for: address, store: store)
        let value = ViewerOptions.read(address, store: store)
        guard ViewerOptions.needsReview(address, store: store), !value.clipboardToRemote,
              !value.clipboardFromRemote, value.policy == .tail, store.data(forKey: key) == broken else {
            throw ViewerError("Damaged record overwritten or permissions relaxed")
        }
        ViewerOptions.repair(address, store: store)
        guard !ViewerOptions.needsReview(address, store: store),
              ViewerOptions.read(address, store: store).policy == .tail else { throw ViewerError("Review failed") }
    }
    let screenKey = ViewerOptions.key("futureScreen")
    for consent: Any in [false, "invalid", NSNull()] {
        let raw: [String: Any] = ["screens": ["lastLayout": "unknown", "positions": 7,
            "restoreWindows": consent, "keepVirtual": false, "custom": 42] as [String: Any]]
        store.set(try JSONSerialization.data(withJSONObject: raw), forKey: screenKey)
        var value = ViewerOptions.read("futureScreen", store: store).screens
        guard value.restoreWindows == false && value.keepVirtual == false else { throw ViewerError("Consent lost") }
        value.preferred = "primary"
        guard ViewerOptions.saveScreens(value, for: "futureScreen", store: store),
              let saved = try JSONSerialization.jsonObject(with: store.data(forKey: screenKey)!) as? [String: Any],
              let nested = saved["screens"] as? [String: Any], nested["custom"] as? Int == 42,
              nested["lastLayout"] as? String == "unknown", nested["positions"] as? Int == 7,
              ViewerOptions.read("futureScreen", store: store).screens == value else { throw ViewerError("Screen merge failed") }
    }
    var literal = CapturedKeyboard()
    literal.mapF20 = false
    guard literal.route(.keyDown, code: 90, flags: []) == .send([.init(code: 90, down: true, mods: 0)]),
          literal.route(.keyUp, code: 90, flags: []) == .send([.init(code: 90, down: false, mods: 0)]),
          Keyboard.keys[90] == "F20", !literal.hyper else { throw ViewerError("F20 remapped") }
    var adapt = StreamQuality()
    let busy = VideoPerformance(fps: 59, p95Gap: 22, displayedFPS: 36)
    let clear = VideoPerformance(fps: 59, p95Gap: 18, displayedFPS: 59)
    for _ in 0..<7 where adapt.change([busy], reduced: false) { throw ViewerError("Premature reduction") }
    guard adapt.change([busy], reduced: false), !adapt.change([], reduced: true) else { throw ViewerError("No pressure") }
    for _ in 0..<24 where adapt.change([clear], reduced: true) { throw ViewerError("Premature recovery") }
    guard adapt.change([clear], reduced: true) else { throw ViewerError("No quality recovery") }
    let markdown = GitHubRelease(version: "1.2.3", notes: "## New\n- **Display** [details](https://example.org)",
                                 size: 1, digest: "")
    guard markdown.summary == "New\nDisplay details" else { throw ViewerError("Release summary") }
    store.set(Data("{".utf8), forKey: ViewerOptions.defaultsKey)
    guard ViewerOptions.needsReview(store: store), !ViewerOptions.read(store: store).clipboardToRemote else {
        throw ViewerError("Unsafe global defaults")
    }
    print("Privacy, recovery, unknown settings, malformed records and future fields passed")

    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var reads = 0
    let sync = ClipboardSync(board: board, read: {
        reads += 1
        try await Task.sleep(for: .milliseconds(60))
        return "second"
    }, write: { _ in })
    for replies: [UInt8] in [[65,66], [66,65]] {
        board.clearContents()
        sync.expectCopy()
        sync.expectCopy()
        for byte in replies { sync.receive(Data([18,0,1,0,0,0,byte])) }
        await sync.waitForPendingRead()
        guard board.string(forType: .string) == "second" else { throw ViewerError("Late copy won") }
    }
    guard reads == 2 else { throw ViewerError("Duplicate copy reads") }
    let root = try Receiver(clipboard: sync)
    let child = try Receiver(clipboard: sync, linked: true)
    defer { root.close() }
    for (from, to) in [(child, root), (root, child)] {
        board.clearContents()
        board.setString("unrelated", forType: .string)
        from.clipboard?.expectCopy()
        to.clipboard?.receive(Data([0x13]))
        guard to.clipboard?.localChange == nil else { throw ViewerError("Cross-window file leak") }
        from.clipboard?.allowDownload = false
        from.clipboard?.expectCopy()
        guard to.clipboard?.localChange == nil else { throw ViewerError("Disabled download leaked text") }
        sync.allowDownload = true
        board.clearContents()
        board.setString("replacement", forType: .string)
        guard to.clipboard?.localChange != nil else { throw ViewerError("Local change missed") }
    }
    root.clipboard?.expectCopy()
    root.clipboard?.receive(Data([0x15]))
    child.close()
    await sync.waitForPendingRead()
    guard board.string(forType: .string) == "second" else { throw ViewerError("Closing pane canceled copy") }
    for mode in 0..<4 {
        board.clearContents()
        sync.cancelCopy()
        sync.allowDownload = true
        sync.expectCopy(timeout: mode == 0 ? .milliseconds(30) : .seconds(1))
        sync.receive(Data([0x15]))
        try await Task.sleep(for: .milliseconds(10))
        if mode == 1 { sync.allowDownload = false }
        if mode == 2 { sync.cancelCopy() }
        if mode == 3 { sync.receive(Data([0x13])) }
        try await Task.sleep(for: .milliseconds(100))
        guard board.string(forType: .string) == nil else { throw ViewerError("Expired or revoked clipboard write") }
    }
    print("Overlapping copies, reversed delivery, deadlines, privacy, file exclusion and cancellation passed")

    for fps in [30.0, 60.0] {
        for jitter in [0.0, 0.01, 0.04] {
            for start in PlaybackMode.allCases {
                for end in PlaybackMode.allCases {
                    var timing = FramePacing()
                    var last = 0.0
                    for i in 0..<150 {
                        let now = Double(i) / fps
                        let due = timing.schedule(source: now, now: now, mode: i < 10 ? start : end, jitter: jitter)
                        guard i == 0 || (due - last <= 2 / fps && due - last > 0.75 / fps) else {
                            throw ViewerError("Playback transition discontinuity \(start) to \(end)")
                        }
                        last = due
                    }
                }
            }
        }
    }
    // Reproduce periodic network pauses with catch-up bursts. The reported
    // packet jitter stays low, as observed during real 60 FPS playback.
    for fps in [30, 60] {
        for mode in PlaybackMode.allCases {
            var pacing = FramePacing()
            var arrival = 0.0, due = 0.0, worst = 0.0
            let cap: Double = mode == .smooth ? 0.115 : mode == .balanced ? 0.050 : 0
            for i in 0..<(fps * 15) {
                let source = Double(i) / Double(fps)
                let pause = i < fps * 6 && i % (fps / 2) == 0 && i > 0
                arrival = max(arrival + 0.006, source + (pause ? 0.085 : 0))
                let next = pacing.schedule(source: source, now: arrival, mode: mode, jitter: 0.006)
                guard next >= arrival, next >= due, next - arrival <= cap + 0.00001 else {
                    throw ViewerError("Invalid presentation deadline during burst")
                }
                if i > 2 * fps && i < 6 * fps { worst = max(worst, next - due) }
                due = next
            }
            let period = 1 / Double(fps)
            guard mode == .interactive || worst < period + (mode == .smooth ? 0.006 : 0.045),
                  due - arrival < (mode == .smooth ? 0.035 : 0.003) else {
                throw ViewerError("Failed to absorb repeating gaps or return to low latency")
            }
            let restarted = pacing.schedule(source: 0, now: 17, mode: mode, jitter: 0)
            guard abs(restarted - 17 - (mode == .smooth ? 0.033 : 0)) < 0.00001 else {
                throw ViewerError("Retained old delay after idle or restart")
            }
        }
    }
    // A long network pause followed by a batch with uneven RTP timestamps.
    // Do not let the second frame exhaust the reserve for the entire batch.
    for mode in [PlaybackMode.balanced, .smooth] {
        var burst = FramePacing()
        var steady = FramePacing()
        var timestamp = 0.0, arrival = 0.0
        var previous = burst.schedule(source: 0, now: 0, mode: mode, jitter: 0)
        for (index, pair) in [(17,185), (63,6), (3,8), (17,8), (69,8), (6,8)].enumerated() {
            timestamp += Double(pair.0) / 1000
            arrival += Double(pair.1) / 1000
            let due = burst.schedule(source: timestamp, now: arrival, mode: mode, jitter: 0.040)
            guard due - previous > 0.012, due >= arrival,
                  due - arrival <= (mode == .balanced ? 0.05001 : 0.11501) else {
                throw ViewerError("Multi-display catch-up collapsed a batch or exceeded the delay budget")
            }
            previous = due
            let now = Double(index) / 60
            let other = steady.schedule(source: now, now: now, mode: .balanced, jitter: 0)
            guard abs(now - other) < 0.00001 else { throw ViewerError("Sibling display lost its cadence") }
        }
    }
    let render = RenderMeter()
    render.configure(mode: .smooth, jitter: 0)
    _ = render.schedule(source: 0, now: 0)
    _ = render.schedule(source: 0.016, now: 0.003)
    guard let gaps = render.takeIntervals(), abs(gaps.1 - 16) <= 1.01,
          render.takeIntervals() == nil else { throw ViewerError("Wrong scheduled frame gaps") }
    var pressure = FramePacing()
    for frame in 0..<450 {
        let now = Double(frame) / 60
        if frame == 30 { pressure.rendererFull() }
        let delay = pressure.schedule(source: now, now: now, mode: .smooth, jitter: 0.05) - now
        if frame == 100 && delay > 0.084 || frame == 440 && delay < 0.099 {
            throw ViewerError("Renderer feedback did not reduce and restore Smooth buffering")
        }
    }
    print("Adaptive 30/60 FPS burst recovery, bounded delay, idle reset and scheduled gap checks passed")
    let sample = VideoSample(stream: "a", timestamp: 0, frames: 0, decodeSeconds: nil, displayed: 0)
    var next = VideoSample(stream: "a", timestamp: 1, frames: 60, decodeSeconds: 0.1, displayed: 0)
    var health = PresentationHealth()
    for _ in 0..<6 {
        guard health.check(next, since: sample, visible: false) == .wait else { throw ViewerError("Hidden frame stall") }
    }
    for i in 1...6 {
        let action = health.check(next, since: sample, visible: true)
        guard action == (i == 3 ? .flush : i == 6 ? .reconnect : .wait) else { throw ViewerError("Bad renderer recovery") }
    }
    next.displayed = 1
    guard health.check(next, since: sample, visible: true) == .recovered else { throw ViewerError("No recovery") }
    var quiet = StreamHealth()
    guard !quiet.check(nil, session: "x"), !quiet.check(nil, session: "x") else { throw ViewerError("Timeout broke idle desktop") }
    let line = VideoReadout()
    line.record(VideoPerformance(fps: 60), now: 10)
    line.record(VideoPerformance(fps: 30), now: 16)
    guard line.history.map(\.sampledAt) == [10,16] else { throw ViewerError("Chart lost elapsed time") }
    let audio = Receiver.AudioStats(streams: ["a": 15])
    guard audio.change(since: audio) == .quiet,
          Receiver.AudioStats().change(since: audio) == .unknown,
          Receiver.AudioStats(streams: ["b": 15]).change(since: audio) == .unknown,
          Receiver.AudioStats(streams: ["a": 1]).change(since: audio) == .unknown,
          Receiver.AudioStats(streams: ["a": 16]).change(since: audio) == .advancing else {
        throw ViewerError("Audio stream identity or counter reset ignored")
    }
    print("54 playback sequences, presentation recovery, idle status, elapsed history and audio counters passed")

    let cache = DiscoveryChecks(watchNetwork: false)
    let pending = Task {
        await cache.value("old") {
            try? await Task.sleep(for: .seconds(2))
            return .service(.confirmed)
        }
    }
    try await Task.sleep(for: .milliseconds(60))
    await cache.invalidate()
    guard case .invalidated = await pending.value else { throw ViewerError("Stale discovery returned") }
    let devices = try (0..<40).map { i in
        FoundComputer(name: "device\(i)", system: "", tail: try Endpoint("device\(i).example.ts.net"), direct: nil, nearby: false)
    }
    let count = ProbeCount()
    var sizes = [Int]()
    let peers = NetworkPeers(devices: devices)
    let found = await peers.listening(with: [], progress: { sizes.append($0.count) }) { _ in await count.check() }
    guard await count.peak <= 6, sizes.first == 1, sizes.last == 40, found == peers.merged(with: []) else {
        throw ViewerError("Discovery concurrency, order or incremental updates failed")
    }
    let windows = ViewerSessions()
    let a = Session(), b = Session()
    var heldDuringCleanup = false
    let closing = Task { @MainActor in
        heldDuringCleanup = windows.busy(address, except: b)
    }
    let released = windows.hold([address], owner: a, until: closing)
    guard windows.busy(address, except: b), !windows.busy(address, except: a) else { throw ViewerError("Closing alias lost") }
    guard windows.stop().contains(closing) else { throw ViewerError("Quit skipped pending display cleanup") }
    await released.value
    guard heldDuringCleanup else { throw ViewerError("Closing alias released before cleanup") }
    guard !windows.busy(address, except: b), !windows.inUse else { throw ViewerError("Closing alias retained") }
    print("Discovery generation, incremental results, six-probe limit and closing reservations passed")

    let bounds = CGRect(x: 0, y: 0, width: 1600, height: 1000)
    let original = WindowScreen(id: 1, bounds: bounds, usable: bounds, virtual: false)
    let dock = WindowScreen(id: 1, bounds: bounds, usable: bounds.insetBy(dx: 0, dy: 40), virtual: false)
    guard dock.restoredFrame(bounds, from: original, resizable: true) == dock.usable else { throw ViewerError("Covered by Dock") }
    var barrier = DisplayBarrier(count: 4, display: nil)
    let now = ContinuousClock.now
    guard !barrier.ready(count: 4, size: bounds.size, now: now),
          !barrier.ready(count: 5, size: bounds.size, now: now),
          barrier.ready(count: 5, size: bounds.size, now: now + .milliseconds(150)) else {
        throw ViewerError("Input resumed before the next frame")
    }
    let current = Computer(id: 5, name: "New", address: address)
    let editor = Editor(profile: current, draftName: "Old", draftAddress: "old.example.ts.net") { _,_,_ in }
    guard editor.name == current.name, editor.address == current.address, NSHostingView(rootView: editor).fittingSize.width == 410 else {
        throw ViewerError("Editor used stale window values")
    }
    let header = NSHostingView(rootView: SettingsHeader(selection: .constant(.general)))
    let height = header.fittingSize.height
    for page in SettingsPage.allCases {
        header.rootView = SettingsHeader(selection: .constant(page))
        guard height > 0, header.fittingSize.height == height else { throw ViewerError("Settings tab header size changed") }
    }
    print("Dock movement, input barrier, SwiftUI editor and \(SettingsPage.allCases.count) Settings tabs passed")
}

private func checkReleaseFeed() throws {
    for status in [301, 302, 307, 308] {
        do {
            _ = try GitHubRelease.checkedFeed(Data(), status: status, current: "1.9.0")
            throw ViewerError("Unexpected redirect accepted")
        } catch let error as ViewerError where error.message.contains("tailrove.com") { }
    }
    let huge = CGSize(width: CGFloat(Int.max), height: 1080)
    guard MonitorOptions().captureEdge(pixels: huge, viewport: .zero, actual: true) == nil else {
        throw ViewerError("Invalid capture size accepted")
    }
    let base = URL(fileURLWithPath: "/Applications", isDirectory: true)
    let user = URL(fileURLWithPath: "/Users/test/Applications", isDirectory: true)
    for folder in [base, user] {
        for app in ["TailRove.app", "TailRemote Client.app"] {
            let running = folder.appendingPathComponent(app, isDirectory: true)
            guard ViewerUpdate.installation(running: running, directories: [base,user]) == running else {
                throw ViewerError("Lost installed app during migration")
            }
        }
    }
    guard ViewerUpdate.recovery(base.appendingPathComponent("TailRove.app"), build: 7) !=
          ViewerUpdate.recovery(base.appendingPathComponent("TailRemote Client.app"), build: 7) else {
        throw ViewerError("Two installations share a recovery folder")
    }
    for invalid in ["", "14..0", "14.-1", "a.14", "14.0.0.1", "0.1", "14.0.", "14.1-beta"] {
        guard ViewerUpdate.minimumSystem(invalid) == nil else { throw ViewerError("Invalid macOS requirement accepted") }
    }
    guard ViewerUpdate.minimumSystem("14")?.minorVersion == 0,
          ViewerUpdate.minimumSystem("14.1")?.minorVersion == 1,
          ViewerUpdate.minimumSystem("14.1.2")?.patchVersion == 2 else {
        throw ViewerError("Valid macOS requirement rejected")
    }
    print("Minimum macOS version validation passed")
    let other = URL(fileURLWithPath: "/tmp/TailRove.app", isDirectory: true)
    guard ViewerUpdate.installation(running: other, directories: [base,user]) != other,
          GitHubRelease.repository == "TailRove/TailRove",
          GitHubRelease.latest.absoluteString == "https://api.github.com/repos/TailRove/TailRove/releases/latest",
          GitHubRelease.candidates.absoluteString == "https://api.github.com/repos/TailRove/TailRove/releases?per_page=30",
          GitHubRelease.location("1.8.0").hasSuffix("/v1.8.0/TailRove-1.8.0-arm64.dmg") else {
        throw ViewerError("Unexpected install path or release channel")
    }
    func response(_ tag: String = "v1.10.0", draft: Bool = false, prerelease: Bool = false,
                  url: String = GitHubRelease.location("1.10.0"), size: Int = 3) throws -> GitHubRelease? {
        let json: [String: Any] = [
            "tag_name": tag, "draft": draft, "prerelease": prerelease, "body": "Sample notes",
            "assets": [["state": "uploaded", "browser_download_url": url, "size": size,
                        "digest": "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"]]
        ]
        return try GitHubRelease.parse(JSONSerialization.data(withJSONObject: json), current: "1.9.0")
    }
    guard let release = try response(), release.version == "1.10.0", release.notes == "Sample notes",
          try response("v1.9.0") == nil, try response("v1.8.9") == nil, try response(draft: true) == nil,
          try response(prerelease: true) == nil, (try? response(url: "https://example.org/viewer.dmg")) == nil,
          (try? response(size: 70_000_000)) == nil, (try? response(size: 0)) == nil,
          (try? release.validate(Data("abd".utf8))) == nil else { throw ViewerError("Release feed checks failed") }
    try release.validate(Data("abc".utf8))
    let clean = "https://github.com/TailRove/TailRove/releases/download/v1.10.2/TailRove-1.10.2.dmg"
    guard let short = try response("v1.10.2", url: clean), short.image.absoluteString == clean,
          (try? response("v1.10.1", url: clean.replacingOccurrences(of: "1.10.2", with: "1.10.1"))) == nil,
          (try? response("v1.10.2", url: "https://downloads.tailrove.com/TailRove-1.10.2.dmg")) == nil,
          (try? response("v1.10.2", url: clean + "?other")) == nil,
          (try? response("v1.10.2", url: clean, size: 0)) == nil else {
        throw ViewerError("Short GitHub installer name checks failed")
    }
    try short.validate(Data("abc".utf8))
    let previousOwner = GitHubRelease.location("1.10.4").replacingOccurrences(of: "TailRove/TailRove", with: "mriverodorta/TailRove")
    guard (try? response("v1.10.4", url: previousOwner)) == nil,
          try response("v1.10.4", url: GitHubRelease.location("1.10.4"))?.version == "1.10.4",
          (try? GitHubRelease.checkedFeed(Data(), status: 301, current: "1.10.3")) == nil else {
        throw ViewerError("Organization feed isolation failed")
    }
    for tag in ["1.9.2", "1.10.0", "2.0.0"] {
        let name = GitHubRelease.location(tag)
        let old = name.replacingOccurrences(of: "-notarized.dmg", with: ".dmg")
        guard name != old, try response("v" + tag, url: name)?.version == tag,
              (try? response("v" + tag, url: old)) == nil else {
            throw ViewerError("An Apple-signed viewer selected the transition package")
        }
    }
    for value in ["1", "1..0", "1.0.0-beta", "1.0.0/../", "-1.0.0", "1.2.03", "v1.0.0", "1.0.0.2"] {
        guard ReleaseVersion(value) == nil else { throw ViewerError("Invalid release version accepted") }
    }
    func candidate(_ name: String, draft: Bool = false, preview: Bool = true) -> [String: Any] {
        ["tag_name": "v" + name, "draft": draft, "prerelease": preview,
         "assets": [["state": "uploaded", "browser_download_url": GitHubRelease.location(name),
                     "size": 3, "digest": "sha256:" + release.digest]]]
    }
    let offers = [candidate("1.0.0-rc.10"), candidate("1.0.0-rc.2"), candidate("1.0.1-rc.11"),
                  candidate("1.0.0-rc.12", draft: true), candidate("1.0.0-rc.20", preview: false),
                  candidate("1.0.0"), candidate("1.0.0-beta")]
    let feed = try JSONSerialization.data(withJSONObject: offers)
    let final = try JSONSerialization.data(withJSONObject: offers + [candidate("1.0.0", preview: false)])
    guard try GitHubRelease.parse(feed, current: "1.0.0-rc.1")?.version == "1.0.0-rc.10",
          try GitHubRelease.parse(feed, current: "1.0.0-rc.10") == nil,
          try GitHubRelease.parse(final, current: "1.0.0-rc.10")?.version == "1.0.0",
          ReleaseVersion("1.0.0-rc.0") == nil, ReleaseVersion("1.0.0-rc.01") == nil,
          ReleaseVersion("1.0.0-rc.1-rc.2") == nil else { throw ViewerError("Candidate update selection failed") }
    func remaining(_ now: TimeInterval, checked: String? = "1.0.0-rc.2") -> TimeInterval {
        ReleaseSchedule.remaining(current: "1.0.0-rc.2", checked: checked, last: 100, now: now)
    }
    guard remaining(100, checked: nil) == 0, remaining(101, checked: "1.0.0-rc.1") == 0,
          remaining(99) == 0, remaining(100) == 3600, remaining(1900) == 1800,
          remaining(3699) == 1, remaining(3700) == 0, remaining(86500) == 0 else {
        throw ViewerError("Hourly release schedule failed")
    }
    print("Candidate ordering, separate channels, transition to stable and release check schedule passed")
    print("Stable release ordering, draft exclusion, asset origin, size and checksum checks passed")
}

private func checkSpaceSwipes() throws {
    var swipe = SpaceSwipe()
    func send(_ phase: SpaceSwipe.Phase, _ distance: Double, axis: SpaceSwipe.Axis = .horizontal,
              velocity: Double = 0, eligible: Bool = true, now: Double = 1, reverse: Bool = false) -> SpaceSwipe.Result {
        swipe.route(.init(axis: axis, phase: phase, distance: distance, velocity: velocity),
                    now: now, eligible: eligible, reverse: reverse)
    }
    guard send(.changed, 0.3) == .pass, send(.ended, 0.5) == .pass,
          send(.began, 0, eligible: false) == .pass, send(.ended, 1) == .pass,
          send(.began, 0) == .consume, send(.changed, -0.4) == .consume,
          send(.ended, 0) == .send(.next), send(.ended, 0.5) == .pass,
          send(.began, 0) == .consume, send(.ended, 0.3) == .send(.previous),
          send(.began, 0) == .consume, send(.ended, 0.3, reverse: true) == .send(.next),
          send(.began, 0) == .consume, send(.ended, 0, velocity: -2) == .send(.next),
          send(.began, 0) == .consume, send(.ended, 0.01) == .consume,
          send(.began, 0) == .consume, send(.cancelled, -2) == .consume, send(.ended, -2) == .pass,
          send(.began, 0) == .consume, send(.ended, -1, now: 3) == .pass,
          send(.began, 0) == .consume, send(.changed, 0.9, eligible: false) == .consume,
          send(.ended, 0.8) == .consume, send(.began, 0) == .consume,
          send(.ended, .nan) == .consume, send(.began, 0, axis: .vertical) == .consume,
          send(.ended, 0.4, axis: .vertical) == .send(.overview),
          send(.began, 0, axis: .vertical) == .consume,
          send(.ended, -0.4, axis: .vertical) == .send(.windows),
          SpaceAction.shortcut(123, modifiers: 2) == .previous,
          SpaceAction.shortcut(124, modifiers: 18) == .next,
          SpaceAction.shortcut(125, modifiers: 2) == .windows,
          SpaceAction.shortcut(126, modifiers: 2) == .overview,
          SpaceAction.shortcut(124, modifiers: 10) == nil,
          SpaceAction.shortcut(124, modifiers: 0) == nil,
          SpaceAction.shortcut(12, modifiers: 2) == nil else {
        throw ViewerError("Space swipe direction, cancellation, shortcut or routing failure")
    }
    for action in SpaceAction.allCases where NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil) == nil {
        throw ViewerError("Missing Space action icon: " + action.symbol)
    }
    print("Space swipes, Mission Control, App Exposé, mouse shortcuts, cancellation and expiry passed")
}

@MainActor private func checkNativeFeatures() async throws {
    let future = Data(#"""
    {"platform":"macos","update":[],"wakeablePeers":false,"displays":[
      {"id":"main","primary":true,"hdr":{"format":"future"},"refreshRate":"auto","modes":{}},
      {"id":"other","isVirtual":false,"hdr":true,"refreshRate":120,"modes":[[1440,900,2],[1440,900,2],[10,12,1],[1280,800,3]]}
    ]}
    """#.utf8)
    let host = try JSONDecoder().decode(Host.self, from: future)
    guard try host.selectedDisplay() == "main", host.displays[0].hdr == nil, host.displays[0].refreshRate == nil,
          host.displays[0].physicalModes.isEmpty, host.displays[1].physicalModes.count == 1,
          host.wakeablePeers?.peers.isEmpty == true else { throw ViewerError("Optional host capability decoding") }
    let known = try JSONDecoder().decode(Host.self, from: Data(#"{"displays":[],"wakeablePeers":[{"name":"Office","id":"id","mac":"fixture","broadcast":"fixture"}]}"#.utf8))
    guard known.wakeablePeers?.peers.first?.name == "Office" else { throw ViewerError("Missing wake target") }
    let decoder = JSONDecoder()
    for (path, label) in [("direct","Direct"), ("peer-relay","Peer relay"), ("relay:abc","DERP relay"), ("","")] {
        let stats = try decoder.decode(EncoderStats.self, from: JSONEncoder().encode(["networkPath": path]))
        guard stats.route ?? "" == label else { throw ViewerError("Incorrect network path") }
    }
    var options = ViewerOptions()
    let suite = "test.native." + UUID().uuidString
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    guard !options.fileTransfers, !options.richPaste,
          options.target(local: 120, remote: nil, multiple: false) == .legacy,
          options.target(local: 120, remote: 120, multiple: true) == .legacy,
          options.virtualRate(local: 120) == 120, options.virtualRate(local: 60) == 60 else {
        throw ViewerError("Default profiles and transfer privacy")
    }
    for fps in StreamTarget.rates {
        guard options.target(local: fps, remote: 120, multiple: false).fps == fps else { throw ViewerError("Unsupported automatic FPS") }
        var pacing = FramePacing()
        pacing.rate(fps)
        var last = -1.0
        for i in 0..<240 {
            let source = Double(i) / Double(fps)
            let now = max(source, (i >= 50 && i < 80) ? 50 / Double(fps) + 0.09 : source)
            if i == 40 { pacing.rendererFull() }
            let due = pacing.schedule(source: source, now: now, mode: .smooth, jitter: 0.08)
            guard due >= now, due > last, due <= now + FramePacing.maxDelay + 0.00001 else {
                throw ViewerError("Frame scheduling outside bounds at \(fps) FPS")
            }
            last = due
        }
    }
    for (profile, fps, cap) in [(VideoProfile.saver,30,5), (.balanced,60,15), (.high,60,25), (.ultra,120,50), (.custom,90,37)] {
        options.videoProfile = profile
        options.customFPS = 90
        options.bitrateCap = 37
        options.richPaste = true
        options.fileTransfers = true
        options.extraButtons = false
        options.virtualHz = 120
        options.backgroundVideo = false
        options.save("office", store: store)
        let read = ViewerOptions.read("office", store: store)
        guard read == options, !ViewerOptions.read(store: store).fileTransfers,
              read.target(local: 60, remote: 60, multiple: false) == StreamTarget(fps: fps, maxBitrateMbps: cap)
        else { throw ViewerError("Profile or privacy override lost") }
    }
    let base = StreamTarget(fps: 120, maxBitrateMbps: 40)
    let clear = VideoPerformance(decodeMS: 3, fps: 60, jitterMS: 1, loss: 0, displayedFPS: 60)
    for sample in [VideoPerformance(fps: 60, loss: 8), VideoPerformance(fps: 60, jitterMS: 60),
                   VideoPerformance(decodeMS: 15, fps: 60), VideoPerformance(fps: 60, displayedFPS: 30),
                   VideoPerformance(fps: 60, rttMS: 200)] {
        var governor = StreamGovernor()
        func advance(_ value: VideoPerformance, visible: Bool = true) -> StreamTarget {
            governor.next(base: base, sample: value, visible: visible, background: true, automatic: true)
        }
        _ = advance(VideoPerformance(fps: 60, rttMS: 5))
        for _ in 0..<4 where advance(sample) != base { throw ViewerError("Transient pressure changed stream") }
        guard advance(sample) != base else { throw ViewerError("Sustained pressure ignored") }
        for _ in 0..<30 { _ = advance(clear) }
        guard advance(clear) == base, advance(clear, visible: false) == base,
              advance(clear, visible: false) == StreamTarget(fps: 30, maxBitrateMbps: 3),
              advance(clear) == base else { throw ViewerError("Rate recovery or background restoration") }
    }
    var quality = StreamQuality()
    for n in 1...30 {
        guard !quality.change([VideoPerformance(sampledAt: Double(n), fps: 60, displayedFPS: 0)], reduced: false),
              !quality.change([VideoPerformance(sampledAt: Double(n), fps: 60, displayedFPS: 10)], reduced: false)
        else { throw ViewerError("Hidden, blocked or stale measurements reduced quality") }
    }
    let channel = ClipboardChannel(nil)
    var ends = 0
    channel.onEnd = { _ in ends += 1 }
    for message in ["session-replaced", "direction-switched", "session-locked", "unrelated"] {
        channel.receive(Data(message.utf8), binary: false)
    }
    channel.receive(Data([0x11, 4]) + Data("text".utf8), binary: true)
    channel.receive(Data([0x11, 9, 0]), binary: true)
    let accent = "e\u{301}"
    guard Wire.text(accent) == Data([7,3,0,101,204,129]),
          Wire.text("") == nil, Wire.text(String(repeating: "x", count: 65536)) == nil,
          ends == 3, channel.cursor == "text",
          DesktopView.mouseButton(3, extended: true) == 3, DesktopView.mouseButton(4, extended: true) == 4,
          DesktopView.mouseButton(3, extended: false) == nil, DesktopView.mouseButton(5, extended: true) == nil,
          Wire.magnify(Point(x: 256, y: 10), phase: 1, amount: 0.5) == Data([8,1,1,0,1,10,0,0,0,0,63])
    else { throw ViewerError("Remote control frame interpretation") }
    #if PUBLIC_RELEASE
    guard UpdateCenter.publicChannel else { throw ViewerError("Public update checks unavailable") }
    #else
    guard !UpdateCenter.publicChannel else { throw ViewerError("Development viewer is checking public releases") }
    #endif
    print("Host capability isolation, modes, Wake peers, routes, video profiles, pacing, independent adaptation, takeover, input and update channels passed")
    try await checkFileTransfers()
}

@MainActor private func checkFileTransfers() async throws {
    let token = UUID().uuidString
    let packet = Data([19,1,0,9,0,0,0,0,0,0,0,36,0]) + Data(token.utf8) + Data([5,0]) + Data("a.txt".utf8)
    guard RemoteFile.decode(packet) == [RemoteFile(name: "a.txt", token: token, size: 9)],
          RemoteFile.decode(packet.dropLast()) == nil, RemoteFile.decode(packet + Data([0])) == nil,
          RemoteFile.decode(packet.dropLast(5) + Data("../ab".utf8)) == nil,
          !RemoteFile.safe("foo:bar"), !RemoteFile.safe(".hidden"), !RemoteFile.safe("a\nb")
    else { throw ViewerError("Download metadata validation") }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("TailRove-test-" + UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let nested = root.appendingPathComponent("A folder")
    try fm.createDirectory(at: nested, withIntermediateDirectories: true)
    let file = nested.appendingPathComponent("a %.txt")
    try packet.write(to: file)
    try packet.write(to: nested.appendingPathComponent(".hidden"))
    let batch = try SendItem.collect([root])
    guard batch.count == 3, batch.last?.size == Int64(packet.count),
          Set(batch.map(\.identifier)).count == 1, batch.last?.relative.hasSuffix("A folder/a %.txt") == true else {
        throw ViewerError("Folder transfer planning")
    }
    try fm.createSymbolicLink(at: nested.appendingPathComponent("link"), withDestinationURL: file)
    guard (try? SendItem.collect([root])) == nil else { throw ViewerError("Followed a symbolic link") }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    var formatted = false
    let sync = ClipboardSync(board: board, read: { "" }, write: { _ in throw ViewerError("Unexpected upload") })
    sync.writeFormatted = { text, html in formatted = text == "café" && html == "<b>café</b>" }
    board.setString("café", forType: .string)
    board.setString("<b>café</b>", forType: .html)
    try await sync.upload(change: board.changeCount)
    guard formatted else { throw ViewerError("Missing formatted paste") }
    board.setString("protected", forType: .init("org.nspasteboard.ConcealedType"))
    guard (try? await sync.upload(change: board.changeCount)) == nil else { throw ViewerError("Protected formatting exposed") }
    var uploaded = ""
    let paste = ClipboardSync(board: board, read: { "" }, write: { uploaded = $0 })
    paste.writeFormatted = { _,_ in throw ViewerError("HTML came from another clipboard item") }
    let link = NSPasteboardItem(), other = NSPasteboardItem()
    link.setString("", forType: .string)
    link.setString("https://example.org/", forType: .URL)
    other.setString("<div>other</div>", forType: .html)
    board.clearContents()
    guard board.writeObjects([link, other]) else { throw ViewerError("Link fixture unavailable") }
    try await paste.upload(change: board.changeCount)
    guard uploaded == "https://example.org/" else { throw ViewerError("Lost URL fallback") }
    let clear = NSPasteboardItem(), privateItem = NSPasteboardItem()
    clear.setString("text", forType: .string)
    privateItem.setString("secret", forType: .init("org.nspasteboard.TransientType"))
    board.clearContents()
    guard board.writeObjects([clear, privateItem]), (try? await paste.upload(change: board.changeCount)) == nil
    else { throw ViewerError("Mixed private clipboard uploaded") }
    print("Transfer tokens, truncated frames, unsafe names, nested folders, links and formatted clipboard privacy passed")
}

@MainActor private func checkAdaptiveViewer() throws {
    let decoder = JSONDecoder()
    let fixture = #"{"platform":"macos","sessions":[{"id":"viewer","width":2608,"height":1686,"fps":"unknown"}],"connections":1,"direct":{"enabled":true},"lan":[{}],"codecs":[false],"update":{"current":"2.5.0","state":"available","available":"2.6.0","progress":0.4},"displays":[{"id":"main","isVirtual":false,"pixelWidth":3456,"pixelHeight":2234}]}"#
    let host = try decoder.decode(Host.self, from: Data(fixture.utf8))
    guard host.displays.count == 1, host.direct == nil, host.codecs == nil, host.lan == nil,
          host.sessions?.first?.fps == nil, !host.invalidOwnership, host.update?.progress == 0.4,
          host.update?.available == "2.6.0" else { throw ViewerError("Independent metadata decoding") }
    for malformed in [#"{"sessions":[{}],"displays":[]}"#, #"{"connections":1,"displays":[]}"#,
                      #"{"sessions":[{"id":"x"},{"id":"x"}],"displays":[]}"#] {
        let value = try decoder.decode(Host.self, from: Data(malformed.utf8))
        guard value.invalidOwnership, value.sessions == nil else { throw ViewerError("Unsafe ownership assumption") }
    }
    guard (try? decoder.decode(Host.self, from: Data(#"{"screenRecording":1,"displays":[]}"#.utf8))) == nil,
          Signaling.Refusal.parse(Data(#"{"code":"reverse-control"}"#.utf8)) == .reverse,
          Signaling.Refusal.parse(Data(#"{"code":"session-locked"}"#.utf8)) == .locked else {
        throw ViewerError("Permission or refusal lost")
    }
    let online = try decoder.decode(TailPeer.self, from: Data(
        #"{"name":"Fixture","url":"test","available":true,"latencyMs":12,"canWake":true,"viewing":true}"#.utf8))
    guard online.summary.contains("Viewing from this Mac"), online.summary.contains("Discovery 12 ms"),
          online.wakeID == nil else { throw ViewerError("Incorrect peer direction or wake eligibility") }
    #if !PUBLIC_RELEASE
    guard SessionReport.clientBuild.hasPrefix("Development build ") else { throw ViewerError("Missing build label") }
    #endif
    let headless = #"{"platform":"macos","sameDevice":false,"screenRecording":true,"accessibility":true,"sessions":[],"displays":[]}"#
    guard try decoder.decode(Host.self, from: Data(headless.utf8)).canOfferDesktop else {
        throw ViewerError("Headless host blocked")
    }
    for field in [#""sessionLocked":true"#, #""connections":1"#, #""virtualDisplays":false"#] {
        let denied = String(headless.dropLast()) + "," + field + "}"
        guard try !decoder.decode(Host.self, from: Data(denied.utf8)).canOfferDesktop else {
            throw ViewerError("Unverified desktop creation")
        }
    }
    let size = CGSize(width: 2608, height: 1686)
    var barrier = DisplayBarrier(count: 5, display: host.displays.first)
    let now = ContinuousClock.now
    barrier.verify(host, session: "other")
    _ = barrier.ready(count: 6, size: size, now: now)
    guard !barrier.ready(count: 7, size: size, now: now + .seconds(1)) else { throw ViewerError("Foreign raster accepted") }
    barrier.verify(host, session: "viewer")
    guard !barrier.ready(count: 5, size: size, now: now),
          !barrier.ready(count: 7, size: size, now: now + .seconds(1)),
          barrier.ready(count: 8, size: size, now: now + .seconds(2)) else { throw ViewerError("Scaled picture blocked") }
    var governor = StreamGovernor()
    let base = StreamTarget(fps: 120, maxBitrateMbps: 40)
    func run(_ count: Int, _ sample: VideoPerformance) -> StreamTarget {
        var target = base
        for _ in 0..<count {
            target = governor.next(base: base, sample: sample, visible: true, background: true, automatic: true)
        }
        return target
    }
    guard run(30, .init(fps: 8, jitterMS: 70, loss: 20)) == base,
          run(30, .init(traffic: true, fps: 8, jitterMS: 70, loss: 20)).maxBitrateMbps == 12,
          run(30, .init(fps: 60)).maxBitrateMbps == 12,
          run(1, .init(pathChanged: true, fps: 60, rttMS: 5)) == base,
          run(1, .init(pathChanged: true, fps: 60, rttMS: 125)) == base,
          run(25, .init(fps: 60, rttMS: 125, jitterMS: 2, loss: 0)) == base,
          run(15, .init(decodeMS: 11, fps: 60, jitterMS: 1, loss: 0, displayedFPS: 60)) ==
              StreamTarget(fps: 60, maxBitrateMbps: 40) else { throw ViewerError("Rate pressure regression") }
    var limited = StreamGovernor()
    for _ in 0..<25 {
        let current = limited.next(base: base, sample: .init(decodeMS: 11, fps: 60, jitterMS: 2, loss: 0, displayedFPS: 60),
                                   visible: true, background: true, automatic: true, appliedFPS: 60)
        guard current == base else { throw ViewerError("Compared decoder against an unapplied target") }
    }
    var monitor = MonitorOptions()
    monitor.profile = .economy
    let suite = "viewer.profile.tests." + UUID().uuidString
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    MonitorOptions.save(monitor, for: "host", display: "second", store: store)
    MonitorOptions.save(MonitorOptions(), for: "host", display: "first", store: store)
    MonitorOptions.save(nil, for: "host", display: "first", store: store)
    guard MonitorOptions.load("host", store: store) == ["second": monitor],
          MonitorOptions.load("other", store: store).isEmpty,
          monitor.captureEdge(pixels: CGSize(width: 2160, height: 3840), viewport: .zero, actual: false) == 1920 else {
        throw ViewerError("Display overrides leaked")
    }
    var offset = CGPoint(x: 9000,y: -9000)
    let rect = Geometry.actual(CGSize(width: 4000,height: 2000), in: CGRect(x: 0,y: 0,width: 1000,height: 500), scale: 2, offset: &offset)
    guard rect == CGRect(x: 0, y: -500, width: 2000, height: 1000),
          Geometry.point(.zero,rect) == Point(x: 0,y: 32768) else { throw ViewerError("Panned input mapping") }
    var wheel = WheelSample(point: Point(x: 20,y: 10), dx: 0, dy: 1, modifiers: 0, pixel: true, phase: 1, momentum: 0)
    let tick = wheel
    for _ in 0..<99 { if !wheel.merge(tick) { throw ViewerError("Wheel burst") } }
    var reversed = tick
    reversed.dy = -1
    guard wheel.dy == 100, !wheel.merge(reversed),
          !wheel.merge(.init(point: tick.point, dx: 0, dy: 1, modifiers: 1, pixel: true, phase: 1, momentum: 0)),
          !wheel.merge(.init(point: tick.point, dx: 0, dy: 1, modifiers: 0, pixel: true, phase: 1, momentum: 1)) else {
        throw ViewerError("Wheel boundary")
    }
    let unit = HEVCAccessUnit(Data([0,0,1,2,1,4,0,0,3,1,0,0,0,1,2,1,9,0,0]))
    guard unit?.picture == Data([0,0,0,7,2,1,4,0,0,3,1,0,0,0,3,2,1,9]),
          HEVCAccessUnit(Data([0,0,1,2,1,0,0,1])) == nil else { throw ViewerError("NAL scan") }
    let readout = VideoReadout()
    readout.retriedTransport = true
    readout.requestedHDR = true
    readout.stylus = true
    readout.stableIdentity = true
    readout.syncedAudio = true
    precondition(readout.report(lan: true, audio: Playback()).contains("Setup LAN HTTP"))
    readout.pinnedLAN = true
    let report = readout.report(lan: true, audio: Playback())
    precondition(report.contains("Setup LAN TLS"))
    guard report.contains("WebRTC startup retried"), report.contains("Requested color HDR10"),
          report.contains("Tablet pen"), report.contains("WebRTC audio clock") else { throw ViewerError("Session capabilities") }
    readout.reset()
    guard !readout.retriedTransport, !readout.requestedHDR, !readout.stylus, !readout.stableIdentity,
          !readout.syncedAudio else { throw ViewerError("Stale session capabilities") }
    readout.serverVersion = "private-fixture"
    readout.rateNote = "private-fixture"
    readout.value = .init(codec: "private-fixture",mediaRoute: "private-fixture")
    readout.actualPixels = true
    guard !readout.report(lan: false, audio: Playback()).contains("private-fixture"),
          readout.displayShortcut(29, flags: [.control,.command,.option], repeated: false), !readout.actualPixels else {
        throw ViewerError("Report privacy or reset shortcut")
    }
    readout.benchmarkStart = 1
    for n in 1...34 {
        readout.record(.init(fps: 60, mediaRoute: "LAN", displayedFPS: 55), now: Double(n))
    }
    guard readout.benchmarkStart == nil, readout.benchmarkResult?.contains("60.00 / 55.00") == true else {
        throw ViewerError("Background benchmark failed")
    }
    var changes = 0
    let channel = ClipboardChannel(nil)
    channel.onUpdate = { changes += 1 }
    for packet in [Data([0x16]), Data([0x16,1,0,0,0,0,0,0,0]), Data([0x16,1,0,0,0,0,0,0,0])] {
        channel.receive(packet, binary: true)
    }
    guard changes == 1 else { throw ViewerError("Update event coalescing") }
    var touchEvents = [UInt8]()
    channel.onTouchCapability = { touchEvents.append($0 ? $1 : 0) }
    channel.receive(Data([25,1,7]), binary: true)
    channel.receive(Data([25,1,0]), binary: true)
    channel.invalidate()
    channel.receive(Data([25,1,8]), binary: true)
    var extended = tick
    extended.extendedFlags = true
    let momentum = WheelSample(point: tick.point, dx: 0, dy: 1, modifiers: 0, pixel: true,
                               phase: 0, momentum: 1, extendedFlags: true)
    guard touchEvents == [7,0], tick.packet[2] == 3, extended.packet[2] == 7,
          !extended.merge(tick), momentum.packet[2] == 15 else { throw ViewerError("Extended wheel and touch") }
    var caps = CapsTap()
    var keyboard262 = CapturedKeyboard()
    let physical = NSEvent.ModifierFlags(rawValue: 0x80)
    guard CapsTap.physicalPress(.init(rawValue: 0x01000000)), !CapsTap.physicalPress(.capsLock),
          keyboard262.route(.flagsChanged, code: 57, flags: physical) == .pass,
          keyboard262.route(.flagsChanged, code: 57, flags: physical, capsTap: true)
            == .send([.init(code: 57, down: true, mods: 0)]),
          keyboard262.route(.flagsChanged, code: 57, flags: physical, capsTap: true) == .send([]),
          keyboard262.route(.flagsChanged, code: 57, flags: [], capsTap: true)
            == .send([.init(code: 57, down: false, mods: 0)]) else { throw ViewerError("Stateless Caps Lock") }
    func press(_ down: Bool, _ time: Double?, mods: UInt8 = 0, code: UInt16 = 57,
               repeatKey: Bool = false, supported: Bool = true) -> Bool {
        caps.releaseIsTap(code: code, down: down, mods: mods, repeated: repeatKey,
                          timestamp: time, supported: supported)
    }
    guard !press(true, 1), press(false, 1.49), !press(true, 2), !press(false, 2.5),
          !press(true, 3), !press(true, 3.1, code: 0), !press(false, 3.2),
          !press(true, 4), !press(true, 4.1, repeatKey: true), !press(false, 4.2),
          !press(true, nil, mods: 16), !press(false, nil), !press(true, 5), !press(false, 5.1, mods: 1),
          !press(true, 6, supported: false), !press(false, 6.1) else { throw ViewerError("Physical Caps Lock tap") }
    print("Scaled switches, metadata, ownership, low FPS, path changes, decoder budgets, display settings, pixel mapping, wheel, HEVC and report privacy passed")
}

@MainActor private func checkAuditFixes() async throws {
    let now = ContinuousClock.now
    let data = Data(#"{"displays":[{"id":"one","pixelWidth":3456,"pixelHeight":2234}],"sessions":[{"id":"a","width":1728,"height":1116}]}"#.utf8)
    let host = try JSONDecoder().decode(Host.self, from: data)
    let size = CGSize(width: 1728, height: 1116)
    var barrier = DisplayBarrier(count: 0, display: host.displays.first)
    for step in 1...12 {
        let time = now + .seconds(step)
        _ = barrier.needsVerification(count: step, size: size, now: time)
        guard !barrier.ready(count: step, size: size, now: time) else { throw ViewerError("Premature display input") }
    }
    guard barrier.needsVerification(count: 15, size: size, now: now + .seconds(15)) else {
        throw ViewerError("Stopped checking a delayed switch")
    }
    barrier.verify(host, session: "other")
    guard !barrier.ready(count: 15, size: size, now: now + .seconds(15)) else { throw ViewerError("Wrong session") }
    barrier.verify(host, session: "a")
    guard !barrier.ready(count: 16, size: size, now: now + .seconds(16)),
          barrier.ready(count: 17, size: size, now: now + .seconds(17)) else { throw ViewerError("Late verification failed") }

    var governor = StreamGovernor()
    func sample(_ value: VideoPerformance) -> StreamTarget {
        governor.next(base: .legacy, sample: value, visible: true, background: true, automatic: true)
    }
    var result = StreamTarget.legacy
    for _ in 1...15 { result = sample(.init(fps: 55, rttMS: 15, jitterMS: 40, loss: 6)) }
    guard result.fps == 30, result.maxBitrateMbps == 7 else { throw ViewerError("Congestion guard lost") }
    for i in 1...100 {
        result = sample(.init(fps: 30, rttMS: i % 7 == 0 ? 160 : 20, jitterMS: 5, loss: 0, displayedFPS: 30))
    }
    guard result == .legacy else { throw ViewerError("Intermittent high RTT blocked recovery") }
    var retry = SizeRetry()
    retry.record(.delayed, at: now)
    guard retry.uncertain, !retry.ready(at: now), retry.ready(at: now + .seconds(2)) else { throw ViewerError("Sizing backoff") }
    retry.record(.applied, at: now)
    guard !retry.uncertain, retry.ready(at: now) else { throw ViewerError("Sizing did not recover") }
    retry.record(.unsupported, at: now)
    guard !retry.ready(at: now + .seconds(3600)) else { throw ViewerError("Unsupported resize repeated") }
    let owner = Session()
    owner.readout.captureEdge = 1280
    for layout in [DisplayLayout.combined, .windows] {
        let group = DisplayGroup(owner: owner, anchor: "one", layout: layout)
        guard group.limit(for: "other") == nil else { throw ViewerError("Inherited small window cap") }
    }
    guard ViewerShortcut(29, [.control,.option,.command]).problem != nil,
          ViewerShortcut.standard.problem == nil else { throw ViewerError("Reset to Fit shortcut collision") }
    print("Late scaled switch, isolated RTT spikes, sizing retries, independent monitor limits and shortcut reservations passed")

    let suite = "viewer.repair." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let key = MonitorOptions.key("fixture")
    let option = MonitorOptions()
    MonitorOptions.save(option, for: "fixture", display: "a", store: prefs)
    var rows = try JSONSerialization.jsonObject(with: prefs.data(forKey: key)!) as! [String: [String: Any]]
    rows["a"]?["futureKey"] = 7
    rows["b"] = ["profile": "future"]
    prefs.set(try JSONSerialization.data(withJSONObject: rows), forKey: key)
    guard MonitorOptions.load("fixture", store: prefs) == ["a": option] else { throw ViewerError("Lost valid monitor") }
    MonitorOptions.save(option, for: "fixture", display: "a", store: prefs)
    let saved = try JSONSerialization.jsonObject(with: prefs.data(forKey: key)!) as! [String: [String: Any]]
    guard saved["a"]?["futureKey"] as? Int == 7, saved["b"]?["profile"] as? String == "future" else {
        throw ViewerError("Lost future monitor fields")
    }
    let broken = Data("invalid".utf8)
    prefs.set(broken, forKey: key)
    MonitorOptions.save(option, for: "fixture", display: "c", store: prefs)
    guard prefs.data(forKey: key + ".recovery") == broken else { throw ViewerError("Missing recovery copy") }

    var intervals = FrameIntervals()
    for i in 0...240 { intervals.record(Double(i) / 120) }
    intervals.record(2.35)
    guard let maximum = intervals.take()?.1, abs(maximum - 350) < 0.01 else { throw ViewerError("Lost late frame gap") }
    intervals.record(2.36)
    guard (intervals.take()?.1 ?? 0) < 11 else { throw ViewerError("Stale gap") }
    let readout = VideoReadout()
    func benchmark(_ mixed: Bool) -> String {
        readout.reset()
        readout.benchmarkStart = 0
        for t in 1...30 {
            readout.record(.init(traffic: true, fps: t <= 10 ? 0 : 60, mediaRoute: mixed && t > 15 ? "Tail" : "LAN"),
                           now: Double(t))
        }
        return readout.benchmarkResult ?? ""
    }
    let valid = benchmark(false)
    guard valid.contains("stalled 10.0 s"), valid.contains("pauses 40.00"), benchmark(true).contains("Mixed benchmark")
    else { throw ViewerError("Stalls or route change missing") }
    readout.reset()
    readout.benchmarkStart = 0
    readout.record(.init(fps: 5, mediaRoute: "Tail"), now: 30)
    guard readout.benchmarkResult?.contains("Incomplete") == true, benchmark(false).contains("Prior benchmark\nLAN") else {
        throw ViewerError("Sparse benchmark replaced previous comparison")
    }
    print("Independent monitor records, future fields, recovery copies, benchmark coverage, mixed routes and late gaps passed")

    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.setString("initial", forType: .string)
    var notices = 0
    let clipboard = ClipboardSync(board: board, read: { try await Task.sleep(for: .seconds(1)); return "late" }, write: { _ in })
    clipboard.onError = { _ in notices += 1 }
    clipboard.expectCopy(timeout: .milliseconds(40))
    clipboard.receive(Data([0x15]))
    try await Task.sleep(for: .milliseconds(110))
    guard notices == 1, board.string(forType: .string) == "initial" else { throw ViewerError("Silent clipboard timeout") }
    clipboard.expectCopy(timeout: .milliseconds(40))
    board.clearContents()
    board.setString("newer", forType: .string)
    try await Task.sleep(for: .milliseconds(90))
    guard notices == 1, board.string(forType: .string) == "newer" else { throw ViewerError("Stale clipboard timeout") }

    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("original")
    try Data("aaaa".utf8).write(to: url)
    let item = try SendItem.collect([url])[0]
    let payload = try item.snapshot(in: root)
    try Data("bbbb".utf8).write(to: url, options: .atomic)
    guard (try? item.validate()) == nil, try Data(contentsOf: payload) == Data("aaaa".utf8) else {
        throw ViewerError("Same-size replacement accepted")
    }
    let destination = root.appendingPathComponent("delivered")
    let canceled = Task {
        try await SignalingClient.deliver(to: destination, size: 4) { staged in
            try Data("test".utf8).write(to: staged)
            guard !FileManager.default.fileExists(atPath: destination.path) else {
                throw ViewerError("Partial file exposed")
            }
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }
    do {
        try await canceled.value
        throw ViewerError("Canceled copy published")
    } catch is CancellationError {}
    do {
        try await SignalingClient.deliver(to: destination, size: 4) { try Data([1]).write(to: $0) }
        throw CancellationError()
    } catch is ViewerError {}
    let fm = FileManager.default
    guard !fm.fileExists(atPath: destination.path) else { throw ViewerError("Truncated download published") }
    try fm.createSymbolicLink(at: destination, withDestinationURL: root.appendingPathComponent("missing"))
    do {
        try await SignalingClient.deliver(to: destination, size: 4) { try Data("test".utf8).write(to: $0) }
        throw CancellationError()
    } catch is ViewerError {}
    guard try fm.destinationOfSymbolicLink(atPath: destination.path).hasSuffix("missing"),
          try !fm.contentsOfDirectory(atPath: root.path).contains(where: { $0.hasPrefix(".tailrove-") }) else {
        throw ViewerError("Replaced a link or left a partial download")
    }
    print("Download staging, late cancellation, truncated copy and dangling link protection passed")
    try TransferSpace.check(folder: root, total: 32, largest: 16)
    guard TransferSpace.fits(total: 32, largest: 16, destination: 32, temporary: 16, shared: false),
          !TransferSpace.fits(total: 32, largest: 16, destination: 32, temporary: 16, shared: true),
          !TransferSpace.fits(total: 32, largest: 16, destination: 100, temporary: 15, shared: false)
    else { throw ViewerError("Incorrect temporary storage budget") }
    var session = "current", checks = 0
    let checkpoint = TransferCheckpoint(current: { session }, verify: { checks += 1 })
    try await checkpoint.check(at: now)
    try await checkpoint.check(at: now + .seconds(1))
    try await checkpoint.check(at: now + .seconds(4))
    guard checks == 2 else { throw ViewerError("Missing transfer recheck") }
    session = "replacement"
    do {
        try await checkpoint.check(at: now + .seconds(5))
        throw ViewerError("Transfer survived session replacement")
    } catch is CancellationError {}
    print("Clipboard expiry, upload snapshot, replacement rejection, session changes and split storage budgets passed")
}

@MainActor private func checkContinuity() throws {
    let now = ContinuousClock.now, mac = UUID(), pad = UUID(), phone = UUID()
    let invalid = ViewerError("Continuity admission, roles or recovery failed")
    var room = ContinuityRoom()
    guard !room.admit(mac,node:"a",name:"Mac",live:["other"],at:now),
          room.admit(mac,node:"a",name:"Mac",live:[],at:now),
          !room.admit(pad,node:"b",name:"iPad",live:[],at:now),
          room.ready(mac,session:"desktop",live:["desktop"],at:now),
          room.controller == mac,
          !room.admit(pad,node:"a",name:"iPad",live:room.members,at:now),
          !room.admit(pad,node:"b",name:"Mac",live:room.members,at:now),
          room.admit(pad,node:"b",name:"iPad",live:room.members,at:now),
          !room.ready(pad,session:"desktop",live:room.members,at:now),
          room.ready(pad,session:"tablet",live:["desktop","tablet"],at:now),
          room.admit(phone,node:"c",name:"iPhone",live:room.members,at:now),
          room.ready(phone,session:"phone",live:["desktop","tablet","phone"],at:now),
          ContinuityHub.valid(room.reply(pad)), room.reply(phone).state == "viewer" else { throw invalid }
    // Each device may add streams, but it still gets exactly one seat.
    var tiled = room
    for (owner, primary) in [(mac,"desktop"),(pad,"tablet"),(phone,"phone")] {
        tiled.expand(owner,expected:tiled.epoch-1,at:now)
        guard !tiled.joining else { throw invalid }
        tiled.expand(owner,expected:tiled.epoch,at:now)
        let extra = primary + "-extra"
        let next = tiled.members.union([extra])
        tiled.action(.init(op:"take",epoch:tiled.epoch),from:pad,at:now)
        guard tiled.reply(phone).expanding == primary, tiled.switching == nil,
              !tiled.expanded(owner,session:primary,live:next,at:now),
              !tiled.expanded(owner,session:extra,live:tiled.members,at:now),
              !tiled.expanded(owner == mac ? pad : mac,session:extra,live:next,at:now),
              tiled.reconcile(next,at:now), tiled.expanded(owner,session:extra,live:next,at:now),
              tiled.names.count == 3, tiled.panes[primary] == [extra],
              ContinuityHub.valid(tiled.reply(mac)) else { throw invalid }
    }
    var malformed = tiled.reply(mac)
    malformed.panes = ["desktop":["phone"]]
    guard !ContinuityHub.valid(malformed) else { throw invalid }
    malformed = tiled.reply(mac)
    malformed.panes?["orphan"] = []
    guard !ContinuityHub.valid(malformed) else { throw invalid }
    tiled.action(.init(op:"kick",session:"tablet-extra",epoch:tiled.epoch),from:mac,at:now)
    guard tiled.kicked == nil else { throw invalid }
    tiled.action(.init(op:"kick",session:"tablet",epoch:tiled.epoch),from:mac,at:now)
    tiled.leave(pad,at:now)
    guard tiled.retired == ["tablet","tablet-extra"], tiled.members.count == 4,
          tiled.reconcile(["desktop","phone","phone-extra"],at:now), tiled.names.count == 2,
          tiled.controller == mac, tiled.panes == ["phone":["phone-extra"]] else { throw invalid }
    tiled.expand(mac,expected:tiled.epoch,at:now)
    guard tiled.expanded(mac,session:nil,live:tiled.members,at:now), tiled.stable else { throw invalid }
    for i in 0..<1000 {
        let from = i.isMultiple(of:2) ? mac : pad
        let to = from == mac ? pad : mac
        room.action(.init(op:"take",epoch:room.epoch),from:to,at:now)
        room.action(.init(op:"released",epoch:room.epoch-1),from:from,at:now)
        guard room.label.isEmpty, room.reply(from).state == "release", room.reply(to).state == "viewer" else { throw invalid }
        room.action(.init(op:"released",epoch:room.epoch),from:from,at:now)
        guard room.controller == to, room.reply(to).state == "control" else { throw invalid }
    }
    var unknown = room
    guard !unknown.reconcile(["tablet","desktop","other"],at:now), unknown.ended else { throw invalid }
    var timeout = room
    timeout.action(.init(op:"take",epoch:room.epoch),from:phone,at:now)
    guard !timeout.reconcile(room.members,at:now + .seconds(4)) else { throw invalid }
    room.action(.init(op:"kick",session:"desktop",epoch:room.epoch),from:phone,at:now)
    room.action(.init(op:"kick",session:"desktop",epoch:room.epoch),from:mac,at:now)
    room.action(.init(op:"kick",session:"phone",epoch:room.epoch-1),from:mac,at:now)
    guard room.kicked == nil else { throw invalid }
    room.action(.init(op:"take",epoch:room.epoch),from:pad,at:now)
    room.action(.init(op:"released",epoch:room.epoch),from:mac,at:now)
    room.action(.init(op:"kick",session:"desktop",epoch:room.epoch),from:pad,at:now)
    guard room.reply(mac).state == "kicked", room.reply(pad).state == "control" else { throw invalid }
    room.leave(mac,at:now)
    guard !room.stable, room.reconcile(["tablet","phone"],at:now), room.stable, room.controller == pad else { throw invalid }
    room.leave(pad,at:now)
    room.action(.init(op:"take",epoch:room.epoch),from:phone,at:now)
    guard room.controller == nil, room.reconcile(["phone"],at:now + .seconds(2)) else { throw invalid }
    room.action(.init(op:"take",epoch:room.epoch),from:phone,at:now + .seconds(2))
    guard room.controller == phone, room.names.count == 1, !room.ping(phone,at:now + .seconds(4)) else { throw invalid }
    typealias Node = ContinuityDirectory.Node
    let me = Node(ID:"one", DNSName:nil, UserID:10,TailscaleIPs:["self"],Tags:nil,Expired:false,Online:true)
    for (user,expired,tags) in [(UInt64(10),false,[] as [String]),(11,false,[]),(10,true,[]),(10,false,["service"])] {
        let other = Node(ID:"two",DNSName:nil,UserID:user,TailscaleIPs:["peer"],Tags:tags,Expired:expired,Online:true)
        let directory = ContinuityDirectory(BackendState:"Running",local:me,Peer:["two":other])
        guard (directory.member(localIP:"self",remoteIP:"peer") == "two") == (user == 10 && !expired && tags.isEmpty),
              directory.member(localIP:"peer",remoteIP:"self") == nil else { throw invalid }
    }
    let model = VideoReadout()
    model.guestControls = true
    guard model.inputBlocked else { throw invalid }
    model.reset()
    guard !model.inputBlocked, model.continuity == nil else { throw invalid }
    print("Continuity account checks, 1000 handoffs, controller-only removal, roster and recovery passed")
}

@MainActor private final class RoomLink: ContinuityChannel {
    var room = ContinuityRoom()
    let mac = UUID(), pad = UUID()
    var calls = [String]()
    var closed = false
    func send(_ request: ContinuityRequest) async throws -> ContinuityReply {
        calls.append(request.op)
        if request.op == "ready" {
            guard let session = request.session, room.ready(mac,session:session,live:room.members.union([session]),at:.now)
            else { throw ViewerError("Invalid ready") }
        } else if request.op == "expand" {
            room.expand(mac,expected:request.epoch,at:.now)
        } else if ["expanded","cancelExpand"].contains(request.op) {
            guard room.expanded(mac,session:request.session,live:room.members.union([request.session].compactMap { $0 }),at:.now)
            else { throw ViewerError("Invalid pane") }
        } else { room.action(request,from:mac,at:.now) }
        return room.reply(mac)
    }
    func close() { closed = true }
}

@MainActor private func checkContinuityViewer() async throws {
    let link = RoomLink(), model = VideoReadout()
    let failed = ViewerError("Continuity observer or control transfer failed")
    guard link.room.admit(link.mac,node:"a",name:"Mac",live:[],at:.now) else { throw failed }
    let hub = ContinuityHub(link,link.room.reply(link.mac),group:link.room.group)
    var paused = false, kicked = false
    hub.changed = { shared, blocked in
        model.continuity = shared ? hub : nil
        paused = blocked
    }
    defer { hub.changed = nil }
    hub.ended = { kicked = $0 }
    hub.drained = { paused }
    hub.connected("desktop")
    try await hub.step()
    guard !paused, hub.local, !hub.multiple, model.continuity == nil,
          link.room.admit(link.pad,node:"b",name:"iPad",live:["desktop"],at:.now) else { throw failed }
    try await hub.step()
    guard paused, !hub.multiple, !hub.canTake,
          link.room.ready(link.pad,session:"tablet",live:["desktop","tablet"],at:.now) else { throw failed }
    try await hub.step()
    guard !paused, hub.multiple, hub.canKick("tablet"), !hub.canKick("desktop") else { throw failed }
    try measureSharedToolbar(model)
    link.room.action(.init(op:"take",epoch:link.room.epoch),from:link.pad,at:.now)
    try await hub.step()
    guard paused, !hub.local, link.room.label.isEmpty else { throw failed }
    try await hub.step()
    guard hub.controller == "iPad", !hub.canKick("tablet"), hub.canTake else { throw failed }
    hub.kick("tablet")
    try await hub.step()
    guard link.calls.last == "poll" else { throw failed }
    hub.take()
    try await hub.step()
    guard !hub.canTake, paused else { throw failed }
    link.room.action(.init(op:"released",epoch:link.room.epoch),from:link.pad,at:.now)
    try await hub.step()
    guard hub.local, hub.canKick("tablet") else { throw failed }
    hub.kick("tablet")
    try await hub.step()
    guard link.room.kicked == link.pad else { throw failed }
    link.room.leave(link.pad,at:.now)
    guard link.room.reconcile(["desktop"],at:.now) else { throw failed }
    try await hub.step()
    guard hub.local, !hub.multiple, model.continuity == nil,
          link.room.admit(link.pad,node:"b",name:"iPad",live:["desktop"],at:.now),
          link.room.ready(link.pad,session:"fresh",live:["desktop","fresh"],at:.now) else { throw failed }
    try await hub.step()
    guard !hub.canKick("tablet") else { throw failed }
    link.room.action(.init(op:"take",epoch:link.room.epoch),from:link.pad,at:.now)
    try await hub.step()
    try await hub.step()
    link.room.action(.init(op:"kick",session:"desktop",epoch:link.room.epoch),from:link.pad,at:.now)
    try await hub.step()
    guard kicked, link.closed, !hub.local, !hub.canTake else { throw failed }
    let peers = RoomLink()
    guard peers.room.admit(peers.mac,node:"mac",name:"Mac",live:[],at:.now) else { throw failed }
    let viewer = ContinuityHub(peers,peers.room.reply(peers.mac),group:peers.room.group)
    defer { viewer.shutdown() }
    viewer.connected("root")
    try await viewer.step()
    viewer.start()
    let first = try await viewer.reservePane()
    guard viewer.paneAuthorized, !viewer.canTake, !viewer.local else { throw failed }
    try await viewer.finishPane(first,id:"secondary")
    guard viewer.local, !viewer.multiple, viewer.members == ["root","secondary"] else { throw failed }
    let second = try await viewer.reservePane()
    try await viewer.finishPane(second,id:nil)
    guard !viewer.paneAuthorized, viewer.local, peers.room.panes == ["root":["secondary"]]
        else { throw failed }
    print("Continuity multi-display admission, cancellation, child retirement and grouped removal passed")
    print("Continuity viewer, both toolbar layouts, held release, stale actions and removal passed")
}

@MainActor private func measureSharedToolbar(_ model: VideoReadout) throws {
    for floating in [false,true] {
        for width: CGFloat in [560,640,650,700,880,1020,1060] {
            let view = SessionToolbar(name:"Studio MacBook 16",dimensions:CGSize(width:3456,height:2234),
                kind:.physical,fullScreen:floating,capture:.active,readout:model,playback:Playback(),
                shortcuts:{},toggle:{},disconnect:{})
            model.guestControls = true
            guard view.speakerLabel == "Take control to use audio" else { throw ViewerError("Observer audio hint") }
            model.guestControls = false
            guard view.speakerLabel != "Take control to use audio" else { throw ViewerError("Stale audio hint") }
            let layout = SessionBarLayout(width:width,floating:floating)
            let size = NSHostingView(rootView:view.modifier(layout)).fittingSize
            guard size.width <= width - (floating ? 0 : 90), size.height <= (floating ? OverlaySurface.barHeight : 26)
            else { throw ViewerError("Shared session toolbar did not fit at width \(width)") }
        }
    }
}

@MainActor private func checkServer261() throws {
    let ip = "192.0.2.4"
    let tunnel = (IPv4Address(ip)!, "utun14")
    precondition(ContinuityTransport.matches(tunnel, address: ip, interface: "utun14"))
    precondition(!ContinuityTransport.matches(tunnel, address: ip, interface: "utun13"))
    precondition(!ContinuityTransport.matches(tunnel, address: "192.0.2.5", interface: "utun14"))
    precondition(!ContinuityTransport.matches(nil, address: ip, interface: "utun14"))
    let local = LocalSubnet(interface:"en0", address:0x0a000001, mask:0xffffff00)
    guard MediaPath.selected(local:"10.0.0.1", remote:nil, networks:[local]) == "LAN",
          MediaPath.selected(local:"10.0.0.1", remote:"100.64.0.2", networks:[local]) == "LAN",
          MediaPath.selected(local:"100.64.0.1", remote:nil, networks:[local]) == "Tail",
          MediaPath.selected(local:"100.64.0.1", remote:"10.0.0.2", networks:[local]) == "LAN",
          MediaPath.selected(local:nil, remote:nil, networks:[local]) == nil,
          MediaPath.selected(local:"100.64.0.1", remote:"203.0.113.2", networks:[local]) == nil else {
        throw ViewerError("Incorrect selected candidate pair")
    }
    let info = DirectIdentity(deviceId:"example-host-001",hostKey:String(repeating:"_",count:43),methods:["code","approval"])
    let login = LANLogin(identity:info,code:"sample")
    let decoded = try LANLogin.decode(login.encoded())
    try decoded.check(info,expected:info.deviceId)
    let different = DirectIdentity(deviceId:info.deviceId,hostKey:String(repeating:"-",count:43),methods:["code"])
    guard decoded.code == "sample", try LANLogin.decode("legacy").identity == nil,
          (try? decoded.check(nil, expected:nil)) == nil,
          (try? decoded.check(different, expected:info.deviceId)) == nil,
          (try? decoded.check(info, expected:"different-host-id")) == nil,
          (try? LANLogin.decode("{broken")) == nil else { throw ViewerError("Lost key or device binding") }
    let source = #"{"supportsQualityMode":true,"sessions":[{"id":"viewer","dataSaver":true,"quality":0.85,"tailVisionMode":"quality","encoderFallbackReason":"private-name","targetBitrateBps":3200000,"outputBitrateBps":2900000}],"displays":[]}"#
    let host = try JSONDecoder().decode(Host.self,from:Data(source.utf8))
    let old = try JSONDecoder().decode(Host.self,from:Data(#"{"supportsQualityMode":"yes","displays":[]}"#.utf8))
    var stats = EncoderStats(networkPath:nil)
    stats.maxBitrateBps = 5_000_000
    stats.mergeQuality(host.sessions?.first?.quality)
    guard host.supportsQualityMode == true, old.supportsQualityMode == nil,
          stats.quality == 0.85, stats.modeLabel == "Quality", stats.saverLabel == "On",
          stats.qualityReport.contains("Mbps"), !stats.qualityReport.contains("private-name"),
          VideoProfile.high.saverFlag(supported:true) == false, VideoProfile.saver.saverFlag(supported:true) == true,
          VideoProfile.economy.saverFlag(supported:false) == nil else { throw ViewerError("Quality mode compatibility") }
    var offer = Offer(sdp:"test", displayID:"main", clientId:"viewer")
    guard !String(decoding:try JSONEncoder().encode(offer),as:UTF8.self).contains("dataSaver") else { throw ViewerError("Legacy offer") }
    offer.dataSaver = true
    guard String(decoding:try JSONEncoder().encode(offer),as:UTF8.self).contains("dataSaver") else { throw ViewerError("Saver offer") }
    let surface = OverlaySurface(frame:NSRect(x:0,y:0,width:1000,height:500),bar:NSView())
    surface.centerToolbar(measurement:600)
    surface.beginMove(at:100)
    surface.moveToolbar(to:1000)
    guard surface.barRegion.frame.maxX == 1000 else { throw ViewerError("Toolbar right clamp") }
    surface.moveToolbar(to:108)
    guard surface.barRegion.frame.midX == 500 else { throw ViewerError("Toolbar snap") }
    surface.moveToolbar(to:-500)
    guard surface.barRegion.frame.minX == 0 else { throw ViewerError("Toolbar left clamp") }
    surface.endMove()
    surface.resetPosition()
    guard surface.barRegion.frame.midX == 500, DesktopView.remoteCursor("copy") === NSCursor.dragCopy,
          DesktopView.remoteCursor("alias") === NSCursor.dragLink, DesktopView.remoteCursor("untrusted") === NSCursor.arrow
    else { throw ViewerError("Toolbar reset or cursor mapping") }
    print("2.6.1 pins, route checks, quality, reports, cursor mapping and toolbar bounds passed")
}
