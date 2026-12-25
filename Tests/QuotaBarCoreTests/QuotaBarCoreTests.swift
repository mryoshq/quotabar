import Foundation
import Testing
@testable import QuotaBarCore

@Suite("QuotaBarCore Parser & Lifecycle Tests")
struct QuotaBarCoreTests {

    @Test("Parses official agy usage --json envelope with untouched sentinel timestamp")
    func parsesOfficialAgyUsageEnvelope() {
        let now = ISO8601DateFormatter().date(from: "2026-12-23T14:00:00Z")!
        let json = """
        \u{1B}[32mFetching quota...\u{1B}[0m
        {
          "command": {
            "status": "SUCCESS",
            "data": {
              "plan": "Google AI Pro",
              "groups": [
                {
                  "id": "gemini-4",
                  "description": "Gemini 4 Models",
                  "buckets": [
                    {
                      "id": "primary-5h",
                      "remaining_fraction": 0.725,
                      "reset_time": "2026-12-23T16:30:00Z"
                    },
                    {
                      "id": "weekly-7d",
                      "remaining_fraction": 1.0,
                      "reset_time": "1970-01-01T00:00:00Z"
                    }
                  ]
                },
                {
                  "id": "third-party",
                  "description": "Third-Party Models",
                  "buckets": [
                    {
                      "id": "shared-pool",
                      "remaining_fraction": 0.18,
                      "reset_time": "2026-12-23T15:00:00Z"
                    }
                  ]
                }
              ]
            }
          }
        }
        """

        let snapshot = AntigravityUsageParser.parse(rawOutput: json, fetchedAt: now)
        #expect(snapshot.status == .ready)
        #expect(snapshot.planLabel == "Google AI Pro")
        #expect(snapshot.windows.count == 3)

        let session = snapshot.windows.first(where: { $0.id == "gemini-4:primary-5h" })
        #expect(session != nil)
        #expect(session?.kind == .session)
        #expect(session?.remainingPercent(at: now) == 73)
        #expect(session?.countdownText(at: now) == "Resets in 2h 30m")

        let weekly = snapshot.windows.first(where: { $0.id == "gemini-4:weekly-7d" })
        #expect(weekly != nil)
        #expect(weekly?.kind == .weekly)
        #expect(weekly?.isUntouched == true)
        #expect(weekly?.countdownText(at: now) == "Full — starts on next use")

        let pool = snapshot.windows.first(where: { $0.id == "third-party:shared-pool" })
        #expect(pool?.remainingPercent(at: now) == 18)
    }

    @Test("Handles Antigravity Workspace informational response without numeric buckets")
    func parsesWorkspaceInformationalAgyResponse() {
        let json = """
        {
          "command": {
            "status": "SUCCESS",
            "data": {
              "plan": "Gemini Teams Quota",
              "summary": "Managed by your Google Workspace administrator via shared Team quota."
            }
          }
        }
        """

        let snapshot = AntigravityUsageParser.parse(rawOutput: json)
        #expect(snapshot.status == .informational)
        #expect(snapshot.planLabel == "Gemini Teams Quota")
        #expect(snapshot.windows.isEmpty)
        #expect(snapshot.statusMessage?.contains("Workspace") == true)
    }

    @Test("Detects Antigravity raw API key and login errors cleanly")
    func detectsAgyAuthIssues() {
        let apiKeyOut = "Error: `agy usage` is unavailable when signed in with a Gemini API key. Check Google AI Studio."
        let s1 = AntigravityUsageParser.parse(rawOutput: "", stderr: apiKeyOut)
        #expect(s1.status == .authRequired)

        let loginOut = "You are not logged in. Please sign in with `agy`."
        let s2 = AntigravityUsageParser.parse(rawOutput: loginOut)
        #expect(s2.status == .authRequired)
    }

