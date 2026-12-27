// One-shot updater for the original public signing identity. Never link this
// entry point into the Developer ID viewer. The signed bundle fixes the entire
// payload, its digest, version, build, signing identity and destination.
import AppKit
import CryptoKit
import Security
import TailRoveCore

@main enum SigningTransition {
    static func require(_ value: Bool, _ message: String) throws {
        if !value { throw ViewerError(message) }
    }

    static func value(_ key: String) throws -> String {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String, !value.isEmpty else {
            throw ViewerError("Missing signed transition metadata.")
        }
        return value
    }

    static func tool(_ path: String, _ args: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        try process.run()
        guard done.wait(timeout: .now() + 90) == .success else {
            if process.isRunning { process.terminate() }
            throw ViewerError("The signing check timed out. Please try again.")
        }
        try require(process.terminationReason == .exit && process.terminationStatus == 0,
                    "macOS could not verify the Apple-signed update or open its disk image.")
    }

    static func stage(_ directory: URL, using target: SecRequirement) throws -> URL {
        let files = FileManager.default
        let image = directory.appendingPathComponent("Signed.dmg")
        let mount = directory.appendingPathComponent("Volume")
        let copy = directory.appendingPathComponent("TailRove.app")
        guard let payload = Bundle.main.url(forResource: "Signed", withExtension: "dmg") else {
            throw ViewerError("The signed update is missing.")
        }
        try files.copyItem(at: payload, to: image)
        let digest = SHA256.hash(data: try Data(contentsOf: image)).map { String(format: "%02x", $0) }.joined()
        try require(digest == value("ViewerImageDigest"), "The signed update has changed.")
        try tool("/usr/bin/codesign", ["--verify", "--strict", "-R=" + value("ViewerImageRule"), image.path])
        try tool("/usr/sbin/spctl", ["--assess", "--type", "open", "--context", "context:primary-signature", image.path])
        try tool("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen", "-quiet",
                                      "-mountpoint", mount.path, image.path])
        do {
            let app = mount.appendingPathComponent("TailRove.app", isDirectory: true)
            try require(ViewerUpdate.verify(app, using: target) == ViewerUpdate.build + 1,
                        "The Apple-signed build does not match this update.")
            try files.copyItem(at: app, to: copy)
        } catch {
            try? tool("/usr/bin/hdiutil", ["detach", "-quiet", mount.path])
            throw error
        }
        try tool("/usr/bin/hdiutil", ["detach", "-quiet", mount.path])
        try require(ViewerUpdate.verify(copy, using: target) == ViewerUpdate.build + 1,
                    "The staged update failed verification.")
        let data = try Data(contentsOf: copy.appendingPathComponent("Contents/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        try require(info?["ViewerReleaseVersion"] as? String == value("ViewerReleaseVersion"),
                    "The version does not match this update.")
        try tool("/usr/sbin/spctl", ["--assess", "--type", "execute", copy.path])
        return copy
    }

    static func install(_ here: URL, simulateFailure: Bool) throws {
        let original = try ViewerUpdate.runningRule()
        try require(ViewerUpdate.verify(here, using: original) == ViewerUpdate.build && ViewerUpdate.build > 0,
                    "The installed transition has changed.")
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(try value("ViewerApplicationRule") as CFString, [], &requirement) == errSecSuccess,
              let requirement else { throw ViewerError("Invalid Apple signing requirement.") }
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("TailRove-signing-" + UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
            if !files.fileExists(atPath: folder.appendingPathComponent("Volume").path) {
                try? files.removeItem(at: folder)
            }
        }
        let staged = try stage(folder, using: requirement)
        // Keep the complete rollback chain until the new viewer actually starts.
        try ViewerUpdate.migrate(staged, at: here, to: requirement) { url, build in
            !simulateFailure && ViewerUpdate.checkLaunch(url, build)
        }
    }

    @MainActor static func main() async {
        let args = CommandLine.arguments
        if args.dropFirst().first == ViewerUpdate.checkArgument {
            guard args.count == 3, ViewerUpdate.build > 0, Int(args[2]) == ViewerUpdate.build,
                  Bundle.main.url(forResource: "Signed", withExtension: "dmg") != nil else { exit(1) }
            return
        }
        let here = Bundle.main.bundleURL.standardizedFileURL
        // Tests run exactly this binary in a disposable directory. No command
        // line option can supply a path, signing rule, payload or downgrade.
        let trial = here.deletingLastPathComponent().lastPathComponent.hasPrefix("TailRove-trial.") &&
            here.deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath().path ==
            URL(fileURLWithPath: "/private/tmp").resolvingSymlinksInPath().path &&
            ["--trial", "--trial-rollback"].contains(args.dropFirst().first ?? "")
        do {
            try require(trial || here == ViewerUpdate.installed,
                        "Use Check for Updates in your installed viewer, or download the notarized app from tailrove.com.")
            try install(here, simulateFailure: trial && args[1] == "--trial-rollback")
        } catch {
            if trial {
                print(error.localizedDescription)
                exit(error.localizedDescription.contains("update was undone") ? 12 : 1)
            }
            let alert = NSAlert()
            alert.messageText = "TailRove could not finish updating"
            alert.informativeText = error.localizedDescription + " Reopen TailRove to retry. The previous copy remains in the recovery folder."
            alert.runModal()
            exit(1)
        }
        if trial { return }
        LSRegisterURL(here as CFURL, true)
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        do { _ = try await NSWorkspace.shared.openApplication(at: here, configuration: config) }
        catch {
            let alert = NSAlert()
            alert.messageText = "Open TailRove from Applications"
            alert.informativeText = "The update is installed. macOS could not reopen the viewer automatically."
            alert.runModal()
        }
    }
}
