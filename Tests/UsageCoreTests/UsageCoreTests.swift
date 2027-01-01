import XCTest
@testable import UsageCore

final class CodexParsingTests: XCTestCase {
    func testRateLimitsPreferCodexBucketAndShowRemaining() throws {
        let response = try JSONDecoder().decode(CodexRateLimitsResponseDTO.self, from: fixture("codex-rate-limits.json"))
        let dto = try XCTUnwrap(response.codexSnapshot)
        let account = try JSONDecoder().decode(CodexAccountResponseDTO.self, from: fixture("codex-account.json")).account
        let observed = Date(timeIntervalSince1970: 1_789_990_000)

        let snapshot = CodexUsageMapper.snapshot(from: dto, account: account, observedAt: observed)

        XCTAssertEqual(snapshot.provider, .codex)
        XCTAssertEqual(snapshot.source, .codexAppServer)
        XCTAssertEqual(snapshot.session?.remainingPercent, 60, "bucket `codex` (40% used) wins over the legacy single view")
        XCTAssertEqual(snapshot.weekly?.remainingPercent, 48)
        XCTAssertEqual(snapshot.session?.shortLabel, "5h")
        XCTAssertEqual(snapshot.weekly?.shortLabel, "1w")
        XCTAssertEqual(snapshot.session?.resetsAt, Date(timeIntervalSince1970: 1_790_000_000))
        XCTAssertEqual(snapshot.planName, "Pro")
        XCTAssertEqual(snapshot.accountLabel, "me@example.com")
        XCTAssertEqual(snapshot.notes, ["Credits: 12.50"])
    }

    func testSparseUpdateKeepsMissingWindows() throws {
        let response = try JSONDecoder().decode(CodexRateLimitsResponseDTO.self, from: fixture("codex-rate-limits.json"))
        let base = try XCTUnwrap(response.codexSnapshot)
        let update = try JSONDecoder().decode(CodexRateLimitsUpdatedDTO.self, from: fixture("codex-rate-limits-update.json"))

        let merged = base.merging(update.rateLimits)

        XCTAssertEqual(merged.primary?.usedPercent, 45)
        XCTAssertEqual(merged.secondary?.usedPercent, 52, "null in a rolling update must not clear the weekly window")
        XCTAssertEqual(merged.planType, "pro")
        XCTAssertEqual(merged.credits?.balance, "12.50")
    }

    func testFallsBackToSingleViewWithoutBuckets() throws {
        var response = try JSONDecoder().decode(CodexRateLimitsResponseDTO.self, from: fixture("codex-rate-limits.json"))
        response.rateLimitsByLimitId = nil
        XCTAssertEqual(response.codexSnapshot?.primary?.usedPercent, 10)
    }

    func testSessionLogPicksNewestTimestampAndSkipsOtherLines() throws {
        let snapshot = try XCTUnwrap(CodexSessionLogParser.latestSnapshot(inJSONLines: fixture("codex-session.jsonl")))

        XCTAssertEqual(snapshot.source, .codexSessionLog)
        XCTAssertEqual(snapshot.observedAt, ISO8601.parse("2026-09-24T01:05:00.000Z"))
        XCTAssertEqual(snapshot.session?.remainingPercent, 51)
        XCTAssertEqual(snapshot.weekly?.remainingPercent, 47)
        XCTAssertEqual(snapshot.planName, "Pro Lite")
    }
}

final class ClaudeParsingTests: XCTestCase {
    func testOAuthUsageParsesAllWindowsInOrder() throws {
        let observed = Date(timeIntervalSince1970: 1_775_000_000)
        let snapshot = try ClaudeOAuthUsageParser.snapshot(from: fixture("claude-oauth-usage.json"), planName: "Max", observedAt: observed)

        XCTAssertEqual(snapshot.windows.map(\.kind), [.session, .weekly, .weeklyModel("Sonnet")], "null windows are skipped")
        XCTAssertEqual(snapshot.session?.remainingPercent, 67)
        XCTAssertEqual(snapshot.weekly?.remainingPercent, 87)
        XCTAssertEqual(snapshot.extraWindows.first?.shortLabel, "Sonnet")
        XCTAssertEqual(snapshot.planName, "Max")
        XCTAssertEqual(snapshot.source, .claudeOAuth)
        XCTAssertTrue(snapshot.notes.isEmpty, "disabled extra usage adds no note")

        let reset = try XCTUnwrap(snapshot.session?.resetsAt)
        XCTAssertEqual(reset.timeIntervalSince1970, 1_775_890_800.528743, accuracy: 0.001)
    }

    func testRealSeptember2026ResponseMatchesOfficialPage() throws {
        // Captured from a Max (5x) account; the official page showed session 7%,
        // weekly all models 100%, Fable 97% used.
        let snapshot = try ClaudeOAuthUsageParser.snapshot(
            from: fixture("claude-oauth-usage-2026-09.json"),
            planName: "Max",
            observedAt: Date()
        )
        XCTAssertEqual(snapshot.session?.remainingPercent, 93)
        XCTAssertEqual(snapshot.weekly?.remainingPercent, 0)
        let fable = try XCTUnwrap(snapshot.window(.weeklyModel("Fable")))
        XCTAssertEqual(fable.remainingPercent, 3)
        XCTAssertEqual(fable.resetsAt.map { Int($0.timeIntervalSince1970) }, 1_790_258_400)
        XCTAssertEqual(snapshot.extraWindows.filter(\.isNamedModelLimit).map(\.shortLabel), ["Fable"], "codenames stay hidden")
        XCTAssertFalse(snapshot.windows.contains { $0.title.contains("Claude Code") }, "usage breakdown rows are not limits")
        XCTAssertEqual(snapshot.windows.filter { $0.kind == .session }.count, 1, "limits array and legacy keys are not duplicated")

        let credit = try XCTUnwrap(snapshot.credits.first)
        XCTAssertEqual(snapshot.credits.count, 1, "only objects with a dollar limit count as credits")
        XCTAssertEqual(credit.name, "Cloud credits")
        XCTAssertEqual(credit.amountText, "$235.28 of $250 left")
        XCTAssertEqual(credit.remainingPercent, 94)
        XCTAssertEqual(credit.expiresAt, ISO8601.parse("2026-11-05T07:59:00+00:00"))
    }

