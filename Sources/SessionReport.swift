import TailRoveCore
import SwiftUI

// Never serialize the server response or an arbitrary error in a support report.
enum SessionReport {
    enum Event: String {
        case retry, pathChange, stalled, rendererReset, fallback, timeout, denied, conflict, connection, media, metadata
    }
    static var clientBuild: String {
        #if PUBLIC_RELEASE
        version(GitHubRelease.installed)
        #else
        "Development build \(ViewerUpdate.build)"
        #endif
    }

    static func version(_ raw: String?) -> String {
        guard let raw, raw.utf8.count <= 32, ReleaseVersion(raw) != nil else { return "unknown" }
        return raw
    }

    static func change(_ current: Int?, _ previous: Int?) -> String {
        guard let current, let previous, previous >= 0, current >= previous else { return "—" }
        return String(current - previous)
    }

    struct Coverage {
        var measured = 0.0, idle = 0.0, stalled = 0.0, frames = 0.0
        let elapsed: Double
        var missing: Double { max(0, elapsed - measured) }
        var sufficient: Bool { measured >= 24 && measured >= elapsed * 0.8 }
        init(_ samples: [VideoPerformance], start: Double) {
            var prior = start
            for sample in samples where sample.sampledAt > prior {
                let duration = sample.sampledAt - prior
                prior = sample.sampledAt
                // Don't extrapolate a single snapshot across a sleeping Mac.
                guard duration <= 2.5, let fps = sample.fps, fps.isFinite, fps >= 0 else { continue }
                measured += duration
                frames += fps * duration
                if sample.idle { idle += duration }
                else if sample.stalled || (fps == 0 && sample.traffic) { stalled += duration }
            }
            elapsed = prior - start
        }
        var description: String {
            let rate = measured > 0 ? String(format: "%.2f", frames / measured) : "—"
            return String(format: "Measured %.1f s · idle %.1f s · stalled %.1f s · missing %.1f s", measured, idle, stalled, missing)
                + "\nTime-weighted decoded FPS including pauses \(rate)"
        }
    }

    static func summary(_ history: [VideoPerformance], start: Double? = nil) -> String {
        let active = history.filter { !$0.idle && !$0.resumed && ($0.fps ?? 0) > 0 }
        func average(_ values: [Double?]) -> String {
            let numbers = values.compactMap { $0 }.filter(\.isFinite)
            guard !numbers.isEmpty else { return "—" }
            return String(format: "%.2f", numbers.reduce(0, +) / Double(numbers.count))
        }
        let coverage = Coverage(history, start: start ?? history.first?.sampledAt ?? 0)
        let observed = history.filter { !$0.idle && !$0.resumed }
        func total(_ values: [Int?]) -> String {
            let numbers = values.compactMap { $0 }
            return numbers.isEmpty ? "—" : String(numbers.reduce(0, +))
        }
        return """
        \(coverage.description)
        Active samples \(active.count) / \(history.count)
        Active decoded / displayed FPS \(average(active.map(\.fps))) / \(average(active.map(\.displayedFPS)))
        Mean RTT \(average(observed.map(\.rttMS))) ms · loss \(average(observed.map(\.loss)))%
        Mean decode \(average(active.map(\.decodeMS))) ms · traffic \(average(active.map(\.mbps))) Mbps
        Largest delivery gap \(average([observed.compactMap(\.maxGap).max()])) ms
        Delivery / scheduled gaps over 80 ms during motion \(total(active.map(\.deliveryPauses))) / \(total(active.map(\.scheduledPauses)))
        Mean delivery / scheduled intervals within 25% of median \(average(active.map(\.deliveryConsistency)))% / \(average(active.map(\.scheduledConsistency)))%
        WebRTC freezes during measurement \(total(history.map(\.newFreezes)))
        """
    }
}

extension EncoderStats {
    private func bitrate(_ value: Int?) -> String? {
        guard let value, (0...10_000_000_000).contains(value) else { return nil }
        return String(format: "%.2f Mbps", Double(value) / 1_000_000)
    }
    var qualityLabel: String? {
        guard let quality, (0...1).contains(quality) else { return nil }
        return String(format: "%.2f", quality)
    }
    var confirmedCap: String? { bitrate(maxBitrateBps) }
    var targetLabel: String? { bitrate(targetBitrateBps) }
    var outputLabel: String? { bitrate(outputBitrateBps) }
    var saverLabel: String? { dataSaver.map { $0 ? "On" : "Off" } }
    var modeLabel: String? {
        switch tailVisionMode {
        case "quality": "Quality"
        case "bitrate": "Bitrate"
        case "passthrough": "Passthrough"
        default: nil
        }
    }
    // Host strings can contain private data. Export only known categories.
    var fallbackLabel: String? {
        switch encoderFallbackReason ?? fallbackReason {
        case "TailVision probe timed out": "Probe timeout"
        case "TailVision setup failed": "Setup failed"
        case "TailVision property update failed": "Update failed"
        case "dynamic-quality-unavailable": "Fixed quality"
        case "controller-unavailable": "Controller unavailable"
        case "disabled": "Disabled"
        case "codec": "Codec"
        case nil: nil
        default: "Other"
        }
    }
    var qualityReport: String {
        [("TailVision", modeLabel), ("Quality", qualityLabel), ("Data Saver", saverLabel), ("Host cap", confirmedCap),
         ("Target", targetLabel), ("Output", outputLabel), ("Fallback", fallbackLabel)]
            .compactMap { label, value in value.map { label + " " + $0 } }.joined(separator: " · ")
    }
}

