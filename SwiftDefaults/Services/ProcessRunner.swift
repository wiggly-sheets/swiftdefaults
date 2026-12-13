import Foundation

/// One child process, run off the main actor. Callers keep their own error wrapping.
enum ProcessRunner {
    /// Runs `executable` with `arguments` and returns the exit status and merged output.
    static func run(executable: URL, arguments: [String]) async throws -> (status: Int32, output: String) {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            // Drain before reaping: a child that outfills the pipe buffer blocks in write(),
            // so waitUntilExit() first would never return.
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
        }.value
    }
}
