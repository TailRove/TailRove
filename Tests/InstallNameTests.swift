import Foundation
import TailRoveCore

// Runs only inside the disposable signed fixture created by scripts/build.sh.
@main enum InstallNameTests {
    static func main() throws {
        let app = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let folder = app.deletingLastPathComponent()
        guard folder.lastPathComponent.hasPrefix("TailRove-build."),
              folder.deletingLastPathComponent().resolvingSymlinksInPath().path == URL(fileURLWithPath: "/private/tmp").resolvingSymlinksInPath().path else {
            throw ViewerError("Expected a disposable viewer.")
        }
        #if PUBLIC_RELEASE
        let expected = "TailRove.app"
        #else
        let expected = "TailRove Dev.app"
        #endif
        let old = folder.appendingPathComponent("TailRemote Client.app", isDirectory: true)
        let new = folder.appendingPathComponent(expected, isDirectory: true)
        guard ViewerUpdate.installation(running: folder, directories: [folder]) == new,
              ViewerUpdate.installation(running: new, directories: [folder]) == new else {
            throw ViewerError("Unexpected installation name.")
        }
        let files = FileManager.default
        let rule = try ViewerUpdate.runningRule()
        let build = ViewerUpdate.build
        guard build > 0, try ViewerUpdate.verify(app, using: rule) == build else {
            throw ViewerError("Expected the signed test viewer.")
        }
        let pid = folder.appendingPathComponent("original-pid")
        if app == new {
            guard !files.fileExists(atPath: old.path),
                  CommandLine.arguments.last == "test-argument",
                  try String(contentsOf: pid, encoding: .utf8) == String(getpid()),
                  Bundle.main.executableURL?.resolvingSymlinksInPath().path == new.appendingPathComponent("Contents/MacOS/TailRove").path else {
                throw ViewerError("Failed to resume from the renamed app.")
            }
            try ViewerUpdate.renameLegacy(app, build: build, using: rule) { _ in fatalError("Repeated rename") }
            #if !PUBLIC_RELEASE
            let scratch = folder.appendingPathComponent("migration", isDirectory: true)
            try files.createDirectory(at: scratch, withIntermediateDirectories: false)
            let original = scratch.appendingPathComponent("TailRove.app", isDirectory: true)
            try files.copyItem(at: new, to: original)
            try ViewerUpdate.renameLegacy(original, build: build, using: rule, restart: nil)
            guard !files.fileExists(atPath: original.path),
                  try ViewerUpdate.verify(scratch.appendingPathComponent(expected), using: rule) == build else {
                throw ViewerError("Failed to adopt the previous development name.")
            }
            #endif
            print(expected + " legacy filename, collision handling, rollback and same-process restart passed")
            return
        }
        guard app == old else { throw ViewerError("Unexpected fixture path.") }
        try String(getpid()).write(to: pid, atomically: true, encoding: .utf8)
        func expectSkip(_ url: URL, _ number: Int) throws {
            try ViewerUpdate.renameLegacy(url, build: number, using: rule) { _ in fatalError("Unsafe rename") }
            guard try ViewerUpdate.verify(old, using: rule) == build else { throw ViewerError("Changed original app") }
        }
        try expectSkip(old, build + 1)
        try files.createDirectory(at: new, withIntermediateDirectories: false)
        try expectSkip(old, build)
        try files.removeItem(at: new)
        try files.createSymbolicLink(at: new, withDestinationURL: folder.appendingPathComponent("missing"))
        try expectSkip(old, build)
        guard try files.destinationOfSymbolicLink(atPath: new.path).hasSuffix("missing") else {
            throw ViewerError("Changed existing link.")
        }
        try files.removeItem(at: new)
        for backup in [ViewerUpdate.recovery(old, build: build), ViewerUpdate.recovery(new, build: build),
                       ViewerUpdate.oldRecovery(old, build: build)] {
            try files.createDirectory(at: backup, withIntermediateDirectories: false)
            try expectSkip(old, build)
            try files.removeItem(at: backup)
        }
        var attempted = false
        try ViewerUpdate.renameLegacy(old, build: build, using: rule) { target in
            attempted = target == new && !files.fileExists(atPath: old.path)
            // Simulate execv failing.
        }
        guard attempted, try ViewerUpdate.verify(old, using: rule) == build else {
            throw ViewerError("Failed to restore the original app.")
        }
        try ViewerUpdate.renameLegacy(old, build: build, using: rule, restart: ViewerUpdate.restartAtNewPath)
        throw ViewerError("Did not resume from the renamed viewer.")
    }
}
