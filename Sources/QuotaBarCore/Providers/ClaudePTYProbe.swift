import Darwin
import Foundation

public enum ClaudeUsageTextParser {
    public static func parse(rawOutput: String, fetchedAt: Date = Date()) -> ProviderSnapshot {
        let cleaned = TextSanitizer.stripANSI(rawOutput)
        let lines = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        let lower = cleaned.lowercased()
        if lower.contains("select login method") || lower.contains("claude.ai/oauth") || lower.contains("not logged in") || lower.contains("please run /login") {
            return ProviderSnapshot(
                provider: .claude,
                status: .authRequired,
                sourceLabel: "Manual /usage",
                statusMessage: "Claude Code requires login. Run `claude` in Terminal to authenticate first.",
                fetchedAt: fetchedAt,
                rawDiagnostic: cleaned
            )
        }

        var windows: [QuotaWindow] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let lowerLine = line.lowercased()

            if let match = matchWindowHeader(lowerLine) {
                // Inspect this line and up to the next 4 lines for percentage + reset info.
                let block = lines[i..<min(lines.count, i + 5)].joined(separator: " | ")
                if let usedFraction = extractUsedFractionFromText(block) {
                    let resetDate = extractResetDateFromText(block, reference: fetchedAt)
                    let resetLabel = resetDate == nil ? extractResetTextLabel(block) : nil
                    if !windows.contains(where: { $0.id == match.id }) {
                        windows.append(QuotaWindow(
                            id: match.id,
                            label: match.label,
                            kind: match.kind,
                            usedFraction: usedFraction,
                            resetsAt: resetDate,
                            resetTextOverride: resetLabel
                        ))
                    }
                }
            }
            i += 1
        }

        if !windows.isEmpty {
            return ProviderSnapshot(
                provider: .claude,
                status: .ready,
                sourceLabel: "Manual /usage",
                planLabel: "Claude Subscription",
                windows: windows,
                fetchedAt: fetchedAt,
                rawDiagnostic: cleaned
            )
        }

        if lower.contains("this folder isn't trusted") || lower.contains("quick safety check") {
            return ProviderSnapshot(
                provider: .claude,
                status: .error,
                sourceLabel: "Manual /usage",
                statusMessage: "Claude Code asked to trust its probe folder. Click Refresh /usage once more, or send a message in Claude Code (StatusLine live).",
                fetchedAt: fetchedAt,
                rawDiagnostic: cleaned
            )
        }

