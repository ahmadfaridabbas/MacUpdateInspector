import Foundation

/// Runs command-line tools (used for Homebrew) off the main thread.
enum Shell {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private final class Buffer: @unchecked Sendable {
        var data = Data()
    }

    /// Throws `Failure` when the tool exits with a nonzero status, even if it printed output.
    /// Pass `acceptOutputOnFailure: true` only for read-only queries whose partial output is still usable.
    static func run(_ executable: String, _ arguments: [String], env extra: [String: String] = [:],
                    acceptOutputOnFailure: Bool = false) async throws -> String {
        try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments

            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            for (key, value) in extra { environment[key] = value }
            process.environment = environment

            let out = Pipe()
            let err = Pipe()
            process.standardOutput = out
            process.standardError = err
            try process.run()

            // Read stderr on another thread so a full pipe can never block the process.
            let errBuffer = Buffer()
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                errBuffer.data = err.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            let outData = out.fileHandleForReading.readDataToEndOfFile()
            group.wait()
            process.waitUntilExit()

            let output = String(decoding: outData, as: UTF8.self)
            let status = process.terminationStatus
            if status != 0 {
                if acceptOutputOnFailure && !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return output
                }
                let stderr = String(decoding: errBuffer.data, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let tool = (executable as NSString).lastPathComponent
                throw Failure(message: stderr.isEmpty
                    ? "\(tool) exited with status \(status)."
                    : stderr)
            }
            return output
        }.value
    }
}
