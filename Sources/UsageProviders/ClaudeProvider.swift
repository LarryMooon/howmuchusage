import Foundation
import os
import UsageCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let usageLog = Logger(subsystem: "com.larrymoon.howmuchusage", category: "claude")

public enum ClaudeProviderError: Error, LocalizedError, Equatable {
    case keychainNotAllowed
    case notSignedIn
    case keychainDenied(String)
    case tokenExpired
    /// The refresh token was rejected (signed out, revoked or already used).
    case refreshRejected
    case unauthorized
    case rateLimited(retryAfter: TimeInterval?)
    case http(status: Int)
    case network(String)
    case badResponse
    /// Claude Code's saved login exists but is not valid JSON (damaged).
    case storedLoginUnreadable
    /// The usage endpoint answered 200 with a shape this version cannot read.
    case usageFormatChanged
    /// The token endpoint answered 200 with a shape this version cannot read.
    case renewalResponseUnreadable

    public var errorDescription: String? {
        switch self {
        case .keychainNotAllowed:
            return "Connect Claude to allow reading the Claude Code login."
        case .notSignedIn:
            return "Claude Code is signed out (no login, or it expired). Run `claude` and /login once."
        case .keychainDenied(let detail):
            return "Keychain access was denied\(detail.isEmpty ? "" : ": \(detail)")."
        case .tokenExpired:
            return "Claude Code login expired. Open Claude Code once to renew it; this app picks it up automatically."
        case .refreshRejected:
            return "Claude login could not be renewed (signed out or revoked). Run `claude` and /login once."
        case .unauthorized:
            return "Claude rejected the stored login. Run `claude` and /login again."
        case .rateLimited:
            return "Claude's usage server is limiting requests for this login. Showing the last value; it retries automatically."
        case .http(let status):
            return status == 403
                ? "This Claude login cannot read usage (403). Use a normal `claude` /login, not a setup token."
                : "Claude usage request failed (HTTP \(status))."
        case .network(let detail):
            return "Network error: \(detail)"
        case .storedLoginUnreadable:
            return "Claude Code's saved login can't be read (it may be damaged). Run `claude` and /login once."
        case .usageFormatChanged:
            return "Claude's usage response changed format. This app needs an update; showing the last value."
        case .renewalResponseUnreadable:
            return "Claude's login renewal answer was not understood; the login was not changed."
        case .badResponse:
            return "Claude usage response was not understood."
        }
    }

    /// Server-requested wait before the next attempt, if any.
    public var retryAfter: TimeInterval? {
        // The usage server answers 429 with `Retry-After: 0`; retrying at
        // once keeps it limited, so wait at least five minutes.
        if case .rateLimited(let retryAfter) = self {
            return max(retryAfter ?? 0, PollPolicy.claude.rateLimitedMinimum)
        }
        return nil
    }
}

/// Reads the OAuth login Claude Code already stores on this Mac. Renewals
/// are written back by `ClaudeCredentialWriter`, so Claude Code keeps working.
public final class ClaudeCredentialStore: @unchecked Sendable {
    public static let keychainService = "Claude Code-credentials"

    private let credentialsFile: URL

    public init(credentialsFile: URL = BinaryLocator.home.appendingPathComponent(".claude/.credentials.json")) {
        self.credentialsFile = credentialsFile
    }

    public func read(allowKeychain: Bool) async throws -> ClaudeCredentials {
        try await readStored(allowKeychain: allowKeychain).credentials
    }

    /// The stored bytes behind `security find-generic-password -w` output.
    /// The tool prints a secret as text only when every byte is printable
    /// ASCII; otherwise (for example a login JSON holding a non-English MCP
    /// server name) it prints the bytes as one run of hex digits. A login is
    /// JSON and never looks like that, so an all-hex answer is decoded.
    static func secretData(fromSecurityOutput output: String) -> Data {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = Array(text.utf8)
        guard !digits.isEmpty, digits.count % 2 == 0 else { return Data(digits) }

        var bytes = [UInt8]()
        bytes.reserveCapacity(digits.count / 2)
        for index in stride(from: 0, to: digits.count, by: 2) {
            guard let high = hexValue(digits[index]), let low = hexValue(digits[index + 1]) else {
                return Data(digits)
            }
            bytes.append(high << 4 | low)
        }
        return Data(bytes)
    }

