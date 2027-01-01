import CryptoKit
import XCTest
@testable import UsageCore
@testable import UsageProviders

final class CodexAppServerClientTests: XCTestCase {
    private var client: CodexAppServerClient!

    override func setUpWithError() throws {
        client = CodexAppServerClient(
            executableURL: URL(fileURLWithPath: "/usr/bin/env"),
            arguments: ["python3", try fakeServerPath()],
            requestTimeout: 2
        )
    }

    override func tearDown() {
        client.stop()
        client = nil
    }

    func testHandshakeAndRateLimitRead() async throws {
        try await client.start(clientVersion: "test")
        let data = try await client.request("account/rateLimits/read")
        let response = try JSONDecoder().decode(CodexRateLimitsResponseDTO.self, from: data)
        XCTAssertEqual(response.codexSnapshot?.primary?.usedPercent, 40)
    }

    func testDeliversNotifications() async throws {
        let received = expectation(description: "rate limit push")
        client.setHandlers(notification: { method, params in
            if method == "account/rateLimits/updated", params != nil { received.fulfill() }
        }, termination: nil)
        try await client.start(clientVersion: "test")
        _ = try await client.request("account/rateLimits/read")
        _ = try await client.request("account/read")
        await fulfillment(of: [received], timeout: 5)
    }

    func testServerErrorsAndTimeouts() async throws {
        try await client.start(clientVersion: "test")
        do {
            _ = try await client.request("does/not/exist")
            XCTFail("expected an error")
        } catch let error as CodexAppServerClient.ClientError {
            guard case .server(code: -32601, _) = error else { return XCTFail("unexpected \(error)") }
        }

        do {
            _ = try await client.request("test/silent")
            XCTFail("expected a timeout")
        } catch let error as CodexAppServerClient.ClientError {
            XCTAssertEqual(error, .timeout(method: "test/silent"))
        }
    }

    func testAnswersServerRequestsAndKeepsWorking() async throws {
        try await client.start(clientVersion: "test")
        _ = try await client.request("test/serverRequest")
        let data = try await client.request("account/read")
        let account = try JSONDecoder().decode(CodexAccountResponseDTO.self, from: data)
        XCTAssertEqual(account.account?.email, "me@example.com")
    }

    func testProcessExitFailsPendingRequestsAndAllowsRestart() async throws {
        try await client.start(clientVersion: "test")
        do {
            _ = try await client.request("test/exit")
            XCTFail("expected exit error")
        } catch let error as CodexAppServerClient.ClientError {
            guard case .processExited = error else { return XCTFail("unexpected \(error)") }
        }
        XCTAssertFalse(client.isRunning)

        try await client.start(clientVersion: "test")
        XCTAssertTrue(client.isRunning)
    }
}

final class CodexProviderTests: XCTestCase {
    func testReadsAccountAndMergesPushUpdates() async throws {
        let fakeCodex = try makeFakeCodexExecutable()
        let provider = CodexProvider(clientVersion: "test")
        provider.setExecutableOverride(fakeCodex.path)
        defer { provider.shutdown() }

        let pushed = expectation(description: "merged push")
        provider.setHandlers(push: { snapshot in
            if snapshot.session?.remainingPercent == 55, snapshot.weekly?.remainingPercent == 48 {
                pushed.fulfill()
            }
        }, accountChanged: nil, loginCompleted: nil)

        let snapshot = try await provider.read()
        XCTAssertEqual(snapshot.session?.remainingPercent, 60)
        XCTAssertEqual(snapshot.weekly?.remainingPercent, 48)
        XCTAssertEqual(snapshot.planName, "Pro")
        XCTAssertEqual(snapshot.accountLabel, "me@example.com")

        // The fake pushes a sparse update during the next account/read; it
        // must merge onto the full read instead of dropping the weekly window.
        _ = try await provider.read()
        await fulfillment(of: [pushed], timeout: 5)
    }

    /// With plugins on, each start clones their repositories and can leave an
    /// empty folder behind (7,479 of them were found on one Mac).
    func testStartsCodexWithPluginsOff() async throws {
        let log = try temporaryDirectory().appendingPathComponent("arguments")
        let provider = CodexProvider(clientVersion: "test")
        provider.setExecutableOverride(try makeFakeCodexExecutable(argumentsLog: log).path)
        defer { provider.shutdown() }

        _ = try await provider.read()
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "app-server\n-c\nfeatures.plugins=false\n")
    }

    func testLoginReturnsBrowserURLAndCompletes() async throws {
        let fakeCodex = try makeFakeCodexExecutable()
        let provider = CodexProvider(clientVersion: "test")
        provider.setExecutableOverride(fakeCodex.path)
        defer { provider.shutdown() }

        let completed = expectation(description: "login completed")
        provider.setHandlers(push: nil, accountChanged: nil, loginCompleted: { success, _ in
            if success { completed.fulfill() }
        })

        let url = try await provider.startChatGPTLogin()
        XCTAssertEqual(url.absoluteString, "https://auth.example.com/start")
        await fulfillment(of: [completed], timeout: 5)
    }

    /// A process that is alive but no longer answers must be replaced, or
    /// every later read times out until the app is relaunched.
    func testUnresponsiveAppServerIsRestartedAfterATimeout() async throws {
        let marker = try temporaryDirectory().appendingPathComponent("hung-once").path
        let fakeCodex = try makeFakeCodexExecutable(environment: ["FAKE_HANG_ONCE_MARKER": marker])
        let provider = CodexProvider(clientVersion: "test", requestTimeout: 1)
        provider.setExecutableOverride(fakeCodex.path)
        defer { provider.shutdown() }

        do {
            _ = try await provider.read()
            XCTFail("expected a timeout")
        } catch {
            XCTAssertEqual(error as? CodexAppServerClient.ClientError, .timeout(method: "account/read"))
        }

        let snapshot = try await provider.read()
        XCTAssertEqual(snapshot.session?.remainingPercent, 60, "the next read starts a fresh app-server")
    }

    func testMissingExecutableIsReportedAsNotInstalled() async {
        let provider = CodexProvider(clientVersion: "test")
        provider.setExecutableOverride("/nonexistent/codex")
        do {
            _ = try await provider.read()
            XCTFail("expected notInstalled")
        } catch {
            XCTAssertEqual(error as? CodexProviderError, .notInstalled)
        }
    }
}

final class ClaudeProviderTests: XCTestCase {
    func testCredentialFileFallbackWithoutKeychain() async throws {
        let directory = try temporaryDirectory()
        let file = directory.appendingPathComponent(".credentials.json")
        try Data(#"{"claudeAiOauth":{"accessToken":"tok","expiresAt":4102444800000,"subscriptionType":"pro"}}"#.utf8).write(to: file)

        let credentials = try await ClaudeCredentialStore(credentialsFile: file).read(allowKeychain: false)
        XCTAssertEqual(credentials.accessToken, "tok")
        XCTAssertEqual(credentials.subscriptionType, "pro")
    }

    func testEndedLoginInFileAsksToSignIn() async throws {
        let file = try temporaryDirectory().appendingPathComponent(".credentials.json")
        try Data(#"{"claudeAiOauth":{"accessToken":"","refreshToken":"","expiresAt":0,"loginEnded":"time_limit"}}"#.utf8).write(to: file)
        XCTAssertThrowsError(try ClaudeCredentials.parse(Data(contentsOf: file))) { error in
            XCTAssertEqual(error as? ClaudeCredentials.ParseError, .missingAccessToken)
        }
    }

    func testMissingLoginWithoutConsentAsksToConnect() async {
        let store = ClaudeCredentialStore(credentialsFile: URL(fileURLWithPath: "/nonexistent/.credentials.json"))
        do {
            _ = try await store.read(allowKeychain: false)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? ClaudeProviderError, .keychainNotAllowed)
        }
    }

    /// `security -w` answers in hex when the login holds non-ASCII bytes.
    func testSecurityOutputIsDecodedWhenPrintedAsHex() throws {
        let login = Data(#"{"claudeAiOauth":{"accessToken":"tok","expiresAt":4102444800000},"mcpOAuth":{"사내 서버|1":{}}}"#.utf8)
        let hex = login.map { String(format: "%02x", $0) }.joined()

        let decoded = ClaudeCredentialStore.secretData(fromSecurityOutput: hex + "\n")
        XCTAssertEqual(decoded, login, "the exact stored bytes come back")
        XCTAssertEqual(try ClaudeCredentials.parse(decoded).accessToken, "tok")
        XCTAssertEqual(ClaudeCredentialStore.secretData(fromSecurityOutput: hex.uppercased()), login)

        // Plain text answers are left alone, apart from the trailing newline.
        let plain = #"{"claudeAiOauth":{"accessToken":"tok"}}"#
        XCTAssertEqual(ClaudeCredentialStore.secretData(fromSecurityOutput: plain + "\n"), Data(plain.utf8))
        XCTAssertEqual(ClaudeCredentialStore.secretData(fromSecurityOutput: "abc"), Data("abc".utf8), "odd length is not hex")
        XCTAssertEqual(ClaudeCredentialStore.secretData(fromSecurityOutput: "zz"), Data("zz".utf8))
        XCTAssertEqual(ClaudeCredentialStore.secretData(fromSecurityOutput: ""), Data())
    }

    func testRetryAfterHeaderParsing() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(ClaudeUsageClient.retryAfter("120", now: now), 120)
        XCTAssertNil(ClaudeUsageClient.retryAfter(nil, now: now))
        XCTAssertNil(ClaudeUsageClient.retryAfter("soon", now: now))
        let date = ClaudeUsageClient.retryAfter("Fri, 15 Jan 2027 08:05:00 GMT", now: now)
        XCTAssertEqual(date ?? -1, 300, accuracy: 1)
        XCTAssertEqual(ClaudeProviderError.rateLimited(retryAfter: nil).retryAfter, 300)
        XCTAssertEqual(ClaudeProviderError.rateLimited(retryAfter: 0).retryAfter, 300, "Retry-After: 0 still waits")
        XCTAssertEqual(ClaudeProviderError.rateLimited(retryAfter: 900).retryAfter, 900)
    }
}

final class ClaudeTokenRenewalTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func tearDown() {
        StubURLProtocol.handler = nil
    }

