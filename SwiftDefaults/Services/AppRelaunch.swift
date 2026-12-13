import Foundation

/// Relaunches apps whose settings the user just wrote. Only called from an explicit
/// click on the relaunch prompt; nothing here runs on its own.
enum AppRelaunch {
    private static let executableURL = URL(fileURLWithPath: "/usr/bin/killall")

    /// Asks the named apps to quit, all at once: each is an independent process.
    /// Apps macOS owns, such as the Dock and SystemUIServer, relaunch themselves.
    /// Returns the names that could not be relaunched, in the order given; an app that
    /// was not running counts as nothing to do.
    static func relaunch(_ apps: [String]) async -> [String] {
        let succeeded = await BatchExecutor.map(apps) { app -> Bool in
            guard isSafeName(app) else { return false }
            guard let (status, _) = try? await ProcessRunner.run(
                executable: executableURL,
                arguments: [app]
            ) else { return false }
            return status == 0 || status == 1
        }
        return zip(apps, succeeded).compactMap { app, ok in ok ? nil : app }
    }

    /// Prompt content for the settings just written: the apps their registry entries
    /// name, sorted, and whether any of them needs a logout instead of a relaunch.
    static func prompt(for touched: [DefaultSetting]) -> (apps: [String], needsLogout: Bool) {
        (Array(Set(touched.compactMap(\.appToRestart))).sorted(),
         touched.contains { $0.requiresRelaunch == true })
    }

    /// Names the apps and their side effects plainly; this text is the only warning
    /// before a process is asked to quit.
    static func message(apps: [String], needsLogout: Bool) -> String {
        var parts: [String] = []
        if !apps.isEmpty {
            let names = apps.map { $0 == "SystemUIServer" ? "SystemUIServer (menu bar)" : $0 }
            parts.append(
                "\(names.joined(separator: ", ")) must relaunch to pick up the new values. Open windows close, and unsaved work in those apps can be lost."
            )
        }
        if needsLogout {
            parts.append("Some changes take effect only after a logout or restart.")
        }
        return parts.joined(separator: "\n\n")
    }

    /// Registry app names are trusted bundled data, but a name still has to look like
    /// an app name before it reaches `killall`, so a hand-edited registry cannot pass
    /// flags or paths.
    private static func isSafeName(_ name: String) -> Bool {
        !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == " " || $0 == "." }
    }
}
