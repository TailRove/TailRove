import Security
import SwiftUI

enum TailRemoteServer {
    static let identifier = "com.reddawn.tailremote"
    static let website = URL(string: "https://tailremote.com/")!
    static let showSetupKey = "showTailRemoteSetup"

    // Check the usual destinations even before Launch Services registers a new copy.
    // A mounted installer or an app in the Trash is not an installation.
    @MainActor static func installed() -> URL? {
        let directories = FileManager.default.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
        let standard = directories.map { $0.appendingPathComponent("TailRemote.app", isDirectory: true) }
        return find(in: standard + NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier))
    }

    static func find(in candidates: [URL]) -> URL? {
        for candidate in candidates where candidate.isFileURL {
            let url = candidate.resolvingSymlinksInPath().standardizedFileURL
            guard !url.path.hasPrefix("/Volumes/"), !url.pathComponents.contains(".Trash"),
                  !url.pathComponents.contains("AppTranslocation"),
                  let bundle = Bundle(url: url), bundle.bundleIdentifier == identifier,
                  let executable = bundle.executableURL, FileManager.default.isExecutableFile(atPath: executable.path)
            else { continue }
            return url
        }
        return nil
    }

    // A bundle identifier alone can be claimed by an unrelated application.
    static func verified(_ url: URL) -> Bool {
        let rule = """
        identifier "\(identifier)" and anchor apple generic and
        certificate 1[field.1.2.840.113635.100.6.2.6] exists and
        certificate leaf[field.1.2.840.113635.100.6.1.13] exists and
        certificate leaf[subject.OU] = "SM85ZMALZ9"
        """
        var requirement: SecRequirement?
        var code: SecStaticCode?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess
    }

    enum Action {
        case setup, open
        var title: String { self == .open ? "Open TailRemote Server" : "Set Up Remote Access" }
        var icon: String { self == .open ? "macwindow" : "desktopcomputer" }
    }

    static func action(installed: URL?, suggest: Bool) -> Action? {
        if installed != nil { return .open }
        return suggest ? .setup : nil
    }
}

struct ServerSetupActions: View {
    @AppStorage(TailRemoteServer.showSetupKey) private var suggest = true
    @ViewState private var installed: URL?
    @ViewState private var sheet: ServerSetupSheet.Destination?
    @ViewState private var opening = false
    @ViewState private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: SidebarActionLabel.spacing) {
            action("Set Up Another Mac", "square.and.arrow.up") { sheet = .anotherMac }
                .help("Share the TailRemote Server installation link")
            if let item = TailRemoteServer.action(installed: installed, suggest: suggest) {
                action(item.title, item.icon) {
                    refresh()
                    if item == .setup {
                        if installed == nil { sheet = .thisMac }
                    } else if let installed {
                        openServer(installed)
                    }
                }.disabled(opening)
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { event in
            let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == TailRemoteServer.identifier { refresh() }
        }
        .sheet(item: $sheet) { ServerSetupSheet(destination: $0) }
        .alert("Couldn’t open TailRemote Server", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) { Button("OK") {} } message: { Text(error ?? "") }
    }

    private func refresh() {
        installed = TailRemoteServer.installed()
        if installed != nil, sheet == .thisMac { sheet = nil }
    }

    private func openServer(_ installed: URL) {
        opening = true
        Task {
            defer { opening = false }
            let verified = await Task.detached(priority: .userInitiated) {
                TailRemoteServer.verified(installed)
            }.value
            guard verified else {
                refresh()
                error = "TailRove couldn’t verify the official TailRemote signature. Check the app in Finder."
                return
            }
            do {
                _ = try await NSWorkspace.shared.openApplication(at: installed, configuration: .init())
            } catch {
                refresh()
                self.error = error.localizedDescription
            }
        }
    }

    private func action(_ title: String, _ icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            SidebarActionLabel(title: title, icon: icon)
        }.buttonStyle(.plain)
    }
}

struct ServerSetupSheet: View {
    enum Destination: String, Identifiable {
        case thisMac, anotherMac
        var id: String { rawValue }
    }
    let destination: Destination
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TailRemoteServer.showSetupKey) private var suggest = true
    @ViewState private var feedback = ""
    private let website = TailRemoteServer.website

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(destination == .thisMac ? "Access This Mac Remotely" : "Set Up Another Mac",
                  systemImage: destination == .thisMac ? "desktopcomputer" : "display.2")
                .font(.title2.bold()).foregroundStyle(.primary, Color.accentColor)
            Text(destination == .thisMac
                ? "Install TailRemote Server here to control this Mac from another device. Skip this step if you only use this Mac to connect to others."
                : "Send this link to the Mac you want to control. Install TailRemote Server there, then return to Discover in TailRove.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Lewis Orton develops TailRemote Server independently of TailRove. The server needs permission to record the screen and control the Mac.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if destination == .anotherMac {
                shareOptions
            } else {
                Text("Opens tailremote.com in your browser.").foregroundStyle(.secondary)
            }
            if !feedback.isEmpty { Text(feedback).font(.callout) }
            Divider()
            HStack {
                if destination == .thisMac {
                    Button("Don’t Suggest Again") { suggest = false; dismiss() }
                        .buttonStyle(.link).help("Restore this suggestion in Settings → General")
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Get TailRemote Server ↗") {
                        if NSWorkspace.shared.open(website) { dismiss() }
                        else { feedback = "Open https://tailremote.com/ in your browser." }
                    }.keyboardShortcut(.defaultAction)
                } else {
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
        }.padding(24).frame(width: 480)
    }

    private var shareOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: website.absoluteString).textSelection(.enabled).font(.body.monospaced())
            HStack {
                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    feedback = pasteboard.setString(website.absoluteString, forType: .string)
                        ? "Link copied." : "Select the link above to copy it."
                } label: { Label("Copy Link", systemImage: "doc.on.doc") }
                Button {
                    let items = [website as NSURL]
                    guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: items) else {
                        feedback = "AirDrop is unavailable. Copy the link or choose Share."
                        return
                    }
                    feedback = ""
                    service.perform(withItems: items)
                } label: { Label("AirDrop", systemImage: "wave.3.up") }
                ShareLink(item: website) { Label("Share", systemImage: "square.and.arrow.up") }
            }
            Text("Only the public link is shared.").font(.caption).foregroundStyle(.secondary)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }
}
