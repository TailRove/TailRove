import SwiftUI
import TailRoveCore

extension VideoReadout {
    // A preview in Combined selects controls without taking the other streams down.
    // An unavailable target must never redirect a command to the main screen.
    func previewStream(_ selection: String?) -> VideoReadout? {
        guard layout == .combined, let selection else { return self }
        return stream(forDisplay: selection)
    }

    var offersVirtualControls: Bool {
        let panels = displays.filter { $0.kind == .physical }.count
        return manageVirtual != nil && !preparing && panels > 0 && (layout == .single || panels == 1)
    }

    func permitsRemoval(of snapshot: Host.Display) -> Bool {
        guard offersVirtualControls, !inputBlocked, continuity?.multiple != true, snapshot.kind == .virtual,
              displays.filter({ $0.kind == .virtual }).count == 1,
              let current = displays.first(where: { $0.id == snapshot.id }),
              current.sameMode(as: snapshot), current.canRestore == snapshot.canRestore,
              current.primary == snapshot.primary, canManageVirtual?(current) == true else { return false }
        return true
    }
}

extension Host.Display {
    var previewTitle: String {
        if kind == .virtual { return "Virtual display" }
        if title == "Built-in Retina Display" { return "Built-in Retina" }
        return title == "Display" && primary == true ? "Main display" : title
    }
}

// Unstreamed screens and streams waiting for a fresh frame use a numbered illustration.
private struct PreviewArtwork: View {
    let number: Int
    let virtual: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Canvas { context, size in
            let colors: [Color] = virtual
                ? [Color(red: 0.10, green: 0.29, blue: 0.56), .cyan, Color(red: 1, green: 0.91, blue: 0.70)]
                : [Color(red: 0.13, green: 0.17, blue: 0.51), .indigo, Color(red: 1, green: 0.68, blue: 0.82)]
            let w = size.width, h = size.height
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: colors),
                         startPoint: .zero, endPoint: CGPoint(x: w * 0.24, y: h * 0.88)))
            for level in 0..<3 {
                let y = CGFloat(level) * h * 0.15
                var path = Path()
                path.move(to: CGPoint(x: 0, y: h))
                path.addLine(to: CGPoint(x: 0, y: h * 0.43 + y))
                if virtual {
                    for (x, z) in [(0.25,0.64),(0.48,0.47),(0.62,0.55),(0.86,0.27),(1.0,0.36)] {
                        path.addLine(to: CGPoint(x: w * x, y: h * z + y))
                    }
                } else {
                    path.addCurve(to: CGPoint(x: w, y: h * 0.27 + y),
                                  control1: CGPoint(x: w * 0.46, y: h * 1.28 + y),
                                  control2: CGPoint(x: w * 0.56, y: h * 0.2 + y))
                }
                path.addLine(to: CGPoint(x: w, y: h))
                path.closeSubpath()
                let tint = Color(hue: (virtual ? 0.53 : 0.77) + (virtual ? 1 : -1) * Double(level) * 0.052,
                                 saturation: 0.72, brightness: 0.79 - 0.19 * Double(level))
                context.fill(path, with: .color(tint))
            }
        }
        .frame(width: 82, height: 53)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.black.opacity(0.82), lineWidth: 2))
        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
        .overlay {
            Text(String(number)).font(.system(size: 19, weight: .semibold, design: .rounded))
                .foregroundStyle(.white).shadow(color: .black.opacity(0.55), radius: 2)
        }
    }
}

