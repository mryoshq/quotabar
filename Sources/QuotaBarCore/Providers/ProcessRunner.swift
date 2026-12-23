import Foundation

public struct CommandResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data
    public let timedOut: Bool

    public var stdoutString: String {
        String(data: stdout, encoding: .utf8) ?? ""
    }

    public var stderrString: String {
        String(data: stderr, encoding: .utf8) ?? ""
    }
}

public enum CLIResolver {
    public static func defaultSearchDirectories() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var dirs: [String] = []
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            dirs.append(contentsOf: envPath.split(separator: ":").map(String.init))
        }
        dirs.append(contentsOf: [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.antigravity/bin",
            "\(home)/.gemini/antigravity-cli/bin",
            "\(home)/.claude/local",
            "\(home)/.npm-global/bin",
            "\(home)/.bun/bin",
            "/usr/bin",
            "/bin"
        ])
        var seen = Set<String>()
        return dirs.filter { seen.insert($0).inserted }
    }

    public static func resolveAgy(customPath: String = "") -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extraCandidates = [
            "/Applications/Antigravity.app/Contents/Helpers/agy",
            "/Applications/Antigravity.app/Contents/Resources/app/bin/agy",
            "/Applications/Gemini.app/Contents/Helpers/agy",
            "\(home)/Applications/Antigravity.app/Contents/Helpers/agy"
        ]
        return resolveBinary(name: "agy", customPath: customPath, extraCandidates: extraCandidates)
    }

    public static func resolveClaude(customPath: String = "") -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extraCandidates = [
            "\(home)/.claude/local/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude"
        ]
        return resolveBinary(name: "claude", customPath: customPath, extraCandidates: extraCandidates)
    }

    public static func resolveBinary(
        name: String,
        customPath: String = "",
        extraCandidates: [String] = []
    ) -> URL? {
        let fm = FileManager.default
        let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let expanded = (trimmed as NSString).expandingTildeInPath
            if fm.isExecutableFile(atPath: expanded) {
                return URL(fileURLWithPath: expanded)
            }
        }

        for dir in defaultSearchDirectories() {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }

        for candidate in extraCandidates {
            if fm.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }
        return nil
    }

    public static func augmentedEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let combinedPath = defaultSearchDirectories().joined(separator: ":")
        env["PATH"] = combinedPath
        if env["HOME"] == nil {
            env["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
        }
        return env
    }
}

public enum ProcessRunner {
    public static func run(
        executable: URL,
        arguments: [String],
        currentDirectory: URL? = nil,
        timeout: TimeInterval = 15.0
    ) async throws -> CommandResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = executable
                process.arguments = arguments
                process.environment = CLIResolver.augmentedEnvironment()
                if let currentDirectory {
                    process.currentDirectoryURL = currentDirectory
                }

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                process.standardInput = FileHandle.nullDevice

                final class OutputBox: @unchecked Sendable {
                    let lock = NSLock()
                    var stdout = Data()
                    var stderr = Data()
                    var timedOut = false
                }
                let box = OutputBox()
                let readGroup = DispatchGroup()

                readGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    box.lock.lock()
                    box.stdout = data
                    box.lock.unlock()
                    readGroup.leave()
                }

                readGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    box.lock.lock()
                    box.stderr = data
                    box.lock.unlock()
                    readGroup.leave()
                }

                do {
                    try process.run()
                } catch {
                    try? stdoutPipe.fileHandleForWriting.close()
                    try? stderrPipe.fileHandleForWriting.close()
                    continuation.resume(throwing: error)
                    return
                }

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + timeout)
                timer.setEventHandler {
                    if process.isRunning {
                        box.lock.lock()
                        box.timedOut = true
                        box.lock.unlock()
                        process.terminate()
                        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                            if process.isRunning {
                                kill(process.processIdentifier, SIGKILL)
                            }
                        }
                    }
                }
                timer.resume()

                process.waitUntilExit()
                timer.cancel()
                readGroup.wait()

                box.lock.lock()
                let result = CommandResult(
                    exitCode: process.terminationStatus,
                    stdout: box.stdout,
                    stderr: box.stderr,
                    timedOut: box.timedOut
                )
                box.lock.unlock()
                continuation.resume(returning: result)
            }
        }
    }
}

public enum TextSanitizer {
    public static func stripANSI(_ text: String) -> String {
        var cleaned = text
        // 1. Replace horizontal cursor-positioning CSI sequences (CHA/CUF/CUP) with a space
        //    so Ink/TUI text like "\x1b[4GYes,\x1b[9GI\x1b[11Gtrust" preserves word boundaries.
        cleaned = cleaned.replacingOccurrences(
            of: #"\x1B\[\d*(?:;\d+)?[GCHf]"#,
            with: " ",
            options: .regularExpression
        )
        // 2. Strip OSC sequences (\x1b]...BEL/ST), remaining CSI sequences, charset & single-char escapes.
        let patterns = [
            #"\x1B\][^\x07\x1B]*(?:\x07|\x1B\\)"#,
            #"\x1B\[[0-?]*[ -/]*[@-~]"#,
            #"\x1B\([A-Za-z0-9]"#,
            #"\x1B[@-Z\\-_78]"#
        ]
        for pattern in patterns {
            cleaned = cleaned.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        cleaned = cleaned
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: #" {2,}"#, with: " ", options: .regularExpression)
        return cleaned
    }
}