    private func expiredLogin(in directory: URL) throws -> URL {
        let file = directory.appendingPathComponent(".credentials.json")
        try Data(#"{"claudeAiOauth":{"accessToken":"at-old","refreshToken":"rt-old","expiresAt":1700000000000,"subscriptionType":"pro"},"other":1}"#.utf8).write(to: file)
        return file
    }

    private func provider(file: URL, autoRefresh: Bool = true) -> ClaudeProvider {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return ClaudeProvider(
            appVersion: "test",
            keychainAllowed: false,
            autoRefresh: autoRefresh,
            store: ClaudeCredentialStore(credentialsFile: file),
            session: URLSession(configuration: configuration)
        )
    }

    private static let usageBody = Data(#"{"five_hour":{"utilization":12,"resets_at":"2027-01-15T08:00:00+00:00"}}"#.utf8)

    func testRenewsExpiredLoginAndWritesItBack() async throws {
        let file = try expiredLogin(in: try temporaryDirectory())
        var refreshBody: [String: String]?
        StubURLProtocol.handler = { request in
            if request.url == ClaudeTokenRefreshClient.endpoint {
                refreshBody = (try? JSONSerialization.jsonObject(with: request.bodyData)) as? [String: String]
                return (200, Data(#"{"access_token":"at-new","refresh_token":"rt-new","expires_in":28800}"#.utf8))
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer at-new")
            return (200, Self.usageBody)
        }

        let snapshot = try await provider(file: file).read(now: now)
        XCTAssertEqual(snapshot.windows.first?.usedPercent, 12)
        XCTAssertEqual(refreshBody?["refresh_token"], "rt-old")

        let saved = try ClaudeCredentials.parse(Data(contentsOf: file))
        XCTAssertEqual(saved.accessToken, "at-new")
        XCTAssertEqual(saved.refreshToken, "rt-new")
        XCTAssertEqual(saved.subscriptionType, "pro")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(root["other"] as? Int, 1)
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    func testDoubleUsageIsAskedOncePerLoginAndOnlyDuringTheOffer() async throws {
        let file = try temporaryDirectory().appendingPathComponent(".credentials.json")
        func signIn(_ token: String) throws {
            try Data(#"{"claudeAiOauth":{"accessToken":"\#(token)","expiresAt":4102444800000}}"#.utf8).write(to: file)
        }
        try signIn("at-old-account")
        var asked: [String] = []
        var status = 200
        StubURLProtocol.handler = { request in
            guard request.url == ClaudeUsageClient.profileEndpoint else { return (200, Self.usageBody) }
            let token = request.value(forHTTPHeaderField: "Authorization") ?? ""
            asked.append(token)
            let created = token.hasSuffix("at-new-account") ? "2026-12-22T00:00:00Z" : "2024-10-29T16:30:17.836238Z"
            return (status, Data(#"{"account":{"created_at":"\#(created)"},"organization":{"organization_type":"claude_max","subscription_status":"active"}}"#.utf8))
        }
        let during = Date(timeIntervalSince1970: 1_798_000_000)
        let end = Date(timeIntervalSince1970: 1_799_020_800)
        let provider = provider(file: file)

        let before = await provider.doubleUsageEnd(now: Date(timeIntervalSince1970: 1_797_879_599))
        XCTAssertNil(before)
        XCTAssertEqual(asked, [], "no request outside the offer")

        status = 500
        let failed = await provider.doubleUsageEnd(now: during)
        XCTAssertNil(failed)
        status = 200
        for _ in 0..<2 {
            let value = await provider.doubleUsageEnd(now: during)
            XCTAssertEqual(value, end)
        }
        XCTAssertEqual(asked.count, 2, "one failed try, one answer, then remembered")

        // Another account signs in: its own age decides.
        try signIn("at-new-account")
        provider.setKeychainAllowed(false)
        let other = await provider.doubleUsageEnd(now: during)
        XCTAssertNil(other)
        XCTAssertEqual(asked.last, "Bearer at-new-account")

        let after = await provider.doubleUsageEnd(now: end)
        XCTAssertNil(after)
        XCTAssertEqual(asked.count, 3)
    }

    func testClaudeCodeRenewalDuringRefreshWins() async throws {
        let file = try expiredLogin(in: try temporaryDirectory())
        let newer = Data(#"{"claudeAiOauth":{"accessToken":"at-claude","refreshToken":"rt-claude","expiresAt":4102444800000}}"#.utf8)
        StubURLProtocol.handler = { request in
            if request.url == ClaudeTokenRefreshClient.endpoint {
                // Claude Code saves its own renewal while ours is in flight.
                try? newer.write(to: file)
                return (200, Data(#"{"access_token":"at-mine","refresh_token":"rt-mine","expires_in":28800}"#.utf8))
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer at-claude")
            return (200, Self.usageBody)
        }

        _ = try await provider(file: file).read(now: now)
        XCTAssertEqual(try Data(contentsOf: file), newer, "Claude Code's login must not be overwritten")
    }

    func testRejectedRefreshReportsExpiredAndBacksOff() async throws {
        let file = try expiredLogin(in: try temporaryDirectory())
        var refreshCalls = 0
        StubURLProtocol.handler = { _ in
            refreshCalls += 1
            return (400, Data(#"{"error":"invalid_grant"}"#.utf8))
        }
        let provider = provider(file: file)

        for offset in [0.0, 60] {
            do {
                _ = try await provider.read(now: now.addingTimeInterval(offset))
                XCTFail("expected an error")
            } catch {
                XCTAssertEqual(error as? ClaudeProviderError, .refreshRejected, "a dead refresh token needs /login, not just opening Claude Code")
            }
        }
        XCTAssertEqual(refreshCalls, 1, "a rejected refresh is not retried on every poll")
        XCTAssertEqual(try ClaudeCredentials.parse(Data(contentsOf: file)).accessToken, "at-old")
    }

    func testFailedWriteBackIsReportedButLoginStillWorks() async throws {
        let directory = try temporaryDirectory()
        let file = try expiredLogin(in: directory)
        StubURLProtocol.handler = { request in
            if request.url == ClaudeTokenRefreshClient.endpoint {
                // Make the directory read-only so the atomic save fails.
                try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
                return (200, Data(#"{"access_token":"at-new","refresh_token":"rt-new","expires_in":28800}"#.utf8))
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer at-new")
            return (200, Self.usageBody)
        }
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }

        let provider = provider(file: file)
        let snapshot = try await provider.read(now: now)
        XCTAssertEqual(snapshot.windows.first?.usedPercent, 12, "the renewed login is still used by this app")
        XCTAssertNotNil(provider.writeBackProblem)
        XCTAssertEqual(try ClaudeCredentials.parse(Data(contentsOf: file)).accessToken, "at-old")
    }

    /// Waking from sleep often polls before Wi-Fi is back. That must not lock
    /// renewal out for ten minutes: the refresh token was never spent.
    func testNetworkFailureDuringRenewalIsRetriedOnTheNextPoll() async throws {
        let file = try expiredLogin(in: try temporaryDirectory())
        var refreshCalls = 0
        StubURLProtocol.handler = { request in
            if request.url == ClaudeTokenRefreshClient.endpoint {
                refreshCalls += 1
                if refreshCalls == 1 { return (StubURLProtocol.offline, Data()) }
                return (200, Data(#"{"access_token":"at-new","refresh_token":"rt-new","expires_in":28800}"#.utf8))
            }
            return (200, Self.usageBody)
        }
        let provider = provider(file: file)

        do {
            _ = try await provider.read(now: now)
            XCTFail("expected a network error")
        } catch {
            guard case .network? = error as? ClaudeProviderError else { return XCTFail("unexpected \(error)") }
        }

        let snapshot = try await provider.read(now: now.addingTimeInterval(30))
        XCTAssertEqual(snapshot.windows.first?.usedPercent, 12)
        XCTAssertEqual(refreshCalls, 2, "the next poll renews instead of waiting out the ten-minute backoff")
        XCTAssertEqual(try ClaudeCredentials.parse(Data(contentsOf: file)).accessToken, "at-new")
    }

    /// While a failed renewal waits to be retried, the reason shown is the one
    /// from that attempt, not a rejection left over from an earlier one.
    func testRetryWaitRepeatsTheLatestFailureNotAnOlderRejection() async throws {
        let file = try expiredLogin(in: try temporaryDirectory())
        var status = 400
        StubURLProtocol.handler = { _ in (status, Data(#"{"error":"x"}"#.utf8)) }
        let provider = provider(file: file)

        func failure(at offset: TimeInterval) async -> ClaudeProviderError? {
            do {
                _ = try await provider.read(now: now.addingTimeInterval(offset))
                XCTFail("expected an error")
                return nil
            } catch {
                return error as? ClaudeProviderError
            }
        }

        let first = await failure(at: 0)
        XCTAssertEqual(first, .refreshRejected)

        // Past the retry wait the server is merely unwell.
        status = 503
        let second = await failure(at: ClaudeProvider.refreshRetryInterval + 60)
        XCTAssertEqual(second, .http(status: 503))
        let third = await failure(at: ClaudeProvider.refreshRetryInterval + 120)
        XCTAssertEqual(third, .http(status: 503), "a server error must not be reported as \"run /login\"")
    }

    /// After a failed save the warning asks the user to run /login in Claude
    /// Code. Once they did, the warning has to go away on its own.
    func testWriteBackWarningClearsOnceTheStoreHoldsAValidLogin() async throws {
        let directory = try temporaryDirectory()
        let file = try expiredLogin(in: directory)
        StubURLProtocol.handler = { request in
            if request.url == ClaudeTokenRefreshClient.endpoint {
                try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
                return (200, Data(#"{"access_token":"at-new","refresh_token":"rt-new","expires_in":28800}"#.utf8))
            }
            return (200, Self.usageBody)
        }
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }

        let provider = provider(file: file)
        _ = try await provider.read(now: now)
        XCTAssertNotNil(provider.writeBackProblem)

        // Still nothing usable stored: the warning stays.
        _ = try await provider.read(now: now.addingTimeInterval(60))
        XCTAssertNotNil(provider.writeBackProblem)

        // The user signs Claude Code in again.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try Data(#"{"claudeAiOauth":{"accessToken":"at-relogin","refreshToken":"rt-relogin","expiresAt":4102444800000}}"#.utf8).write(to: file)
        var usedToken: String?
        StubURLProtocol.handler = { request in
            usedToken = request.value(forHTTPHeaderField: "Authorization")
            return (200, Self.usageBody)
        }
        _ = try await provider.read(now: now.addingTimeInterval(120))
        XCTAssertNil(provider.writeBackProblem, "the stored login is valid again")
        XCTAssertEqual(usedToken, "Bearer at-relogin", "both apps share the stored login again")
    }

    func testErrorDescriptionHidesLongSecrets() {
        let secretish = String(repeating: "7b22616363657373546f6b656e223a", count: 3)
        let text = ClaudeProvider.describe(ClaudeCredentialWriter.WriteError.keychain("security: add-generic-password -X \(secretish) failed"))
        XCTAssertFalse(text.contains(secretish))
        XCTAssertTrue(text.contains("failed"))
    }

    private func validLogin(_ token: String, in directory: URL) throws -> URL {
        let file = directory.appendingPathComponent(".credentials.json")
        try Data(#"{"claudeAiOauth":{"accessToken":"\#(token)","refreshToken":"rt","expiresAt":4102444800000}}"#.utf8).write(to: file)
        return file
    }

    func testRateLimitWithReplacedTokenRetriesWithTheNewOne() async throws {
        // Claude Code rotated its login; the server answers the old token with 429.
        let directory = try temporaryDirectory()
        let file = try validLogin("at-old", in: directory)
        var authorizations: [String] = []
        StubURLProtocol.handler = { request in
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            authorizations.append(auth)
            if auth == "Bearer at-old" {
                _ = try? self.validLogin("at-new", in: directory)
                return (429, Data())
            }
            return (200, Self.usageBody)
        }

        let snapshot = try await provider(file: file, autoRefresh: false).read(now: now)
        XCTAssertEqual(snapshot.windows.first?.usedPercent, 12)
        XCTAssertEqual(authorizations, ["Bearer at-old", "Bearer at-new"])
    }

    func testRateLimitWithSameTokenWaits() async throws {
        let file = try validLogin("at-same", in: try temporaryDirectory())
        var calls = 0
        StubURLProtocol.handler = { _ in
            calls += 1
            return (429, Data())
        }
        do {
            _ = try await provider(file: file, autoRefresh: false).read(now: now)
            XCTFail("expected rate limit")
        } catch {
            guard case .rateLimited? = error as? ClaudeProviderError else { return XCTFail("unexpected \(error)") }
        }
        XCTAssertEqual(calls, 1, "the same token is not retried right away")
    }

    func testAutoRefreshOffNeverCallsServer() async throws {
        let file = try expiredLogin(in: try temporaryDirectory())
        StubURLProtocol.handler = { _ in
            XCTFail("no network expected")
            return (500, Data())
        }
        do {
            _ = try await provider(file: file, autoRefresh: false).read(now: now)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? ClaudeProviderError, .tokenExpired)
        }
    }

    func testChangedUsageFormatIsReportedAsSuch() async throws {
        let file = try validLogin("at", in: try temporaryDirectory())
        StubURLProtocol.handler = { _ in (200, Data(#"{"brand_new_shape":{"x":1}}"#.utf8)) }
        do {
            _ = try await provider(file: file, autoRefresh: false).read(now: now)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? ClaudeProviderError, .usageFormatChanged)
        }
    }

    func testBlankStoredLoginMeansSignedOutNotDamaged() throws {
        // Claude Code blanks both tokens when a login reaches its maximum lifetime.
        let signedOut = Data(#"{"claudeAiOauth":{"accessToken":"","refreshToken":"","expiresAt":0}}"#.utf8)
        XCTAssertThrowsError(try ClaudeCredentials.parse(signedOut)) { error in
            XCTAssertEqual(ClaudeCredentialStore.problem(readingStoredLogin: error), .notSignedIn)
        }
        let truncated = Data(#"{"claudeAiOauth":{"accessToken":"at-cut-of"#.utf8)
        XCTAssertThrowsError(try ClaudeCredentials.parse(truncated)) { error in
            XCTAssertEqual(ClaudeCredentialStore.problem(readingStoredLogin: error), .storedLoginUnreadable)
        }
    }

    func testKeychainAccountParsingAndCommand() {
        let attributes = """
        keychain: "/Users/me/Library/Keychains/login.keychain-db"
        attributes:
            "acct"<blob>="larry"
            "svce"<blob>="Claude Code-credentials"
        """
        XCTAssertEqual(ClaudeCredentialWriter.account(fromAttributes: attributes), "larry")
        XCTAssertNil(ClaudeCredentialWriter.account(fromAttributes: "\"acct\"<blob>=<NULL>"))

        XCTAssertEqual(
            ClaudeCredentialWriter.keychainUpdateArguments(account: "larry", data: Data("{}".utf8)),
            ["add-generic-password", "-U", "-a", "larry", "-s", "Claude Code-credentials", "-X", "7b7d"]
        )
    }

    /// Real logins are ~2-6 KB; `security -i` used to cut them at ~4 KB of hex.
    func testLargeLoginSurvivesKeychainWriteExactly() async throws {
        let keychain = try temporaryDirectory().appendingPathComponent("test.keychain-db").path
        let security = URL(fileURLWithPath: "/usr/bin/security")
        for arguments in [["create-keychain", "-p", "test", keychain], ["unlock-keychain", "-p", "test", keychain]] {
            let result = try await ProcessRunner.run(security, arguments: arguments, timeout: 30)
            XCTAssertEqual(result.status, 0, result.stderrText)
        }
        defer { _ = try? ProcessRunner.runBlocking(security, arguments: ["delete-keychain", keychain], timeout: 30) }

        let writer = ClaudeCredentialWriter(keychain: keychain)
        let first = Data(#"{"claudeAiOauth":{"accessToken":"old"}}"#.utf8)
        try await writer.write(first, to: .keychain)
        let token = String(repeating: "a", count: 3_000)
        let large = try JSONSerialization.data(
            withJSONObject: ["claudeAiOauth": ["accessToken": token, "refreshToken": token + "r"], "mcpOAuth": ["x": token]],
            options: [.sortedKeys]
        )
        XCTAssertGreaterThan(large.count, 9_000)
        try await writer.write(large, to: .keychain)
        let stored = await writer.readKeychain()
        XCTAssertEqual(stored, large, "the whole login must be stored, byte for byte")
    }
}

/// Serves canned responses to a URLSession configured with it.
final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    /// Status a handler returns to make the request fail like a dead network.
    static let offline = -1

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let (status, body) = handler(request)
        if status == StubURLProtocol.offline {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private extension URLRequest {
    /// URLSession moves POST bodies into a stream before protocols see them.
    var bodyData: Data {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

final class StatuslineBridgeTests: XCTestCase {
    func testIdleSessionCannotOverwriteNewerValues() throws {
        let root = try temporaryDirectory()
        let bridge = StatuslineBridge(
            supportDirectory: root.appendingPathComponent("support"),
            claudeSettingsFile: root.appendingPathComponent("settings.json")
        )
        func statusline(_ session: Int, _ weekly: Int, resets: Int = 1_797_333_000) -> Data {
            Data(#"{"rate_limits":{"five_hour":{"used_percentage":\#(session),"resets_at":\#(resets)},"seven_day":{"used_percentage":\#(weekly),"resets_at":1797516000}}}"#.utf8)
        }
        func stored() throws -> UsageSnapshot {
            try XCTUnwrap(ClaudeStatuslineParser.snapshot(fromBridgeFile: Data(contentsOf: bridge.bridgeFile)))
        }
        let t = Date(timeIntervalSince1970: 1_797_332_000)

        _ = bridge.runBridge(input: statusline(90, 59), now: t)
        _ = bridge.runBridge(input: statusline(45, 53), now: t.addingTimeInterval(38))
        XCTAssertEqual(try stored().session?.usedPercent, 90, "an idle session's old value is dropped")
        XCTAssertEqual(try stored().observedAt, t, "and does not refresh the time")

        _ = bridge.runBridge(input: statusline(91, 60), now: t.addingTimeInterval(60))
        XCTAssertEqual(try stored().session?.usedPercent, 91)

        _ = bridge.runBridge(input: statusline(3, 60, resets: 1_797_351_000), now: t.addingTimeInterval(1_200))
        XCTAssertEqual(try stored().session?.usedPercent, 3, "a new window after the reset is accepted")
    }

    func testActivityLinesMatchBytes() {
        func find(_ text: String, midLine: Bool = false) -> [String] {
            LocalActivityMeter.lines(in: Data(text.utf8), containing: "\"n\"", startsMidLine: midLine)
                .map { String(decoding: $0, as: UTF8.self) }
        }
        XCTAssertEqual(find(""), [])
        XCTAssertEqual(find("a\nb"), [])
        XCTAssertEqual(find("{\"n\":1,\"n\":2}\n한글\n{\"n\":3}"), ["{\"n\":1,\"n\":2}", "{\"n\":3}"])
        XCTAssertEqual(find("cut \"n\"\n\n{\"n\":4}\n", midLine: true), ["{\"n\":4}"], "the partial first line is dropped")
    }

    /// After the weekly value dropped early (2026-12-21) the bridge kept 75%
    /// and refused every live value below it, 1,100 times in one day.
    func testAccountValueClearsABridgeFileStuckOnAHigherOne() throws {
        let root = try temporaryDirectory()
        let bridge = StatuslineBridge(
            supportDirectory: root.appendingPathComponent("support"),
            claudeSettingsFile: root.appendingPathComponent("settings.json")
        )
        func statusline(_ weekly: Int) -> Data {
            Data(#"{"rate_limits":{"seven_day":{"used_percentage":\#(weekly),"resets_at":1798120800}}}"#.utf8)
        }
        func account(_ weekly: Double, at date: Date) -> UsageSnapshot {
            UsageSnapshot(provider: .claude, windows: [UsageWindow(kind: .weekly, usedPercent: weekly, resetsAt: Date(timeIntervalSince1970: 1_798_120_800))],
                          source: .claudeOAuth, observedAt: date)
        }
        let t = Date(timeIntervalSince1970: 1_797_762_001)
        _ = bridge.runBridge(input: statusline(75), now: t)
        _ = bridge.runBridge(input: statusline(60), now: t.addingTimeInterval(60))
        XCTAssertEqual(bridge.latestSnapshot()?.weekly?.usedPercent, 75, "the bridge alone cannot tell")

        bridge.discardIfContradicted(by: account(80, at: t.addingTimeInterval(90)))
        XCTAssertNotNil(bridge.latestSnapshot(), "a higher account value is normal growth")
        bridge.discardIfContradicted(by: account(60, at: t.addingTimeInterval(-10)))
        XCTAssertNotNil(bridge.latestSnapshot(), "an older account value proves nothing")

        bridge.discardIfContradicted(by: account(60, at: t.addingTimeInterval(120)))
        XCTAssertNil(bridge.latestSnapshot())
        _ = bridge.runBridge(input: statusline(61), now: t.addingTimeInterval(180))
        XCTAssertEqual(bridge.latestSnapshot()?.weekly?.usedPercent, 61, "live values flow again")
    }

    func testInstallChainsPreviousCommandAndUninstallRestores() throws {
        let root = try temporaryDirectory()
        let settingsFile = root.appendingPathComponent("claude/settings.json")
        try FileManager.default.createDirectory(at: settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"model":"opus","statusLine":{"type":"command","command":"echo previous-line","padding":1}}"#.utf8)
            .write(to: settingsFile)

        let bridge = StatuslineBridge(supportDirectory: root.appendingPathComponent("support"), claudeSettingsFile: settingsFile)
        XCTAssertFalse(bridge.isInstalled)

        try bridge.install(appExecutable: URL(fileURLWithPath: "/Applications/Howmuchusage.app/Contents/MacOS/Howmuchusage"))
        XCTAssertTrue(bridge.isInstalled)
        XCTAssertTrue(FileManager.default.fileExists(atPath: settingsFile.appendingPathExtension("howmuchusage-backup").path))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: bridge.scriptFile.path))

        let installed = try settings(settingsFile)
        XCTAssertEqual(installed["model"] as? String, "opus", "unrelated settings survive")
        let statusLine = try XCTUnwrap(installed["statusLine"] as? [String: Any])
        XCTAssertEqual(statusLine["padding"] as? Int, 1)

        // Installing twice must not overwrite the remembered original.
        try bridge.install(appExecutable: URL(fileURLWithPath: "/Applications/Howmuchusage.app/Contents/MacOS/Howmuchusage"))

        let input = try XCTUnwrap(#"{"cwd":"/private","rate_limits":{"five_hour":{"used_percentage":10,"resets_at":1790000000}}}"#.data(using: .utf8))
        let output = bridge.runBridge(input: input, now: Date(timeIntervalSince1970: 1_789_990_000))
        XCTAssertEqual(String(decoding: output, as: UTF8.self), "previous-line\n")
        let captured = try XCTUnwrap(bridge.latestSnapshot())
        XCTAssertEqual(captured.session?.remainingPercent, 90)
        XCTAssertEqual(captured.observedAt, Date(timeIntervalSince1970: 1_789_990_000))

        // Same values later keep the older observation time (never overclaim freshness).
        _ = bridge.runBridge(input: input, now: Date(timeIntervalSince1970: 1_789_999_000))
        XCTAssertEqual(bridge.latestSnapshot()?.observedAt, Date(timeIntervalSince1970: 1_789_990_000))

        try bridge.uninstall()
        XCTAssertFalse(bridge.isInstalled)
        let restored = try XCTUnwrap(try settings(settingsFile)["statusLine"] as? [String: Any])
        XCTAssertEqual(restored["command"] as? String, "echo previous-line")
    }

    func testBridgeWithoutPreviousCommandPrintsDefaultLine() throws {
        let root = try temporaryDirectory()
        let bridge = StatuslineBridge(supportDirectory: root.appendingPathComponent("support"), claudeSettingsFile: root.appendingPathComponent("settings.json"))
        try bridge.install(appExecutable: URL(fileURLWithPath: "/tmp/Howmuchusage"))

        let input = Data(#"{"rate_limits":{"five_hour":{"used_percentage":20,"resets_at":1},"seven_day":{"used_percentage":50,"resets_at":2}}}"#.utf8)
        XCTAssertEqual(String(decoding: bridge.runBridge(input: input), as: UTF8.self), "5h 80% left · 7d 50% left\n")

        try bridge.uninstall()
        XCTAssertNil(try settings(root.appendingPathComponent("settings.json"))["statusLine"])
    }

    func testRefusesToTouchInvalidSettings() throws {
        let root = try temporaryDirectory()
        let settingsFile = root.appendingPathComponent("settings.json")
        try Data("{ not json".utf8).write(to: settingsFile)
        let bridge = StatuslineBridge(supportDirectory: root.appendingPathComponent("support"), claudeSettingsFile: settingsFile)

        XCTAssertThrowsError(try bridge.install(appExecutable: URL(fileURLWithPath: "/tmp/Howmuchusage")))
        XCTAssertEqual(try String(contentsOf: settingsFile, encoding: .utf8), "{ not json")
    }

    func testScriptQuotesPaths() {
        XCTAssertEqual(StatuslineBridge.shellQuote("/a b/it's"), #"'/a b/it'\''s'"#)
    }

    private func settings(_ url: URL) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
}

final class ProcessRunnerTests: XCTestCase {
    private let shell = URL(fileURLWithPath: "/bin/sh")

    func testReturnsOutputAndStatus() throws {
        let result = try ProcessRunner.runBlocking(shell, arguments: ["-c", "cat; echo problem >&2; exit 3"], stdin: Data("hello".utf8), timeout: 10)
        XCTAssertEqual(result.stdoutText, "hello")
        XCTAssertEqual(result.stderrText, "problem\n")
        XCTAssertEqual(result.status, 3)
        XCTAssertFalse(result.timedOut)
    }

    /// A previous statusline command or a login shell can leave a background
    /// child holding the output pipe. The timeout still has to return.
    func testTimeoutReturnsWhileALeftoverChildHoldsThePipe() throws {
        let started = Date()
        let result = try ProcessRunner.runBlocking(shell, arguments: ["-c", "echo started; sleep 15 & wait"], timeout: 1)
        XCTAssertTrue(result.timedOut)
        XCTAssertEqual(result.stdoutText, "started\n", "output written before the timeout is kept")
        XCTAssertLessThan(Date().timeIntervalSince(started), 8, "must not wait for the leftover child")
    }

    func testCommandThatExitsButLeavesAChildBehindDoesNotBlock() throws {
        let started = Date()
        let result = try ProcessRunner.runBlocking(shell, arguments: ["-c", "sleep 15 & echo /usr/bin/tool"], timeout: 10)
        XCTAssertEqual(result.status, 0)
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.stdoutText, "/usr/bin/tool\n")
        XCTAssertLessThan(Date().timeIntervalSince(started), 8)
    }

    func testTimeoutKillsACommandThatIgnoresTerminate() throws {
        let started = Date()
        let result = try ProcessRunner.runBlocking(shell, arguments: ["-c", "trap '' TERM; sleep 15; echo done"], timeout: 1)
        XCTAssertTrue(result.timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }
}

final class BinaryLocatorTests: XCTestCase {
    func testFindsCLIInsideDesktopAppBundle() throws {
        let root = try temporaryDirectory()
        let resources = root.appendingPathComponent("Codex.app/Contents/Resources/bin")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let cli = resources.appendingPathComponent("codex")
        try Data("#!/bin/sh\n".utf8).write(to: cli)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
        // A non-executable file with the same name elsewhere must be ignored.
        let other = root.appendingPathComponent("ChatGPT.app/Contents/Resources")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data().write(to: other.appendingPathComponent("codex"))

        let found = BinaryLocator.searchAppBundles(for: "codex", appNameHints: ["codex", "chatgpt"], roots: [root])
        XCTAssertEqual(found?.resolvingSymlinksInPath().path, cli.resolvingSymlinksInPath().path)
        XCTAssertNil(BinaryLocator.searchAppBundles(for: "codex", appNameHints: ["other"], roots: [root]))
    }
}

final class LocalSourceTests: XCTestCase {
    func testSessionLogSourceReadsTodaysDirectory() throws {
        let root = try temporaryDirectory()
        let now = Date()
        let parts = Calendar(identifier: .gregorian).dateComponents(in: .current, from: now)
        let day = root
            .appendingPathComponent(String(format: "%04d", parts.year!))
            .appendingPathComponent(String(format: "%02d", parts.month!))
            .appendingPathComponent(String(format: "%02d", parts.day!))
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        let line = #"{"timestamp":"2026-09-24T01:05:00.000Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":30.0,"window_minutes":300,"resets_at":1790000000},"secondary":null}}}"#
        try Data((line + "\n").utf8).write(to: day.appendingPathComponent("rollout-test.jsonl"))

        let source = CodexSessionLogSource(root: root)
        XCTAssertEqual(source.latestSnapshot(now: now)?.session?.remainingPercent, 70)
        XCTAssertNotNil(source.newestModificationDate(now: now))
        XCTAssertNil(CodexSessionLogSource(root: root.appendingPathComponent("missing")).latestSnapshot(now: now))
    }
}

// MARK: - Helpers

func fakeServerPath() throws -> String {
    try XCTUnwrap(Bundle.module.url(forResource: "fake_app_server", withExtension: "py", subdirectory: "Fixtures")).path
}

/// A stand-in `codex` executable that ignores its arguments and runs the fake.
/// `argumentsLog` receives them, one per line.
func makeFakeCodexExecutable(environment: [String: String] = [:], argumentsLog: URL? = nil) throws -> URL {
    let directory = try temporaryDirectory()
    let executable = directory.appendingPathComponent("codex")
    let variables = environment.map { "\($0.key)=\(StatuslineBridge.shellQuote($0.value)) " }.joined()
    let record = argumentsLog.map { "printf '%s\\n' \"$@\" > \(StatuslineBridge.shellQuote($0.path))\n" } ?? ""
    let script = "#!/bin/sh\n\(record)exec /usr/bin/env \(variables)python3 \(StatuslineBridge.shellQuote(try fakeServerPath()))\n"
    try Data(script.utf8).write(to: executable)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    return executable
}

func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("howmuchusage-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

final class LocalActivityMeterTests: XCTestCase {
    func testResumedSessionsSubagentsIterationsAndFirstTurn() throws {
        let root = try temporaryDirectory()
        let now = Date()
        let stamp = ISO8601DateFormatter().string(from: now.addingTimeInterval(-3))
        func write(_ path: String, _ entries: [String]) throws {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try entries.map { "{\"timestamp\":\"\(stamp)\"," + $0 + "}" }.joined(separator: "\n")
                .write(to: file, atomically: true, encoding: .utf8)
        }
        try write("cx/2021/01/02/old.jsonl", [1000, 1000, 1600].map {
            #""payload":{"type":"token_count","info":{"total_token_usage":{"output_tokens":\#($0)},"last_token_usage":{"output_tokens":50}}}"#
        })
        try write("cl/project/main.jsonl", [#""message":{"id":"shared","usage":{"output_tokens":12}}"#])
        try write("cl/project/session/subagents/agent.jsonl", [
            #""message":{"id":"shared","usage":{"output_tokens":0,"iterations":[{"output_tokens":30},{"output_tokens":20}]}}"#,
            #""message":{"id":"other","usage":{"iterations":[{"output_tokens":4000}]}}"#
        ])
        let meter = LocalActivityMeter(codexRoot: root.appendingPathComponent("cx"), claudeRoot: root.appendingPathComponent("cl"))
        XCTAssertEqual(meter.outputTokens(.codex, now: now), 650)
        XCTAssertEqual(meter.outputTokens(.claude, now: now), 4050)
        XCTAssertEqual(meter.level(.claude, now: now), 2)
    }

    func testCountsRecentGrowthAndDeduplicatesResponses() throws {
        let root = try temporaryDirectory()
        let now = Date()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func stamp(_ seconds: TimeInterval) -> String { iso.string(from: now.addingTimeInterval(-seconds)) }

        let parts = Calendar(identifier: .gregorian).dateComponents(in: .current, from: now)
        let codexDay = root.appendingPathComponent("codex")
            .appendingPathComponent(String(format: "%04d/%02d/%02d", parts.year!, parts.month!, parts.day!))
        try FileManager.default.createDirectory(at: codexDay, withIntermediateDirectories: true)
        let codex = [
            (300.0, 1_000), (90.0, 1_400), (30.0, 2_600),
        ].map { #"{"timestamp":"\#(stamp($0.0))","payload":{"type":"token_count","info":{"total_token_usage":{"output_tokens":\#($0.1)}}}}"# }
        try (codex.joined(separator: "\n") + "\n").write(to: codexDay.appendingPathComponent("rollout.jsonl"), atomically: true, encoding: .utf8)

        let project = root.appendingPathComponent("claude/project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let claude = [
            #"{"timestamp":"\#(stamp(400))","message":{"id":"old","usage":{"output_tokens":9000}}}"#,
            #"{"timestamp":"\#(stamp(60))","message":{"id":"a","usage":{"output_tokens":300}}}"#,
            #"{"timestamp":"\#(stamp(59))","message":{"id":"a","usage":{"output_tokens":300}}}"#,
            #"{"timestamp":"\#(stamp(20))","message":{"id":"b","usage":{"output_tokens":50}}}"#,
        ]
        try (claude.joined(separator: "\n") + "\n").write(to: project.appendingPathComponent("s.jsonl"), atomically: true, encoding: .utf8)

        let meter = LocalActivityMeter(codexRoot: root.appendingPathComponent("codex"), claudeRoot: root.appendingPathComponent("claude"))
        XCTAssertEqual(meter.outputTokens(.codex, window: 120, now: now), 1_600, "growth since the last total before the window")
        XCTAssertEqual(meter.outputTokens(.claude, window: 120, now: now), 350, "one count per response")
        XCTAssertEqual(meter.level(.codex, now: now), 1)
        XCTAssertEqual(LocalActivityMeter(codexRoot: root, claudeRoot: root).outputTokens(.claude, now: now), 0)
    }
}

final class AppUpdaterTests: XCTestCase {
    func testVersionOrdering() {
        XCTAssertTrue(AppVersion.isNewer("2.3.0", build: 10, than: "2.2.0", currentBuild: 9))
        XCTAssertTrue(AppVersion.isNewer("2.10.0", build: nil, than: "2.9.1", currentBuild: nil))
        XCTAssertTrue(AppVersion.isNewer("2.2.0", build: 10, than: "2.2.0", currentBuild: 9), "same version, newer build")
        XCTAssertFalse(AppVersion.isNewer("2.2.0", build: 9, than: "2.2.0", currentBuild: 9))
        XCTAssertFalse(AppVersion.isNewer("2.1.9", build: 99, than: "2.2.0", currentBuild: 9))
        XCTAssertFalse(AppVersion.isNewer("2.2", build: nil, than: "2.2.0-dev", currentBuild: nil))
    }

    func testManifestMustNameTheReleaseZipAndAChecksum() {
        let sha = String(repeating: "a", count: 64)
        XCTAssertTrue(UpdateManifest(version: "2.3.0", build: 10, zip: "Howmuchusage-2.3.0-universal-macos.zip", sha256: sha).isWellFormed)
        XCTAssertFalse(UpdateManifest(version: "2.3.0", build: 10, zip: "../evil.zip", sha256: sha).isWellFormed)
        XCTAssertFalse(UpdateManifest(version: "2.3.0", build: 10, zip: "Howmuchusage-2.3.1-universal-macos.zip", sha256: sha).isWellFormed)
        XCTAssertFalse(UpdateManifest(version: "2.3.0", build: 10, zip: "Howmuchusage-2.3.0-universal-macos.zip", sha256: "abc").isWellFormed)
    }

    /// Builds a minimal app bundle, zips it like package-release.sh, and serves it over file://.
    private func publish(version: String, bundleID: String = AppUpdater.bundleIdentifier, in root: URL,
                         announce: String? = nil, corruptChecksum: Bool = false) throws -> URL {
        let stage = root.appendingPathComponent("stage-\(UUID().uuidString)")
        let macOS = stage.appendingPathComponent("Howmuchusage.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let executable = macOS.appendingPathComponent("Howmuchusage")
        try Data("#!/bin/sh\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let info: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleShortVersionString": version, "CFBundleVersion": "10"]
        try (info as NSDictionary).write(to: stage.appendingPathComponent("Howmuchusage.app/Contents/Info.plist"))

        let announced = announce ?? version
        let downloads = root.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let zipName = "Howmuchusage-\(announced)-universal-macos.zip"
        let zip = downloads.appendingPathComponent(zipName)
        try? FileManager.default.removeItem(at: zip)
        let result = try ProcessRunner.runBlocking(URL(fileURLWithPath: "/usr/bin/ditto"),
                                                   arguments: ["-c", "-k", "--keepParent", stage.appendingPathComponent("Howmuchusage.app").path, zip.path],
                                                   timeout: 30)
        XCTAssertEqual(result.status, 0)
        var sha = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
        if corruptChecksum { sha = String(repeating: "0", count: 64) }
        let manifest = downloads.appendingPathComponent("latest.json")
        try JSONEncoder().encode(UpdateManifest(version: announced, build: 10, zip: zipName, sha256: sha)).write(to: manifest)
        return manifest
    }

    func testDownloadVerifiesChecksumBundleAndVersion() async throws {
        let root = try temporaryDirectory()
        let good = AppUpdater(manifestURL: try publish(version: "9.9.0", in: root))
        let manifest = try await good.fetchManifest()
        XCTAssertEqual(manifest.version, "9.9.0")
        do {
            _ = try await good.download(manifest, into: root.appendingPathComponent("work"))
            XCTFail("A valid hash and Info.plist cannot authorize an unsigned app")
        } catch {
            XCTAssertEqual(error as? UpdateError, .untrustedUpdate)
        }
        let staged = root.appendingPathComponent("work/unpacked/Howmuchusage.app")
        XCTAssertThrowsError(try AppUpdater.verify(app: staged, version: manifest.version, build: 11)) {
            XCTAssertEqual($0 as? UpdateError, .wrongBuild)
        }

        func rejects(_ manifestURL: URL, _ expected: UpdateError) async throws {
            let updater = AppUpdater(manifestURL: manifestURL)
            do {
                _ = try await updater.download(try await updater.fetchManifest(), into: root.appendingPathComponent("work2"))
                XCTFail("expected \(expected)")
            } catch {
                XCTAssertEqual(error as? UpdateError, expected)
            }
        }
        try await rejects(try publish(version: "9.9.1", in: root, corruptChecksum: true), .checksumMismatch)
        try await rejects(try publish(version: "9.9.2", bundleID: "com.example.other", in: root), .notTheApp)
        try await rejects(try publish(version: "9.9.3", in: root, announce: "9.9.4"), .wrongVersion("9.9.3"))
    }

    func testPublishedReleaseSurvivesSwapAndRejectsTampering() async throws {
        let feed = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Downloads/latest.json")
        let updater = AppUpdater(manifestURL: feed)
        let manifest = try await updater.fetchManifest()
        let build = try XCTUnwrap(manifest.build)
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("current.app")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let marker = target.appendingPathComponent("previous")
        try Data().write(to: marker)
        func swap(_ new: URL) throws -> Int32 {
            try ProcessRunner.runBlocking(URL(fileURLWithPath: "/bin/zsh"),
                arguments: ["-f", "-c", AppUpdater.installScript, "install-update", "999999",
                            new.path, target.path, "0", manifest.version, String(build)], timeout: 60).status
        }
        let directory = root.appendingPathComponent("work")
        let staged = try await updater.download(manifest, into: directory)
        try Data("changed".utf8).write(to: staged.appendingPathComponent("Contents/MacOS/howmuchusage-probe"))
        XCTAssertEqual(try swap(staged), 6)
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        let fresh = try await updater.download(manifest, into: directory)
        XCTAssertEqual(try swap(fresh), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        try AppUpdater.verify(app: target, version: manifest.version, build: build)
    }

    func testInstallerRejectsUntrustedReplacementBeforeSwap() throws {
        let root = try temporaryDirectory()
        let target = root.appendingPathComponent("current.app")
        let new = root.appendingPathComponent("replacement.app")
        for app in [target, new] { try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true) }
        let result = try ProcessRunner.runBlocking(URL(fileURLWithPath: "/bin/zsh"),
            arguments: ["-f", "-c", AppUpdater.installScript, "install-update", "999999", new.path, target.path, "0", "2.5.0", "12"], timeout: 30)
        XCTAssertEqual(result.status, 6, result.stderrText)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.path))
    }

    func testInstallScriptSwapsTheBundleAfterTheAppQuits() throws {
        let root = try temporaryDirectory()
        let target = root.appendingPathComponent("Applications/Howmuchusage.app")
        let new = root.appendingPathComponent("Update/Howmuchusage.app")
        for (app, marker) in [(target, "old"), (new, "new")] {
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            try Data(marker.utf8).write(to: app.appendingPathComponent("marker"))
        }
        let script = root.appendingPathComponent("install.zsh")
        try (#"new="$2"; target="$3"; relaunch="$4""# + "\n" + AppUpdater.swapScript).write(to: script, atomically: true, encoding: .utf8)
        // A process that already exited stands in for the quitting app.
        let finished = Process()
        finished.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try finished.run()
        finished.waitUntilExit()

        let result = try ProcessRunner.runBlocking(URL(fileURLWithPath: "/bin/zsh"),
                                                   arguments: [script.path, String(finished.processIdentifier), new.path, target.path, "0"],
                                                   timeout: 30)
        XCTAssertEqual(result.status, 0, result.stderrText)
        XCTAssertEqual(try String(contentsOf: target.appendingPathComponent("marker"), encoding: .utf8), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path + ".update-backup"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: new.path))
    }

    func testInstallScriptKeepsTheOldAppWhenTheNewOneIsMissing() throws {
        let root = try temporaryDirectory()
        let target = root.appendingPathComponent("Howmuchusage.app")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: target.appendingPathComponent("marker"))
        let script = root.appendingPathComponent("install.zsh")
        try (#"new="$2"; target="$3"; relaunch="$4""# + "\n" + AppUpdater.swapScript).write(to: script, atomically: true, encoding: .utf8)
        let result = try ProcessRunner.runBlocking(URL(fileURLWithPath: "/bin/zsh"),
                                                   arguments: [script.path, "999999", root.appendingPathComponent("missing.app").path, target.path, "0"],
                                                   timeout: 30)
        XCTAssertEqual(result.status, 5)
        XCTAssertEqual(try String(contentsOf: target.appendingPathComponent("marker"), encoding: .utf8), "old")
    }
}

final class AgentSessionScannerTests: XCTestCase {
    private var root: URL!
    private var claude: URL { root.appendingPathComponent("claude") }
    private var codex: URL { root.appendingPathComponent("codex/sessions") }

    override func setUpWithError() throws { root = try temporaryDirectory() }

    private func write(_ text: String, _ path: String, age: TimeInterval = 0) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: file.path)
    }

    private func scan() -> [AgentSession] {
        AgentSessionScanner(claudeHome: claude, codexSessions: codex, isAlive: { $0 != 404 }).scan().sorted { $0.id < $1.id }
    }

    func testClaudeSessionsAndTheirRunningSubagents() throws {
        let started = Int(Date().addingTimeInterval(-3_000).timeIntervalSince1970 * 1000)
        func status(_ pid: Int, _ id: String, _ rest: String) -> String { #"{"pid":\#(pid),"sessionId":"\#(id)","startedAt":\#(started),\#(rest)}"# }
        try write(status(1, "a", #""cwd":"/Users/me/My Project","name":"Director","status":"busy""#), "claude/sessions/1.json")
        try write(status(2, "b", #""cwd":"/Users/me/Other","status":"idle""#), "claude/sessions/2.json")
        try write(status(3, "c", #""cwd":"/Users/me/Third","status":"busy","waitingFor":"permission""#), "claude/sessions/3.json")
        try write(status(404, "gone", #""cwd":"/Users/me/Gone","status":"busy""#), "claude/sessions/404.json")
        try write("not json, and secret", "claude/sessions/1.abc.key")
        try write("{broken", "claude/sessions/9.json")
        let agents = "claude/projects/-Users-me-My-Project/a/subagents/"
        for (name, meta, age) in [("agent-1", #"{"description":"Draw rain"}"#, 5.0), ("agent-2", #"{"description":"Done","finished":true}"#, 5),
                                  ("agent-3", #"{"description":"Interrupted long ago"}"#, 2_000), ("agent-4", #"{"description":"Older than the process"}"#, 9_000),
                                  ("workflows/w/agent-5", #"{"agentType":"Explore"}"#, 5)] {
            try write("{}", agents + name + ".jsonl", age: age)
            try write(meta, agents + name + ".meta.json")
        }
        let found = scan()
        XCTAssertEqual(found.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(found.map(\.name), ["Director", "Other", "Third"])
        XCTAssertEqual(found.map(\.project), ["My Project", "Other", "Third"])
        XCTAssertEqual(found.map(\.state), [.working, .resting, .waiting])
        XCTAssertEqual(Set(found[0].children.map(\.title)), ["Draw rain", "Explore"])
    }

    func testCodexTurnsAndSubagents() throws {
        func log(_ id: String, _ folder: String, _ source: String, _ events: [String]) -> String {
            ([#"{"type":"session_meta","payload":{"id":"\#(id)","cwd":"\#(folder)","source":\#(source)}}"#] + events.map { #"{"type":"event_msg","payload":{"type":"\#($0)"}}"# }).joined(separator: "\n") + "\n"
        }
        let child = #"{"subagent":{"thread_spawn":{"parent_thread_id":"a","agent_nickname":"Scout"}}}"#
        try write(log("a", "/Users/me/Factory", #""vscode""#, ["task_started", "task_complete", "task_started"]), "codex/sessions/2026/12/30/a.jsonl")
        try write(log("b", "/Users/me/Done", #""exec""#, ["task_started", "task_complete"]), "codex/sessions/2026/12/30/b.jsonl", age: 600)
        try write(log("c", "/private/var/folders/x", #""exec""#, ["task_started"]), "codex/sessions/2026/12/30/c.jsonl", age: 1_800)
        try write(log("k", "/Users/me/Factory", child, ["task_started"]), "codex/sessions/2026/12/30/k.jsonl")
        try write(log("old", "/Users/me/Old", #""exec""#, ["task_started"]), "codex/sessions/2026/12/29/old.jsonl", age: 9_000)
        let found = scan()
        XCTAssertEqual(found.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(found.map(\.name), ["Factory", "Done", "Codex"])
        XCTAssertEqual(found.map(\.state), [.working, .resting, .resting], "a turn that went quiet is over")
        XCTAssertEqual(found[0].children.map(\.title), ["Scout"])
    }

    func testNothingThereIsNoError() { XCTAssertEqual(scan(), []) }

    // MARK: - Antigravity

    private func agy(_ id: String, gemini5h: Double? = nil, weekly: Double = 0.9, resets: String = "2027-01-08T07:50:32Z", state: String = "idle", extra: [String: Any] = [:], quota more: [String: Any] = [:]) -> Data {
        var quota: [String: Any] = ["gemini-weekly": ["remaining_fraction": weekly, "reset_time": resets, "reset_in_seconds": Int.random(in: 1...99_999)]]
        if let gemini5h { quota["gemini-5h"] = ["remaining_fraction": gemini5h, "reset_time": "2027-01-02T03:00:00Z"] }
        quota.merge(more) { $1 }
        let root: [String: Any] = ["conversation_id": id, "conversation_title": "SECRET TITLE", "email": "someone@example.com", "transcript_path": "/Users/me/secret.jsonl",
                                   "workspace": ["current_dir": "/Users/me/work/shop", "project_dir": "/Users/me/work/shop"], "plan_tier": "Pro", "agent_state": state, "quota": quota]
        return try! JSONSerialization.data(withJSONObject: root.merging(extra) { $1 })
    }

    private func antigravity() throws -> (AntigravityBridge, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hmu-agy-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("cli"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return (AntigravityBridge(folder: root.appendingPathComponent("support"), settingsFile: root.appendingPathComponent("cli/settings.json")), root)
    }

    func testAntigravityLimitsComeFromItsStatusline() throws {
        let (bridge, root) = try antigravity(), now = Date(timeIntervalSince1970: 1_798_840_000)
        XCTAssertNil(bridge.latestSnapshot())
        XCTAssertEqual(bridge.runBridge(input: agy("a", gemini5h: 0.81, weekly: 0.66, quota: ["3p-weekly": ["remaining_fraction": 0.4, "reset_time": "2027-01-06T00:00:00Z"], "3p-5h": ["remaining_fraction": 1.0], "odd": ["remaining_amount": 12], "gemini-session": ["remaining_fraction": 0.1, "disabled": true]]), now: now), Data())
        let shot = try XCTUnwrap(bridge.latestSnapshot())
        XCTAssertEqual(shot.session?.remainingPercent, 81)
        XCTAssertEqual(shot.weekly?.remainingPercent, 66)
        XCTAssertEqual(shot.weekly?.resetsAt, ISO8601.parse("2027-01-08T07:50:32Z"))
        XCTAssertEqual(shot.extraWindows.map(\.modelName), ["Claude·GPT"], "only what is used takes a line")
        XCTAssertEqual(shot.planName, "Pro"); XCTAssertEqual(shot.observedAt, now); XCTAssertFalse(shot.hasNoSessionLimit)
        // Nothing personal is kept.
        for file in try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)).compactMap({ $0 as? URL }) where file.pathExtension == "json" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for secret in ["SECRET", "example.com", "/Users/me", "secret.jsonl"] { XCTAssertFalse(text.contains(secret), file.lastPathComponent) }
        }
    }

    func testAnIdleAntigravitySessionDoesNotBringOldLimitsBack() throws {
        let (bridge, _) = try antigravity(), now = Date(timeIntervalSince1970: 1_798_840_000)
        func left() -> Int? { bridge.latestSnapshot()?.weekly?.remainingPercent }
        _ = bridge.runBridge(input: agy("idle", weekly: 0.9), now: now)
        _ = bridge.runBridge(input: agy("busy", weekly: 0.9), now: now + 1)
        _ = bridge.runBridge(input: agy("busy", weekly: 0.5), now: now + 60)
        XCTAssertEqual(left(), 50)
        _ = bridge.runBridge(input: agy("idle", weekly: 0.9), now: now + 90)
        XCTAssertEqual(left(), 50, "a redraw repeats what it knew")
        XCTAssertEqual(bridge.latestSnapshot()?.observedAt, now + 60, "and does not make it look fresh")
        _ = bridge.runBridge(input: agy("idle since before", weekly: 0.8), now: now + 95)
        XCTAssertEqual(left(), 50, "nor does a session heard for the first time")
        // An early reset is news, although it goes up.
        _ = bridge.runBridge(input: agy("busy", weekly: 1), now: now + 120)
        XCTAssertEqual(left(), 100)
        // A conversation resumed from last week knows last week's limits.
        _ = bridge.runBridge(input: agy("old", weekly: 0.2, resets: "2027-01-01T07:50:32Z"), now: now + 130)
        XCTAssertEqual(left(), 100)
        XCTAssertEqual(bridge.runBridge(input: Data("nonsense".utf8), now: now), Data())
        _ = bridge.runBridge(input: agy("new", extra: ["quota": [String: Any]()]), now: now + 140)
        XCTAssertEqual(left(), 100, "no limits are no news")
    }

    func testAntigravitySessionsLiveInTheHouse() throws {
        let (bridge, _) = try antigravity(), now = Date()
        _ = bridge.runBridge(input: agy("a", state: "tool_use", extra: ["subagents": [["name": "scout", "role": "r", "status": "running"], ["name": "done", "status": "completed"]]]), now: now)
        _ = bridge.runBridge(input: agy("b", state: "working", extra: ["tool_confirmation_pending": true]), now: now)
        _ = bridge.runBridge(input: agy("", state: "initializing"), now: now)
        let sessions = bridge.sessions(now: now)
        XCTAssertEqual(sessions.map(\.id), ["agy-a", "agy-b"])
        XCTAssertEqual(sessions.map(\.state), [.working, .waiting])
        XCTAssertEqual(sessions[0].children.map(\.title), ["scout"]); XCTAssertEqual(sessions[0].project, "shop"); XCTAssertEqual(sessions[0].provider, .antigravity)
        // It never says goodbye: silence puts it to rest, then it is gone.
        XCTAssertEqual(bridge.sessions(now: now + 1_000).map(\.state), [.resting, .resting])
        XCTAssertEqual(bridge.sessions(now: now + 4_000), [])
    }

    func testAntigravityHookIsPutInAndTakenOutCleanly() throws {
        let app = URL(fileURLWithPath: "/Applications/Howmuchusage.app/Contents/MacOS/Howmuchusage")
        func settings(_ bridge: AntigravityBridge) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: bridge.hook.claudeSettingsFile)) as? [String: Any]) }
        // No settings yet: the built-in line stays.
        let (fresh, _) = try antigravity()
        XCTAssertTrue(fresh.isCLIPresent); XCTAssertFalse(fresh.isInstalled)
        try fresh.hook.install(appExecutable: app)
        XCTAssertTrue(fresh.isInstalled)
        XCTAssertEqual((try settings(fresh)["statusLine"] as? [String: Any])?["stack_with_default"] as? Bool, true)
        XCTAssertTrue(try String(contentsOf: fresh.hook.scriptFile, encoding: .utf8).contains("--antigravity-statusline"))
        try fresh.hook.uninstall()
        XCTAssertNil(try settings(fresh)["statusLine"])
        // A script of the user's own keeps running and comes back.
        let (own, _) = try antigravity()
        let before: [String: Any] = ["theme": "dark", "statusLine": ["type": "command", "command": "printf 'mine '; wc -c | tr -d ' '", "padding": 1, "stack_with_default": true] as [String: Any]]
        try JSONSerialization.data(withJSONObject: before).write(to: own.hook.claudeSettingsFile)
        try own.hook.install(appExecutable: app)
        let line = try XCTUnwrap(settings(own)["statusLine"] as? [String: Any])
        XCTAssertEqual(line["padding"] as? Int, 1); XCTAssertEqual(line["stack_with_default"] as? Bool, true)
        let input = agy("a")
        XCTAssertEqual(String(decoding: own.runBridge(input: input), as: UTF8.self), "mine \(input.count)\n")
        try own.hook.uninstall()
        XCTAssertTrue(NSDictionary(dictionary: try settings(own)).isEqual(to: before))
        // One that was switched off does not start running again.
        let (off, _) = try antigravity()
        try JSONSerialization.data(withJSONObject: ["statusLine": ["command": "echo no", "enabled": false] as [String: Any]]).write(to: off.hook.claudeSettingsFile)
        try off.hook.install(appExecutable: app)
        XCTAssertEqual(off.runBridge(input: input), Data())
        // Broken settings are left alone.
        let (broken, _) = try antigravity()
        try Data("{ nope".utf8).write(to: broken.hook.claudeSettingsFile)
        XCTAssertThrowsError(try broken.hook.install(appExecutable: app))
        XCTAssertEqual(try String(contentsOf: broken.hook.claudeSettingsFile, encoding: .utf8), "{ nope")
    }

}