    @Test("Parses official Claude statusLine payload and handles window rollover")
    func parsesClaudeStatusLineAndRollover() {
        let baseTime = Date(timeIntervalSince1970: 1_766_500_000)
        let fiveHourReset = baseTime.addingTimeInterval(3600 * 2)
        let sevenDayReset = baseTime.addingTimeInterval(86_400 * 4)

        let payload = """
        {
          "session_id": "sess_abc123",
          "model": { "id": "claude-opus-4-6", "display_name": "Opus 4.6" },
          "workspace": { "current_dir": "/Users/example/Projects/quota-bar" },
          "context_window": { "used_percentage": 41.6, "context_window_size": 200000 },
          "cost": { "total_cost_usd": 0.87 },
          "rate_limits": {
            "five_hour": { "used_percentage": 68.0, "resets_at": \(Int(fiveHourReset.timeIntervalSince1970)) },
            "seven_day": { "used_percentage": 22.5, "resets_at": \(Int(sevenDayReset.timeIntervalSince1970)) }
          }
        }
        """

        let snapshot = ClaudeStatusLineParser.parse(data: Data(payload.utf8), fetchedAt: baseTime)
        #expect(snapshot.status == .ready)
        #expect(snapshot.windows.count == 2)
        #expect(snapshot.primaryWindow?.remainingPercent(at: baseTime) == 32)
        #expect(snapshot.secondaryWindow?.remainingPercent(at: baseTime) == 78)
        #expect(snapshot.session?.modelName == "Opus 4.6")
        #expect(snapshot.session?.workspaceName == "quota-bar")
        #expect(snapshot.session?.contextUsedPercent == 41.6)
        #expect(snapshot.session?.totalCostUSD == 0.87)

        // Advance time past five_hour resets_at -> automatic client-side rollover!
        let afterReset = fiveHourReset.addingTimeInterval(120)
        #expect(snapshot.primaryWindow?.isExpired(at: afterReset) == true)
        #expect(snapshot.primaryWindow?.remainingPercent(at: afterReset) == 100)
        #expect(snapshot.primaryWindow?.countdownText(at: afterReset) == "Window reset — awaiting refresh")
        // Weekly window should remain active and un-expired.
        #expect(snapshot.secondaryWindow?.isExpired(at: afterReset) == false)
        #expect(snapshot.secondaryWindow?.remainingPercent(at: afterReset) == 78)
    }

    @Test("Parses ANSI-colored Claude /usage TUI output")
    func parsesClaudeUsagePTYText() {
        let now = Date(timeIntervalSince1970: 1_766_500_000)
        let rawTUI = """
        \u{1B}[1mSettings: Usage\u{1B}[0m

        Current session
        ████████░░░░░░░░░░░░  38% used
        Resets in 3h 12m

        Current week (all models)
        ████░░░░░░░░░░░░░░░░  19% used
        Resets in 4d 6h

        Current week (Sonnet)
        ██░░░░░░░░░░░░░░░░░░  90% remaining
        """

        let snapshot = ClaudeUsageTextParser.parse(rawOutput: rawTUI, fetchedAt: now)
        #expect(snapshot.status == .ready)
        #expect(snapshot.windows.count == 3)
        #expect(snapshot.primaryWindow?.remainingPercent(at: now) == 62)
        #expect(snapshot.primaryWindow?.countdownText(at: now) == "Resets in 3h 12m")
        #expect(snapshot.secondaryWindow?.remainingPercent(at: now) == 81)
        let sonnet = snapshot.windows.first(where: { $0.id == "seven_day_sonnet" })
        #expect(sonnet?.remainingPercent(at: now) == 90)
    }

    @Test("Installs, executes, chains, and uninstalls Claude StatusLine hook non-destructively")
    func installsChainsAndUninstallsHookSafely() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("quotabar-hook-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let supportDir = tempRoot.appendingPathComponent("support", isDirectory: true)
        let claudeDir = tempRoot.appendingPathComponent(".claude", isDirectory: true)
        let claudeSettings = claudeDir.appendingPathComponent("settings.json")
        let chainProofFile = tempRoot.appendingPathComponent("chain-ran.txt")

        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)

