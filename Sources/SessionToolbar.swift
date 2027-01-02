import TailRoveCore
import SwiftUI

private typealias ToolState<Value> = SwiftUI.State<Value>

// Reserve space for the traffic lights, the optional headphones and the full-screen pin.
struct SessionBarLayout: Equatable, ViewModifier {
    let size: ControlSize
    let summary: Bool

    init(width: CGFloat, floating: Bool) {
        size = width >= (floating ? 1020 : 1060) ? .regular : width >= 880 ? .small : .mini
        summary = width < (floating ? 650 : 700)
    }

    func body(content: Content) -> some View {
        content.controlSize(size).environment(\.summaryMetrics, summary)
    }
}

private struct SummaryMetrics: EnvironmentKey { static let defaultValue = false }

private extension EnvironmentValues {
    var summaryMetrics: Bool {
        get { self[SummaryMetrics.self] }
        set { self[SummaryMetrics.self] = newValue }
    }
}

// Own the entire mouse sequence inside AppKit. The moving hosting view
// cannot change the screen-space drag origin or forward a drag to the host.
private struct ToolbarGrip: NSViewRepresentable {
    final class Grip: NSView {
        private var overlay: OverlaySurface? { window?.contentView as? OverlaySurface }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { overlay?.resetPosition(); return }
            overlay?.beginMove(at: NSEvent.mouseLocation.x)
        }
        override func mouseDragged(with event: NSEvent) { overlay?.moveToolbar(to: NSEvent.mouseLocation.x) }
        override func mouseUp(with event: NSEvent) { overlay?.endMove() }
    }
    func makeNSView(context: Context) -> Grip { Grip() }
    func updateNSView(_ nsView: Grip, context: Context) {}
}

// The title bar and the floating full-screen controls share labels and actions.
struct SessionToolbar: View {
    static let inset: CGFloat = 8
    static let height: CGFloat = 40
    let name: String
    let dimensions: CGSize
    let kind: DisplayKind
    let fullScreen: Bool
    let capture: CaptureMode.State
    enum Route: String {
        case lan = "LAN", tailscale = "Tail"
        var description: String { self == .lan ? "LAN" : "Tailscale" }
    }
    var route: Route = .tailscale
    @ObservedObject var readout: VideoReadout
    @ToolState private var showStats = false
    @ToolState private var showComputer = false
    @ToolState private var menu: SessionMenu?
    @ToolState private var streamID = ""
    @Environment(\.summaryMetrics) private var summary
    private var media: Route? { readout.value.mediaRoute.flatMap(Route.init(rawValue:)) }
    var routeHelp: String {
        let path = media?.description ?? "Checking route"
        let server = readout.serverVersion.map { " · Server " + $0 } ?? ""
        let color = readout.color.map { " · " + $0.rawValue } ?? ""
        let reason = readout.switching ? "switching displays" : readout.rendererBlocked ? "restoring video" : "waiting for video"
        let input = readout.guestControls ? " · Continuity · View only" : readout.inputBlocked ? " · Input paused while " + reason : ""
        return "\(name) · Setup via \(route.description) · Media: \(path)" + server + color + input
    }
    @ObservedObject var playback: Playback
    @Environment(\.controlSize) private var controlSize
    private var narrow: Bool { controlSize == .mini }
    private var compact: Bool { narrow || controlSize == .small }
    private var spacing: CGFloat { narrow ? 1 : (compact || fullScreen) ? 4 : 6 }
    let shortcuts, toggle, disconnect: () -> Void

    private var resolution: String { "\(Int(dimensions.width)) × \(Int(dimensions.height))" }
    private var shortcutHelp: String {
        switch capture {
        case .off: return "Capture keyboard shortcuts for \(name) (\(Keyboard.captureShortcut))"
        case .active: return "Release keyboard shortcuts (\(Keyboard.captureShortcut))"
        case .paused: return "Shortcut capture paused. Turn off automatic capture (\(Keyboard.captureShortcut))"
        }
    }
    private var separator: some View {
        Rectangle().fill(.primary.opacity(0.18)).frame(width: 1, height: 16)
    }