        return ProviderSnapshot(
            provider: .claude,
            status: .error,
            sourceLabel: "Manual /usage",
            statusMessage: "Could not detect session/weekly percentages in Claude `/usage` output. Check Diagnostics for raw capture.",
            fetchedAt: fetchedAt,
            rawDiagnostic: cleaned
        )
    }

    private struct HeaderMatch {
        let id: String
        let label: String
        let kind: WindowKind
    }

    private static func matchWindowHeader(_ lowerLine: String) -> HeaderMatch? {
        if lowerLine.contains("current session") || lowerLine.contains("5-hour") || lowerLine.contains("5 hour") {
            return HeaderMatch(id: "five_hour", label: "5-Hour Session", kind: .session)
        }
        if lowerLine.contains("current week") && lowerLine.contains("sonnet") {
            return HeaderMatch(id: "seven_day_sonnet", label: "Weekly (Sonnet)", kind: .pool)
        }
        if lowerLine.contains("current week") && lowerLine.contains("opus") {
            return HeaderMatch(id: "seven_day_opus", label: "Weekly (Opus)", kind: .pool)
        }
        if lowerLine.contains("current week") || lowerLine.contains("7-day") || lowerLine.contains("weekly") {
            return HeaderMatch(id: "seven_day", label: "7-Day Weekly", kind: .weekly)
        }
        return nil
    }

    private static func extractUsedFractionFromText(_ text: String) -> Double? {
        let nsText = text as NSString
        if let regex = try? NSRegularExpression(pattern: #"(\d{1,3}(?:\.\d+)?)\s*%\s*(used|consumed|left|remaining)?"#, options: [.caseInsensitive]) {
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
            for match in matches {
                guard match.numberOfRanges >= 2 else { continue }
                let numStr = nsText.substring(with: match.range(at: 1))
                guard let pct = Double(numStr), pct >= 0, pct <= 100 else { continue }
                let qualifier = match.numberOfRanges >= 3 && match.range(at: 2).location != NSNotFound
                    ? nsText.substring(with: match.range(at: 2)).lowercased()
                    : "used"
                if qualifier == "left" || qualifier == "remaining" {
                    return min(max(1.0 - pct / 100.0, 0.0), 1.0)
                }
                return min(max(pct / 100.0, 0.0), 1.0)
            }
        }
        return nil
    }

    private static func extractResetDateFromText(_ text: String, reference: Date) -> Date? {
        let nsText = text as NSString
        if let relRegex = try? NSRegularExpression(
            pattern: #"resets?\s+in\s+(?:(\d+)\s*d(?:ays?)?\s*)?(?:(\d+)\s*h(?:ours?|r)?\s*)?(?:(\d+)\s*m(?:in(?:utes?)?)?)?"#,
            options: [.caseInsensitive]
        ), let match = relRegex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)) {
            let days = intGroup(match, 1, in: nsText) ?? 0
            let hours = intGroup(match, 2, in: nsText) ?? 0
            let mins = intGroup(match, 3, in: nsText) ?? 0
            let total = TimeInterval(days * 86_400 + hours * 3600 + mins * 60)
            if total > 0 {
                return reference.addingTimeInterval(total)
            }
        }
        return nil
    }

    private static func extractResetTextLabel(_ text: String) -> String? {
        let nsText = text as NSString
        if let regex = try? NSRegularExpression(pattern: #"(Resets?[^|\n]{2,48})"#, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)) {
            return nsText.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private static func intGroup(_ match: NSTextCheckingResult, _ index: Int, in text: NSString) -> Int? {
        guard index < match.numberOfRanges else { return nil }
        let range = match.range(at: index)
        guard range.location != NSNotFound else { return nil }
        return Int(text.substring(with: range))
    }
}

public struct ClaudePTYProbe: Sendable {
    public let paths: AppPaths

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
    }

    /// Opt-in, bounded local PTY invocation of `claude` -> `/usage` -> `/exit`.
    /// Uses an isolated empty `0700` working directory under QuotaBar's App Support folder.
    public func probe(customClaudePath: String = "", timeout: TimeInterval = 22.0) async -> ProviderSnapshot {
        let now = Date()
        guard let claudeURL = CLIResolver.resolveClaude(customPath: customClaudePath) else {
            return ProviderSnapshot(
                provider: .claude,
                status: .cliMissing,
                sourceLabel: "Manual /usage",
                statusMessage: "Claude Code CLI (`claude`) not found. Install it or set its path in Settings.",
                fetchedAt: now
            )
        }

        let probeDir = paths.claudeProbeDirectory
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let snapshot = Self.runSyncPTYProbe(claudeURL: claudeURL, probeDir: probeDir, timeout: timeout)
                continuation.resume(returning: snapshot)
            }
        }
    }

    private static func runSyncPTYProbe(claudeURL: URL, probeDir: URL, timeout: TimeInterval) -> ProviderSnapshot {
        let now = Date()
        var masterFD: Int32 = -1
        var slaveFD: Int32 = -1
        var winSize = winsize(ws_row: 40, ws_col: 120, ws_xpixel: 0, ws_ypixel: 0)

        guard openpty(&masterFD, &slaveFD, nil, nil, &winSize) == 0 else {
            return ProviderSnapshot(
                provider: .claude,
                status: .error,
                sourceLabel: "Manual /usage",
                statusMessage: "Failed to allocate local PTY for Claude `/usage`.",
                fetchedAt: now
            )
        }

        defer {
            if masterFD >= 0 { close(masterFD) }
            if slaveFD >= 0 { close(slaveFD) }
        }

        let flags = fcntl(masterFD, F_GETFL)
        if flags >= 0 {
            _ = fcntl(masterFD, F_SETFL, flags | O_NONBLOCK)
        }

        // Persistent empty 0700 directory owned by QuotaBar (contains zero user files/code).
        try? FileManager.default.createDirectory(at: probeDir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: probeDir.path)

        let process = Process()
        process.executableURL = claudeURL
        process.arguments = []
        process.currentDirectoryURL = probeDir
        var env = CLIResolver.augmentedEnvironment()
        env["TERM"] = "xterm-256color"
        env["NO_COLOR"] = "1"
        process.environment = env

        let slaveHandle = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: false)
        process.standardInput = slaveHandle
        process.standardOutput = slaveHandle
        process.standardError = slaveHandle

        do {
            try process.run()
        } catch {
            return ProviderSnapshot(
                provider: .claude,
                status: .error,
                sourceLabel: "Manual /usage",
                statusMessage: "Failed to start `claude`: \(error.localizedDescription)",
                fetchedAt: now
            )
        }

        close(slaveFD)
        slaveFD = -1

        func writePTY(_ string: String) {
            _ = string.withCString { ptr in
                write(masterFD, ptr, strlen(ptr))
            }
        }

        defer {
            if process.isRunning {
                writePTY("\u{1B}")
                usleep(100_000)
                writePTY("/exit\r")
                usleep(180_000)
                if process.isRunning {
                    process.terminate()
                    usleep(250_000)
                }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
            process.waitUntilExit()
        }

        let deadline = Date().addingTimeInterval(timeout)
        var captured = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var handledTrustDialog = false
        var trustHandledAt: Date?
        var sentUsageCommand = false
        var sentUsageConfirm = false
        var usageSentAt: Date?

        while Date() < deadline {
            var pfd = pollfd(fd: masterFD, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, 150)
            if ready > 0 && (pfd.revents & Int16(POLLIN)) != 0 {
                let n = read(masterFD, &buffer, buffer.count)
                if n > 0 {
                    captured.append(contentsOf: buffer[0..<n])
                }
            }

            let text = TextSanitizer.stripANSI(String(data: captured, encoding: .utf8) ?? "")
            let lower = text.lowercased()

            if lower.contains("select login method") || lower.contains("please run /login") {
                return ClaudeUsageTextParser.parse(rawOutput: text, fetchedAt: Date())
            }

            // Wait until the FULL trust dialog finishes rendering ("Yes, I trust this folder" + "Enter to confirm")
            // before sending Down Arrow + Enter, so partial chunks never trigger an early Enter on "No, exit".
            if !handledTrustDialog && lower.contains("yes, i trust this folder") && lower.contains("enter to confirm") {
                handledTrustDialog = true
                trustHandledAt = Date()
                usleep(250_000)
                if lower.contains("no, exit") {
                    writePTY("\u{1B}[B")
                    usleep(300_000)
                }
                writePTY("\r")
                continue
            }

            // Do not send /usage while the trust prompt is still being rendered.
            let showingUnresolvedTrust = !handledTrustDialog && (lower.contains("quick safety check") || lower.contains("yes, i trust this folder") || lower.contains("no, exit"))

            let readyForUsage: Bool
            if showingUnresolvedTrust {
                readyForUsage = false
            } else if let handledAt = trustHandledAt {
                readyForUsage = Date().timeIntervalSince(handledAt) > 2.0 && (lower.contains("? for shortcuts") || lower.contains("try \"") || lower.contains("shift+tab") || Date().timeIntervalSince(handledAt) > 4.0)
            } else {
                readyForUsage = lower.contains("? for shortcuts") || lower.contains("try \"") || lower.contains("shift+tab") || Date().timeIntervalSince(now) > 3.5
            }

            if !sentUsageCommand && readyForUsage {
                sentUsageCommand = true
                usageSentAt = Date()
                writePTY("/usage")
                usleep(400_000)
                writePTY("\r")
            }

            // In Ink slash-autocomplete, a second Enter may be needed if the first only highlighted `/usage`.
            if sentUsageCommand && !sentUsageConfirm, let sentAt = usageSentAt, Date().timeIntervalSince(sentAt) > 1.2 {
                let candidate = ClaudeUsageTextParser.parse(rawOutput: text, fetchedAt: Date())
                if candidate.status != .ready {
                    sentUsageConfirm = true
                    writePTY("\r")
                }
            }

            if let sentAt = usageSentAt, Date().timeIntervalSince(sentAt) > 1.2 {
                let candidate = ClaudeUsageTextParser.parse(rawOutput: text, fetchedAt: Date())
                if candidate.status == .ready && candidate.windows.count >= 2 {
                    return candidate
                }
                if candidate.status == .ready && Date().timeIntervalSince(sentAt) > 4.0 {
                    return candidate
                }
            }

            if !process.isRunning {
                break
            }
        }

        let finalRaw = String(data: captured, encoding: .utf8) ?? ""
        return ClaudeUsageTextParser.parse(rawOutput: finalRaw, fetchedAt: Date())
    }
}
