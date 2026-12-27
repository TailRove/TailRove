import SwiftUI
import TailRoveCore

enum SessionMenu: String, CaseIterable {
    case display = "Display preferences"
    case viewing = "Viewing options"
    case stream = "This stream"

    var symbol: String {
        switch self {
        case .display: "slider.horizontal.3"
        case .viewing: "eye"
        case .stream: "speedometer"
        }
    }
}

// Use display IDs, never the order of the streams. A missing secondary display
// falls back to the main stream instead of editing a different secondary one.
extension VideoReadout {
    // A display row must never fall back to another screen if its stream closes.
    func stream(forDisplay id: String) -> VideoReadout? {
        guard !id.isEmpty else { return nil }
        if activeDisplay == id { return self }
        return children.first { $0.activeDisplay == id }
    }

    func selectedStream(_ id: String) -> VideoReadout {
        stream(forDisplay: id) ?? self
    }
}

struct StreamPicker: View {
    @ObservedObject var readout: VideoReadout
    @Binding var selection: String

    var body: some View {
        if !readout.children.isEmpty {
            Picker("Display", selection: Binding(
                get: { readout.selectedStream(selection).activeDisplay ?? "" },
                set: { selection = $0 }
            )) {
                ForEach(Array(([readout] + readout.children).enumerated()), id: \.offset) { index, stream in
                    let title = readout.displays.first { $0.id == stream.activeDisplay }?.title ?? "Reconnecting"
                    Text("\(index + 1) · \(title)").tag(stream.activeDisplay ?? "")
                        .disabled(stream.activeDisplay == nil)
                }
            }
        }
    }
}

struct SessionMenuContent: View {
    let menu: SessionMenu
    @ObservedObject var readout: VideoReadout
    @Binding var selection: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(menu.rawValue, systemImage: menu.symbol).font(.headline)
            if menu == .viewing {
                Toggle("Actual pixels", isOn: $readout.actualPixels)
                    .disabled(readout.layout == .combined)
                if readout.actualPixels {
                    Text("Option-scroll to pan.").font(.caption).foregroundStyle(.secondary)
                    Button("Reset to Fit · ⌃⌥⌘0") { readout.actualPixels = false }
                }
                Toggle("Pin full-screen toolbar", isOn: $readout.pinToolbar)
                Toggle("Show compact statistics", isOn: $readout.showHUD)
            } else {
                StreamPicker(readout: readout, selection: $selection)
                // Older hosts without a display list have no Displays popover.
                if menu == .stream, readout.displays.isEmpty, readout.changeMode != nil {
                    DisplayPlaybackPicker(model: readout).pickerStyle(.segmented)
                }
                MonitorControls(model: readout.selectedStream(selection), menu: menu)
            }
        }
        .controlSize(.regular)
        .frame(width: 298, alignment: .leading)
        .padding(16)
    }
}

struct ComputerMenu: View {
    let name: String
    @ObservedObject var readout: VideoReadout

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(name, systemImage: "desktopcomputer").font(.headline).lineLimit(2)
            if let version = readout.serverVersion {
                Text("TailRemote Server " + version).foregroundStyle(.secondary)
            }
            if let info = readout.serverUpdate { ServerNotice(info: info) }
            if readout.wake != nil {
                Divider()
                Text("Wake a computer on the remote network").font(.subheadline)
                if readout.wakePeers.isEmpty {
                    Text("No eligible computers found.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Menu("Wake a computer") {
                        ForEach(readout.wakePeers) { peer in
                            Button("Wake " + peer.name) { readout.wake?(peer) }
                        }
                    }
                }
            }
        }
        .controlSize(.regular)
        .frame(width: 298, alignment: .leading)
        .padding(16)
        .task {
            readout.computerVisible = true
            defer { readout.computerVisible = false }
            while !Task.isCancelled {
                await readout.refreshHost?()
                do { try await Task.sleep(for: .seconds(3)) } catch { break }
            }
        }
    }
}
