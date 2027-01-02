import TailRoveCore
import SwiftUI
import Charts
private typealias DiagnosticState<Value> = SwiftUI.State<Value>

enum VirtualDisplayAction {
    case add(VirtualResolution)
    case resize(Host.Display, VirtualResolution)
    case remove(Host.Display)
}

@MainActor final class VideoReadout: ObservableObject {
    @Published var value = VideoPerformance()
    @Published var children = [VideoReadout]()
    // Secondary windows can preview their siblings without retaining the group.
    weak var thumbnailOwner: VideoReadout?
    @Published var totalMbps: Double?
    @Published var raster = CGSize.zero
    @Published var transferRoute: String?
    @Published var routeNote: String?
    var toolbarBandwidth: String {
        guard layout == .combined && !isAdditional else { return value.bandwidthLabel }
        return VideoPerformance(mbps: totalMbps).bandwidthLabel
    }
    @Published var history = [VideoPerformance]()
    @Published var mode = PlaybackMode.balanced
    @Published var stylus = false
    @Published var hangul = false
    @Published var capsTap = false
    var extendedWheel = false
    @Published var stableIdentity = false
    @Published var pinnedLAN = false
    @Published var requestedHDR = false
    @Published var retriedTransport = false
    var bufferPolicy: String { syncedAudio ? "WebRTC audio clock" : mode.rawValue + " · video only" }
    @Published var serverVersion: String?
    @Published var serverUpdate: Host.Update?
    var events: [SessionReport.Event] = []
    @Published var color: StreamColor?
    @Published var syncedAudio = false
    @Published var profile = VideoProfile.automatic
    @Published var actualPixels = false {
        didSet { desktop?.resetViewport() }
    }
    // Belongs to the viewer window. A transport restart can reuse that window.
    @Published var pinToolbar = false {
        didSet { (desktop?.superview as? OverlaySurface)?.setPinned(pinToolbar) }
    }
    @Published var showHUD = false { didSet { desktop?.updateHUD() } }
    @Published var displayOptions = MonitorOptions()
    @Published var remembered = false
    @Published var sizeNote: String?
    @Published var colorNote: String?
    var configureMonitor: ((MonitorOptions, Bool) -> Void)?
    var setProfile: ((VideoProfile) -> Void)?
    @Published var hostDefaultCap = false
    @Published var streamTarget: StreamTarget?
    @Published var encoderStats: EncoderStats?
    @Published var retryRate: (() -> Void)?
    @Published var rateNote: String?
    @Published var serverFPS: Double?
    @Published var stalled = false
    @Published var switching = false
    @Published var rendererBlocked = false
    @Published var continuity: ContinuityHub?
    @Published var guestControls = false
    var streamUnavailable: Bool { stalled || switching || rendererBlocked }
    var inputBlocked: Bool { guestControls || streamUnavailable }
    @Published var displays = [Host.Display]()
    @Published var manual: String?
    @Published var activeDisplay: String?
    @Published var screenSettings = DisplaySettings()
    @Published var arrangement = [String: CGPoint]()
    @Published var layout = DisplayLayout.single
    @Published var preparing = false
    @Published var streamCount = 1
    @Published var extensionAlive = false
    var isAdditional = false
    @Published var companionNote: String?
    var reconnectDisplay: (() -> Void)?
    var managePhysical: ((Host.Display, ScreenMode?) -> Void)?
    @Published var wakePeers = [Host.WakePeer]()
    var wake: ((Host.WakePeer) -> Void)?
    var manageVirtual: ((VirtualDisplayAction) -> Void)?
    var createdVirtual: (() -> Bool)?
    var extensionTarget: (() -> ExtensionTarget?)?
    var canManageVirtual: ((Host.Display) -> Bool)?
    var extendDesktop: ((DisplayLayout, VirtualResolution) -> Void)?
    var selectLayout: ((DisplayLayout) -> Void)?
    var saveScreens: ((DisplaySettings) -> Bool)?
    var refreshArrangement: (() async -> Void)?
    var selectorVisible = false
    var computerVisible = false
    var settingsVisible = false
    var toolbarBusy: Bool { selectorVisible || diagnosticsVisible || settingsVisible || computerVisible }
    weak var desktop: DesktopView?
    var chooseDisplay: ((String?) -> Void)?
    var changeMode: ((PlaybackMode) -> Void)?
    var refreshHost: (() async -> Void)?
    var diagnosticsVisible = false

