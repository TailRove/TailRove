import TailRoveCore
import Foundation
import Security
import CoreServices

// Use the running viewer's designated requirement, never a
// certificate or an installer supplied by the update itself.
enum ViewerUpdate {
    #if PUBLIC_RELEASE
    static let identifier = "com.mriverodorta.TailRemoteClient"
    static let displayName = "TailRove"
    static let previousNames = ["TailRemote Client.app"]
    #else
    static let identifier = "local.tailremoteclient.viewer"
    static let displayName = "TailRove Dev"
    static let previousNames = ["TailRove.app", "TailRemote Client.app"]
    #endif
    static let appName = displayName + ".app"

    // Always update the running path. Only the updated viewer can rename it
    // on normal startup, after the installer's launch check has finished.
    static func installation(running: URL, directories: [URL]) -> URL {
        for directory in directories {
            for name in [appName] + previousNames {
                let candidate = directory.appendingPathComponent(name, isDirectory: true)
                if running.standardizedFileURL == candidate.standardizedFileURL { return candidate }
            }
        }
        return directories[0].appendingPathComponent(appName, isDirectory: true)
    }

    static let installed: URL = {
        let system = URL(fileURLWithPath: "/Applications", isDirectory: true)
        var directories = [system]
        #if PUBLIC_RELEASE
        directories.append(FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true))
        #endif
        return installation(running: Bundle.main.bundleURL, directories: directories)
    }()

    private static func executable(_ info: [String: Any]?) -> String? {
        guard let name = info?["CFBundleExecutable"] as? String,
              name == "TailRove" || name == "TailRemoteClient" else { return nil }
        return name
    }

    static let checkArgument = "--check-viewer-build"
    static let build = Bundle.main.object(forInfoDictionaryKey: "ViewerBuildTime") as? Int ?? 0

    static func minimumSystem(_ text: String) -> OperatingSystemVersion? {
        let fields = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(fields.count) else { return nil }
        var values = [Int]()
        for field in fields {
            guard let value = Int(field), value >= 0, String(value) == field else { return nil }
            values.append(value)
        }
        guard values[0] > 0 else { return nil }
        values += [0, 0]
        return .init(majorVersion: values[0], minorVersion: values[1], patchVersion: values[2])
    }

    static func verify(_ url: URL, using requirement: SecRequirement) throws -> Int {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures)
        guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
              let code, SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else {
            throw ViewerError("This copy is damaged or signed by a different identity.")
        }
        let data = try Data(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        guard info?["CFBundleIdentifier"] as? String == identifier,
              executable(info) != nil else {
            throw ViewerError("Choose a signed TailRove app.")
        }
        if let raw = info?["LSMinimumSystemVersion"] {
            guard let minimum = raw as? String, let required = minimumSystem(minimum) else {
                throw ViewerError("This build has an invalid macOS requirement.")
            }
            guard ProcessInfo.processInfo.isOperatingSystemAtLeast(required) else {
                throw ViewerError("This build needs macOS " + minimum + " or later.")
            }
        }
        return info?["ViewerBuildTime"] as? Int ?? 0
    }

    static func install(_ candidate: URL) throws {
        guard Bundle.main.bundleURL.standardizedFileURL == installed else {
            throw ViewerError("Open the copy in Applications to install updates.")
        }
        try replace(candidate, at: installed, using: runningRule(), launch: checkLaunch)
        LSRegisterURL(installed as CFURL, true)
    }

    static func runningRule() throws -> SecRequirement {
        var running: SecCode?
        var source: SecStaticCode?
        var rule: SecRequirement?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCopyStaticCode(running, [], &source) == errSecSuccess, let source,
              SecCodeCopyDesignatedRequirement(source, [], &rule) == errSecSuccess, let rule else {
            throw ViewerError("Cannot verify the running viewer.")
        }
        return rule
    }

    // Two installations in one Applications directory can have the same build.
    static func recovery(_ installed: URL, build: Int) -> URL {
        installed.deletingLastPathComponent()
            .appendingPathComponent(".TailRove-Recovery-\(installed.lastPathComponent)-\(build)", isDirectory: true)
    }

    static func oldRecovery(_ installed: URL, build: Int) -> URL {
        installed.deletingLastPathComponent()
            .appendingPathComponent(".TailRemoteClient-Recovery-\(build)", isDirectory: true)
    }

    static func checkLaunch(_ url: URL, _ build: Int) -> Bool {
        let probe = Process()
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let name = executable(info) else { return false }
        probe.executableURL = url.appendingPathComponent("Contents/MacOS").appendingPathComponent(name)
        probe.arguments = [checkArgument, String(build)]
        let finished = DispatchSemaphore(value: 0)
        probe.terminationHandler = { _ in finished.signal() }
        do { try probe.run() } catch { return false }
        guard finished.wait(timeout: .now() + 10) == .success else {
            if probe.isRunning { probe.terminate() }
            return false
        }
        return probe.terminationReason == .exit && probe.terminationStatus == 0
    }

    // The old release key can identify a predecessor for deletion only. Never use
    // it to authorize installation in the Developer ID viewer.
    private static func transitionPredecessor(_ app: URL, installed: URL, build: Int) -> SecRequirement? {
        #if PUBLIC_RELEASE
        guard let installedInfo = try? Data(contentsOf: installed.appendingPathComponent("Contents/Info.plist")),
              let installedDict = try? PropertyListSerialization.propertyList(from: installedInfo, format: nil) as? [String: Any],
              let hash = installedDict["ViewerPreviousSigner"] as? String,
              hash.count == 40, hash.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        var legacy: SecRequirement?
        let text = "identifier \"\(identifier)\" and certificate leaf = H\"\(hash)\""
        guard SecRequirementCreateWithString(text as CFString, [], &legacy) == errSecSuccess, let legacy,
              (try? verify(app, using: legacy)) == build - 1,
              let info = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let dict = try? PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
              dict["ViewerSigningTransition"] as? Bool == true else { return nil }
        return legacy
        #else
        return nil
        #endif
    }

    // Remove only verified predecessors, oldest first. A successful handoff may
    // cross once from the new recovery name to the original updater's name.
    static func confirm(_ installed: URL, build: Int, using rule: SecRequirement) throws {
        guard try verify(installed, using: rule) == build else { return }
        var next = build
        var expected = rule
        var crossed = false
        var chain = [(URL, URL, Int, SecRequirement)]()
        while next > 0 {
            let files = FileManager.default
            var folder = recovery(installed, build: next)
            if !files.fileExists(atPath: folder.path) { folder = oldRecovery(installed, build: next) }
            let backup = folder.appendingPathComponent(installed.lastPathComponent)
            guard files.fileExists(atPath: backup.path),
                  try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { break }
            var prior = try? verify(backup, using: expected)
            if prior == nil, !crossed, let previous = transitionPredecessor(backup, installed: installed, build: next) {
                expected = previous
                crossed = true
                prior = next - 1
            }
            guard let prior, prior > 0, prior < next else { break }
            chain.append((folder, backup, prior, expected))
            next = prior
        }
        for (folder, backup, prior, authority) in chain.reversed() {
            guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
                  try verify(backup, using: authority) == prior else { return }
            try FileManager.default.removeItem(at: backup)
            _ = rmdir(folder.path)
        }
    }

    static func didLaunch() {
        guard build > 0, Bundle.main.bundleURL.standardizedFileURL == installed else { return }
        try? confirm(installed, build: build, using: runningRule())
    }

    static func replace(_ candidate: URL, at destination: URL, using rule: SecRequirement,
                        launch: (URL, Int) -> Bool) throws {
        try replaceChecked(candidate, at: destination, currentRule: rule, candidateRule: rule, launch: launch)
    }

    #if SIGNING_TRANSITION
    // Only the one-shot migration executable can change signing identities.
    static func migrate(_ candidate: URL, at destination: URL, to target: SecRequirement,
                        launch: (URL, Int) -> Bool) throws {
        try replaceChecked(candidate, at: destination, currentRule: runningRule(), candidateRule: target, launch: launch)
    }
    #endif

    private static func replaceChecked(_ candidate: URL, at destination: URL, currentRule rule: SecRequirement,
                               candidateRule: SecRequirement, launch: (URL, Int) -> Bool) throws {
        let files = FileManager.default
        let exists = files.fileExists(atPath: destination.path)
        let current = exists ? try verify(destination, using: rule) : 0
        let newer = try verify(candidate, using: candidateRule)
        guard newer > current else { throw ViewerError("Select a newer build of TailRove.") }
        let folder = recovery(destination, build: newer)
        guard mkdir(folder.path, 0o700) == 0 else {
            throw ViewerError("Cannot create the recovery folder. Check " + folder.path)
        }
        let copy = folder.appendingPathComponent(destination.lastPathComponent)
        var keep = false
        var removeCandidate = true
        defer {
            if !keep {
                // Never recursively delete the recovery directory. Other files
                // can arrive during the launch check, including a failed launch.
                if removeCandidate { try? files.removeItem(at: copy) }
                _ = rmdir(folder.path)
            }
        }
        try files.copyItem(at: candidate, to: copy)
        guard try verify(copy, using: candidateRule) == newer,
              try !exists || verify(destination, using: rule) == current,
              renamex_np(copy.path, destination.path, UInt32(exists ? RENAME_SWAP : RENAME_EXCL)) == 0 else {
            throw ViewerError("Cannot replace the installed viewer. Check Applications permissions.")
        }
        removeCandidate = false
        keep = exists
        guard launch(destination, newer) else {
            guard (try? verify(destination, using: candidateRule)) == newer,
                  (!exists || (try? verify(copy, using: rule)) == current),
                  renamex_np(destination.path, copy.path, UInt32(exists ? RENAME_SWAP : RENAME_EXCL)) == 0 else {
                throw ViewerError("Cannot undo update. Check " + folder.path)
            }
            removeCandidate = true
            keep = false
            throw ViewerError("The launch check failed. The update was undone.")
        }
    }
}