        let priorCmd = "cat > \"\(chainProofFile.path)\" && echo custom-bar"
        let initialSettings: [String: Any] = [
            "theme": "dark",
            "statusLine": [
                "type": "command",
                "command": priorCmd
            ]
        ]
        let initialData = try JSONSerialization.data(withJSONObject: initialSettings, options: [.prettyPrinted])
        try initialData.write(to: claudeSettings)

        let paths = AppPaths(appSupportDirectory: supportDir, claudeSettingsFile: claudeSettings)
        #expect(ClaudeHookManager.isInstalled(paths: paths) == false)

        // 1. Install bridge
        let result = try ClaudeHookManager.install(paths: paths)
        #expect(ClaudeHookManager.isInstalled(paths: paths) == true)
        #expect(result.backupPath != nil)
        #expect(result.chainedCommand == priorCmd)

        // Verify unrelated keys preserved and command has no nested quotes
        let updatedObj = try JSONSerialization.jsonObject(with: Data(contentsOf: claudeSettings)) as? [String: Any]
        #expect(updatedObj?["theme"] as? String == "dark")
        let installedCmd = (updatedObj?["statusLine"] as? [String: Any])?["command"] as? String
        #expect(installedCmd == paths.claudeBridgeScriptFile.path)
        #expect(installedCmd?.contains("\"") == false)

        // 2. Execute generated bridge script with sample stdin payload
        let samplePayload = #"{"model":{"display_name":"Sonnet"},"rate_limits":{"five_hour":{"used_percentage":25,"resets_at":1800000000}}}"#
        let proc = Process()
        proc.executableURL = result.bridgeScriptPath
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        try proc.run()
        inPipe.fileHandleForWriting.write(Data(samplePayload.utf8))
        try inPipe.fileHandleForWriting.close()
        proc.waitUntilExit()

        #expect(proc.terminationStatus == 0)
        let outText = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(outText == "custom-bar")

        // Snapshot file written and parseable
        let readBack = ClaudeSnapshotProvider(paths: paths).readSnapshot()
        #expect(readBack.status == .ready)
        #expect(readBack.primaryWindow?.usedPercent() == 25)

        // Chained command also received the exact payload
        let chainedPayload = try String(contentsOf: chainProofFile, encoding: .utf8)
        #expect(chainedPayload == samplePayload)

