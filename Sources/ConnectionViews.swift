import TailRoveCore
import SwiftUI

// Presentation only. Never use the last visible route for a connection decision.
struct SidebarStatus: Equatable {
    private(set) var value: ComputerAvailability = .checking
    private var pending: ComputerAvailability?
    private var deadline: ContinuousClock.Instant?

    // Renaming a computer or learning its LAN route does not change the target.
    static func sameTarget(_ old: Computer, _ new: Computer) -> Bool {
        guard old.id == new.id, old.address == new.address,
              old.deviceId == nil || old.deviceId == new.deviceId else { return false }
        if old.address.isEmpty || old.manualLAN == true || new.manualLAN == true {
            return old.lanAddress == new.lanAddress
        }
        return true
    }

    // A refresh can restart the task while a lost route is being checked.
    // Repeated reads from the same cache must not count as confirmation.
    mutating func observe(_ result: ComputerAvailability, at now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        let losingRoute = value.online && result != value && result != .both && result != .unverified
        if losingRoute {
            if pending != result {
                pending = result
                deadline = now + DiscoveryChecks.lifetime
            }
            if let deadline, now < deadline { return deadline }
        }
        pending = nil
        deadline = nil
        value = result
        return nil
    }
}

struct SavedComputerRow: View {
    let computer: Computer
    let active: Bool
    let favorite, recent: Bool
    let refresh: Int
    let select, connect: () -> Void
    @ViewState private var status = SidebarStatus()
    private var availability: ComputerAvailability { status.value }

    struct Check: Equatable {
        let computer: Computer
        let refresh: Int
    }