struct DisplayPreview: View {
    @ObservedObject var group: VideoReadout
    let row: Host.Display
    let number: Int
    let selected: Bool
    let select: () -> Void
    let remove: (() -> Void)?
    @SwiftUI.State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let label = row.label(number)
        let summary = ScreenMode(row)?.label ?? row.pixelSize ?? row.kind.rawValue
        ZStack(alignment: .topLeading) {
            Button(action: select) {
                VStack(spacing: 3) {
                    PreviewArtwork(number: number, virtual: row.kind == .virtual)
                        .frame(width: 98, height: 59)
                        .overlay {
                            if !group.preparing, let stream = group.stream(forDisplay: row.id) {
                                PreviewSource(stream: stream, display: row.id, number: number)
                            }
                        }
                        .allowsHitTesting(false)
                        .padding(.bottom, 3)
                    Text(verbatim: row.previewTitle).fontWeight(.semibold).truncationMode(.middle)
                    Text(verbatim: summary).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                .lineLimit(1).minimumScaleFactor(0.85)
                .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 114)
                .background(selected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(hovered ? 0.11 : 0.055), in: shape)
                .overlay { if selected { shape.strokeBorder(Color.accentColor, lineWidth: 1.5) } }
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accentColor).font(.system(size: 16)).padding(7)
                    }
                }
                .contentShape(shape)
            }
            .accessibilityLabel(label)
            .accessibilityValue(summary)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(label + (number <= 9 ? " · ⌃⌘\(number)" : ""))
            if let remove, hovered {
                Button(action: remove) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.primary).frame(width: 19, height: 19)
                        .background(.regularMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(.primary.opacity(0.16)))
                        .frame(width: 31, height: 31).contentShape(Rectangle())
                }
                .accessibilityLabel("Remove Virtual Display")
                .help("Remove Virtual Display…")
            }
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .contextMenu {
            if let remove { Button("Remove Virtual Display…", role: .destructive, action: remove) }
        }
    }
}

struct PreviewControls: View {
    @ObservedObject var stream: VideoReadout
    let label: String
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Playback").fontWeight(.semibold)
            let selection = stream.playbackSelection
            HStack(spacing: 2) {
                ForEach(PlaybackMode.allCases, id: \.self) { mode in
                    let active = stream.mode == mode
                    Button { selection.wrappedValue = mode } label: {
                        Text(mode.rawValue).font(.system(size: 12.5, weight: .medium))
                            .frame(maxWidth: .infinity).frame(height: 27)
                            .foregroundStyle(active ? Color.white : Color.primary)
                            .background(active ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .help(mode.detail)
                }
            }
            .buttonStyle(.plain)
            .padding(2).background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
            .disabled(!stream.canChangePlayback)
        }
        Divider()
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Remote Spaces").fontWeight(.semibold)
                Spacer()
                ForEach(SpaceAction.allCases, id: \.self) { action in
                    Button {
                        if stream.desktop?.sendSpace(action) != true {
                            stream.desktop?.showNotice("Release held keys and wait for the display to reconnect.")
                        }
                        dismiss()
                    } label: {
                        Image(systemName: action.symbol).frame(width: 17, height: 18)
                    }
                    .help(action.rawValue)
                    .accessibilityLabel(action.rawValue + " on " + label)
                }
            }
            if let query = stream.desktop?.spaceQuery {
                DesktopShortcuts(stream: stream, query: query, label: label, dismiss: dismiss)
                    .id(query.identifier.map(AudioLease.tag))
            }
        }
        .disabled(stream.inputBlocked || stream.desktop?.inputReady != true)
    }
}

private typealias SpaceState<Value> = SwiftUI.State<Value>

private struct DesktopShortcuts: View {
    @ObservedObject var stream: VideoReadout
    let query: SpaceQuery
    let label: String
    let dismiss: () -> Void
    @SpaceState private var inventory: SpaceInventory?
    @SpaceState private var target: Int?

    private func read() async -> SpaceInventory? {
        guard stream.desktop?.spaceQuery == query, !Task.isCancelled else { return nil }
        let result = await AudioLink.desktopSpaces(query)
        guard stream.desktop?.spaceQuery == query, !Task.isCancelled else { return nil }
        return result
    }

    @SpaceState private var pictures = [Int: CGImage]()
    @SpaceState private var refreshed = Set<Int>()