    private struct BenchmarkContext: Equatable {
        let display: String?
        let raster: CGSize
        let profile: VideoProfile
        let route: String
    }
    private var benchmarkContext: BenchmarkContext?
    private var mixedBenchmark = false
    @Published var benchmarkStart: TimeInterval? {
        didSet { benchmarkContext = nil; mixedBenchmark = false }
    }
    @Published var benchmarkResult: String?
    @Published var captureEdge: Int?
    // Only anonymized measurements survive a reconnect. Nothing goes to disk.
    private static var priorBenchmark: String?

    func record(_ sample: VideoPerformance, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        var next = sample
        next.sampledAt = now
        value = next
        if showHUD { desktop?.updateHUD() }
        if history.count >= 60 { history.removeFirst() }
        history.append(next)
        guard let start = benchmarkStart else { return }
        let route = SessionToolbar.Route(rawValue: next.mediaRoute ?? "")?.description ?? "Unknown"
        let current = BenchmarkContext(display: activeDisplay, raster: raster, profile: profile, route: route)
        if let benchmarkContext, benchmarkContext != current { mixedBenchmark = true }
        benchmarkContext = current
        guard now - start >= 30 else { return }
        let samples = history.filter { $0.sampledAt >= start }
        let summary = SessionReport.summary(samples, start: start)
        if !SessionReport.Coverage(samples, start: start).sufficient {
            benchmarkResult = "Incomplete benchmark · Retry with continuous video.\n" + summary
        } else if mixedBenchmark {
            benchmarkResult = "Mixed benchmark · Route, display, resolution or profile changed. Repeat for comparison.\n" + summary
        } else {
            let result = "\(route) · \(profile.rawValue) · \(Int(raster.width)) × \(Int(raster.height))\n" + summary
            benchmarkResult = "Benchmark\n" + result + (Self.priorBenchmark.map { "\nPrior benchmark\n" + $0 } ?? "")
            Self.priorBenchmark = result
        }
        benchmarkStart = nil
    }

    func reset() {
        guestControls = false
        benchmarkStart = nil
        benchmarkResult = nil
        captureEdge = nil
        actualPixels = false
        showHUD = false
        value = VideoPerformance()
        children = []
        thumbnailOwner = nil
        totalMbps = nil
        raster = .zero
        routeNote = nil
        transferRoute = nil
        history.removeAll()
        serverUpdate = nil
        serverVersion = nil
        stylus = false
        hangul = false
        capsTap = false
        extendedWheel = false
        stableIdentity = false
        pinnedLAN = false
        requestedHDR = false
        retriedTransport = false
        color = nil
        syncedAudio = false
        serverFPS = nil
        profile = .automatic
        configureMonitor = nil
        remembered = false
        displayOptions = MonitorOptions()
        sizeNote = nil
        colorNote = nil
        setProfile = nil
        retryRate = nil
        hostDefaultCap = false
        streamTarget = nil
        rateNote = nil
        encoderStats = nil
        stalled = false
        switching = false
        rendererBlocked = false
        manual = nil
        activeDisplay = nil
        screenSettings = DisplaySettings()
        arrangement = [:]
        layout = .single
        streamCount = 1
        extensionAlive = false
        preparing = false
        isAdditional = false
        companionNote = nil
        reconnectDisplay = nil
        managePhysical = nil
        wakePeers = []
        wake = nil
        manageVirtual = nil
        createdVirtual = nil
        extensionTarget = nil
        canManageVirtual = nil
        extendDesktop = nil
        selectLayout = nil
        saveScreens = nil
        refreshArrangement = nil
        selectorVisible = false
        computerVisible = false
        settingsVisible = false
        displays = []
        chooseDisplay = nil
        changeMode = nil
        refreshHost = nil
        diagnosticsVisible = false
    }
}

struct Diagnostics: View {
    static let width: CGFloat = 424
    static let padding: CGFloat = 16
    @ObservedObject var readout: VideoReadout
    @ObservedObject var playback: Playback
    let setup: String
    @Binding var selection: String

    var body: some View {
        let selected = readout.selectedStream(selection)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Label("Connection details", systemImage: "waveform.path.ecg").font(.headline)
                if !readout.children.isEmpty {
                    StreamPicker(readout: readout, selection: $selection)
                    ConnectionTable.row("All displays", VideoPerformance(mbps: readout.totalMbps).bandwidthLabel)
                }
                if let note = readout.routeNote { Text(note).font(.caption).foregroundStyle(.secondary) }
                StreamDetails(readout: selected, playback: playback, setup: setup)
            }.padding(Self.padding)
        }.frame(width: Self.width, height: min(700, (NSScreen.main?.visibleFrame.height ?? 800) - 140))
    }
}