    var body: some View {
        Button(action: select) {
            HStack(spacing: 9) {
                Image(systemName: favorite ? "star.fill" : recent ? "clock" : "desktopcomputer")
                    .frame(width: 18).foregroundStyle(favorite ? Color.orange : Color.accentColor)
                    .help(favorite ? "Favorite" : recent ? "Recently connected" : "Saved computer")
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: computer.name).lineLimit(1).truncationMode(.middle)
                        .fontWeight(active ? .semibold : .medium)
                    HStack(spacing: 5) {
                        Circle().fill(availability.online ? Color.green : .gray).frame(width: 7, height: 7)
                        Text(verbatim: availability.rawValue).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(9)
            .background(Color.accentColor.opacity(active ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded { connect() })
        .help("\(availability.description) · Double-click to connect to \(computer.name)")
        .accessibilityLabel(Text(verbatim: computer.name))
        .accessibilityValue(Text(verbatim: availability.description))
        .accessibilityAction(named: "Connect", connect)
        .onChange(of: computer) { old, new in
            if !SidebarStatus.sameTarget(old, new) { status = SidebarStatus() }
        }
        .task(id: Check(computer: computer, refresh: refresh)) {
            while !Task.isCancelled {
                let generation = await DiscoveryChecks.shared.generation
                let result = await computer.availability()
                let current = await DiscoveryChecks.shared.generation
                guard !Task.isCancelled else { return }
                // Network changes and manual refreshes cancel outstanding probes.
                // A cancelled result cannot prove the host or a route went away.
                if generation != current {
                    do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                    continue
                }
                var next = status
                let retry = next.observe(result, at: .now)
                if next != status { status = next }
                do {
                    try await Task.sleep(until: retry ?? .now + .seconds(25), clock: .continuous)
                } catch { return }
            }
        }
    }
}

struct Editor: View {
    @ViewState var name: String
    @ViewState var address: String
    @ViewState var local: String
    let editing: Bool
    let save: (String, String, String?) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @ViewState private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(editing ? "Edit Computer" : "Save Computer").font(.title2.bold())
            TextField("Computer name", text: $name)
            VStack(alignment: .leading, spacing: 6) {
                Label("Tailscale", systemImage: "lock.shield").fontWeight(.medium)
                TextField("computer.example.ts.net", text: $address).accessibilityLabel("Tailscale address")
            }
            VStack(alignment: .leading, spacing: 6) {
                Label("Local network", systemImage: "network").fontWeight(.medium)
                TextField("Detect automatically", text: $local).accessibilityLabel("LAN address")
                Text("Leave blank to detect changes automatically. Enter a private IPv4 address to use a specific listener. The default port is 7444.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do {
                        let lan = try Computer.localURL(local)
                        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty || lan != nil else { throw ViewerError("Enter a Tailscale or LAN address.") }
                        let link = text.isEmpty ? "" : try Endpoint(text).url.absoluteString
                        try save(name.trimmingCharacters(in: .whitespacesAndNewlines), link, lan)
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.textFieldStyle(.roundedBorder).controlSize(.large).padding(24).frame(width: 410)
    }
}

extension Editor {
    // Use one snapshot for both validation and all fields in the edit form.
    init(profile: Computer?, draftName: String, draftAddress: String,
         save: @escaping (String, String, String?) throws -> Void) {
        self.init(name: profile?.name ?? draftName, address: profile?.address ?? draftAddress,
                  local: profile?.lanAddress ?? "", editing: profile != nil, save: save)
    }
}

struct DiscoveryView: View {
    let saved: [Computer]
    let refreshSaved: () -> Void
    let save: (FoundComputer) -> Void
    let connect: (FoundComputer, Bool) -> Void
    @StateObject private var discovery = Discovery()
    @ViewState private var search = ""

    @ViewState private var networkRevision = 0

    private func profile(_ device: FoundComputer) -> Computer? {
        saved.first { $0.matches(device) }
    }

    private func label(_ device: FoundComputer) -> String {
        if let match = profile(device) { return match.name }
        return device.name.isEmpty ? (device.tail?.url.host ?? "Computer") : device.name
    }

    private var matches: [FoundComputer] {
        discovery.computers.filter { item in
            search.isEmpty || [label(item), item.name, item.system, item.tail?.url.host ?? "", item.route]
                .contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Discover").font(.system(size: 24, weight: .semibold))
                Spacer()
                if discovery.loading { ProgressView().controlSize(.small) }
                Button {
                    Task {
                        await discovery.refresh(force: true)
                        refreshSaved()
                    }
                } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).disabled(discovery.loading)
                    .help("Refresh computers").accessibilityLabel("Refresh computers")
            }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find a computer", text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
                }
            }
            .padding(9).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9))
            if !discovery.warning.isEmpty { Text(discovery.warning).font(.callout).foregroundStyle(.secondary) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    let hosts = matches
                    if !hosts.isEmpty {
                        heading("TailRemote hosts", count: hosts.count)
                        ForEach(hosts) { device in deviceRow(device) }
                    } else if !discovery.loading {
                        ContentUnavailableView(search.isEmpty ? "No computers found" : "No matching computers",
                            systemImage: "network", description: Text(search.isEmpty ?
                                "Start TailRemote on another computer or use Quick Connect." : "Try a different name."))
                    }
                }
            }
            Divider()
            Label("Choose connection preferences in Settings or for each saved computer.", systemImage: "checkmark.shield")
                .foregroundStyle(.secondary).font(.callout)
        }
        .padding(24).background(Color(nsColor: .controlBackgroundColor))
        .task(id: networkRevision) { await discovery.run() }
        .onReceive(NotificationCenter.default.publisher(for: DiscoveryChecks.pathChange)) { _ in
            networkRevision &+= 1
        }
    }

    private func heading(_ title: String, count: Int) -> some View {
        HStack {
            Text(title).font(.headline)
            Text("\(count)").foregroundStyle(.secondary).font(.callout.monospacedDigit())
        }.padding(.bottom, 3)
    }

    private func deviceRow(_ item: FoundComputer) -> some View {
        let system = item.system.lowercased()
        let icon = system.contains("ios") ? "iphone" : system.contains("android") ? "smartphone" :
            system.contains("mac") ? "laptopcomputer" : "desktopcomputer"
        let device = FoundComputer(name: label(item), system: item.system, tail: item.tail, direct: item.direct,
            nearby: item.nearby, profile: profile(item), deviceId: item.deviceId, confirmedIdentity: item.confirmedIdentity)
        let prior = item.confirmedIdentity && item.deviceId != nil && device.profile == nil ?
            saved.first(where: { $0.deviceId == item.deviceId }) : nil
        return HStack(spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 20)).frame(width: 32)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: device.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    if let prior {
                        Text("Same device ID as “\(prior.name)”. Verify the new address before pairing.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 5) {
                        Circle().fill(item.nearby ? Color.green : .blue).frame(width: 6, height: 6)
                        Text([item.system, item.route, discovery.metadata(item) ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 12).padding(.vertical, 10)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { connect(device, false) }
            .help("Double-click to connect to \(device.name)")
            Button("Connect") { connect(device, false) }
                .help("Connect to \(device.name)")
            Menu {
                Button("Save as Computer…") { save(device) }
                if device.tail != nil {
                    Button("Use Tailscale Only") { connect(device, true) }
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Connection options for \(device.name)")
        }
        .padding(.trailing, 12)
        .background(.quaternary.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct PairComputer: View {
    let pair: LANPair
    let message: String
    @ObservedObject var session: Session
    @ViewState private var passcode = ""
    @FocusState private var focused: Bool
    @ViewState private var confirmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Image(systemName: "network.badge.shield.half.filled").font(.largeTitle).foregroundStyle(Color.accentColor)
            Text("Pair with " + (session.target?.name ?? "this computer")).font(.title2.bold()).lineLimit(2)
            let identity = session.pairingIdentity
            let verified = !session.needsKeyConfirmation || confirmed
            Text(verbatim: (identity == nil ? "HTTP" : "TLS") + " · " + pair.address.ip + ":" + String(pair.address.port))
                .font(.body.monospaced()).foregroundStyle(.secondary)
            if let identity {
                Text("Host key").font(.callout.bold())
                Text(verbatim: identity.hostKey).font(.callout.monospaced()).textSelection(.enabled)
                if session.needsKeyConfirmation {
                    Toggle("I verified this key independently and trust this Mac.", isOn: $confirmed)
                    Text("On the remote Mac, open the address below. Compare hostKey before connecting. If you cannot verify it, use Tailscale.").font(.callout)
                    Text(verbatim: pair.address.url.appendingPathComponent("api/auth-info").absoluteString)
                        .textSelection(.enabled).font(.caption.monospaced())
                }
                if identity.methods.contains("approval") {
                    Button("Request Approval on Remote Mac") {
                        session.pair(pair, input: "", approval: true, confirmed: confirmed)
                        passcode = ""
                    }.disabled(!verified)
                }
            } else {
                Text("Only pair on a trusted LAN. Legacy HTTP exposes the passcode and clipboard to anyone monitoring this connection.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            SecureField("Passcode or Direct Network link", text: $passcode).textFieldStyle(.roundedBorder)
                .controlSize(.large).focused($focused).onAppear { focused = true }
            Text(pair.networkID == nil ? "This network has no recognizable gateway. This connection is temporary." :
                    "This Mac encrypts the LAN pairing locally with its Secure Enclave. The pairing applies only to this network.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !message.isEmpty { Text(message).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { session.disconnect() }.keyboardShortcut(.cancelAction)
                Spacer()
                if pair.tail != nil {
                    Button("HTTPS + direct media") { session.retryEncrypted() }
                        .help("Encrypt setup, clipboard and files. Video can use LAN.")
                    Button("Tailscale only") { session.retry(tailscaleOnly: true) }
                }
                Button(pair.networkID == nil ? "Connect" : "Pair & Connect") {
                    session.pair(pair, input: passcode, confirmed: confirmed)
                    passcode = ""
                }.keyboardShortcut(.defaultAction).disabled(!verified || passcode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.frame(maxWidth: 640).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