    private func tiles(_ list: SpaceInventory) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(62), spacing: 7), count: min(5, list.desktops.count)), spacing: 7) {
            ForEach(list.desktops.indices, id: \.self) { index in
                let slot = list.desktops[index]
                let current = slot == list.active
                let picture = pictures[slot]
                let title = "Desktop \(index + 1) on \(label)"
                let detail = current ? "Current desktop" : refreshed.contains(slot) ? "Remote preview" :
                    (picture == nil ? "No preview yet" : "Last viewed")
                Button { target = index } label: {
                    SpaceTile(number: index + 1, picture: picture, current: current, busy: target == index)
                }
                .buttonStyle(.plain)
                .help(title + " · " + detail)
                .accessibilityLabel(title)
                .accessibilityValue(detail)
                .accessibilityAddTraits(current ? .isSelected : [])
                .disabled(target != nil || current)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let inventory, inventory.offersShortcuts {
                Group {
                    if inventory.desktops.count > 10 {
                        ScrollView { tiles(inventory) }.frame(height: 87)
                    } else { tiles(inventory) }
                }
                .padding(.top, 8)
            }
        }
        .onDisappear { stream.desktop?.spacePreviews.discardPending(); pictures = [:]; refreshed = [] }
        .task(id: target) {
            if let target, let inventory {
                let moved = await SpaceNavigation.move(from: inventory, to: target, read: {
                    let result = await read()
                    if !Task.isCancelled, stream.desktop?.spaceQuery == query {
                        _ = stream.desktop?.spacePreviews.confirm(result, for: query)
                    }
                    return result
                }) { action in
                    guard let desktop = stream.desktop, desktop.spaceQuery == query else { return false }
                    return desktop.sendSpace(action)
                }
                guard !Task.isCancelled else { return }
                if moved { dismiss() }
                else {
                    stream.desktop?.showNotice("Couldn’t confirm the desktop change. Check Remote Spaces and try again.")
                    self.inventory = nil
                    self.target = nil
                }
            } else {
                while !Task.isCancelled {
                    let next = ContinuousClock.now + .seconds(1)
                    guard stream.desktop?.spaceQuery == query else { return }
                    let batch = await AudioLink.desktopPage(query, pictures: true)
                    let latest = batch?.inventory
                    guard !Task.isCancelled, self.target == nil else { return }
                    guard let desktop = stream.desktop, desktop.spaceQuery == query else { return }
                    var views = desktop.spacePreviews.confirm(latest, for: query)
                    let updates = batch?.pictures ?? [:]
                    if let inventory, let latest, inventory.matchesOrder(latest), !updates.isEmpty {
                        for (slot, picture) in pictures where slot != latest.active && views[slot] == nil {
                            views[slot] = picture
                        }
                    }
                    views.merge(updates) { _, fresh in fresh }
                    pictures = views
                    refreshed = Set(updates.keys)
                    if latest != inventory { inventory = latest }
                    guard latest != nil else { return }
                    do { try await Task.sleep(until: next, clock: .continuous) } catch { return }
                }
            }
        }
    }
}

private struct SpaceTile: View {
    let number: Int
    let picture: CGImage?
    let current: Bool
    let busy: Bool
    @SpaceState private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let outline = current ? Color.accentColor : .primary.opacity(hovered ? 0.5 : 0.15)
        let label = Text(String(number)).font(.system(size: 10, weight: .bold, design: .rounded))
        ZStack {
            if let picture {
                Image(decorative: picture, scale: 2).resizable().scaledToFit()
                    .frame(width: 58, height: 36).background(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(alignment: .bottomLeading) {
                        label.foregroundStyle(.white).frame(width: 15, height: 15)
                            .background(current ? Color.accentColor : .black.opacity(0.8), in: Circle()).padding(2)
                    }
            } else {
                Image(systemName: "macwindow").font(.system(size: 22, weight: .light))
                    .foregroundStyle(.secondary)
                    .overlay { label.offset(y: 2) }
            }
            if busy {
                shape.fill(.black.opacity(0.4))
                ProgressView().controlSize(.small).environment(\.colorScheme, .dark)
            }
        }
        .frame(width: 62, height: 40)
        .background(Color.primary.opacity(hovered ? 0.12 : 0.05), in: shape)
        .overlay(shape.strokeBorder(outline, lineWidth: current ? 2 : 1))
        .contentShape(shape)
        .onHover { hovered = $0 }
    }
}