private struct StreamDetails: View {
    @ObservedObject var readout: VideoReadout
    @ObservedObject var playback: Playback
    let setup: String
    @DiagnosticState private var chart = 0
    @DiagnosticState private var snapshot: String?

    private var data: VideoPerformance { readout.value }
    private var history: [(time: Double, value: Double)] {
        let end = readout.history.last?.sampledAt ?? 0
        return readout.history.compactMap { sample in
            let v = [sample.rttMS, sample.fps, sample.mbps][chart]
            return v.map { (sample.sampledAt - end, $0) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("History", selection: $chart) {
                Text("RTT · ms").tag(0)
                Text("FPS").tag(1)
                Text("Mbps").tag(2)
            }.labelsHidden().pickerStyle(.segmented)
            Chart(history, id: \.time) { point in
                LineMark(x: .value("Seconds from latest", point.time), y: .value("Reading", point.value))
                    .foregroundStyle(Color.accentColor)
                AreaMark(x: .value("Seconds from latest", point.time), y: .value("Reading", point.value))
                    .foregroundStyle(LinearGradient(colors: [.accentColor.opacity(0.24), .clear],
                                                    startPoint: .top, endPoint: .bottom))
            }
            .chartXAxis(.hidden).chartXScale(domain: min(-59.0, history.first?.time ?? 0)...0.0).frame(height: 86)
            ConnectionTable(readout: readout, setup: setup, audio: playback.status)
            Divider()
            DisclosureGroup("Diagnostics and benchmark") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Use the same motion for 30 seconds on each connection. RTT measures network round trips only.")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                    if let start = readout.benchmarkStart {
                        ProgressView(value: min(30, max(0, data.sampledAt - start)), total: 30)
                        Button("Cancel benchmark") { readout.benchmarkStart = nil }
                    } else {
                        Button("Start 30-second benchmark") {
                            snapshot = nil
                            readout.benchmarkResult = nil
                            readout.benchmarkStart = ProcessInfo.processInfo.systemUptime
                        }
                    }
                    Button("Preview Diagnostics") {
                        snapshot = readout.report(lan: setup == "LAN", audio: playback)
                    }
                    if let report = snapshot ?? readout.benchmarkResult { ReportPreview(text: report) }
                    if snapshot != nil, readout.benchmarkResult != nil {
                        Button("Show benchmark") { snapshot = nil }
                    }
                }.onChange(of: ObjectIdentifier(readout)) { snapshot = nil }
            }
        }
        .task(id: ObjectIdentifier(readout)) {
            readout.diagnosticsVisible = true
            defer { readout.diagnosticsVisible = false }
            while !Task.isCancelled {
                await readout.refreshHost?()
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }
}

/// Live readings never participate in sizing the label column or the rows.
struct ConnectionTable: View {
    static let rowHeight: CGFloat = 24
    @ObservedObject var readout: VideoReadout
    let setup: String
    let audio: String

    private var data: VideoPerformance { readout.value }
    private var videoState: String? {
        if readout.stalled { return "Waiting for frames" }
        if data.idle { return "Idle · host frames unchanged" }
        if data.resumed { return "Resumed · gap includes idle" }
        return (data.fps ?? 0) > 0 ? "Receiving frames" : nil
    }

    static func row(_ name: String, _ value: String?) -> some View {
        let reading = value ?? "—"
        return HStack(spacing: 0) {
            Text(verbatim: name)
                .foregroundStyle(.secondary)
                .frame(width: 160, alignment: .leading)
                .padding(.horizontal, 10)
                .frame(maxHeight: .infinity)
                .background(.primary.opacity(0.04))
            Divider()
            Text(verbatim: reading)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .help(reading)
        }
        .font(.callout)
        .lineLimit(1)
        .frame(height: rowHeight)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(reading)
    }