extension VideoReadout {
    func event(_ event: SessionReport.Event) {
        events.append(event)
        if events.count > 16 { events.removeFirst() }
    }
    func report(lan: Bool, audio: Playback) -> String {
        let codec: String = ["H264","H265","HEVC","VP8","VP9","AV1"].first { $0 == value.codec?.uppercased() } ?? "unknown"
        let route: String = ["LAN","Tail"].first { $0 == value.mediaRoute } ?? "unknown"
        let source = displays.first { $0.id == activeDisplay }?.pixelSize ?? "unknown"
        let target = hostDefaultCap ? "60 FPS · host default cap" : streamTarget?.label ?? "unknown"
        let requested = captureEdge.map { "long edge ≤ \($0) px" } ?? "native up to codec limits"
        let previous = history.dropLast().last
        let gaps = [value.p95Gap, value.maxGap].map { $0.map { String(format: "%.1f", $0) } ?? "—" }
        let reason: String = ["Network congestion","Decoder load","Presentation load","Background bandwidth limit"]
            .first { $0 == rateNote } ?? "—"
        let changes = events.map(\.rawValue).joined(separator: ", ")
        return """
        TailRove \(SessionReport.clientBuild) · Server \(SessionReport.version(serverVersion))
        Setup \(lan ? (pinnedLAN ? "LAN TLS" : "LAN HTTP") : "HTTPS") · Media \(route) · \(codec) · \(color?.rawValue ?? "—")
        WebRTC startup \(retriedTransport ? "retried" : "first attempt") · Requested color \(requestedHDR ? "HDR10" : "SDR")
        Stable identity \(stableIdentity ? "available" : "unavailable") · Tablet \(stylus ? "pen" : "pointer")
        Playback timing \(value.metal ? "Metal" : bufferPolicy)
        Native \(source) · Requested \(requested)
        Delivered \(Int(raster.width)) × \(Int(raster.height))
        \(profile.rawValue) · \(target) · \(mode.rawValue)
        \(encoderStats?.qualityReport ?? "")
        \(SessionReport.summary(history))
        Last delivery p95 / max \(gaps.joined(separator: " / ")) ms
        Latest stream / render drops \(SessionReport.change(value.dropped,previous?.dropped)) / \(SessionReport.change(value.rendererDrops,previous?.rendererDrops))
        Pressure \(reason) · Audio \(audio.ready ? (audio.settings.muted ? "muted" : "playing") : "off")
        Events \(changes.isEmpty ? "none" : changes)
        """
    }
}

struct ReportPreview: View {
    let text: String
    @ViewState private var copied = false
    var body: some View {
        VStack(alignment: .leading) {
            Text(verbatim: text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(copied ? "Copied to this Mac" : "Copy Diagnostics") { copy(text) }
                Button("Copy for AI") {
                    copy("Review these redacted TailRove diagnostics. Distinguish the setup and media paths, host encoder, network and rendering. Explain uncertainty and suggest safe checks.\n\n" + text)
                }.help("Copies diagnostics and a question locally. Nothing is uploaded.")
            }
        }.onChange(of: text) { copied = false }
    }
    private func copy(_ text: String) {
        let board = NSPasteboard.general
        board.prepareForNewContents(with: .currentHostOnly)
        copied = board.setString(text, forType: .string)
    }
}

struct ServerNotice: View {
    let info: Host.Update
    var body: some View {
        if let state = info.state, ["available","downloading","verifying","installing","error"].contains(state) {
            DisclosureGroup("Server update · " + state.capitalized) {
                VStack(alignment: .leading, spacing: 5) {
                    if let version = info.available { Text(verbatim: "Server " + version).bold() }
                    if let amount = info.progress { ProgressView(value: amount) }
                    if let notes = info.notes { Text(verbatim: notes).font(.caption).fixedSize(horizontal: false, vertical: true) }
                    Text("Manage updates on the remote Mac.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