    var body: some View {
        if fullScreen {
            HStack(spacing: spacing) {
                if !narrow {
                    Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(.secondary)
                        .frame(width: 18, height: 32).overlay(ToolbarGrip())
                        .help("Drag to move the toolbar. Double-click to center.")
                }
                status
                separator
                buttons.padding(.leading, narrow ? 0 : -5)
            }
            .padding(.leading, narrow ? 15 : 10)
            .padding(.trailing, 6)
            .frame(height: Self.height)
            .fixedSize()
            .modifier(SessionGlass())
            .padding(Self.inset)
        } else {
            HStack(spacing: spacing) {
                buttons
                separator
                status
            }
            .padding(.horizontal, narrow ? 3 : 8)
            .fixedSize()
        }
    }

    private var status: some View {
        HStack(spacing: spacing) {
            HStack(spacing: (compact || fullScreen) ? 4 : 7) {
                if !narrow {
                    Image(systemName: readout.inputBlocked ? "pause.fill" : "circle.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(readout.inputBlocked ? Color.orange : Color.green)
                        .frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(verbatim: name).font(.system(size: 13, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: compact ? 40 : 82, alignment: .leading)
                }
                // Keep both slots stable when the media path or color changes.
                HStack(spacing: narrow ? 2 : 4) {
                    pill(media?.rawValue ?? "…", width: narrow ? 26 : compact ? 32 : 36,
                         tint: media == .lan ? .green : media == nil ? .gray : .blue)
                    pill(colorLabel, width: narrow ? 28 : compact ? 34 : 46,
                         tint: readout.color == .hdr10 ? .purple : .gray)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { showComputer.toggle() }
            .help(routeHelp + " · Click for computer options")
            .popover(isPresented: $showComputer, arrowEdge: .bottom) {
                ComputerMenu(name: name, readout: readout)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(routeHelp)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens computer options")
            .accessibilityAction { showComputer = true }

            separator
            DisplayStrip(readout: readout, resolution: resolution, kind: kind)

            separator
            HStack(spacing: spacing) {
                if summary {
                    Image(systemName: "chart.xyaxis.line").font(.system(size: 12)).accessibilityHidden(true)
                } else {
                    metric(readout.value.decodeLabel, help: "Average decoding time per video frame on this Mac")
                    separator
                }
                metric(readout.value.fpsLabel, help: "Decoded frames per second. Open connection details to check frame spacing and freezes.")
                if !summary {
                    separator
                    metric(readout.value.latencyLabel + " RTT", width: narrow ? 52 : compact ? 58 : 64,
                           help: "Network round-trip time to \(name) over the active WebRTC connection")
                    separator
                    metric(readout.toolbarBandwidth, width: narrow ? 53 : compact ? 62 : 68,
                           help: readout.layout == .combined ? "Total bandwidth across all displays" : "This stream, download and upload combined")
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { showStats.toggle() }
            .popover(isPresented: $showStats, arrowEdge: .bottom) {
                Diagnostics(readout: readout, playback: playback, setup: route.description, selection: $streamID)
                    .controlSize(.regular)
                    .onAppear { readout.settingsVisible = true }
                    .onDisappear { readout.settingsVisible = false }
            }
        }
    }

    private var colorLabel: String {
        switch readout.color {
        case .hdr10: compact ? "HDR" : "HDR10"
        case .p3, .sdr: "SDR"
        case nil: "…"
        }
    }

    private func pill(_ label: String, width: CGFloat, tint: Color) -> some View {
        Text(verbatim: label)
            .font(.system(size: narrow ? 9 : 10, weight: .bold, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.9)
            .frame(width: width, height: narrow ? 16 : 18)
            .background(tint.opacity(0.2), in: Capsule())
    }

    // Fixed slots keep the controls in place when the values change.
    private func metric(_ label: String, width: CGFloat? = nil, help: String) -> some View {
        Text(verbatim: label)
            .font(.system(size: narrow ? 10 : compact ? 11 : 12, weight: .medium).monospacedDigit())
            .foregroundStyle(.primary.opacity(0.85))
            .lineLimit(1).minimumScaleFactor(0.75)
            .frame(width: width ?? (narrow ? 35 : compact ? 39 : 44))
            .help(help + " · Click for connection details")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(help)
            .accessibilityValue(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens connection details")
            .accessibilityAction { showStats = true }
    }

    var speakerLabel: String {
        if readout.guestControls { return "Take control to use audio" }
        if playback.checking { return "Checking audio support" }
        if !playback.canToggle { return "Grab Audio to enable playback" }
        let action = playback.settings.muted ? "Unmute on this Mac" : "Mute on this Mac"
        return playback.availability.isEmpty ? action : action + " · " + playback.availability
    }

    var pinButton: ToolbarIcon? {
        guard fullScreen else { return nil }
        return ToolbarIcon(symbol: readout.pinToolbar ? "pin.fill" : "pin",
                           label: readout.pinToolbar ? "Unpin toolbar" : "Pin toolbar",
                           selected: readout.pinToolbar, action: { readout.pinToolbar.toggle() })
    }

    private var buttons: some View {
        HStack(spacing: narrow ? 1 : 3) {
            ForEach(SessionMenu.allCases, id: \.self) { item in
                ToolbarIcon(symbol: item.symbol, label: item.rawValue, selected: menu == item) {
                    menu = menu == item ? nil : item
                }
                .popover(isPresented: Binding(get: { menu == item }, set: { open in
                    if !open && menu == item { menu = nil }
                }), arrowEdge: .bottom) {
                    SessionMenuContent(menu: item, readout: readout, selection: $streamID)
                        .onAppear { readout.settingsVisible = true }
                        .onDisappear { readout.settingsVisible = false }
                }
            }
            separator
            if let hub = readout.continuity {
                ContinuityMenu(hub: hub, readout: readout)
            }
            if playback.supportsGrab && !readout.guestControls {
                ToolbarIcon(symbol: "headphones",
                            label: playback.settings.grab ? "Release Audio to \(name)" : "Grab Audio from \(name)",
                            selected: playback.settings.grab,
                            action: { playback.setGrab(!playback.settings.grab) })
            }
            ToolbarIcon(symbol: playback.settings.muted ? "speaker.slash.fill" :
                            playback.ready ? "speaker.wave.2.fill" : "ellipsis.circle",
                        label: speakerLabel,
                        action: playback.toggle)
                .disabled(!playback.canToggle || readout.guestControls)
                .opacity(playback.canToggle && !readout.guestControls ? 1 : 0.4)
                .accessibilityValue(readout.guestControls ? "" : playback.status)
            ToolbarIcon(symbol: capture == .active ? "keyboard.fill" : "keyboard",
                        label: shortcutHelp, selected: capture == .active, action: shortcuts)
                .contextMenu {
                    if readout.capsTap {
                        Button("Switch Input Source with Caps Lock") {
                            if readout.desktop?.sendCapsTap() != true {
                                readout.desktop?.showNotice("Release held keys and wait for the display to reconnect.")
                            }
                        }.disabled(readout.inputBlocked || readout.preparing || readout.desktop?.inputReady != true)
                    }
                    if readout.hangul {
                        Button("Switch Korean / English · 한/영") {
                            if readout.desktop?.sendHangul() != true {
                                readout.desktop?.showNotice("Release held keys and wait for the display to reconnect.")
                            }
                        }.disabled(readout.inputBlocked || readout.preparing || readout.desktop?.inputReady != true)
                    }
                }
                .disabled(readout.guestControls)
            ToolbarIcon(symbol: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        label: fullScreen ? "Exit full screen" : "Enter full screen", action: toggle)
            pinButton
            ToolbarIcon(symbol: "power", label: readout.isAdditional ? "Close this display" : readout.layout == .single ? "Disconnect from \(name)" : "Disconnect all displays from \(name)", destructive: true, action: disconnect)
        }
        .controlSize(fullScreen && !narrow ? .regular : .small)
    }
}

private struct SessionGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque

    @ViewBuilder func body(content: Content) -> some View {
        if opaque {
            content.background(Color(nsColor: .windowBackgroundColor), in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.25)))
        } else if #available(macOS 26, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
        }
    }
}

struct ToolbarIcon: View {
    @Environment(\.controlSize) private var controlSize
    let symbol, label: String
    var selected = false
    var destructive = false
    let action: () -> Void
    private typealias HoverState = SwiftUI.State<Bool>
    @HoverState private var hovered = false

    var body: some View {
        Button(role: destructive ? .destructive : nil, action: action) {
            Image(systemName: symbol)
                .font(.system(size: controlSize == .small ? 13 : 14, weight: .semibold))
                .foregroundStyle(selected ? Color.white : destructive ? .red : .primary)
                .frame(width: controlSize == .regular ? 30 : 26, height: controlSize == .regular ? 30 : 26)
                .background {
                    Circle().fill(selected ? Color.accentColor :
                        (destructive ? Color.red : .primary).opacity(hovered ? 0.13 : 0))
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// Keep the native title bar, including window dragging and traffic-light behavior.
// The accessory occupies the space immediately after the window buttons.
@MainActor final class SessionTitleBar {
    static let minimumWidth: CGFloat = 560
    private weak var window: NSWindow?
    private let accessory = NSTitlebarAccessoryViewController()
    private let controls: NSHostingView<AnyView>
    private let visibility: NSWindow.TitleVisibility
    private let aspect: NSSize
    private let increments: NSSize
    private var video = CGSize.zero
    private var fittedSize: CGSize?
    private var layout: SessionBarLayout

    init(window: NSWindow, view: AnyView) {
        self.window = window
        visibility = window.titleVisibility
        aspect = window.contentAspectRatio
        increments = window.contentResizeIncrements
        layout = SessionBarLayout(width: window.frame.width, floating: false)
        controls = NSHostingView(rootView: AnyView(view.modifier(layout)))
        controls.sizingOptions = [.intrinsicContentSize]
        controls.setFrameSize(controls.fittingSize)
        accessory.view = controls
        accessory.layoutAttribute = .left
        window.titleVisibility = .hidden
        window.addTitlebarAccessoryViewController(accessory)
    }

    func update(view: AnyView, video size: CGSize) {
        layout = SessionBarLayout(width: window?.frame.width ?? 0, floating: false)
        controls.rootView = AnyView(view.modifier(layout))
        controls.frame.size.width = ceil(controls.fittingSize.width)
        guard size.width > 0, size.height > 0, video != size else { return }
        video = size
        fittedSize = nil
        // Let SwiftUI finish updating the window's minimum size and content insets.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.video == size else { return }
            self.fitVideo()
        }
    }

    func windowResized(view: @autoclosure () -> AnyView) {
        guard let window, layout != SessionBarLayout(width: window.frame.width, floating: false) else { return }
        update(view: view(), video: video)
    }

    func fitVideo() {
        guard let window, !window.styleMask.contains(.fullScreen), !window.inLiveResize,
              video.width > 0, video.height > 0, let screen = window.screen else { return }
        let frame = window.frame
        let layout = window.contentLayoutRect
        let chrome = frame.height - layout.height
        let available = screen.visibleFrame
        let ratio = video.width / video.height
        // A full-size content view includes the title bar in its aspect ratio.
        // Use the unobscured area for the final fit in either window style.
        if abs(window.contentRect(forFrameRect: frame).height - layout.height) < 0.5 {
            window.contentAspectRatio = video
        }
        // A vertical edge drag should resize the width too, not undo the drag.
        let vertical = fittedSize?.width == layout.width && fittedSize?.height != layout.height
        let preferred = vertical ? layout.height * ratio : layout.width
        let width = max(Self.minimumWidth, min(preferred, available.width, (available.height - chrome) * ratio)).rounded()
        let height = min((width / ratio).rounded() + chrome, available.height)
        var target = frame
        target.size = NSSize(width: width, height: height)
        target.origin.x = min(frame.minX, available.maxX - width)
        target.origin.y = max(available.minY, frame.maxY - height)
        if target.size != frame.size { window.setFrame(target, display: true) }
        fittedSize = window.contentLayoutRect.size
    }

    func restore() {
        guard let window else { return }
        self.window = nil
        if let index = window.titlebarAccessoryViewControllers.firstIndex(of: accessory) {
            window.removeTitlebarAccessoryViewController(at: index)
        }
        window.titleVisibility = visibility
        if aspect.width > 0 && aspect.height > 0 {
            window.contentAspectRatio = aspect
        } else {
            window.contentResizeIncrements = increments
        }
    }
}
