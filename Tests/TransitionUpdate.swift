import TailRoveCore
import CryptoKit
import Foundation
import Security

// Compile against each supported original updater, then against the new one.
// The only network fixture is GitHub metadata. DMGs and app signatures are real.
@main enum TransitionUpdate {
    static func main() {
        do { try run() } catch { print("FAILED: " + error.localizedDescription); exit(1) }
    }

    static func run() throws {
        let args = CommandLine.arguments
        let app = URL(fileURLWithPath: args[1], isDirectory: true)
        let folder = URL(fileURLWithPath: args[2], isDirectory: true)
        let before = args[3], version = args[4]
        guard app.deletingLastPathComponent().lastPathComponent.hasPrefix("TailRove-trial.") &&
            app.deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath().path ==
            URL(fileURLWithPath: "/private/tmp").resolvingSymlinksInPath().path else {
            throw ViewerError("Only disposable installations can be tested.")
        }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(args[5] as CFString, [], &requirement) == errSecSuccess,
              let rule = requirement else { throw ViewerError("Invalid test rule.") }
        let base = "TailRove-" + version + "-arm64"
        let names = [base + ".dmg", base + "-notarized.dmg"]
        let data = try names.map { try Data(contentsOf: folder.appendingPathComponent($0)) }
        #if NEW_VIEWER
        let owner = "TailRove"
        #else
        let owner = "mriverodorta"
        #endif
        let assets: [[String: Any]] = names.enumerated().map { i, name in
            let sha = SHA256.hash(data: data[i]).map { String(format: "%02x", $0) }.joined()
            return ["state": "uploaded", "size": data[i].count, "digest": "sha256:" + sha,
                    "browser_download_url": "https://github.com/\(owner)/TailRove/releases/download/v" + version + "/" + name]
        }
        func parse(_ items: [[String: Any]]) throws -> GitHubRelease? {
            let offer: [String: Any] = ["tag_name": "v" + version, "draft": false, "prerelease": false, "assets": items]
            return try GitHubRelease.parse(JSONSerialization.data(withJSONObject: offer), current: before)
        }
        #if NEW_VIEWER
        let index = 1
        #else
        let index = 0
        #endif
        guard let offer = try parse(assets), offer.image.lastPathComponent == names[index],
              (try? parse([assets[1-index]])) == nil, (try? parse(assets + assets)) == nil else {
            throw ViewerError("Missing, ambiguous or incorrect channel.")
        }
        let current = try ViewerUpdate.verify(app, using: rule)
        try offer.validate(data[index])
        #if NEW_VIEWER
        guard try ReleaseImage.version(at: app) == version, ViewerUpdate.checkLaunch(app, current) else {
            throw ViewerError("Final viewer failed launch.")
        }
        let recovery = ViewerUpdate.recovery(app, build: current)
        let original = ViewerUpdate.oldRecovery(app, build: current - 1)
        let other = ViewerUpdate.recovery(app.deletingLastPathComponent().appendingPathComponent(
            app.lastPathComponent == "TailRove.app" ? "TailRemote Client.app" : "TailRove.app"), build: current)
        let files = FileManager.default
        guard recovery != other, files.fileExists(atPath: recovery.path), files.fileExists(atPath: original.path) else {
            throw ViewerError("Missing rollback chain or collision.")
        }
        try ViewerUpdate.confirm(app, build: current, using: rule)
        guard !files.fileExists(atPath: recovery.path), !files.fileExists(atPath: original.path) else {
            throw ViewerError("Retained a migration backup.")
        }
        print("Apple-only routing, launch and both recovery generations passed")
        #else
        guard try ReleaseImage.version(at: app) == before else { throw ViewerError("Wrong baseline.") }
        let direct = GitHubRelease(version: version, notes: "", size: data[1].count,
                                   digest: SHA256.hash(data: data[1]).map { String(format: "%02x", $0) }.joined())
        guard (try? ReleaseImage.stage(data[1], for: direct, installed: app, rule: rule)) == nil else {
            throw ViewerError("Skipped signing migration.")
        }
        var changed = data[0]
        changed[4096] ^= 1
        guard (try? offer.validate(changed)) == nil else { throw ViewerError("Accepted changed data.") }
        let image = try ReleaseImage.stage(data[0], for: offer, installed: app, rule: rule)
        try ViewerUpdate.replace(image.candidate, at: app, using: rule, launch: ViewerUpdate.checkLaunch)
        guard try ViewerUpdate.verify(app, using: rule) > current,
              try ReleaseImage.version(at: app) == version else { throw ViewerError("Bridge installation failed.") }
        print(before + " accepted transition only")
        #endif
    }
}