        // 3. Uninstall restores prior command and keeps unrelated keys
        try ClaudeHookManager.uninstall(paths: paths)
        #expect(ClaudeHookManager.isInstalled(paths: paths) == false)
        let restoredObj = try JSONSerialization.jsonObject(with: Data(contentsOf: claudeSettings)) as? [String: Any]
        #expect(restoredObj?["theme"] as? String == "dark")
        let restoredSL = restoredObj?["statusLine"] as? [String: Any]
        #expect(restoredSL?["command"] as? String == priorCmd)
    }

    @Test("Computes alert severity thresholds accurately and migrates v1 defaults")
    func computesAlertLevels() throws {
        let defaults = QuotaBarSettings()
        #expect(defaults.warningThresholdPercent == 50)
        #expect(defaults.criticalThresholdPercent == 20)

        #expect(defaults.alertLevel(for: nil) == .inactive)
        #expect(defaults.alertLevel(for: 0.75) == .normal)
        #expect(defaults.alertLevel(for: 0.50) == .warning)
        #expect(defaults.alertLevel(for: 0.48) == .warning)
        #expect(defaults.alertLevel(for: 0.21) == .warning)
        #expect(defaults.alertLevel(for: 0.20) == .critical)
        #expect(defaults.alertLevel(for: 0.0) == .critical)

        // Legacy v1 settings JSON with old 25/10 defaults auto-migrates to 50/20
        let legacyJSON = #"{"warningThresholdPercent":25,"criticalThresholdPercent":10}"#
        let migrated = try JSONDecoder().decode(QuotaBarSettings.self, from: Data(legacyJSON.utf8))
        #expect(migrated.warningThresholdPercent == 50)
        #expect(migrated.criticalThresholdPercent == 20)
    }

    @Test("Summarizes long stderr stack traces concisely and prefers valid stdout JSON")
    func summarizesStderrAndPrefersStdoutJSON() {
        let noisyTrace = """
        E1223 14:31:41.371 main.go:882] log header
        | stack line 1
        Wraps: (1) inner error
        Failed to start: permission denied
        """
        let errSnap = AntigravityUsageParser.parse(rawOutput: "", stderr: noisyTrace)
        #expect(errSnap.status == .error)
        #expect(errSnap.statusMessage == "Failed to start: permission denied")
        #expect(errSnap.rawDiagnostic?.contains("stack line 1") == true)

        let validStdout = #"{"buckets":[{"id":"five_hour","remainingFraction":0.8}]}"#
        let okSnap = AntigravityUsageParser.parse(rawOutput: validStdout, stderr: "debug: sign in check passed")
        #expect(okSnap.status == .ready)
        #expect(okSnap.primaryWindow?.remainingPercent() == 80)
    }

    @Test("Parses real live agy usage --json grouped response cleanly")
    func parsesRealLiveAgyResponse() {
        let now = ISO8601DateFormatter().date(from: "2026-12-23T14:42:34Z")!
        let liveJSON = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "description": "Within each group, models share a weekly limit and a 5-hour limit.",
              "groups": [
                {
                  "name": "Gemini Models",
                  "description": "Models within this group: Gemini Neon, Gemini Carbon",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.47938886,
                      "reset_time": "2026-12-25T19:52:39Z"
                    },
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.85566711,
                      "reset_time": "2026-12-23T15:19:25Z"
                    }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "description": "Models within this group: Claude Opus 5.5, Claude Sonnet 5.5",
                  "buckets": [
                    {
                      "id": "3p-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 1
                    },
                    {
                      "id": "3p-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 1
                    }
                  ]
                }
              ]
            }
          }
        }
        """

        let snapshot = AntigravityUsageParser.parse(rawOutput: liveJSON, fetchedAt: now)
        #expect(snapshot.status == .ready)
        #expect(snapshot.statusMessage == nil)
        #expect(snapshot.windows.count == 4)

        // Group order preserved; 5-Hour sorted before Weekly within each group.
        #expect(snapshot.windows[0].groupName == "Gemini Models")
        #expect(snapshot.windows[0].label == "5-Hour")
        #expect(snapshot.windows[0].remainingPercent(at: now) == 86)

        #expect(snapshot.windows[1].groupName == "Gemini Models")
        #expect(snapshot.windows[1].label == "Weekly")
        #expect(snapshot.windows[1].remainingPercent(at: now) == 48)

        #expect(snapshot.windows[2].groupName == "Claude and GPT models")
        #expect(snapshot.windows[2].label == "5-Hour")
        #expect(snapshot.windows[2].isUntouched == true)
        #expect(snapshot.windows[2].countdownText(at: now) == "Full — starts on next use")

        // Menu bar primary/secondary pick the active Gemini pool (86% / 48%), not idle 100% pools.
        #expect(snapshot.primaryWindow?.remainingPercent(at: now) == 86)
        #expect(snapshot.secondaryWindow?.remainingPercent(at: now) == 48)

        // By default, Antigravity display filtering hides third-party Claude/GPT pools.
        let defaultSettings = QuotaBarSettings()
        #expect(defaultSettings.showAntigravityThirdPartyModels == false)
        let nativeOnly = snapshot.filtered(for: defaultSettings)
        #expect(nativeOnly.windows.count == 2)
        #expect(nativeOnly.windows.allSatisfy { $0.groupName == "Gemini Models" })

        var includeAllSettings = QuotaBarSettings()
        includeAllSettings.showAntigravityThirdPartyModels = true
        #expect(snapshot.filtered(for: includeAllSettings).windows.count == 4)
    }

    @Test("Preserves word spacing across ANSI cursor-column codes and parses clock reset text")
    func stripsInkCSIColumnCodesCleanly() {
        let inkText = "\u{1B}[2G❯\u{1B}[4GNo,\u{1B}[8Gexit\n\u{1B}[4GYes,\u{1B}[9GI\u{1B}[11Gtrust\u{1B}[17Gthis\u{1B}[22Gfolder"
        let cleaned = TextSanitizer.stripANSI(inkText)
        #expect(cleaned.contains("No, exit"))
        #expect(cleaned.contains("Yes, I trust this folder"))

        let usageText = """
        \u{1B}[2GCurrent\u{1B}[10Gsession
        \u{1B}[2G24%\u{1B}[6Gused
        \u{1B}[2GResets\u{1B}[9G4pm\u{1B}[13G(UTC)
        """
        let snap = ClaudeUsageTextParser.parse(rawOutput: usageText)
        #expect(snap.status == .ready)
        #expect(snap.primaryWindow?.remainingPercent() == 76)
        #expect(snap.primaryWindow?.countdownText() == "Resets 4pm (UTC)")
    }

    @Test("Computes burn-rate pace ETA accurately without early-window noise")
    func computesBurnRatePaceETA() {
        let now = Date(timeIntervalSince1970: 1_766_500_000)

        // 5h window: 1h elapsed, 4h remaining, 50% already burned -> will exhaust in ~1h!
        let fastBurn = QuotaWindow(
            id: "five_hour",
            label: "5-Hour Session",
            kind: .session,
            usedFraction: 0.50,
            resetsAt: now.addingTimeInterval(4 * 3600)
        )
        #expect(fastBurn.paceSummaryText(at: now) == "~1h at pace")

        // 5h window: 3h elapsed, 2h remaining, 30% burned -> on pace!
        let steadyBurn = QuotaWindow(
            id: "five_hour",
            label: "5-Hour Session",
            kind: .session,
            usedFraction: 0.30,
            resetsAt: now.addingTimeInterval(2 * 3600)
        )
        #expect(steadyBurn.paceStatus(at: now) == .onPace)
        #expect(steadyBurn.paceSummaryText(at: now) == "On pace")

        // Early-window noise suppression (< 5 min elapsed) -> returns nil
        let earlyBurn = QuotaWindow(
            id: "five_hour",
            label: "5-Hour Session",
            kind: .session,
            usedFraction: 0.15,
            resetsAt: now.addingTimeInterval(5 * 3600 - 120)
        )
        #expect(earlyBurn.paceStatus(at: now) == nil)
    }

    @Test("QuotaAlertTracker fires low-quota and reset alerts once without spamming")
    func firesAlertsOncePerWindow() {
        let now = Date(timeIntervalSince1970: 1_766_500_000)
        let resetAt = now.addingTimeInterval(3600)
        var tracker = QuotaAlertTracker()
        let settings = QuotaBarSettings()

        let lowSnap = ProviderSnapshot(
            provider: .claude,
            status: .ready,
            sourceLabel: "StatusLine Live",
            windows: [
                QuotaWindow(id: "five_hour", label: "5-Hour Session", kind: .session, usedFraction: 0.85, resetsAt: resetAt)
            ],
            fetchedAt: now
        )

        // First evaluation triggers low-quota alert (15% <= 20%)
        let firstEvents = tracker.evaluate(snapshot: lowSnap, settings: settings, now: now)
        #expect(firstEvents.count == 1)
        #expect(firstEvents.first?.kind == .lowQuota)

        // Repeating evaluation in same window produces zero duplicate alerts
        let secondEvents = tracker.evaluate(snapshot: lowSnap, settings: settings, now: now.addingTimeInterval(60))
        #expect(secondEvents.isEmpty)

        // Passing resetsAt triggers a single window-reset alert
        let afterReset = resetAt.addingTimeInterval(15)
        let resetEvents = tracker.evaluate(snapshot: lowSnap, settings: settings, now: afterReset)
        #expect(resetEvents.count == 1)
        #expect(resetEvents.first?.kind == .windowReset)

        // Repeating after reset produces zero duplicate alerts
        let repeatReset = tracker.evaluate(snapshot: lowSnap, settings: settings, now: afterReset.addingTimeInterval(30))
        #expect(repeatReset.isEmpty)
    }

    @Test("QuotaBarSettings decodes legacy settings JSON without relay fields")
    func decodesLegacySettingsWithoutRelayFields() throws {
        let legacyJSON = """
        {
          "settingsVersion": 2,
          "displayStyle": "barsAndPercent",
          "metricMode": "remaining"
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(QuotaBarSettings.self, from: legacyJSON)
        #expect(decoded.relayEnabled == false)
        #expect(decoded.relayURL == "")
        #expect(decoded.relayIngestToken == "")
    }

    @Test("QuotaBarRelayPublisher normalizes endpoints and filters third-party pools by default")
    func buildsRelayPayloadMatchingServerSchema() throws {
        #expect(
            QuotaBarRelayPublisher.ingestEndpoint(from: "https://vitals.tailnet.ts.net/")?.absoluteString
            == "https://vitals.tailnet.ts.net/api/ingest/quotabar"
        )
        #expect(
            QuotaBarRelayPublisher.ingestEndpoint(from: "http://127.0.0.1:8787/api/ingest/quotabar")?.absoluteString
            == "http://127.0.0.1:8787/api/ingest/quotabar"
        )
        #expect(QuotaBarRelayPublisher.ingestEndpoint(from: "ftp://bad.host") == nil)

        let now = ISO8601DateFormatter().date(from: "2026-12-24T12:00:00Z")!
        let claude = DemoSnapshots.claude(now: now)
        let agy = DemoSnapshots.antigravity(now: now)
        let settings = QuotaBarSettings()
        let alert = QuotaAlertEvent(
            id: "claude::five_hour-low-100",
            kind: .lowQuota,
            provider: .claude,
            title: "Claude 5-Hour Session low (18% left)",
            body: "Resets in 1h 20m"
        )

        let payload = QuotaBarRelayPublisher.buildPayload(
            claude: claude,
            antigravity: agy,
            settings: settings,
            alerts: [alert],
            now: now
        )
        #expect(payload.claude?.windows.count == 2)
        // Third-party pool is excluded by default (showAntigravityThirdPartyModels == false)
        #expect(payload.antigravity?.windows.count == 2)
        #expect(payload.alerts.count == 1)

        let data = try QuotaBarRelayPublisher.makeEncoder().encode(payload)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(obj?["generatedAt"] is String)
        let claudeObj = obj?["claude"] as? [String: Any]
        #expect(claudeObj?["provider"] as? String == "claude")
        let sessionObj = claudeObj?["activeSession"] as? [String: Any]
        #expect(sessionObj?["modelName"] as? String == "Claude Opus")
        #expect(sessionObj?["workspaceName"] as? String == "quotabar")
        #expect(sessionObj?["workspacePath"] == nil)
        #expect(((obj?["alerts"] as? [[String: Any]])?.first)?["kind"] as? String == "lowQuota")
    }

    @Test("QuotaAlertTracker fires early paceWarning once when burn rate will exhaust window early")
    func firesEarlyPaceWarningOncePerWindow() {
        let now = Date(timeIntervalSince1970: 1_766_500_000)
        // 5-hour session: 1 hour elapsed, 4 hours remaining, already 45% used -> ~1h 13m ETA (exhausts > 2h early)
        let resetAt = now.addingTimeInterval(4 * 3600)
        var tracker = QuotaAlertTracker()
        let settings = QuotaBarSettings()

        let fastBurnSnap = ProviderSnapshot(
            provider: .claude,
            status: .ready,
            sourceLabel: "StatusLine Live",
            windows: [
                QuotaWindow(id: "five_hour", label: "5-Hour Session", kind: .session, usedFraction: 0.45, resetsAt: resetAt)
            ],
            fetchedAt: now
        )

        let first = tracker.evaluate(snapshot: fastBurnSnap, settings: settings, now: now)
        #expect(first.count == 1)
        #expect(first.first?.kind == .paceWarning)
        #expect(first.first?.title.contains("burning fast") == true)

        // Second tick in same window must not duplicate
        let second = tracker.evaluate(snapshot: fastBurnSnap, settings: settings, now: now.addingTimeInterval(120))
        #expect(second.isEmpty)
    }
}