    func testNestedModelLimitsAndCodenamesAreClassified() throws {
        let json = #"""
        {"five_hour": {"utilization": 7, "resets_at": "2026-09-24T13:09:00Z"},
         "seven_day": {"utilization": 100, "resets_at": "2026-09-24T14:00:00Z"},
         "seven_day_by_model": [{"model": "fable", "utilization": 97, "resets_at": "2026-09-24T14:00:00Z"}],
         "iguana_necktie": {"utilization": 5.2, "resets_at": "2026-11-05T07:59:00Z"},
         "seven_day_opus": null,
         "extra_usage": {"is_enabled": false}}
        """#
        let snapshot = try ClaudeOAuthUsageParser.snapshot(from: Data(json.utf8), planName: nil, observedAt: Date())

        XCTAssertEqual(snapshot.windows.map(\.kind), [.session, .weekly, .weeklyModel("Fable"), .other("Iguana Necktie")])
        XCTAssertEqual(snapshot.extraWindows.filter(\.isNamedModelLimit).map(\.shortLabel), ["Fable"])
        XCTAssertEqual(snapshot.window(.weeklyModel("Fable"))?.remainingPercent, 3)
        XCTAssertEqual(snapshot.window(.weeklyModel("Fable"))?.durationMinutes, 10_080)
    }

    func testLabelFieldNamesAWeeklyModelWindow() throws {
        let json = #"{"seven_day": {"utilization": 10}, "seven_day_x1": {"utilization": 40, "display_name": "Fable"}}"#
        let snapshot = try ClaudeOAuthUsageParser.snapshot(from: Data(json.utf8), planName: nil, observedAt: Date())
        XCTAssertEqual(snapshot.window(.weeklyModel("Fable"))?.remainingPercent, 60)
    }

    func testOAuthUsageWithoutWindowsFails() {
        XCTAssertThrowsError(try ClaudeOAuthUsageParser.snapshot(from: Data("{\"extra_usage\":null}".utf8), planName: nil, observedAt: Date()))
    }

    func testISO8601AcceptsAnyFractionPrecision() throws {
        let micro = try XCTUnwrap(ISO8601.parse("2026-04-11T07:00:00.528743+00:00"))
        let none = try XCTUnwrap(ISO8601.parse("2026-04-11T07:00:00Z"))
        let milli = try XCTUnwrap(ISO8601.parse("2026-04-11T16:00:00.250+09:00"))
        XCTAssertEqual(micro.timeIntervalSince(none), 0.528743, accuracy: 0.000_01)
        XCTAssertEqual(milli.timeIntervalSince(none), 0.25, accuracy: 0.000_01)
        XCTAssertNil(ISO8601.parse("yesterday"))
    }

    func testCredentialsParseMillisecondExpiry() throws {
        let credentials = try ClaudeCredentials.parse(fixture("claude-credentials.json"))
        XCTAssertEqual(credentials.accessToken, "sk-ant-oat01-test")
        XCTAssertEqual(credentials.expiresAt, Date(timeIntervalSince1970: 1_790_000_000))
        XCTAssertEqual(credentials.subscriptionType, "max")
        XCTAssertTrue(credentials.scopes.contains("user:profile"))
        XCTAssertFalse(credentials.isExpired(now: Date(timeIntervalSince1970: 1_789_000_000)))
        XCTAssertTrue(credentials.isExpired(now: Date(timeIntervalSince1970: 1_789_999_990)), "expires early by the safety margin")
        XCTAssertThrowsError(try ClaudeCredentials.parse(Data("{\"claudeAiOauth\":{}}".utf8)))
    }

    func testCredentialsKeepRefreshToken() throws {
        let credentials = try ClaudeCredentials.parse(fixture("claude-credentials.json"))
        XCTAssertEqual(credentials.refreshToken, "sk-ant-ort01-test")
        let withoutRefresh = try ClaudeCredentials.parse(Data(#"{"claudeAiOauth":{"accessToken":"a","refreshToken":""}}"#.utf8))
        XCTAssertNil(withoutRefresh.refreshToken)
    }

    func testTokenRefreshRequestAndResponse() throws {
        let body = try ClaudeTokenRefresh.requestBody(refreshToken: "rt-old")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(object["grant_type"], "refresh_token")
        XCTAssertEqual(object["refresh_token"], "rt-old")
        XCTAssertEqual(object["client_id"], ClaudeTokenRefresh.clientID)

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let response = try ClaudeTokenRefresh.parseResponse(
            Data(#"{"access_token":"at-new","refresh_token":"rt-new","expires_in":28800,"scope":"user:inference user:profile"}"#.utf8),
            now: now
        )
        XCTAssertEqual(response.accessToken, "at-new")
        XCTAssertEqual(response.refreshToken, "rt-new")
        XCTAssertEqual(response.expiresAt, now.addingTimeInterval(28_800))
        XCTAssertEqual(response.scopes, ["user:inference", "user:profile"])
        XCTAssertThrowsError(try ClaudeTokenRefresh.parseResponse(Data(#"{"error":"invalid_grant"}"#.utf8), now: now))
    }

    func testTokenRefreshKeepsOtherStoredFields() throws {
        let original = Data(#"{"claudeAiOauth":{"accessToken":"at-old","refreshToken":"rt-old","expiresAt":1700000000000,"scopes":["user:inference"],"subscriptionType":"max","rateLimitTier":"tier"},"mcpOAuth":{"server":{"token":"x"}}}"#.utf8)
        let response = ClaudeTokenRefresh.Response(
            accessToken: "at-new",
            refreshToken: "rt-new",
            expiresAt: Date(timeIntervalSince1970: 1_800_000_000),
            scopes: nil
        )
        let updated = try ClaudeTokenRefresh.updatedCredentialsData(original, with: response)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: updated) as? [String: Any])
        let oauth = try XCTUnwrap(root["claudeAiOauth"] as? [String: Any])
        XCTAssertEqual(oauth["accessToken"] as? String, "at-new")
        XCTAssertEqual(oauth["refreshToken"] as? String, "rt-new")
        XCTAssertEqual((oauth["expiresAt"] as? NSNumber)?.int64Value, 1_800_000_000_000)
        XCTAssertEqual(oauth["scopes"] as? [String], ["user:inference"])
        XCTAssertEqual(oauth["subscriptionType"] as? String, "max")
        XCTAssertEqual(oauth["rateLimitTier"] as? String, "tier")
        XCTAssertNotNil(root["mcpOAuth"])

        let parsed = try ClaudeCredentials.parse(updated)
        XCTAssertEqual(parsed.expiresAt, Date(timeIntervalSince1970: 1_800_000_000))
    }

    func testStatuslineBridgeKeepsOnlyRateLimits() throws {
        let input = try fixture("statusline-input.json")
        let limits = try XCTUnwrap(ClaudeStatuslineParser.rateLimits(fromStatuslineInput: input))
        let observed = Date(timeIntervalSince1970: 1_738_400_000)
        let file = try ClaudeStatuslineParser.bridgeFileData(rateLimits: limits, observedAt: observed)

        let text = String(decoding: file, as: UTF8.self)
        XCTAssertFalse(text.contains("secret-project"), "session paths must never be persisted")
        XCTAssertTrue(ClaudeStatuslineParser.bridgeFile(file, hasSameRateLimitsAs: limits))

        let snapshot = try XCTUnwrap(ClaudeStatuslineParser.snapshot(fromBridgeFile: file))
        XCTAssertEqual(snapshot.source, .claudeStatusline)
        XCTAssertEqual(snapshot.observedAt, observed)
        XCTAssertEqual(snapshot.session?.remainingPercent, 76, "23.5% used rounds to 24")
        XCTAssertEqual(snapshot.weekly?.remainingPercent, 59)
        XCTAssertEqual(snapshot.weekly?.resetsAt, Date(timeIntervalSince1970: 1_738_857_600))
        XCTAssertEqual(ClaudeStatuslineParser.defaultStatusText(rateLimits: limits), "5h 76% left · 7d 59% left")
        XCTAssertNil(ClaudeStatuslineParser.rateLimits(fromStatuslineInput: Data("{\"model\":{}}".utf8)))
    }
}

final class DisplayTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testFreshnessThresholds() {
        let live = PollPolicy.claude.liveWindow
        XCTAssertEqual(Freshness.evaluate(observedAt: now.addingTimeInterval(-live), now: now, liveWindow: live), .live)
        XCTAssertEqual(Freshness.evaluate(observedAt: now.addingTimeInterval(-live - 1), now: now, liveWindow: live), .recent)
        XCTAssertEqual(Freshness.evaluate(observedAt: now.addingTimeInterval(-901), now: now, liveWindow: live), .stale)
    }

    func testExhaustedClaudeWeekPausesTheSessionUntilItResets() {
        let weekly = UsageWindow(kind: .weekly, usedPercent: 100, resetsAt: now.addingTimeInterval(3_600), durationMinutes: 10_080)
        let session = UsageWindow(kind: .session, usedPercent: 0, resetsAt: now.addingTimeInterval(600), durationMinutes: 300)
        let snapshot = UsageSnapshot(provider: .claude, windows: [session, weekly], source: .claudeOAuth, observedAt: now)

        let lines = UsageDisplay.headlineLines(for: snapshot, freshness: .live, now: now)
        XCTAssertEqual(lines.map(\.label), ["5h", "1w"])
        XCTAssertTrue(lines[0].isPaused, "a full session is unusable while the week is used up")
        XCTAssertEqual(lines[0].detailText, "Paused")
        XCTAssertEqual(lines[0].percentText, "Paused")
        XCTAssertEqual(lines[1].remainingPercent, 0)

        // After the weekly reset the old reading proves nothing about the new week.
        let later = UsageDisplay.headlineLines(for: snapshot, freshness: .live, now: now.addingTimeInterval(7_200))
        XCTAssertFalse(later[0].isPaused)
        XCTAssertNil(later[0].remainingPercent)
        XCTAssertTrue(later[0].isResetPassed)

        // Codex keeps its own rows; the pause rule is Claude's.
        let codex = UsageSnapshot(provider: .codex, windows: [session, weekly], source: .codexAppServer, observedAt: now)
        XCTAssertFalse(UsageDisplay.headlineLines(for: codex, freshness: .live, now: now).contains(where: \.isPaused))
    }

    func testLiveLineShowsPlainLabelAndLevel() {
        let window = UsageWindow(kind: .session, usedPercent: 92, resetsAt: now.addingTimeInterval(600), durationMinutes: 300)
        let line = UsageDisplay.line(for: window, freshness: .live, now: now)
        XCTAssertEqual(line.displayLabel, "5h")
        XCTAssertEqual(line.remainingPercent, 8)
        XCTAssertEqual(line.level, .warning)
        XCTAssertEqual(UsageDisplay.line(for: UsageWindow(kind: .weekly, usedPercent: 96, resetsAt: nil), freshness: .live, now: now).level, .critical)
    }

    func testRecentAndStaleLinesAreMarked() {
        let window = UsageWindow(kind: .weekly, usedPercent: 30, resetsAt: now.addingTimeInterval(86_400))
        let recent = UsageDisplay.line(for: window, freshness: .recent, now: now)
        XCTAssertEqual(recent.displayLabel, "~1w")
        XCTAssertEqual(recent.level, .good)
        let stale = UsageDisplay.line(for: window, freshness: .stale, now: now)
        XCTAssertEqual(stale.level, .stale)
    }

    func testJustPassedResetIsInferredAsFullButApproximate() {
        let window = UsageWindow(kind: .session, usedPercent: 99, resetsAt: now.addingTimeInterval(-60), durationMinutes: 300)
        let line = UsageDisplay.line(for: window, freshness: .recent, now: now)
        XCTAssertEqual(line.remainingPercent, 100)
        XCTAssertTrue(line.isResetPassed)
        XCTAssertEqual(line.displayLabel, "~5h")
    }

    func testOldResetMakesValueUnknownInsteadOfFull() {
        // Regression: a 2-day-old local Codex value (97% used) whose 5h reset
        // had passed was shown as 100% left while the real value was 3%.
        let window = UsageWindow(kind: .session, usedPercent: 97, resetsAt: now.addingTimeInterval(-2 * 86_400), durationMinutes: 300)
        let line = UsageDisplay.line(for: window, freshness: .stale, now: now)
        XCTAssertNil(line.remainingPercent)
        XCTAssertEqual(line.percentText, "--")
        XCTAssertEqual(line.level, .stale)
        XCTAssertEqual(line.displayLabel, "~5h")

        let staleButRecentReset = UsageDisplay.line(
            for: UsageWindow(kind: .session, usedPercent: 50, resetsAt: now.addingTimeInterval(-60)),
            freshness: .stale,
            now: now
        )
        XCTAssertNil(staleButRecentReset.remainingPercent, "a stale value never earns the reset inference")

        let longAfterReset = UsageDisplay.line(
            for: UsageWindow(kind: .session, usedPercent: 50, resetsAt: now.addingTimeInterval(-301)),
            freshness: .live,
            now: now
        )
        XCTAssertNil(longAfterReset.remainingPercent)
    }

    func testRemainingIsClamped() {
        XCTAssertEqual(UsageWindow(kind: .other("Spend"), usedPercent: 130, resetsAt: nil).remainingPercent, 0)
        XCTAssertEqual(UsageWindow(kind: .session, usedPercent: -3, resetsAt: nil).remainingPercent, 100)
    }

    func testWindowClassificationAndLabels() {
        XCTAssertEqual(UsageWindow.kind(forDurationMinutes: 300, fallback: .weekly), .session)
        XCTAssertEqual(UsageWindow.kind(forDurationMinutes: 10_080, fallback: .session), .weekly)
        XCTAssertEqual(UsageWindow.kind(forDurationMinutes: 43_200, fallback: .session), .other("30d"))
        XCTAssertEqual(UsageWindow.kind(forDurationMinutes: nil, fallback: .weekly), .weekly)
        XCTAssertEqual(UsageWindow.durationLabel(minutes: 90), "90m")
    }

    func testFormatting() {
        XCTAssertEqual(UsageFormat.duration(3 * 86_400 + 4 * 3_600 + 59), "3d 4h")
        XCTAssertEqual(UsageFormat.duration(2 * 3_600 + 13 * 60), "2h 13m")
        XCTAssertEqual(UsageFormat.duration(30), "<1m")
        XCTAssertEqual(UsageFormat.age(since: now.addingTimeInterval(-5), now: now), "just now")
        XCTAssertEqual(UsageFormat.age(since: now.addingTimeInterval(-42), now: now), "42s ago")
        XCTAssertEqual(UsageFormat.age(since: now.addingTimeInterval(-7_300), now: now), "2h ago")
        XCTAssertEqual(UsageFormat.timeUntil(now.addingTimeInterval(-1), now: now), "now")
    }

    func testNewestSnapshotWinsAndActiveQueryWinsTies() {
        let time = now
        let live = UsageSnapshot(provider: .claude, windows: [], source: .claudeOAuth, observedAt: time)
        let passive = UsageSnapshot(provider: .claude, windows: [], source: .claudeStatusline, observedAt: time)
        let newerPassive = UsageSnapshot(provider: .claude, windows: [], source: .claudeStatusline, observedAt: time.addingTimeInterval(1))
        XCTAssertEqual(UsageSnapshot.newest([passive, live])?.source, .claudeOAuth)
        XCTAssertEqual(UsageSnapshot.newest([live, passive])?.source, .claudeOAuth)
        XCTAssertEqual(UsageSnapshot.newest([live, nil, newerPassive])?.observedAt, time.addingTimeInterval(1))
        XCTAssertNil(UsageSnapshot.newest([nil]))
    }

    /// The popover used to lose "Weekly · Fable" and the extra-usage note
    /// whenever the statusline value was newer than the last account query.
    /// 2026-12-15 15:57: an idle Claude Code session redrew its statusline
    /// with 45% while the account was at 91% in the same window.
    func testStalePassiveValueDoesNotReplaceANewerOne() {
        let reset = now.addingTimeInterval(3_600)
        let account = UsageSnapshot(
            provider: .claude,
            windows: [
                UsageWindow(kind: .session, usedPercent: 91, resetsAt: reset.addingTimeInterval(0.528)),
                UsageWindow(kind: .weekly, usedPercent: 60, resetsAt: reset.addingTimeInterval(86_400))
            ],
            source: .claudeOAuth,
            observedAt: now
        )
        let staleSession = UsageSnapshot(
            provider: .claude,
            windows: [
                UsageWindow(kind: .session, usedPercent: 45, resetsAt: reset),
                UsageWindow(kind: .weekly, usedPercent: 53, resetsAt: reset.addingTimeInterval(86_400))
            ],
            source: .claudeStatusline,
            observedAt: now.addingTimeInterval(60)
        )
        XCTAssertTrue(staleSession.isStale(comparedTo: account))
        XCTAssertEqual(UsageSnapshot.merged(previous: account, incoming: staleSession), account)

        // A value from the window before the last reset is stale too.
        let previousWindow = UsageSnapshot(
            provider: .claude,
            windows: [UsageWindow(kind: .session, usedPercent: 99, resetsAt: reset.addingTimeInterval(-5 * 3_600))],
            source: .claudeStatusline,
            observedAt: now.addingTimeInterval(60)
        )
        XCTAssertEqual(UsageSnapshot.merged(previous: account, incoming: previousWindow), account)

        // Higher in the same window, or the next window after a reset: real news.
        var newer = staleSession
        newer.windows = [UsageWindow(kind: .session, usedPercent: 93, resetsAt: reset)]
        XCTAssertFalse(newer.isStale(comparedTo: account))
        XCTAssertEqual(UsageSnapshot.merged(previous: account, incoming: newer).session?.usedPercent, 93)
        var nextWindow = staleSession
        nextWindow.windows = [UsageWindow(kind: .session, usedPercent: 2, resetsAt: reset.addingTimeInterval(5 * 3_600))]
        XCTAssertEqual(UsageSnapshot.merged(previous: account, incoming: nextWindow).session?.usedPercent, 2)

        // The account query is the server's answer and always wins, even lower
        // (for example after signing in to another account).
        var lowerAccount = account
        lowerAccount.windows = [UsageWindow(kind: .session, usedPercent: 10, resetsAt: reset)]
        lowerAccount.observedAt = now.addingTimeInterval(120)
        XCTAssertEqual(UsageSnapshot.merged(previous: newer, incoming: lowerAccount).session?.usedPercent, 10)
    }

    /// 2026-12-21 10:55: weekly 97% -> 48%, Fable 99% -> 0%, reset times
    /// unchanged. The holiday one-time reset does the same.
    func testEarlyResetIsKeptAgainstOldHigherPassiveValues() throws {
        let reset = now.addingTimeInterval(3 * 86_400)
        func claude(_ used: Double, resets: Date, _ source: SourceKind, at seconds: TimeInterval) -> UsageSnapshot {
            UsageSnapshot(provider: .claude, windows: [UsageWindow(kind: .weekly, usedPercent: used, resetsAt: resets)],
                          source: source, observedAt: now.addingTimeInterval(seconds))
        }
        let before = claude(97, resets: reset, .claudeOAuth, at: 0)
        let after = claude(48, resets: reset, .claudeOAuth, at: 60)
        let lowered = UsageSnapshot.merged(previous: before, incoming: after)
        XCTAssertEqual(lowered.weekly?.usedPercent, 48, "the account query is the truth, even lower")

        // An idle Claude Code session redraws with the value from before it.
        let idle = claude(97, resets: reset, .claudeStatusline, at: 120)
        XCTAssertEqual(UsageSnapshot.merged(previous: lowered, incoming: idle).weekly?.usedPercent, 48)

        // A live session close to the account value still counts.
        let live = claude(49, resets: reset, .claudeStatusline, at: 130)
        XCTAssertEqual(UsageSnapshot.merged(previous: lowered, incoming: live).weekly?.usedPercent, 49)

        // Still true after more polls and after a relaunch.
        let polled = UsageSnapshot.merged(previous: lowered, incoming: claude(50, resets: reset, .claudeOAuth, at: 180))
        let saved = try JSONDecoder().decode(UsageSnapshot.self, from: JSONEncoder().encode(polled))
        XCTAssertEqual(UsageSnapshot.merged(previous: saved, incoming: idle).weekly?.usedPercent, 50)

        // The regular reset ends the exception.
        let next = reset.addingTimeInterval(7 * 86_400)
        let newWeek = UsageSnapshot.merged(previous: saved, incoming: claude(1, resets: next, .claudeOAuth, at: 200))
        XCTAssertNil(newWeek.earlyResets)
        XCTAssertEqual(UsageSnapshot.merged(previous: newWeek, incoming: claude(3, resets: next, .claudeStatusline, at: 260)).weekly?.usedPercent, 3)

        // A one-point rounding difference between sources is not a reset.
        let rounding = UsageSnapshot.merged(previous: claude(49, resets: reset, .claudeStatusline, at: 0),
                                            incoming: claude(48, resets: reset, .claudeOAuth, at: 10))
        XCTAssertNil(rounding.earlyResets)
    }

    /// Values saved by 2.5.0 and earlier have no `earlyResets`.
    func testSnapshotSavedByAnOlderVersionStillDecodes() throws {
        let json = #"{"provider":"claude","source":"claudeOAuth","observedAt":819635591,"planName":"Max","notes":[],"credits":[],"windows":[{"kind":{"session":{}},"usedPercent":15,"resetsAt":819636000,"durationMinutes":300}]}"#
        let snapshot = try JSONDecoder().decode(UsageSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot.session?.usedPercent, 15)
        XCTAssertNil(snapshot.earlyResets)
    }

    /// The 2026-12-22 response during the holiday 2x offer: the server already
    /// counts usage at half rate, so its percentages are shown as they are.
    func testHolidayOfferResponseIsShownAsTheServerCountsIt() throws {
        let json = #"{"five_hour":{"utilization":5,"utilization_precise":4.3,"resets_at":"2026-12-22T17:40:00+00:00","locked_reason":null},"seven_day":{"utilization":73,"resets_at":"2026-12-24T14:00:00+00:00"},"extra_usage":{"is_enabled":false,"utilization":null},"meter":{"critical":90,"show_from":70,"warning":75},"spend":{"percent":0,"used":{"amount_minor":0}},"promo_credits":null,"weekly_scoped_shares":[{"allowance_percent_of_weekly":50,"limit_index":2,"used_percent_of_weekly":5}],"limits":[{"kind":"session","percent":5,"resets_at":"2026-12-22T17:40:00+00:00","scope":null},{"kind":"weekly_all","percent":73,"resets_at":"2026-12-24T14:00:00+00:00","scope":null},{"kind":"weekly_scoped","percent":10,"resets_at":"2026-12-24T14:00:00+00:00","scope":{"model":{"display_name":"Fable","id":null},"surface":null}}]}"#
        let snapshot = try ClaudeOAuthUsageParser.snapshot(from: Data(json.utf8), planName: "Max", observedAt: now)
        XCTAssertEqual(snapshot.windows.map(\.kind), [.session, .weekly, .weeklyModel("Fable")])
        XCTAssertEqual(snapshot.windows.map(\.remainingPercent), [95, 27, 90])
        XCTAssertTrue(snapshot.credits.isEmpty)
        XCTAssertTrue(snapshot.notes.isEmpty)
    }

    func testNewerPassiveValueKeepsWhatOnlyTheAccountQueryKnows() {
        let reset = now.addingTimeInterval(3_600)
        let account = UsageSnapshot(
            provider: .claude,
            windows: [
                UsageWindow(kind: .session, usedPercent: 40, resetsAt: reset),
                UsageWindow(kind: .weekly, usedPercent: 60, resetsAt: reset),
                UsageWindow(kind: .weeklyModel("Fable"), usedPercent: 97, resetsAt: reset)
            ],
            planName: "Max",
            source: .claudeOAuth,
            observedAt: now,
            notes: ["Extra usage on"],
            credits: [CreditBalance(name: "Cloud credits", limitDollars: 250, remainingDollars: 235, expiresAt: nil)]
        )
        let statusline = UsageSnapshot(
            provider: .claude,
            windows: [
                UsageWindow(kind: .session, usedPercent: 42, resetsAt: reset),
                UsageWindow(kind: .weekly, usedPercent: 61, resetsAt: reset)
            ],
            source: .claudeStatusline,
            observedAt: now.addingTimeInterval(30)
        )

        let merged = UsageSnapshot.merged(previous: account, incoming: statusline)
        XCTAssertEqual(merged.source, .claudeStatusline, "the newest observation still wins")
        XCTAssertEqual(merged.session?.usedPercent, 42)
        XCTAssertEqual(merged.weekly?.usedPercent, 61)
        XCTAssertEqual(merged.window(.weeklyModel("Fable"))?.usedPercent, 97)
        XCTAssertEqual(merged.windows.count, 3)
        XCTAssertEqual(merged.planName, "Max")
        XCTAssertEqual(merged.notes, ["Extra usage on"])
        XCTAssertEqual(merged.credits.count, 1)

        // A second statusline update keeps them as well.
        var later = statusline
        later.observedAt = now.addingTimeInterval(60)
        later.windows[0].usedPercent = 43
        let again = UsageSnapshot.merged(previous: merged, incoming: later)
        XCTAssertEqual(again.session?.usedPercent, 43)
        XCTAssertEqual(again.window(.weeklyModel("Fable"))?.usedPercent, 97)

        // The next account query is the truth again, including what it dropped.
        var fresh = account
        fresh.observedAt = now.addingTimeInterval(90)
        fresh.windows.removeLast()
        fresh.notes = []
        let replaced = UsageSnapshot.merged(previous: again, incoming: fresh)
        XCTAssertEqual(replaced.windows.count, 2)
        XCTAssertEqual(replaced.notes, [])

        // An older passive value changes nothing; no previous value means incoming as is.
        var stale = statusline
        stale.observedAt = now.addingTimeInterval(-600)
        XCTAssertEqual(UsageSnapshot.merged(previous: account, incoming: stale), account)
        XCTAssertEqual(UsageSnapshot.merged(previous: nil, incoming: statusline), statusline)
    }

    /// Codex Free reports one 30-day window and no 5h/1w windows. The menu
    /// bar used to draw `5h --` / `1w --` for it although the value was live.
    func testPlanWithoutSessionOrWeeklyShowsItsOwnWindow() throws {
        let data = Data(#"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":15,"windowDurationMins":43200,"resetsAt":1802300000},"secondary":null,"planType":"free"}}"#.utf8)
        let limits = try XCTUnwrap(JSONDecoder().decode(CodexRateLimitsResponseDTO.self, from: data).codexSnapshot)
        let snapshot = CodexUsageMapper.snapshot(from: limits, account: nil, observedAt: now)
        XCTAssertNil(snapshot.session)
        XCTAssertNil(snapshot.weekly)

        let lines = UsageDisplay.headlineLines(for: snapshot, freshness: .live, now: now)
        XCTAssertEqual(lines.map(\.label), ["30d"])
        XCTAssertEqual(lines.first?.remainingPercent, 85)
        XCTAssertEqual(lines.first?.level, .good)

        // Session and weekly keep their rows; other windows do not join them.
        let reset = now.addingTimeInterval(3_600)
        let usual = UsageSnapshot(
            provider: .codex,
            windows: [
                UsageWindow(kind: .session, usedPercent: 10, resetsAt: reset, durationMinutes: 300),
                UsageWindow(kind: .other("30d"), usedPercent: 15, resetsAt: reset, durationMinutes: 43_200)
            ],
            source: .codexAppServer,
            observedAt: now
        )
        XCTAssertEqual(usual.headlineWindows.map(\.kind), [.session])

        // Internal codenames carry no duration and never become headline rows.
        let codename = UsageSnapshot(
            provider: .claude,
            windows: [UsageWindow(kind: .other("Nimbus Quill"), usedPercent: 5, resetsAt: nil)],
            source: .claudeOAuth,
            observedAt: now
        )
        XCTAssertTrue(codename.headlineWindows.isEmpty)
    }

    func testUsageChangeDetectionIgnoresMetadata() {
        let windows = [UsageWindow(kind: .session, usedPercent: 10, resetsAt: now)]
        let a = UsageSnapshot(provider: .codex, windows: windows, planName: "Pro", source: .codexAppServer, observedAt: now)
        var b = a
        b.observedAt = now.addingTimeInterval(60)
        b.planName = nil
        XCTAssertFalse(b.hasDifferentUsage(than: a))
        b.windows[0].usedPercent = 11
        XCTAssertTrue(b.hasDifferentUsage(than: a))
        XCTAssertTrue(a.hasDifferentUsage(than: nil))
    }
}

final class PollPolicyTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testBaseActiveAndIdleIntervals() {
        let policy = PollPolicy.codex
        var state = PollState()
        state.recordSuccess(at: now, usageChanged: false)
        state.lastChangeAt = nil
        XCTAssertEqual(policy.nextDelay(for: state, now: now), policy.base)

        state.lastChangeAt = now.addingTimeInterval(-60)
        XCTAssertEqual(policy.nextDelay(for: state, now: now), policy.active)

        state.lastChangeAt = now.addingTimeInterval(-policy.idleAfter)
        XCTAssertEqual(policy.nextDelay(for: state, now: now), policy.idle)
    }

    func testExponentialBackoffIsCapped() {
        let policy = PollPolicy.claude
        var state = PollState()
        state.recordFailure(at: now)
        XCTAssertEqual(policy.nextDelay(for: state, now: now), policy.minimumSpacing, "30s backoff is lifted to the 45s minimum")
        state.recordFailure(at: now)
        XCTAssertEqual(policy.nextDelay(for: state, now: now), 60)
        for _ in 0..<20 { state.recordFailure(at: now) }
        XCTAssertEqual(policy.nextDelay(for: state, now: now), policy.backoffMax)

        state.recordSuccess(at: now, usageChanged: true)
        XCTAssertEqual(state.consecutiveFailures, 0)
        XCTAssertEqual(policy.nextDelay(for: state, now: now), policy.active)
    }

    func testRetryAfterIsRespected() {
        let policy = PollPolicy.claude
        var state = PollState()
        state.recordFailure(at: now, retryAfter: 600)
        XCTAssertEqual(policy.nextDelay(for: state, now: now), 600)
        XCTAssertEqual(policy.waitBeforeManualRequest(state: state, now: now), 600)
    }

    /// Relaunching for 2.5.1 asked 28 s after the last answer and got a 429.
    func testLaunchContinuesTheRequestSchedule() {
        let policy = PollPolicy.claude
        var state = PollState()
        XCTAssertEqual(policy.launchDelay(state: state, now: now), 0, "nothing known: ask at once")

        state.lastAttemptAt = now.addingTimeInterval(-28)
        XCTAssertEqual(policy.launchDelay(state: state, now: now), policy.active - 28)
        state.lastAttemptAt = now.addingTimeInterval(-3_600)
        XCTAssertEqual(policy.launchDelay(state: state, now: now), 0, "an old answer never delays")

        state.lastAttemptAt = now.addingTimeInterval(-60)
        state.retryAfterUntil = now.addingTimeInterval(240)
        XCTAssertEqual(policy.launchDelay(state: state, now: now), 240, "a refusal still counts after a relaunch")
    }

    /// Every change of the picture costs CPU, so pals share one clock.
    func testPalFramesShareOneBeat() {
        for level in 0...2 {
            for sleeping in [false, true] {
                let beats = PalActivity.frameInterval(level: level, sleeping: sleeping) / PalActivity.beat
                XCTAssertEqual(beats, beats.rounded(), accuracy: 0.0001)
                XCTAssertGreaterThanOrEqual(beats, 1)
            }
        }
    }

    func testRateLimitWaitIsNotDoubled() {
        let policy = PollPolicy.claude
        var state = PollState()
        for _ in 0..<8 { state.recordFailure(at: now, retryAfter: policy.rateLimitedMinimum) }
        XCTAssertEqual(policy.nextDelay(for: state, now: now), 300)

        // Other failures still back off; an elapsed server wait no longer counts.
        let later = now.addingTimeInterval(400)
        state.recordFailure(at: later)
        XCTAssertEqual(policy.nextDelay(for: state, now: later), policy.backoffMax)
    }

    func testScheduledDelayRespectsTheServerAndFollowsResets() {
        let policy = PollPolicy.claude
        var limited = PollState()
        limited.recordFailure(at: now, retryAfter: 300)
        XCTAssertGreaterThan(policy.scheduledDelay(300, state: limited, nextReset: nil, now: now, unit: 0), 300,
                             "jitter must not ask again before the server's wait is over")

        var healthy = PollState()
        healthy.recordSuccess(at: now, usageChanged: false)
        let soon = now.addingTimeInterval(100)
        XCTAssertEqual(policy.scheduledDelay(300, state: healthy, nextReset: soon, now: now, unit: 0.5), 105)
        XCTAssertEqual(policy.scheduledDelay(300, state: healthy, nextReset: now.addingTimeInterval(3), now: now, unit: 0.5), policy.minimumSpacing)
        XCTAssertEqual(policy.scheduledDelay(300, state: healthy, nextReset: now.addingTimeInterval(9_000), now: now, unit: 0.5), 300)
        XCTAssertGreaterThan(policy.scheduledDelay(300, state: limited, nextReset: soon, now: now, unit: 0.5), 300)
    }

    func testManualRequestsHonorMinimumSpacing() {
        let policy = PollPolicy.claude
        var state = PollState()
        XCTAssertEqual(policy.waitBeforeManualRequest(state: state, now: now), 0)
        state.recordAttempt(at: now.addingTimeInterval(-10))
        XCTAssertEqual(policy.waitBeforeManualRequest(state: state, now: now), 35)
    }

    func testJitterStaysWithinBounds() {
        XCTAssertEqual(PollPolicy.jitter(100, unit: 0), 90, accuracy: 0.0001)
        XCTAssertEqual(PollPolicy.jitter(100, unit: 1), 110, accuracy: 0.0001)
        XCTAssertEqual(PollPolicy.jitter(100, unit: 0.5), 100, accuracy: 0.0001)
        XCTAssertEqual(PollPolicy.jitter(100, unit: 7), 110, accuracy: 0.0001, "unit is clamped")
    }
}

final class JSONRPCTests: XCTestCase {
    func testLineBufferSplitsAcrossChunks() {
        var buffer = LineBuffer()
        XCTAssertEqual(buffer.append(Data("{\"id\":1,".utf8)), [])
        let lines = buffer.append(Data("\"result\":{}}\r\n\n{\"method\":\"x\"}\n{\"par".utf8))
        XCTAssertEqual(lines.map { String(decoding: $0, as: UTF8.self) }, ["{\"id\":1,\"result\":{}}", "{\"method\":\"x\"}"])
        XCTAssertEqual(buffer.pendingByteCount, 5)
    }

    func testParsesEachMessageKind() throws {
        guard case .response(let id, let result) = RPCMessage.parse(Data("{\"id\":7,\"result\":{\"a\":1}}".utf8)) else {
            return XCTFail("expected response")
        }
        XCTAssertEqual(id, 7)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: result) as? [String: Int], ["a": 1])

        guard case .error(8, -32601, "nope") = RPCMessage.parse(Data("{\"id\":8,\"error\":{\"code\":-32601,\"message\":\"nope\"}}".utf8)) else {
            return XCTFail("expected error")
        }
        guard case .notification("account/updated", nil) = RPCMessage.parse(Data("{\"method\":\"account/updated\"}".utf8)) else {
            return XCTFail("expected notification")
        }
        guard case .request(.string("s1"), "item/tool/call") = RPCMessage.parse(Data("{\"id\":\"s1\",\"method\":\"item/tool/call\",\"params\":{}}".utf8)) else {
            return XCTFail("expected server request")
        }
        guard case .invalid = RPCMessage.parse(Data("[1,2]".utf8)) else {
            return XCTFail("expected invalid")
        }
    }

    func testEncodesWithoutJSONRPCField() throws {
        let data = try RPCMessage.encodeRequest(id: 3, method: "account/rateLimits/read", params: nil)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "{\"id\":3,\"method\":\"account/rateLimits/read\"}\n")
    }
}

func fixture(_ name: String) throws -> Data {
    let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

final class PixelPalsTests: XCTestCase {
    private let moods: [PalMood] = [
        PalMood(session: 78, weekly: 42),
        PalMood(session: 8, weekly: 4),
        PalMood(session: 0, weekly: 0, sleeping: true),
        PalMood(session: 0, weekly: 0, waiting: true),
        PalMood(session: 100, weekly: 100, activity: 2, frame: 3),
        PalMood(session: 64, weekly: 87, activity: 1, frame: 1, blinking: true),
        PixelPalsTests.unlimited,
    ]

    private static var unlimited: PalMood {
        var mood = PalMood(session: 100, weekly: 42, activity: 2, frame: 3)
        mood.unlimited = true
        return mood
    }

    func testNoSessionLimitShowsOneGaugeAndInfinity() {
        for kind in PalKind.allCases {
            let gold = { (mood: PalMood) in PixelPals.pixels(kind, mood: mood).filter { $0.ink == .gold }.count }
            XCTAssertEqual(gold(PalMood(session: 100, weekly: 42)), 0, "\(kind)")
            XCTAssertEqual(gold(Self.unlimited), 7, "\(kind) floats one ∞")
            // The five-hour value no longer shows anywhere.
            var other = Self.unlimited
            other.session = 60
            XCTAssertEqual(PixelPals.pixels(kind, mood: other), PixelPals.pixels(kind, mood: Self.unlimited), "\(kind)")
        }
    }

    func testEverySkinStaysInsideItsGridInEveryState() {
        for kind in PalKind.allCases {
            for mood in moods {
                for mirrored in [false, true] {
                    let pixels = PixelPals.pixels(kind, mood: mood, mirrored: mirrored)
                    XCTAssertFalse(pixels.isEmpty, "\(kind)")
                    for pixel in pixels {
                        XCTAssertGreaterThanOrEqual(pixel.x, -1, "\(kind) \(pixel)")
                        XCTAssertLessThanOrEqual(pixel.x + pixel.width, PixelPals.width + 1, "\(kind) \(pixel)")
                        XCTAssertGreaterThanOrEqual(pixel.y, -2, "\(kind) \(pixel)")
                        XCTAssertLessThanOrEqual(pixel.y + pixel.height, PixelPals.height, "\(kind) \(pixel)")
                    }
                }
            }
        }
    }

    func testStateMarksShowUp() {
        for kind in PalKind.allCases {
            let inks = { (mood: PalMood) in Set(PixelPals.pixels(kind, mood: mood).map(\.ink)) }
            XCTAssertTrue(inks(PalMood(session: 0, weekly: 0, sleeping: true)).contains(.sleepZ), "\(kind) sleeps")
            XCTAssertTrue(inks(PalMood(session: 0, weekly: 0, waiting: true)).contains(.question), "\(kind) waits")
            let low = inks(PalMood(session: 8, weekly: 4))
            XCTAssertTrue(low.contains(.sweatDark), "\(kind) worries when low")
            XCTAssertTrue(low.contains(.warning) || low.contains(.critical), "\(kind) keeps the warning color")
            XCTAssertFalse(inks(PalMood(session: 78, weekly: 42)).contains(.critical), "\(kind)")
        }
    }

    /// The tails are the gauges: the share of filled columns follows the percent.
    func testFoxTailFillMatchesRemaining() {
        for remaining in [0, 10, 50, 78, 100] {
            let pixels = PixelPals.pixels(.fox, mood: PalMood(session: remaining, weekly: 100))
            // The upper tail is 17 columns (x 4...20), each a 3-pixel cell at row 5.
            let filled = Set(pixels.filter { $0.y == 5 && $0.height == 3 && $0.width == 1 && $0.x <= 20 && $0.x >= 4 &&
                [.main, .light, .warning, .critical].contains($0.ink) }.map(\.x))
            XCTAssertEqual(filled.count, max(remaining > 0 ? 1 : 0, Int((Double(17 * remaining) / 100 + 0.5).rounded(.down))), "\(remaining)%")
        }
    }

    func testPairFacesEachOtherAndScenesAddProps() {
        let pair = [(kind: PalKind.fox, mood: PalMood(session: 78, weekly: 42)), (kind: PalKind.cat, mood: PalMood(session: 64, weekly: 87))]
        let plain = PixelPals.pixels(for: pair)
        XCTAssertEqual(Set(plain.map(\.slot)), [0, 1])
        XCTAssertLessThanOrEqual(plain.map { $0.x + $0.width }.max() ?? 0, PixelPals.pairWidth(count: 2) + 1)
        XCTAssertTrue(PixelPals.pixels(for: pair, scene: .boop, progress: 0.5).contains { $0.ink == .rose && $0.slot == -1 }, "heart")
        XCTAssertTrue(PixelPals.pixels(for: pair, scene: .ball, progress: 0.2).contains { $0.ink == .gold }, "ball")
        XCTAssertEqual(PixelPals.pixels(for: [pair[0]]).map(\.slot).max(), 0)
    }

    func testOutlineFollowsTheMenuBar() {
        XCTAssertNotEqual(PalPalette.rgb(.outline, provider: .claude, waiting: false, darkBar: true),
                          PalPalette.rgb(.outline, provider: .claude, waiting: false, darkBar: false))
        XCTAssertEqual(PalPalette.rgb(.ink, provider: .claude, waiting: false, darkBar: true), 0x272842, "eyes stay dark")
    }

    func testAllPalsBreatheAndRun() {
        for kind in PalKind.allCases {
            for level in 0...2 {
                var mood = PalMood(session: 72, weekly: 40, activity: level)
                let first = PixelPals.pixels(kind, mood: mood)
                mood.frame = 1
                XCTAssertNotEqual(first, PixelPals.pixels(kind, mood: mood), "\(kind) at \(level)")
            }
        }
    }

    func testSceneRotationAndTiming() {
        var deck = PalSceneDeck()
        var last: PalScene?
        for _ in 0..<20 {
            var seen = Set<PalScene>()
            for _ in 0..<5 {
                let scene = deck.next()
                XCTAssertNotEqual(last, scene)
                seen.insert(scene)
                last = scene
            }
            XCTAssertEqual(seen, [.boop, .ball, .race, .butterfly, .crown])
        }
        let pair = [(kind: PalKind.fox, mood: moods[0]), (kind: PalKind.cat, mood: moods[0])]
        for scene in PalScene.allCases {
            let start = PixelPals.pixels(for: pair, scene: scene)
            XCTAssertNotEqual(start, PixelPals.pixels(for: pair, scene: scene, progress: 0.39), scene.rawValue)
        }
        XCTAssertNotEqual(PixelPals.pixels(for: pair, scene: .race),
                          PixelPals.pixels(for: pair, scene: .race, progress: 1.5 * PalActivity.beat / PalScene.race.duration),
                          "the stride follows the scene clock")
    }

    /// From a passive source: an account query with the week alone means the
    /// plan has no five-hour limit (see NoSessionLimitTests).
    func testSingleWindowKeepsOtherSlotEmpty() {
        let now = Date()
        for kind in [WindowKind.session, .weekly, .other("30d")] {
            let window = UsageWindow(kind: kind, usedPercent: 37, resetsAt: nil, durationMinutes: kind == .other("30d") ? 43_200 : nil)
            let snapshot = UsageSnapshot(provider: .codex, windows: [window], source: .codexSessionLog, observedAt: now)
            let mood = PalMood(snapshot: snapshot, freshness: .live, now: now, activity: 1)
            XCTAssertEqual(mood.session, kind == .weekly ? nil : 63)
            XCTAssertEqual(mood.weekly, kind == .weekly ? 63 : nil)
            XCTAssertFalse(mood.waiting || mood.sleeping)
        }
    }

    func testActivityLevels() {
        XCTAssertEqual(PalActivity.level(tokensPerMinute: 0), 0)
        XCTAssertEqual(PalActivity.level(tokensPerMinute: 300), 1)
        XCTAssertEqual(PalActivity.level(tokensPerMinute: 3_081), 2)
        XCTAssertLessThan(PalActivity.frameInterval(level: 2, sleeping: false), PalActivity.frameInterval(level: 0, sleeping: false))
    }
}

final class ClaudePromotionTests: XCTestCase {
    private let during = Date(timeIntervalSince1970: 1_798_000_000)

    private func end(
        type: String, account: String = "2024-10-29T16:30:17.836238Z",
        subscription: String = "2026-05-14T12:17:52Z", status: String = "active", now: Date? = nil
    ) -> Date? {
        let profile = #"{"account":{"created_at":"\#(account)"},"organization":{"organization_type":"\#(type)","subscription_status":"\#(status)","subscription_created_at":"\#(subscription)"}}"#
        return ClaudePromotion.doubleUsageEnd(profile: Data(profile.utf8), now: now ?? during)
    }

    func testAppliesByPlanAndAccountAge() {
        let expected = ISO8601.parse("2027-01-04T00:00:00Z")
        for plan in ["claude_pro", "claude_max", "claude_ultra", "claude_team"] {
            XCTAssertEqual(end(type: plan), expected, plan)
        }
        for plan in ["claude_free", "claude_enterprise", "api", ""] {
            XCTAssertNil(end(type: plan), plan)
        }
        // Accounts must predate 21 December 10:00 PT; subscribing later is fine.
        XCTAssertNotNil(end(type: "claude_max", account: "2026-12-21T17:59:59Z", subscription: "2026-12-22T00:00:00Z"))
        XCTAssertNil(end(type: "claude_max", account: "2026-12-21T18:00:00Z"))
        XCTAssertNil(end(type: "claude_team", subscription: "2026-12-22T00:00:00Z"), "the organization's age is unknown")
        XCTAssertNil(end(type: "claude_max", status: "canceled"))
    }

    func testOnlyDuringTheOffer() {
        for (time, applies) in [("2026-12-21T18:59:59Z", false), ("2026-12-21T19:00:00Z", true),
                                ("2027-01-03T23:59:59Z", true), ("2027-01-04T00:00:00Z", false)] {
            XCTAssertEqual(end(type: "claude_max", now: ISO8601.parse(time)) != nil, applies, time)
        }
        XCTAssertNil(ClaudePromotion.doubleUsageEnd(profile: Data("[]".utf8), now: during))
    }
}

final class NoSessionLimitTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_570_000)

    private func claude(_ limits: String) throws -> UsageSnapshot {
        try ClaudeOAuthUsageParser.snapshot(from: Data(#"{"five_hour":null,"limits":[\#(limits)]}"#.utf8), planName: "Max", observedAt: now)
    }

    private let week = #"{"kind":"weekly_all","percent":28,"resets_at":"2026-12-31T14:00:00+00:00"}"#
    private let fiveHours = #"{"kind":"session","percent":10,"resets_at":"2026-12-29T22:00:00+00:00"}"#

    func testWeeklyOnlyAccountShowsMax() throws {
        let snapshot = try claude(week)
        XCTAssertTrue(snapshot.hasNoSessionLimit)
        let lines = UsageDisplay.headlineLines(for: snapshot, freshness: .live, now: now)
        XCTAssertEqual(lines.map(\.label), ["5h", "1w"])
        XCTAssertEqual(lines.map(\.percentText), ["MAX", "72%"])
        XCTAssertEqual(lines.first?.detailText, "no limit")

        let mood = PalMood(snapshot: snapshot, freshness: .live, now: now, activity: 0)
        XCTAssertTrue(mood.unlimited)
        XCTAssertFalse(mood.waiting)
        XCTAssertEqual(mood.weekly, 72)
        // Saved and restored across a relaunch.
        let restored = try JSONDecoder().decode(UsageSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertTrue(restored.hasNoSessionLimit)
    }

    func testAnAccountWithBothLimitsIsUnchanged() throws {
        let snapshot = try claude(fiveHours + "," + week)
        XCTAssertFalse(snapshot.hasNoSessionLimit)
        XCTAssertEqual(UsageDisplay.headlineLines(for: snapshot, freshness: .live, now: now).map(\.percentText), ["90%", "72%"])
    }

    func testCodexFollowsTheSameRule() throws {
        func codex(_ json: String) throws -> UsageSnapshot {
            CodexUsageMapper.snapshot(from: try JSONDecoder().decode(CodexRateLimitSnapshotDTO.self, from: Data(json.utf8)), account: nil, observedAt: now)
        }
        let pro = try codex(#"{"planType":"pro","primary":{"usedPercent":16,"windowDurationMins":10080,"resetsAt":1799145905}}"#)
        XCTAssertEqual(UsageDisplay.headlineLines(for: pro, freshness: .live, now: now).map(\.percentText), ["MAX", "84%"])
        let free = try codex(#"{"planType":"free","primary":{"usedPercent":16,"windowDurationMins":43200,"resetsAt":1799145905}}"#)
        XCTAssertFalse(free.hasNoSessionLimit, "a single 30-day window is not the same thing")
        XCTAssertEqual(UsageDisplay.headlineLines(for: free, freshness: .live, now: now).count, 1)
    }

    func testOnlyAnAccountQueryCanTell() throws {
        func statusline(_ windows: [UsageWindow]) -> UsageSnapshot {
            UsageSnapshot(provider: .claude, windows: windows, source: .claudeStatusline, observedAt: now.addingTimeInterval(60))
        }
        let resets = ISO8601.parse("2026-12-31T14:00:00Z")
        let weekly = UsageWindow(kind: .weekly, usedPercent: 29, resetsAt: resets, durationMinutes: 10_080)
        // Claude Code's statusline sometimes carries the week alone.
        XCTAssertFalse(statusline([weekly]).hasNoSessionLimit)
        let both = UsageSnapshot.merged(previous: try claude(fiveHours + "," + week), incoming: statusline([weekly]))
        XCTAssertFalse(both.hasNoSessionLimit)
        XCTAssertEqual(both.session?.usedPercent, 10)
        // Known from the account, it survives a newer statusline value.
        let kept = UsageSnapshot.merged(previous: try claude(week), incoming: statusline([weekly]))
        XCTAssertEqual(kept.source, .claudeStatusline)
        XCTAssertTrue(kept.hasNoSessionLimit)
        // Back on a plan with a five-hour limit.
        var later = try claude(fiveHours + "," + week)
        later.observedAt = now.addingTimeInterval(120)
        XCTAssertFalse(UsageSnapshot.merged(previous: kept, incoming: later).hasNoSessionLimit)
    }

    func testUsedUpWeekStillPauses() throws {
        let snapshot = try claude(week.replacingOccurrences(of: "28", with: "100"))
        XCTAssertTrue(UsageDisplay.headlineLines(for: snapshot, freshness: .live, now: now)[0].isPaused)
        let mood = PalMood(snapshot: snapshot, freshness: .live, now: now, activity: 0)
        XCTAssertTrue(mood.sleeping)
        XCTAssertFalse(mood.unlimited)
    }
}

final class RunnerTests: XCTestCase {
    private let moves: [RunnerPose.Move] = [.sit, .loaf, .sleep, .walk, .run, .stretch, .groom, .belly]
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func testEveryAnimalStaysInsideItsBoxInEveryPose() {
        for kind in RunnerKind.allCases {
            for move in moves {
                for step in 0..<RunnerPose.steps(move) {
                    let parts = Runners.parts(kind, RunnerPose(move: move, step: step), earTwitch: true)
                    let box = (parts.near + parts.far).reduce(CGRect.null) { $0.union($1.boundingBoxOfPath) }
                    XCTAssertGreaterThanOrEqual(box.minX, 0, "\(kind) \(move) \(step)")
                    XCTAssertLessThanOrEqual(box.maxX, Runners.width, "\(kind) \(move) \(step)")
                    XCTAssertGreaterThanOrEqual(box.minY, -1, "\(kind) \(move) \(step)")
                    XCTAssertLessThanOrEqual(box.maxY, 20.6, "\(kind) \(move) \(step) stands on the ground")
                }
            }
        }
    }

    /// What makes it read as a cat: the back arches and the hind feet land
    /// ahead of the front ones (Muybridge, plate 720).
    func testGallopStretchesAndGathers() throws {
        let poses = (0..<8).map { Runners.skeleton(RunnerPose(move: .run, step: $0)) }
        let reach = try poses.map { try XCTUnwrap($0.front[0]).x - XCTUnwrap($0.hind[0]).x }
        XCTAssertGreaterThan(reach[0], 20, "stretched")
        XCTAssertLessThan(try XCTUnwrap(reach.min()), 0, "hind feet pass the front ones")
        XCTAssertGreaterThan(poses[3].arch, poses[0].arch + 2)
        XCTAssertTrue(poses.contains { pose in (pose.front + pose.hind).compactMap { $0 }.allSatisfy { $0.y < Runners.ground } }, "all feet leave the ground")
    }

    private func actors(_ a: PalMood, _ b: PalMood) -> [RunnerStage.Actor] {
        [.init(provider: .claude, kind: .cat, mood: a, stale: false), .init(provider: .codex, kind: .puppy, mood: b, stale: false)]
    }

    func testPicturesChangeOnlyOnTheClock() {
        let start = Date(timeIntervalSinceReferenceDate: 820_000_000.02)
        var stage = RunnerStage(now: start) { $0.upperBound }
        stage.update(actors(PalMood(session: 50, weekly: 50, activity: 2), PalMood(session: 50, weekly: 50)), now: start)
        XCTAssertEqual(stage.picture(at: start), stage.picture(at: start.addingTimeInterval(0.05)))
        XCTAssertNotEqual(stage.picture(at: start), stage.picture(at: start.addingTimeInterval(0.1)))
        XCTAssertEqual(stage.tickInterval, 0.1, accuracy: 0.001)
        XCTAssertEqual(stage.picture(at: start).figures.map(\.pose.move), [.run, stage.picture(at: start).figures[1].pose.move])

        stage.still = true
        XCTAssertEqual(stage.picture(at: start), stage.picture(at: start.addingTimeInterval(7)))
    }

    func testScenesFollowWhatHappens() {
        let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
        func scene(_ before: PalMood, _ after: PalMood) -> RunnerScene? {
            var stage = RunnerStage(now: now) { $0.upperBound }
            stage.update(actors(before, PalMood(session: 50, weekly: 50)), now: now)
            stage.update(actors(after, PalMood(session: 50, weekly: 50)), now: now)
            return stage.scene?.kind
        }
        XCTAssertEqual(scene(PalMood(session: 12, weekly: 50), PalMood(session: 100, weekly: 50)), .refill)
        XCTAssertNil(scene(PalMood(session: 95, weekly: 50), PalMood(session: 100, weekly: 50)))
        XCTAssertEqual(scene(PalMood(session: 0, weekly: 50, sleeping: true), PalMood(session: 100, weekly: 50)), .refill, "used up, then full again")
        XCTAssertEqual(scene(PalMood(session: 0, weekly: 0, sleeping: true), PalMood(session: 60, weekly: 50)), .wake)
        XCTAssertEqual(scene(PalMood(session: 50, weekly: 50, activity: 2), PalMood(session: 50, weekly: 50)), .stretch)

        var stage = RunnerStage(now: now) { $0.upperBound }
        stage.update(actors(PalMood(session: 0, weekly: 0, sleeping: true), PalMood(session: 50, weekly: 50)), now: now)
        stage.play(.pet, actor: 0, now: now)
        XCTAssertNil(stage.scene, "sleeping animals are left alone")
        stage.play(.pet, actor: 1, now: now)
        XCTAssertEqual(stage.scene?.kind, .pet)
        stage.advance(to: now.addingTimeInterval(RunnerScene.pet.duration), calendar: utc)
        XCTAssertNil(stage.scene)
    }

    func testDaysAndHours() throws {
        func date(_ text: String) throws -> Date { try XCTUnwrap(ISO8601.parse(text)) }
        XCTAssertEqual(RunnerCostume.current(at: try date("2026-12-25T12:00:00Z"), calendar: utc), .santa)
        XCTAssertEqual(RunnerCostume.current(at: try date("2026-12-27T12:00:00Z"), calendar: utc), .none)
        XCTAssertEqual(RunnerCostume.current(at: try date("2026-12-30T03:00:00Z"), calendar: utc), .nightcap)

        for (day, expected) in [("2027-01-01T12:00:00Z", true), ("2027-01-02T12:00:00Z", false)] {
            let now = try date(day)
            var stage = RunnerStage(now: now) { $0.lowerBound + ($0.upperBound - $0.lowerBound) * 0.5 }
            stage.update(actors(PalMood(session: 50, weekly: 50), PalMood(session: 50, weekly: 50)), now: now)
            stage.advance(to: now.addingTimeInterval(31), calendar: utc)
            XCTAssertEqual(stage.scene?.kind == .fireworks, expected, day)
            XCTAssertNotNil(stage.scene)
        }
    }
}

final class CatHouseTests: XCTestCase {
    private let kinds: [Provider: RunnerKind] = [.claude: .cat, .codex: .cat]

    private func session(_ id: String, _ provider: Provider = .claude, _ state: AgentSession.State = .working, kittens: Int = 0) -> AgentSession {
        AgentSession(id: id, provider: provider, name: id, project: "p", state: state, children: (0..<kittens).map { .init(id: "k\($0)", title: "task \($0)") })
    }

    private func run(_ house: inout CatHouse, _ seconds: Double, _ check: (CatHouse) -> Void = { _ in }) {
        for _ in 0..<Int(seconds * 20) { house.advance(by: 0.05); check(house) }
    }

    /// Ten minutes in a full house, with every script getting its turn.
    func testEveryoneStaysInTheRoomAndInOnePiece() {
        for seed in 1...4 as ClosedRange<UInt64> {
            var house = CatHouse(seed: seed), acts = Set<CatAct>()
            house.settle([session("a", kittens: 4), session("b"), session("c", .codex), session("d", .codex), session("e", .codex, .waiting)]
                         + (0..<5).map { session("r\($0)", .claude, .resting) }, kinds: kinds)
            run(&house, 600) { house in
                for cat in house.cats {
                    acts.insert(cat.act)
                    XCTAssertTrue((-30...330).contains(cat.x) && (10...192).contains(cat.y) && (0...60).contains(cat.lift), "\(cat.id) at \(cat.x), \(cat.y)")
                    XCTAssertTrue(cat.pose.v.allSatisfy { $0.isFinite && abs($0) < 60 })
                }
            }
            XCTAssertEqual(house.cats.count, 14, "nobody got lost")
            XCTAssertGreaterThan(acts.count, 14, "a varied life: \(acts.map(\.rawValue).sorted())")
        }
    }

    func testRestingCatsSleepEachInTheirOwnBed() {
        var house = CatHouse(seed: 3)
        house.settle((0..<8).map { session("r\($0)", $0 % 2 == 0 ? .claude : .codex, .resting) }, kinds: kinds)
        XCTAssertTrue(house.cats.allSatisfy(\.asleep))
        XCTAssertEqual(Set(house.cats.map(\.bed)).count, 8)
    }

    func testWhoeverLeftDoesNotPileUp() {
        var house = CatHouse(seed: 3)
        house.settle([session("a")], kinds: kinds)
        // Sessions come and go while nothing moves, as in a hidden window.
        for i in 0..<200 { house.update([session("s\(i)", kittens: 2)], kinds: kinds) }
        XCTAssertLessThanOrEqual(house.cats.filter(\.leaving).count, CatHouse.maxLeaving)
        XCTAssertEqual(house.cats.filter { !$0.leaving && !$0.isKitten }.count, 2)
        run(&house, 60)
        XCTAssertEqual(Set(house.cats.filter { !$0.isKitten }.map(\.id)), ["s199", "home-codex"])
    }

    func testBothServicesLiveHereEvenWithoutSessions() {
        var house = CatHouse(seed: 3)
        house.settle([session("a")], kinds: kinds)
        XCTAssertEqual(Set(house.cats.map(\.provider)), [.claude, .codex])
        house.update([session("a"), session("x", .codex)], kinds: kinds)
        run(&house, 30)
        XCTAssertEqual(Set(house.cats.map(\.id)), ["a", "x"], "the stand-in leaves when a real one comes")
    }

    func testEveryEntranceEndsOnTheFloorInsideTheRoom() throws {
        for (n, entrance) in CatHouse.entrances.enumerated() {
            for seed in 1...4 as ClosedRange<UInt64> {
                var house = CatHouse(seed: seed * 31 + UInt64(n))
                house.settle([session("a")], kinds: kinds)
                house.deck = [entrance]
                house.update([session("a"), session("new", .codex, .resting)], kinds: kinds)
                var arrivedAt: Int?
                for tick in 0..<200 {
                    house.advance(by: 0.05)
                    let cat = try XCTUnwrap(house.cats.first { $0.id == "new" }, "\(entrance)")
                    if arrivedAt == nil, !cat.isArriving, cat.lift == 0, cat.scale == 1, cat.place != .box { arrivedAt = tick }
                }
                XCTAssertNotNil(arrivedAt, "\(entrance) never ended")
                let cat = try XCTUnwrap(house.cats.first { $0.id == "new" })
                XCTAssertTrue((0...320).contains(cat.x) && (100...190).contains(cat.y) || cat.layer != nil, "\(entrance) ended at \(cat.x), \(cat.y)")
                for _ in 0..<200 { house.advance(by: 0.05) }
                XCTAssertTrue(house.props.isEmpty, "\(entrance) left something behind")
            }
        }
    }

    /// Sessions open, close and change at random while someone clicks around:
    /// nobody may stay in the air, on the wall, half unpacked or on the way.
    func testNothingGetsStuckWhateverHappens() {
        struct Dice: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return s ^ (s >> 29) } }
        for seed in 1...3 as ClosedRange<UInt64> {
            var dice = Dice(s: seed), house = CatHouse(seed: seed), all: [AgentSession] = [], clock = 0.0, since: [String: Double] = [:]
            house.settle([], kinds: kinds, greeting: true)
            for tick in 0..<8_000 {
                if tick % 20 == 0 {
                    switch Int.random(in: 0..<10, using: &dice) {
                    case 0, 1: all.append(session("s\(tick)", Bool.random(using: &dice) ? .claude : .codex, [.working, .waiting, .resting].randomElement(using: &dice)!))
                    case 2: if !all.isEmpty { all.remove(at: Int.random(in: 0..<all.count, using: &dice)) }
                    case 3, 4: if let i = all.indices.randomElement(using: &dice) { all[i].state = [.working, .waiting, .resting].randomElement(using: &dice)! }
                    case 5, 6: if let i = all.indices.randomElement(using: &dice) { all[i].children = (0..<Int.random(in: 0...9, using: &dice)).map { .init(id: "k\($0)", title: "t") } }
                    case 7: if tick % 3000 == 0 { all = [] }
                    default: house.tap(at: CGPoint(x: CGFloat.random(in: -10...330, using: &dice), y: CGFloat.random(in: -10...200, using: &dice)))
                    }
                    house.update(all, kinds: kinds)
                }
                house.advance(by: 0.05); clock += 0.05
                XCTAssertEqual(Set(house.cats.map(\.id)).count, house.cats.count)
                for cat in house.cats {
                    func lasts(_ what: Bool, _ name: String, _ limit: Double) {
                        let key = cat.id + name
                        guard what else { since[key] = nil; return }
                        let start = since[key] ?? clock
                        since[key] = start
                        if clock - start > limit { XCTFail("seed \(seed), \(Int(clock)) s: \(name) \(cat.act), kitten \(cat.isKitten)"); since[key] = clock }
                    }
                    lasts((cat.lift > 0.5 || cat.rotation != 0) && !cat.isAirborne && !cat.riding, "in the air", 0.6)
                    lasts(cat.layer == nil && cat.y < 105 && !cat.isAirborne && !cat.riding, "on the wall", 0.3)
                    lasts(cat.scale < 1 && !cat.leaving && !cat.isArriving, "too small", 0.6)
                    lasts(cat.isArriving && !cat.leaving, "arriving", 25)
                    lasts(cat.leaving, "leaving", 45)
                }
            }
            XCTAssertLessThan(house.sprites(theme: HouseTheme(dark: true, look: .line), scale: 1).count, 200)
        }
    }

    /// A cat that cannot decide flickers between two acts. It did for minutes
    /// next to a ball that rolled slowly.
    func testCatsDoNotDither() {
        for seed in 1...4 as ClosedRange<UInt64> {
            var house = CatHouse(seed: seed), changes: [String: [Int]] = [:], last: [String: CatAct] = [:], dithered: [String: Int] = [:]
            // A mother asleep on the sofa too, her kittens waiting below.
            house.settle([session("a", kittens: 3), session("b"), session("c", .codex), session("d", .codex), session("e", .codex, .waiting)] + [session("m", .codex, .resting, kittens: 5)], kinds: kinds)
            for tick in 0..<6_000 {
                house.advance(by: 0.05)
                for cat in house.cats {
                    if last[cat.id] != cat.act { last[cat.id] = cat.act; changes[cat.id, default: []].append(tick) }
                    if changes[cat.id, default: []].filter({ tick - $0 < 20 }).count > 5 { dithered[cat.id, default: 0] += 1 }
                }
            }
            for (id, ticks) in dithered { XCTAssertLessThan(ticks, 20, "seed \(seed): \(id) dithered for \(Double(ticks) / 20) s of 300") }
        }
    }

    /// The ball: every round ends, it stays in its room and comes down again.
    func testPlayingWithTheBallEnds() throws {
        for seed in 1...6 as ClosedRange<UInt64> {
            for start in [30, 120, 225] as [CGFloat] {
                var house = CatHouse(seed: seed)
                house.settle([session("a")], kinds: [.claude: .cat])
                let i = try XCTUnwrap(house.cats.firstIndex { $0.id == "a" })
                house.cats[i].x = 150; house.cats[i].y = 170; house.cats[i].layer = nil; house.cats[i].place = nil; house.cats[i].lift = 0; house.cats[i].rotation = 0
                house.cats[i].script = [.yarn(4, .near)]; house.cats[i].elapsed = 0; house.yarn = (start, 0, 0, 0, 1)
                var ended: Int?, hugged = false
                for tick in 0..<1200 {
                    house.advance(by: 0.05)
                    XCTAssertTrue((10...250).contains(house.yarn.x), "\(house.yarn.x)")
                    hugged = hugged || house.cats[i].act == .hug
                    if case .yarn? = house.cats[i].script.first {} else { ended = tick; break }
                }
                XCTAssertNotNil(ended, "seed \(seed), ball at \(start)"); XCTAssertTrue(hugged)
                for _ in 0..<40 { house.advance(by: 0.05) }
                XCTAssertEqual(house.yarn.lift, 0)
            }
        }
    }

    /// Ports read these numbers; every act and place has to be there.
    func testThePortKitCoversEveryActAndPlace() throws {
        let names = Set(PortKit.acts.map(\.name))
        for act in CatAct.allCases where act != .leap { XCTAssertTrue(names.contains(act.rawValue), act.rawValue) }
        XCTAssertEqual(names.count, PortKit.acts.count)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(CatHouse.numbers))
        XCTAssertEqual((CatHouse.numbers["places"] as? [String: Any])?.count, CatHouse.Place.allCases.count)
        XCTAssertEqual((CatHouse.numbers["entrances"] as? [String])?.count, CatHouse.entrances.count)
    }

    func testAKittenMissedByOneLookComesBack() throws {
        for wait in [2, 20, 40, 60, 75, 90] {
            var house = CatHouse(seed: 5)
            house.settle([session("a", kittens: 2)], kinds: kinds)
            house.update([session("a", kittens: 1)], kinds: kinds)
            for _ in 0..<wait { house.advance(by: 0.05) }
            house.update([session("a", kittens: 2)], kinds: kinds)
            for _ in 0..<300 { house.advance(by: 0.05) }
            let kittens = house.cats.filter(\.isKitten)
            XCTAssertEqual(kittens.count, 2, "gone for \(wait) ticks")
            XCTAssertTrue(kittens.allSatisfy { !$0.leaving && $0.scale == 1 })
        }
    }

    func testTheMenuBarIsOnlyWhereTheScreenHasOne() {
        let laptop = (frame: CGRect(x: 0, y: 0, width: 1500, height: 1000), visible: CGRect(x: 0, y: 0, width: 1500, height: 970))
        let above = (frame: CGRect(x: -200, y: 1000, width: 1900, height: 1080), visible: CGRect(x: -200, y: 1000, width: 1900, height: 1050))
        XCTAssertTrue(FloatingPlace.isMenuBar(CGPoint(x: 700, y: 985), screens: [laptop, above]))
        XCTAssertTrue(FloatingPlace.isMenuBar(CGPoint(x: 700, y: 1000), screens: [laptop]))
        XCTAssertFalse(FloatingPlace.isMenuBar(CGPoint(x: 700, y: 900), screens: [laptop, above]))
        XCTAssertFalse(FloatingPlace.isMenuBar(CGPoint(x: 700, y: 1400), screens: [laptop, above]), "the middle of the display above")
        XCTAssertTrue(FloatingPlace.isMenuBar(CGPoint(x: 700, y: 2070), screens: [laptop, above]))
        XCTAssertFalse(FloatingPlace.isMenuBar(CGPoint(x: 5000, y: 985), screens: [laptop, above]))
    }

    func testOnlyLastingWorkCountsAsBusy() {
        var work = Workload()
        func note(_ load: Double, _ seconds: Double, strained: Bool = false) { for _ in 0..<Int(seconds / 5) { work.note(load: load, strained: strained, over: 5) } }
        note(0.95, 10); XCTAssertFalse(work.isBusy, "a short burst")
        note(0.2, 5); note(0.95, 10); XCTAssertFalse(work.isBusy, "two bursts are not one long one")
        note(0.95, 5); XCTAssertTrue(work.isBusy)
        note(0.6, 60); XCTAssertTrue(work.isBusy, "in between it stays as it is")
        note(0.3, 10); XCTAssertTrue(work.isBusy); note(0.3, 5); XCTAssertFalse(work.isBusy)
        note(0.6, 60); XCTAssertFalse(work.isBusy)
        // Hot, or saving power: at once, and until it has been calm for a while.
        note(0.1, 5, strained: true); XCTAssertTrue(work.isBusy)
        note(0.1, 10); XCTAssertTrue(work.isBusy); note(0.1, 5); XCTAssertFalse(work.isBusy)
    }

    func testTheToolTipBelongsToTheItemOnly() {
        let laptop = (frame: CGRect(x: 0, y: 0, width: 2056, height: 1329), visible: CGRect(x: 0, y: 0, width: 2056, height: 1290))
        let above = (frame: CGRect(x: -200, y: 1329, width: 1920, height: 1080), visible: CGRect(x: -200, y: 1329, width: 1920, height: 1050))
        let item = CGRect(x: 1476, y: 1290, width: 154, height: 39)
        func on(_ x: CGFloat, _ y: CGFloat, _ item: CGRect = item) -> Bool { FloatingPlace.isOnItem(CGPoint(x: x, y: y), item: item, screens: [laptop, above]) }
        XCTAssertTrue(on(1500, 1300)); XCTAssertTrue(on(1500, 1329), "the very top of the screen")
        XCTAssertFalse(on(1203, 105), "where it turned up")
        XCTAssertFalse(on(1500, 1200), "below the item"); XCTAssertFalse(on(1300, 1300), "elsewhere in the menu bar")
        XCTAssertTrue(on(900, 2395), "the menu bar of another display"); XCTAssertFalse(on(900, 1800)); XCTAssertFalse(on(9000, 1300))
        // A menu bar that hides itself: the window waits above the screen.
        XCTAssertTrue(on(1500, 1300, item.offsetBy(dx: 0, dy: 39))); XCTAssertFalse(on(1500, 700, item.offsetBy(dx: 0, dy: 39)))
    }

    /// A full house for a few minutes: nobody sits inside anybody else.
    func testNobodySettlesInsideAnother() {
        for seed in 1...3 as ClosedRange<UInt64> {
            var house = CatHouse(seed: seed)
            var list = (0..<6).map { session("w\($0)", $0 % 2 == 0 ? .claude : .codex, .working) } + (0..<5).map { session("r\($0)", $0 % 2 == 0 ? .claude : .codex, .resting) }
            list.append(session("q", .claude, .waiting))
            house.settle(list, kinds: kinds)
            var together: [String: Double] = [:], worst = (0.0, "")
            for tick in 0..<4_800 {
                if tick % 400 == 399 {
                    let n = tick / 400 % 11
                    list[n].state = list[n].state == .resting ? .working : .resting
                    house.update(list, kinds: kinds)
                }
                house.advance(by: 0.05)
                let still = house.cats.filter { !$0.isAirborne && !$0.isArriving && $0.speed == 0 && $0.scale == 1 }
                var now = Set<String>()
                for (n, a) in still.enumerated() {
                    for b in still.dropFirst(n + 1) where hypot(a.x - b.x, (a.y - b.y) * 2) < 13 {
                        let pair = a.id + "+" + b.id; now.insert(pair)
                        together[pair, default: 0] += 0.05
                        if together[pair]! > worst.0 { worst = (together[pair]!, "\(pair) \(a.act) \(b.act) at \(Int(a.x)),\(Int(a.y)) after \(tick / 20) s") }
                    }
                }
                together = together.filter { now.contains($0.key) }
            }
            XCTAssertLessThan(worst.0, 1.5, "seed \(seed): \(worst.1)")
        }
    }

    func testLeavingOrWakingDuringAnEntranceDoesNotStrandTheCat() throws {
        for ride in CatHouse.Ride.allCases {
            var house = CatHouse(seed: 9)
            house.settle([session("a")], kinds: kinds)
            house.deck = [.ride(ride)]
            house.update([session("a"), session("new", .codex, .resting)], kinds: kinds)
            for _ in 0..<12 { house.advance(by: 0.05) }
            house.tap(at: CGPoint(x: 160, y: 170))
            house.update([session("a"), session("new", .codex, .working)], kinds: kinds)
            for _ in 0..<160 { house.advance(by: 0.05) }
            let cat = try XCTUnwrap(house.cats.first { $0.id == "new" })
            XCTAssertFalse(cat.isArriving); XCTAssertEqual(cat.scale, 1); XCTAssertLessThan(cat.lift, 30)
            // The same, but the session ends on the way in.
            house.deck = [.ride(ride)]
            house.update([session("a"), session("brief", .codex)], kinds: kinds)
            for _ in 0..<12 { house.advance(by: 0.05) }
            house.update([session("a")], kinds: kinds)
            for _ in 0..<700 { house.advance(by: 0.05) }
            XCTAssertNil(house.cats.first { $0.id == "brief" }, "\(ride)")
            XCTAssertTrue(house.props.isEmpty)
        }
    }

    func testGreetingBringsTheBusyOnesInWithTheirKittens() throws {
        var house = CatHouse(seed: 3)
        house.settle([session("a", kittens: 2), session("b"), session("r", .codex, .resting)], kinds: kinds, greeting: true)
        XCTAssertEqual(Set(house.cats.filter { $0.isArriving || $0.place == .box && $0.state == .working }.map(\.id)), ["a", "b", "a/k0", "a/k1"])
        XCTAssertTrue(try XCTUnwrap(house.cats.first { $0.id == "r" }).asleep)
        for _ in 0..<400 { house.advance(by: 0.05) }
        XCTAssertTrue(house.cats.allSatisfy { !$0.isArriving && $0.scale == 1 })
    }

    func testTheLampFollowsItsCordAndSpritesStaySmall() {
        var house = CatHouse(seed: 3)
        house.settle([session("a")], kinds: kinds)
        let dark = HouseTheme(dark: true, look: .line), day = HouseTheme(dark: false, look: .line)
        func lit(_ theme: HouseTheme) -> Bool { house.sprites(theme: theme, scale: 2).contains { $0.id == "lamp" } }
        XCTAssertTrue(lit(dark)); XCTAssertFalse(lit(day))
        house.tap(at: CGPoint(x: 17, y: 24))
        XCTAssertFalse(lit(dark)); XCTAssertTrue(lit(day))
        XCTAssertNil(house.laser)
        let sprites = house.sprites(theme: dark, scale: 2)
        XCTAssertEqual(Set(sprites.map(\.id)).count, sprites.count, "one layer for each")
    }

    /// The menu bar ends right above the box, so nothing may stick out.
    func testTheKittenCountStaysInsideTheMenuBar() throws {
        for (look, count) in [(RunnerLook.line, 5), (.silhouette, 12), (.line, 3)] {
            for step in 0..<8 {
                var picture = RunnerPicture(look: look)
                picture.figures = [.init(provider: .claude, kind: .cat, mood: PalMood(session: 60, weekly: 60), pose: RunnerPose(move: .walk, step: step), kittens: count)]
                let k = 4, width = Int(Runners.width) * k, top = 6
                let c = try XCTUnwrap(CGContext(data: nil, width: width, height: (Int(Runners.height) + top) * k, bitsPerComponent: 8, bytesPerRow: width * 4,
                                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                c.translateBy(x: 0, y: CGFloat(c.height)); c.scaleBy(x: CGFloat(k), y: -CGFloat(k)); c.translateBy(x: 0, y: CGFloat(top))
                picture.draw(in: c, darkBar: true)
                let data = try XCTUnwrap(c.data).assumingMemoryBound(to: UInt8.self)
                // One point of the menu bar lies above the box.
                let outside = (0..<(top - 1) * k * width).contains { data[$0 * 4 + 3] > 40 }
                XCTAssertFalse(outside, "\(look) with \(count), step \(step)")
            }
        }
    }

    func testKittensComeAndGoWithSubagents() throws {
        var house = CatHouse(seed: 5)
        house.settle([session("a")], kinds: kinds)
        house.update([session("a", kittens: 3)], kinds: kinds)
        XCTAssertEqual(house.cats.filter(\.isKitten).count, 3)
        let born = try XCTUnwrap(house.cats.first(where: \.isKitten))
        XCTAssertEqual(born.x, 171, "out of the basket house")
        run(&house, 6)
        XCTAssertTrue(house.cats.filter(\.isKitten).allSatisfy { $0.scale == 1 })
        house.update([session("a", kittens: 1)], kinds: kinds)
        run(&house, 14)
        XCTAssertEqual(house.cats.filter(\.isKitten).map(\.id), ["a/k0"])
        // The whole family leaves with its session.
        house.update([], kinds: kinds)
        run(&house, 40)
        XCTAssertEqual(house.cats.map(\.id).sorted(), ["home-claude", "home-codex"])
    }

    func testKittensFollowInSingleFile() throws {
        var house = CatHouse(seed: 9)
        house.settle([session("a", kittens: 3)], kinds: kinds)
        let m = try XCTUnwrap(house.cats.firstIndex { $0.id == "a" })
        for i in house.cats.indices { house.cats[i].script = []; house.cats[i].riding = false; house.cats[i].layer = nil; house.cats[i].lift = 0; house.cats[i].free = false }
        house.cats[m].x = 40; house.cats[m].y = 170; house.cats[m].place = nil
        for i in house.cats.indices where house.cats[i].isKitten { house.cats[i].x = 30; house.cats[i].y = 172 }
        house.cats[m].script = [.go(CGPoint(x: 240, y: 170), 24)]
        run(&house, 6)
        let mother = try XCTUnwrap(house.cats.first { $0.id == "a" }), kittens = house.cats.filter(\.isKitten).sorted { $0.order < $1.order }
        XCTAssertGreaterThan(mother.x, 120)
        XCTAssertEqual(kittens.map(\.x), kittens.map(\.x).sorted(by: >), "first kitten first")
        XCTAssertLessThan(kittens[0].x, mother.x)
        XCTAssertLessThan(mother.x - kittens[2].x, 110, "nobody is left behind")
    }

    /// Feet that carry weight stay where they are while the body moves on.
    func testFeetDoNotSlide() {
        let size: CGFloat = 1.24, steps = 200
        var slid: CGFloat = 0, stance = 0
        for n in 0..<steps {
            let u = CGFloat(n) / CGFloat(steps), next = CGFloat(n + 1) / CGFloat(steps)
            let a = CatPose.at(.walk, u).hind.0, b = CatPose.at(.walk, next).hind.0
            guard a.y >= 20, b.y >= 20, b.x < a.x else { continue }
            stance += 1
            slid = max(slid, abs((b.x - a.x) * size + (next - u) * CatPose.walkStride * size))
        }
        XCTAssertGreaterThan(stance, 110)
        XCTAssertLessThan(slid, 0.001)
    }

    func testPettingAndLaser() throws {
        var house = CatHouse(seed: 2)
        house.settle([session("a"), session("b", .codex)], kinds: kinds)
        let cat = try XCTUnwrap(house.cats.first { $0.layer == nil })
        XCTAssertNotNil(house.label(at: CGPoint(x: cat.x, y: cat.y - cat.lift - 9 * cat.size)))
        XCTAssertNil(house.label(at: CGPoint(x: 100, y: 5)))
        house.tap(at: CGPoint(x: cat.x, y: cat.y - cat.lift - 9 * cat.size))
        XCTAssertTrue(house.cats.contains { $0.emote != nil })
        XCTAssertNil(house.laser)
        // A clear spot on the floor.
        let clear = try XCTUnwrap(stride(from: 30, through: 290, by: 10).map { CGPoint(x: $0, y: 172) }.first { house.label(at: $0) == nil })
        for i in house.cats.indices { house.cats[i].layer = nil; house.cats[i].place = nil; house.cats[i].script = [.act(.sit, 9, nil)]; house.cats[i].act = .sit; house.cats[i].y = 172 }
        house.tap(at: clear)
        if house.laser != nil {
            run(&house, 3.2)
            XCTAssertTrue(house.cats.contains { abs($0.x - clear.x) < 45 }, "someone chases it")
        }
        run(&house, 7)
        XCTAssertNil(house.laser)
    }

    func testTooManySessionsAreCounted() {
        var house = CatHouse(seed: 1)
        house.settle((0..<15).map { session("s\($0)", $0 % 2 == 0 ? .claude : .codex, $0 < 3 ? .working : .resting, kittens: $0 == 0 ? 9 : 0) }, kinds: kinds)
        XCTAssertEqual(house.cats.filter { !$0.isKitten }.count, CatHouse.maxAdults)
        XCTAssertEqual(house.hiddenAdults, 3)
        XCTAssertEqual(house.cats.filter(\.isKitten).count, CatHouse.maxKittens)
    }

    func testThreeFiguresWalkInARowWithRoomForNumbers() {
        XCTAssertEqual(RunnerPicture.width(count: 2), 82); XCTAssertEqual(PixelPals.pairWidth(count: 2), 80); XCTAssertEqual(PixelPals.pairWidth(count: 1), 38)
        XCTAssertEqual(RunnerPicture.width(count: 3, spread: 26), 202)
        XCTAssertEqual(RunnerPicture.width(count: 3), 124, "without numbers three take less than two with them")
        // Ink only where the figures are, never where the numbers go.
        var picture = RunnerPicture(look: .line, figures: Provider.allCases.map { .init(provider: $0, kind: .cat, mood: PalMood(session: 60, weekly: 60), pose: .init(move: .walk, step: 2)) })
        picture.spread = 26
        let context = CGContext(data: nil, width: 202, height: 30, bitsPerComponent: 8, bytesPerRow: 808, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: 0, y: 30); context.scaleBy(x: 1, y: -1); context.translateBy(x: 0, y: 4)
        picture.draw(in: context, darkBar: true)
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        for slot in 0..<3 {
            func ink(_ range: Range<Int>) -> Int { range.reduce(0) { sum, x in sum + (0..<30).filter { bytes[($0 * 202 + x) * 4 + 3] > 20 }.count } }
            XCTAssertGreaterThan(ink(slot * 68..<slot * 68 + 40), 100); XCTAssertEqual(ink(slot * 68 + 42..<min(202, slot * 68 + 66)), 0)
        }
        let pals = PixelPals.pixels(for: [(.fox, PalMood(session: 60, weekly: 60)), (.cat, PalMood(session: 60, weekly: 60)), (.whale, PalMood(session: 60, weekly: 60))], spread: 26)
        XCTAssertEqual(Set(pals.map(\.slot)), [0, 1, 2])
        XCTAssertTrue(pals.allSatisfy { (($0.x + 2) / 68) == $0.slot && $0.x + $0.width <= $0.slot * 68 + 41 })
    }

    func testAntigravityAgesSlowlyAndAssumesAPassedReset() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func shot(_ weekly: Double, _ reset: TimeInterval) -> UsageSnapshot {
            UsageSnapshot(provider: .antigravity, windows: [.init(kind: .session, usedPercent: 40, resetsAt: now - 7_200, durationMinutes: 300), .init(kind: .weekly, usedPercent: weekly, resetsAt: now + reset)], source: .antigravityStatusline, observedAt: now - 10_000)
        }
        let policy = PollPolicy.for(.antigravity)
        XCTAssertEqual(Freshness.evaluate(observedAt: now - 3_000, now: now, liveWindow: policy.liveWindow, staleAfter: policy.staleAfter), .live)
        XCTAssertEqual(Freshness.evaluate(observedAt: now - 10_000, now: now, liveWindow: policy.liveWindow, staleAfter: policy.staleAfter), .recent)
        XCTAssertEqual(PollPolicy.for(.claude).staleAfter, 900)
        XCTAssertEqual(UsageDisplay.headlineLines(for: shot(30, 90_000), freshness: .recent, now: now).map(\.remainingPercent), [100, 70])
        // The week is used up: nothing works until it starts again.
        XCTAssertEqual(UsageDisplay.headlineLines(for: shot(100, 90_000), freshness: .recent, now: now).map(\.isPaused), [true, false])
        XCTAssertEqual(UsageDisplay.headlineLines(for: shot(100, -60), freshness: .recent, now: now).map(\.remainingPercent), [100, 100])
    }

    func testAFamilyHasOneColorThatCanBeSeen() {
        // White on dark bars, near black on light ones, unless little is left.
        for dark in [true, false] {
            func body(_ left: Int, sleeping: Bool = false) -> UInt32 { Runners.body(PalMood(session: left, weekly: 60, sleeping: sleeping), darkBar: dark) }
            XCTAssertEqual(body(60), Runners.ink(darkBar: dark))
            XCTAssertEqual(body(10), Runners.warning(darkBar: dark))
            XCTAssertEqual(body(5), Runners.critical(darkBar: dark))
            XCTAssertEqual(body(0, sleeping: true), Runners.ink(darkBar: dark))
        }
        // Red mother, red little ones: no white or half-faded red anywhere.
        let size = (w: 200, h: 130)
        for look in RunnerLook.allCases where look != .silhouette {
            let context = CGContext(data: nil, width: size.w, height: size.h, bitsPerComponent: 8, bytesPerRow: size.w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.translateBy(x: 0, y: CGFloat(size.h)); context.scaleBy(x: 5, y: -5); context.translateBy(x: 0, y: 4)
            RunnerPicture(look: look, figures: [.init(provider: .claude, kind: .cat, mood: PalMood(session: 4, weekly: 60), pose: .init(move: .walk, step: 2), kittens: 2)]).draw(in: context, darkBar: true)
            let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
            var red = 0, white = 0
            // Above the ground line.
            for y in 0..<(size.h - 30) { for x in 0..<size.w {
                let i = (y * size.w + x) * 4
                guard bytes[i + 3] > 250 else { continue }
                if bytes[i] > 240, abs(Int(bytes[i + 1]) - 0x76) < 6 { red += 1 }
                if bytes[i + 1] > 230 { white += 1 }
            } }
            XCTAssertGreaterThan(red, 1_000); XCTAssertEqual(white, 0)
        }
    }

    func testMenuBarMotherCarriesHerKittensWithoutGrowing() {
        let now = Date(timeIntervalSinceReferenceDate: 820_000_000), mood = PalMood(session: 50, weekly: 50)
        var stage = RunnerStage(now: now) { $0.upperBound }
        stage.update([.init(provider: .claude, kind: .cat, mood: mood, stale: false, kittens: 4), .init(provider: .codex, kind: .cat, mood: mood, stale: false)], now: now)
        let picture = stage.picture(at: now)
        XCTAssertEqual(picture.figures.map(\.kittens), [4, 0])
        XCTAssertEqual(picture.figures[0].pose.move, .walk, "working, even before a token is written")
        XCTAssertEqual(picture.width, RunnerPicture.width(count: 2))
        stage.advance(to: now.addingTimeInterval(200))
        XCTAssertNil(stage.scene, "no somersaults with little ones on board")
    }
}