    var body: some View {
        let display = readout.displays.first { $0.id == readout.activeDisplay }
        let stats = readout.encoderStats
        let motion = !data.idle && !data.resumed && !data.stalled
        VStack(spacing: 0) {
            Self.row("TailRemote Server", readout.serverVersion)
            Self.row("Session setup", setup == "LAN" ? (readout.pinnedLAN ? "LAN · TLS" : "LAN · HTTP") : setup)
            Self.row("Host identity", readout.stableIdentity ? "Device ID available" : "Address only")
            Self.row("Tablet input", readout.stylus ? "Native pen" : "Pointer")
            Self.row("WebRTC startup", readout.retriedTransport ? "Retried" : "First attempt")
            Self.row("Requested color", readout.requestedHDR ? "HDR10" : "SDR")
            Self.row("Playback timing", data.metal ? "Metal" : readout.bufferPolicy)
            Self.row("Media route", data.mediaRoute)
            Self.row("Clipboard and file requests", readout.transferRoute)
            Self.row("Tailscale path", data.mediaRoute == "Tail" ? stats?.route : nil)
            Self.row("Remote refresh", display?.refreshRate.flatMap { $0 > 0 ? String(format: "%.0f Hz", $0) : nil })
            Self.row("Requested frame rate", readout.streamTarget.map { "\($0.fps) FPS" })
            Self.row("Requested cap", readout.hostDefaultCap ? "Host default" : readout.streamTarget.map { "\($0.maxBitrateMbps) Mbps" })
            Self.row("Host cap", stats?.confirmedCap)
            Self.row("Data Saver", stats?.saverLabel)
            Self.row("TailVision", stats?.modeLabel)
            Self.row("Encoder quality", stats?.qualityLabel)
            Self.row("Encoder fallback", stats?.fallbackLabel)
            Self.row("Encoder target", stats?.targetLabel)
            Self.row("Encoder output", stats?.outputLabel)
            Self.row("Rate adjustment", readout.rateNote)
            Self.row("Encoder", stats?.encoderImplementation)
            Self.row("Encoding", stats?.avgEncodeMs.map { String(format: "%.2f ms", $0) })
            Self.row("Host HDR", stats?.hdr.map { $0 ? "On" : "Off" })
            Self.row("Native pixels", display?.pixelSize)
            Self.row("Delivered pixels", readout.raster == .zero ? nil : "\(Int(readout.raster.width)) × \(Int(readout.raster.height))")
            Self.row("Video", videoState)
            Self.row("Video codec", data.codec)
            Self.row("Stream color", readout.color?.rawValue)
            Self.row("Renderer", data.metal ? "Metal fallback" : "AVFoundation")
            Self.row("Delivery gap · p95", data.p95Gap.map { String(format: "%.1f ms", $0) })
            Self.row("Delivery gap · raw max", data.maxGap.map { String(format: "%.1f ms", $0) })
            Self.row("Delivery · within 25%", motion ? data.deliveryConsistency.map { String(format: "%.0f%% of intervals", $0) } : nil)
            Self.row("Delivery gaps >80 ms", motion ? data.deliveryPauses.map(String.init) : nil)
            Self.row("Scheduled gap · p95", data.scheduledP95.map { String(format: "%.1f ms", $0) })
            Self.row("Scheduled gap · max", data.scheduledMax.map { String(format: "%.1f ms", $0) })
            Self.row("Scheduled · within 25%", motion ? data.scheduledConsistency.map { String(format: "%.0f%% of intervals", $0) } : nil)
            Self.row("Scheduled gaps >80 ms", motion ? data.scheduledPauses.map(String.init) : nil)
            Self.row("Host average", (stats?.framesPerSecond ?? readout.serverFPS).map { String(format: "%.1f FPS", $0) })
            Self.row("Decoded", data.fpsLabel)
            Self.row("Displayed", data.displayedFPS.map { String(format: "%.0f FPS", $0) })
            Self.row("Decoding", data.decodeLabel)
            Self.row("Presentation buffer", data.metal ? nil : data.delayMS.map { String(format: "%.1f ms", $0) })
            Self.row("Network round trip", data.latencyLabel)
            Self.row("Jitter", data.jitterMS.map { String(format: "%.1f ms", $0) })
            Self.row("Packet loss", data.loss.map { String(format: "%.2f%%", $0) })
            Self.row("Stream drops", data.dropped.map(String.init))
            Self.row("Renderer drops", data.rendererDrops.map(String.init))
            Self.row("WebRTC freezes", data.freezes.map(String.init))
            Self.row("Freezes · interval", data.newFreezes.map(String.init))
            let prior = readout.history.dropLast().last
            Self.row("Stream drops · interval", SessionReport.change(data.dropped, prior?.dropped))
            Self.row("Renderer drops · interval", SessionReport.change(data.rendererDrops, prior?.rendererDrops))
            Self.row("This stream", data.bandwidthLabel)
            Self.row("Audio sync", readout.syncedAudio ? "Shared WebRTC stream" : nil)
            Self.row("Audio", audio.isEmpty ? "Off" : audio)
        }
        .background(.primary.opacity(0.025))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12)))
    }
}
