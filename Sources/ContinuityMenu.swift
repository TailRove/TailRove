import SwiftUI

struct ContinuityMenu: View {
    @ObservedObject var hub: ContinuityHub
    let readout: VideoReadout
    @ViewState private var open = false
    @ViewState private var removing: String?

    var body: some View {
        if hub.multiple {
            ToolbarIcon(symbol: "person.2.fill", label: "Sessions", selected: open) { open.toggle() }
                .popover(isPresented: $open, arrowEdge: .bottom) {
                    roster.controlSize(.regular).onAppear { readout.settingsVisible = true }
                        .onDisappear { readout.settingsVisible = false }
                }
        } else if hub.controller.isEmpty && hub.session != nil {
            ToolbarIcon(symbol: "cursorarrow.click", label: "Take Control", action: hub.take)
                .disabled(!hub.canTake)
        }
    }

    private var roster: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Sessions").font(.headline)
                Spacer()
                if !hub.local {
                    Button("Take Control", action: hub.take)
                        .buttonStyle(.borderedProminent).disabled(!hub.canTake)
                }
            }
            Divider()
            ForEach(hub.names.sorted { $0.value < $1.value }.map(\.key), id: \.self) { id in
                if let name = hub.names[id] {
                    HStack(spacing: 10) {
                        Image(systemName: name == "Mac" ? "macbook" : name.lowercased()).frame(width: 22)
                        VStack(alignment: .leading,spacing: 2) {
                            Text(id == hub.session ? "This Mac" : name).fontWeight(.medium)
                            Text(name == hub.controller ? "In control" : "Viewing")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if hub.local && id != hub.session {
                            Button("Kick",role: .destructive) { removing = id }
                                .disabled(!hub.canKick(id))
                                .accessibilityLabel("Kick " + name)
                        }
                    }
                }
            }
        }
        .padding(16).frame(width: 288)
        .onChange(of: hub.names) { _, names in
            if let removing, names[removing] == nil { self.removing = nil }
        }
        .onChange(of: hub.controller) { _, owner in
            if owner != "Mac" { removing = nil }
        }
        .confirmationDialog("Disconnect \(removing.flatMap { hub.names[$0] } ?? "device")?",
                            isPresented: Binding(get:{ removing != nil },set:{ if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { id in
            Button("Kick",role:.destructive) { hub.kick(id) }
            Button("Cancel",role:.cancel) {}
        } message: { _ in Text("This ends its current connection. It can connect again later.") }
    }
}
