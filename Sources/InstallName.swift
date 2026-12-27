import CoreServices
import Foundation
import Security
import TailRoveCore

extension ViewerUpdate {
    // Older updaters reopen the exact path they replaced. Only the new viewer
    // knows about the rename. Run before SwiftUI, login services or sessions start.
    static func adoptTailRoveName() throws {
        let app = Bundle.main.bundleURL.standardizedFileURL
        guard app == installed, previousNames.contains(app.lastPathComponent),
              let rule = try? runningRule() else { return }
        try renameLegacy(app, build: build, using: rule) { target in
            LSRegisterURL(target as CFURL, true)
            restartAtNewPath(target)
            // execv only returns on failure. Re-register the restored path below.
        }
        LSRegisterURL(app as CFURL, true)
    }

    static func renameLegacy(_ app: URL, build: Int, using rule: SecRequirement,
                             restart: ((URL) -> Void)?) throws {
        let target = app.deletingLastPathComponent().appendingPathComponent(appName, isDirectory: true)
        var source = stat()
        var entry = stat()
        func unused(_ url: URL) -> Bool { lstat(url.path, &entry) != 0 && errno == ENOENT }
        guard build > 0, previousNames.contains(app.lastPathComponent),
              app.resolvingSymlinksInPath().path == app.path,
              lstat(app.path, &source) == 0, source.st_uid == geteuid(),
              unused(target), unused(recovery(target, build: build)),
              (try? verify(app, using: rule)) == build else { return }

        // The signing transition can leave two verified predecessors under the
        // old name. Finish that chain before switching the recovery namespace.
        guard (try? confirm(app, build: build, using: rule)) != nil,
              unused(recovery(app, build: build)), unused(oldRecovery(app, build: build)),
              lstat(app.path, &entry) == 0, entry.st_dev == source.st_dev, entry.st_ino == source.st_ino,
              renamex_np(app.path, target.path, UInt32(RENAME_EXCL)) == 0 else { return }

        func sameBundle() -> Bool {
            lstat(target.path, &entry) == 0 && entry.st_dev == source.st_dev && entry.st_ino == source.st_ino
        }
        if sameBundle(), (try? verify(target, using: rule)) == build {
            // The development installer has no running viewer to restart.
            guard let restart else { return }
            restart(target)
        }
        guard sameBundle(), renamex_np(target.path, app.path, UInt32(RENAME_EXCL)) == 0 else {
            throw ViewerError("Open \(appName) in Applications. The original filename is no longer available.")
        }
    }

    // Refresh Bundle.main and all resource URLs without starting a second
    // viewer. Keep the original launch arguments and process ID.
    static func restartAtNewPath(_ target: URL) {
        let executable = target.appendingPathComponent("Contents/MacOS/TailRove").path
        executable.withCString { path in
            var args = Array(UnsafeBufferPointer(start: CommandLine.unsafeArgv, count: Int(CommandLine.argc) + 1))
            args[0] = UnsafeMutablePointer(mutating: path)
            _ = execv(path, args)
        }
    }
}
