import TailRoveCore
import CoreServices
import Foundation
import Security

@main enum Install {
    static func main() {
        do {
            let source = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            var rule: SecRequirement?
            guard SecRequirementCreateWithString(CommandLine.arguments[2] as CFString, [], &rule) == errSecSuccess,
                  let rule else { throw ViewerError("Invalid signing requirement") }
            let destination = ViewerUpdate.installed
            let newer = try ViewerUpdate.verify(source, using: rule)
            guard source.lastPathComponent == ViewerUpdate.appName,
                  destination.lastPathComponent == ViewerUpdate.appName,
                  let info = Bundle(url: source)?.infoDictionary,
                  info["CFBundleName"] as? String == ViewerUpdate.displayName,
                  info["CFBundleDisplayName"] as? String == ViewerUpdate.displayName else {
                throw ViewerError("Unexpected development app name.")
            }
            if !FileManager.default.fileExists(atPath: destination.path) {
                // Only adopt a previous build signed with this local identity.
                for name in ViewerUpdate.previousNames {
                    let old = destination.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
                    guard let build = try? ViewerUpdate.verify(old, using: rule) else { continue }
                    guard newer > build else { throw ViewerError("Select a newer development build.") }
                    try ViewerUpdate.renameLegacy(old, build: build, using: rule, restart: nil)
                    guard try ViewerUpdate.verify(destination, using: rule) == build else {
                        throw ViewerError("Could not move the previous development build.")
                    }
                    break
                }
            }
            try ViewerUpdate.replace(source, at: destination, using: rule, launch: ViewerUpdate.checkLaunch)
            LSRegisterURL(destination as CFURL, true)
            print("Installed " + destination.path)
        } catch {
            fputs("Could not install viewer. " + error.localizedDescription + "\n", stderr)
            exit(1)
        }
    }
}