    private static func hexValue(_ digit: UInt8) -> UInt8? {
        switch digit {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return digit - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return digit - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return digit - UInt8(ascii: "A") + 10
        default: return nil
        }
    }

    public func readStored(allowKeychain: Bool) async throws -> ClaudeStoredLogin {
        var keychainError: ClaudeProviderError?

        if allowKeychain {
            // Going through Apple's signed `security` tool keeps the user's
            // "Always Allow" choice valid across app updates.
            let result = try await ProcessRunner.run(
                URL(fileURLWithPath: "/usr/bin/security"),
                arguments: ["find-generic-password", "-s", Self.keychainService, "-w"],
                timeout: 120
            )
            if result.status == 0 {
                let data = Self.secretData(fromSecurityOutput: result.stdoutText)
                do {
                    let credentials = try ClaudeCredentials.parse(data)
                    return ClaudeStoredLogin(credentials: credentials, data: data, location: .keychain)
                } catch {
                    keychainError = Self.problem(readingStoredLogin: error)
                }
            } else if result.status != 44 {
                // 44 = item not found; anything else is a denial or cancel.
                keychainError = .keychainDenied(result.stderrText.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }

        if let data = try? Data(contentsOf: credentialsFile),
           let credentials = try? ClaudeCredentials.parse(data) {
            return ClaudeStoredLogin(credentials: credentials, data: data, location: .file(credentialsFile))
        }

        if let keychainError { throw keychainError }
        throw allowKeychain ? ClaudeProviderError.notSignedIn : ClaudeProviderError.keychainNotAllowed
    }

    /// Claude Code signs out by blanking the tokens (for example when the
    /// login reaches its maximum lifetime), so an empty token means "sign in
    /// again", not a damaged item. Only JSON that can't be read is damage.
    static func problem(readingStoredLogin error: Error) -> ClaudeProviderError {
        if (error as? ClaudeCredentials.ParseError) == .missingAccessToken {
            return .notSignedIn
        }
        return .storedLoginUnreadable
    }
}

public struct ClaudeUsageClient: Sendable {
    public static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    public static let profileEndpoint = URL(string: "https://api.anthropic.com/api/oauth/profile")!

    private let session: URLSession
    private let userAgent: String

    public init(appVersion: String, session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 20
            configuration.timeoutIntervalForResource = 30
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
        userAgent = "Howmuchusage/\(appVersion) (macOS menu bar usage viewer)"
    }

    public func fetch(token: String, planName: String?, now: Date = Date()) async throws -> UsageSnapshot {
        let data = try await fetchRaw(token: token, now: now)
        do {
            return try ClaudeOAuthUsageParser.snapshot(from: data, planName: planName, observedAt: now)
        } catch {
            // Keys only, never values, so a format change can be diagnosed.
            let keys = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?.keys.sorted() ?? []
            usageLog.notice("usage format not understood; top-level keys: \(keys.joined(separator: ","), privacy: .public)")
            throw ClaudeProviderError.usageFormatChanged
        }
    }

    /// The unparsed response body (contains usage numbers only, no tokens).
    public func fetchRaw(token: String, now: Date = Date()) async throws -> Data {
        try await get(Self.endpoint, token: token, now: now)
    }

    /// The account's plan and age, plus name and email: never store or log it.
    func fetchProfile(token: String, now: Date = Date()) async throws -> Data {
        try await get(Self.profileEndpoint, token: token, now: now)
    }

    private func get(_ url: URL, token: String, now: Date) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch {
            throw ClaudeProviderError.network(error.localizedDescription)
        }
        let (data, response) = result

        guard let http = response as? HTTPURLResponse else {
            throw ClaudeProviderError.badResponse
        }

        if http.statusCode != 200 {
            // Status and server wait only, so a stuck value can be explained later.
            let wait = http.value(forHTTPHeaderField: "Retry-After") ?? "none"
            usageLog.notice("\(url.lastPathComponent, privacy: .public) request: HTTP \(http.statusCode), Retry-After \(wait, privacy: .public)")
        }

        switch http.statusCode {
        case 200:
            return data
        case 401:
            throw ClaudeProviderError.unauthorized
        case 429:
            throw ClaudeProviderError.rateLimited(
                retryAfter: Self.retryAfter(http.value(forHTTPHeaderField: "Retry-After"), now: now)
            )
        default:
            throw ClaudeProviderError.http(status: http.statusCode)
        }
    }

    static func retryAfter(_ header: String?, now: Date) -> TimeInterval? {
        guard let header = header?.trimmingCharacters(in: .whitespaces), !header.isEmpty else { return nil }
        if let seconds = TimeInterval(header) { return max(0, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: header).map { max(0, $0.timeIntervalSince(now)) }
    }
}

/// Claude usage from the account usage endpoint (all devices), authenticated
/// with Claude Code's stored login.
public final class ClaudeProvider: @unchecked Sendable {
    /// Minimum wait between renewal attempts, so a dead refresh token is not
    /// retried on every poll.
    public static let refreshRetryInterval: TimeInterval = 10 * 60

    private let store: ClaudeCredentialStore
    private let client: ClaudeUsageClient
    private let refresher: ClaudeTokenRefreshClient
    private let writer: ClaudeCredentialWriter
    private let lock = NSLock()
    private var cached: ClaudeCredentials?
    private var keychainAllowed: Bool
    private var autoRefresh: Bool
    private var lastRefreshAttempt: Date?
    /// Why the last renewal failed, repeated while the retry backoff lasts.
    private var lastRefreshFailure: ClaudeProviderError?
    private var writeBackProblemStorage: String?
    /// The login the double usage offer was last checked for, and the answer.
    private var promotionCheck: (token: String, end: Date?)?

    /// Set when a renewal worked here but could not be saved for Claude Code.
    public var writeBackProblem: String? {
        locked { writeBackProblemStorage }
    }

    public init(
        appVersion: String,
        keychainAllowed: Bool,
        autoRefresh: Bool = false,
        store: ClaudeCredentialStore = ClaudeCredentialStore(),
        writer: ClaudeCredentialWriter = ClaudeCredentialWriter(),
        session: URLSession? = nil
    ) {
        self.store = store
        self.client = ClaudeUsageClient(appVersion: appVersion, session: session)
        self.refresher = ClaudeTokenRefreshClient(appVersion: appVersion, session: session)
        self.writer = writer
        self.keychainAllowed = keychainAllowed
        self.autoRefresh = autoRefresh
    }

    public func setKeychainAllowed(_ allowed: Bool) {
        locked {
            keychainAllowed = allowed
            if !allowed { cached = nil }
        }
    }

    /// When on, an expired login is renewed here and written back for Claude Code.
    public func setAutoRefresh(_ enabled: Bool) {
        locked {
            autoRefresh = enabled
            if enabled { lastRefreshAttempt = nil }
        }
    }

    public var planName: String? {
        locked { PlanNames.display(cached?.subscriptionType) }
    }

    public func read(now: Date = Date()) async throws -> UsageSnapshot {
        await clearResolvedWriteBackProblem(now: now)
        var credentials = try await self.credentials(reload: false)
        if credentials.isExpired(now: now) {
            // Claude Code may have renewed the login since the last read.
            credentials = try await self.credentials(reload: true)
            if credentials.isExpired(now: now) {
                credentials = try await renew(now: now)
            }
        }

        do {
            return try await fetch(with: credentials, now: now)
        } catch ClaudeProviderError.unauthorized {
            let reloaded = try await self.credentials(reload: true)
            guard reloaded.accessToken != credentials.accessToken else {
                throw reloaded.isExpired(now: now) ? ClaudeProviderError.tokenExpired : ClaudeProviderError.unauthorized
            }
            return try await fetch(with: reloaded, now: now)
        } catch let error as ClaudeProviderError {
            // The usage server answers a replaced or expired token with 429
            // instead of 401. Claude Code rotates its login when it renews
            // it, so check for a newer token before waiting out the limit.
            guard case .rateLimited = error else { throw error }
            let reloaded = try await self.credentials(reload: true)
            guard reloaded.accessToken != credentials.accessToken, !reloaded.isExpired(now: now) else {
                throw error
            }
            return try await fetch(with: reloaded, now: now)
        }
    }

    /// When Claude's double usage offer ends for the signed-in account, or nil
    /// when it does not apply. Asks once per login, and only during the offer.
    public func doubleUsageEnd(now: Date = Date()) async -> Date? {
        guard ClaudePromotion.isRunning(at: now),
              let credentials = try? await credentials(reload: false) else { return nil }
        let known = locked { promotionCheck }
        if let known, known.token == credentials.accessToken { return known.end }
        guard !credentials.isExpired(now: now),
              let profile = try? await client.fetchProfile(token: credentials.accessToken, now: now) else {
            // Usually the same account on a renewed login: keep the answer
            // until the next check gets through.
            return known?.end
        }
        let end = ClaudePromotion.doubleUsageEnd(profile: profile, now: now)
        locked { promotionCheck = (credentials.accessToken, end) }
        usageLog.notice("double usage offer: \(end == nil ? "does not apply" : "applies", privacy: .public)")
        return end
    }

    /// A failed write-back leaves this app on a renewed login that only lives
    /// in memory, with a warning on screen. Once the store holds a valid login
    /// again (the user ran /login, or the save had gone through after all),
    /// that login is adopted and the warning goes away instead of lingering
    /// until the next renewal or app restart.
    private func clearResolvedWriteBackProblem(now: Date) async {
        let (pending, allowed) = locked { (writeBackProblemStorage != nil, keychainAllowed) }
        guard pending,
              let stored = try? await store.read(allowKeychain: allowed),
              !stored.isExpired(now: now) else {
            return
        }
        locked {
            cached = stored
            writeBackProblemStorage = nil
        }
    }

    /// Raw usage response, for diagnostics (`howmuchusage-probe claude --raw`).
    public func readRaw(now: Date = Date()) async throws -> Data {
        let credentials = try await self.credentials(reload: true)
        if credentials.isExpired(now: now) { throw ClaudeProviderError.tokenExpired }
        return try await client.fetchRaw(token: credentials.accessToken, now: now)
    }

    /// Renews an expired login and stores it where Claude Code reads it.
    /// If Claude Code renewed it in the meantime, its login wins.
    private func renew(now: Date) async throws -> ClaudeCredentials {
        // Claiming the attempt under the lock also keeps overlapping reads
        // from spending the refresh token twice.
        let (claimed, allowed) = locked { () -> (Bool, Bool) in
            guard autoRefresh else { return (false, keychainAllowed) }
            if let lastRefreshAttempt, now.timeIntervalSince(lastRefreshAttempt) < Self.refreshRetryInterval {
                return (false, keychainAllowed)
            }
            lastRefreshAttempt = now
            // A new attempt gets its own verdict; an old one must not be
            // repeated for an unrelated failure.
            lastRefreshFailure = nil
            return (true, keychainAllowed)
        }
        guard claimed else { throw locked { lastRefreshFailure } ?? ClaudeProviderError.tokenExpired }

        let stored = try await store.readStored(allowKeychain: allowed)
        if !stored.credentials.isExpired(now: now) {
            locked {
                cached = stored.credentials
                lastRefreshAttempt = nil
                lastRefreshFailure = nil
                // A valid stored login is all Claude Code needs.
                writeBackProblemStorage = nil
            }
            return stored.credentials
        }
        guard let refreshToken = stored.credentials.refreshToken else {
            locked { lastRefreshFailure = .refreshRejected }
            throw ClaudeProviderError.refreshRejected
        }

        let response: ClaudeTokenRefresh.Response
        do {
            response = try await refresher.refresh(refreshToken: refreshToken, now: now)
        } catch let error as ClaudeProviderError {
            locked {
                if case .network = error {
                    // The request most likely never arrived (offline, or Wi-Fi
                    // still coming back after wake), so the refresh token is
                    // unspent: let the normal poll backoff retry instead of
                    // locking renewal out for ten minutes.
                    lastRefreshAttempt = nil
                } else {
                    // Repeat the real reason (rejected, slowed down, server
                    // error) while the retry wait lasts.
                    lastRefreshFailure = error
                }
            }
            throw error
        }

        // Re-read right before writing: never overwrite a newer login.
        let latest = try await store.readStored(allowKeychain: allowed)
        if latest.credentials.accessToken != stored.credentials.accessToken
            || latest.credentials.refreshToken != stored.credentials.refreshToken {
            locked { cached = latest.credentials }
            if latest.credentials.isExpired(now: now) { throw ClaudeProviderError.tokenExpired }
            return latest.credentials
        }

        let updated: Data
        let renewed: ClaudeCredentials
        do {
            updated = try ClaudeTokenRefresh.updatedCredentialsData(latest.data, with: response)
            renewed = try ClaudeCredentials.parse(updated)
        } catch {
            throw ClaudeProviderError.storedLoginUnreadable
        }

        // The old refresh token is likely spent now, so a failed write-back
        // must not hide the new login from this app. It is verified by
        // reading it back and reported so the user can sign Claude Code in.
        var writeError: Error?
        do {
            try await writer.write(updated, to: latest.location)
        } catch {
            writeError = error
        }
        // Judge by what is actually stored: a tool can report an error on a
        // write that still went through.
        let check = try? await store.readStored(allowKeychain: allowed)
        // The whole login must match: a cut-off save can keep the access
        // token intact and still break Claude Code.
        let saved = check?.data == updated
        var problem: String?
        if !saved {
            if let writeError {
                problem = "Renewed here, but saving it for Claude Code failed (\(Self.describe(writeError)))."
            } else {
                problem = "Renewed here, but the saved login did not update."
            }
        }
        locked {
            cached = renewed
            lastRefreshAttempt = nil
            lastRefreshFailure = nil
            writeBackProblemStorage = problem.map { "\($0) If Claude Code asks you to sign in, run /login once." }
        }
        return renewed
    }

    /// Short, secret-free error text for the UI: long hex or token-like runs
    /// (such as an echoed keychain command) are cut out.
    static func describe(_ error: Error) -> String {
        var text = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        if let regex = try? NSRegularExpression(pattern: "[A-Za-z0-9_\\-+/=]{32,}") {
            let range = NSRange(text.startIndex..., in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "…")
        }
        text = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return text.count > 160 ? String(text.prefix(160)) + "…" : text
    }

    private func fetch(with credentials: ClaudeCredentials, now: Date) async throws -> UsageSnapshot {
        try await client.fetch(
            token: credentials.accessToken,
            planName: PlanNames.display(credentials.subscriptionType),
            now: now
        )
    }

    private func credentials(reload: Bool) async throws -> ClaudeCredentials {
        let (existing, allowed) = locked { (cached, keychainAllowed) }
        if !reload, let existing { return existing }
        let fresh = try await store.read(allowKeychain: allowed)
        locked { cached = fresh }
        return fresh
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
