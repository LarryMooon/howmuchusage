import AppKit
import Network
import UsageCore
import UsageProviders

enum ConnectionState: Equatable {
    /// Nothing tried yet.
    case idle
    case connecting(String)
    case connected
    /// The user has to do something (install, sign in, allow access).
    case needsSetup(SetupNeed)
    /// Temporary trouble; the last value stays on screen and ages visibly.
    case failing(String)
}

enum SetupNeed: Equatable {
    case codexNotInstalled
    case codexSignedOut
    case codexAPIKey
    case claudeNotConnected
    case claudeNotSignedIn
    case claudeExpired
    case claudeRelogin(String)
    case antigravityNotInstalled
    case antigravityNotConnected
    case antigravityNoValue

    var message: String {
        switch self {
        case .codexNotInstalled: return CodexProviderError.notInstalled.errorDescription ?? ""
        case .codexSignedOut: return "Sign in with ChatGPT to show Codex usage."
        case .codexAPIKey: return CodexProviderError.apiKeyAccount.errorDescription ?? ""
        case .claudeNotConnected: return "Connect to read your Claude plan usage (all devices)."
        case .claudeNotSignedIn: return ClaudeProviderError.notSignedIn.errorDescription ?? ""
        case .claudeExpired: return ClaudeProviderError.tokenExpired.errorDescription ?? ""
        case .claudeRelogin(let detail): return detail
        case .antigravityNotInstalled: return "Antigravity CLI (agy) has not run on this Mac yet."
        case .antigravityNotConnected: return "Connect to get the limits from the Antigravity CLI while you use it."
        case .antigravityNoValue: return "Connected. Use the Antigravity CLI once and its limits appear."
        }
    }
}

struct ProviderState {
    var snapshot: UsageSnapshot?
    var connection: ConnectionState = .idle
    var isRefreshing = false
    /// Non-blocking problem worth showing next to fresh data.
    var warning: String?
    var poll = PollState()
    var nextRefreshAt: Date?

    var needsSetup: Bool {
        if case .needsSetup = connection { return true }
        return false
    }
}

/// Owns provider state and keeps it fresh: one adaptive polling loop per
/// provider, plus wake-ups from sleep/wake, network changes, popover opens,
/// local activity and Codex push notifications.
@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var states: [Provider: ProviderState] = Dictionary(uniqueKeysWithValues: Provider.allCases.map { ($0, ProviderState()) })
    /// Ticks so relative times, freshness and passed resets re-render.
    @Published private(set) var now = Date()
    /// How hard each service works on this Mac right now (0 resting, 1 working,
    /// 2 busy), from local output-token counts. Only read for the pixel pals.
    @Published private(set) var activityLevel: [Provider: Int] = [:]
    /// Until when Claude counts usage half for this account; nil without the offer.
    @Published private(set) var doubleUsageEnd: Date?
    /// Claude Code and Codex sessions of this Mac, for the cat house and the
    /// kittens in the menu bar.
    @Published private(set) var sessions: [AgentSession] = []
    /// The Mac is busy and the user wants fewer frames then.
    @Published private(set) var takesItEasy = false
    /// The house is on screen: look more often.
    func houseShown() { checkSessions() }
    private let sessionScanner = AgentSessionScanner()
    private var sessionTimer: Timer?
    private var sessionTurn = 0
    private var scanningSessions = false
    /// The levels only ask for a few thousand tokens a minute, which the last
    /// 128 KB of a log show; reading more kept a core busy with big sessions.
    private let activityMeter = LocalActivityMeter(tailBytes: 131_072)
    private var measureActivity = false

    let settings: AppSettings
    private let codex: CodexProvider
    private let claude: ClaudeProvider
    private let codexLog = CodexSessionLogSource()
    let bridge = StatuslineBridge()
    let antigravity = AntigravityBridge()

    private var loops: [Provider: Task<Void, Never>] = [:]
    private var wakers: [Provider: Waker] = Dictionary(uniqueKeysWithValues: Provider.allCases.map { ($0, Waker()) })
    private var clock: Timer?
    private var activityTimer: Timer?
    private var workloadTimer: Timer?
    private let workload = WorkloadMonitor()
    private var lastCodexLogChange: Date?
    private var lastBridgeChange: Date?
    private var lastAntigravityChange: Date?
    private let pathMonitor = NWPathMonitor()
    private var networkWasDown = false
    private var activity: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    init(settings: AppSettings) {
        self.settings = settings
        codex = CodexProvider(clientVersion: AppInfo.version)
        claude = ClaudeProvider(
            appVersion: AppInfo.version,
            keychainAllowed: settings.claudeConnected,
            autoRefresh: settings.claudeAutoRefresh
        )
        codex.setExecutableOverride(settings.codexPath)

        codex.setHandlers(
            push: { [weak self] snapshot in
                Task { @MainActor in self?.apply(snapshot, to: .codex, countsAsPoll: false) }
            },
            accountChanged: { [weak self] in
                Task { @MainActor in self?.kick(.codex) }
            },
            loginCompleted: { [weak self] success, error in
                Task { @MainActor in self?.codexLoginFinished(success: success, error: error) }
            }
        )
    }

    func start() {
        // Keep timers on schedule without preventing idle system sleep.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Keep Claude and Codex usage current"
        )

        loadLocalSources()
        for provider in Provider.allCases {
            loops[provider] = Task { [weak self] in await self?.runLoop(provider) }
        }

        Task { await checkDoubleUsage() }

        clock = repeatingTimer(interval: 15) { [weak self] in self?.now = Date() }
        activityTimer = repeatingTimer(interval: 10) { [weak self] in self?.checkLocalActivity() }
        workloadTimer = repeatingTimer(interval: 5) { [weak self] in self?.checkWorkload() }
        checkSessions()
        sessionTimer = repeatingTimer(interval: 2) { [weak self] in
            guard let self else { return }
            self.sessionTurn += 1
            if HouseCanvas.isAnyVisible && !self.takesItEasy || self.sessionTurn % 3 == 0 { self.checkSessions() }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                // Give Wi-Fi a moment to come back after wake.
                self?.kickAll(after: 4)
            }
        }

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(satisfied: satisfied) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "com.larrymoon.howmuchusage.network"))
    }

    func shutdown() {
        loops.values.forEach { $0.cancel() }
        wakers.values.forEach { $0.cancel() }
        pathMonitor.cancel()
        codex.shutdown()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
    }

    // MARK: - Reading state

    func state(for provider: Provider) -> ProviderState {
        states[provider] ?? ProviderState()
    }

    func freshness(for provider: Provider) -> Freshness? {
        guard let snapshot = state(for: provider).snapshot else { return nil }
        let freshness = Freshness.evaluate(
            observedAt: snapshot.observedAt,
            now: now,
            liveWindow: PollPolicy.for(provider).liveWindow,
            staleAfter: PollPolicy.for(provider).staleAfter
        )
        return snapshot.source == .claudeWeeklyCache && freshness == .live ? .recent : freshness
    }

    /// Providers drawn in the menu bar: selected ones that are set up or have data.
    var visibleProviders: [Provider] {
        let selected = settings.services
        let ready = selected.filter { state(for: $0).snapshot != nil || !state(for: $0).needsSetup }
        return ready.isEmpty ? selected : ready
    }

    // MARK: - Triggers

    /// Requests an early refresh, never closer than the provider's minimum spacing.
    func kick(_ provider: Provider, after delay: TimeInterval = 0) {
        let wait = PollPolicy.for(provider).waitBeforeManualRequest(state: state(for: provider).poll, now: Date())
        wakers[provider]?.wake(after: max(delay, wait))
    }

    func kickAll(after delay: TimeInterval = 0) {
        Provider.allCases.forEach { kick($0, after: delay) }
    }

    /// Short feedback shown under the popover header after a manual refresh.
    @Published private(set) var refreshNote: String?
    private var refreshNoteTask: Task<Void, Never>?

    var isAnyRefreshing: Bool {
        states.values.contains { $0.isRefreshing }
    }

    /// Manual refresh with visible feedback. Services polled too recently
    /// wait out their minimum interval; the note says how long.
    func refreshNow() {
        let now = Date()
        var waiting: [String] = []
        for provider in settings.services {
            let wait = PollPolicy.for(provider).waitBeforeManualRequest(state: state(for: provider).poll, now: now)
            if wait >= 1 {
                waiting.append("\(provider.displayName) in \(UsageFormat.duration(wait))")
            }
        }
        kickAll()
        refreshNote = waiting.isEmpty
            ? "Checking now…"
            : "Checking now · \(waiting.joined(separator: ", ")) (rate limit)"
        refreshNoteTask?.cancel()
        refreshNoteTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.refreshNote = nil
        }
    }

    func popoverOpened() {
        now = Date()
        Provider.allCases.forEach { kickWhenDue($0) }
    }

    /// For triggers the user did not ask for by name (opening the popover, a
    /// new local value): at most as often as active polling, because extra
    /// requests are what the usage server refuses.
    private func kickWhenDue(_ provider: Provider) {
        let last = state(for: provider).poll.lastAttemptAt ?? .distantPast
        kick(provider, after: max(0, PollPolicy.for(provider).active - Date().timeIntervalSince(last)))
    }

    // MARK: - Account actions

    /// Points agy's statusline at this app, or gives the old one back.
    func setAntigravity(connected: Bool) throws {
        if connected {
            let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
            try antigravity.hook.install(appExecutable: executable)
        } else {
            try antigravity.hook.uninstall()
            antigravity.forget()
        }
        refreshAntigravity()
        checkSessions()
    }

    func connectAntigravity() {
        do { try setAntigravity(connected: true) } catch { update(.antigravity) { $0.connection = .failing(error.localizedDescription) } }
    }

    func connectClaude() {
        settings.claudeConnected = true
        claude.setKeychainAllowed(true)
        update(.claude) { $0.connection = .connecting("Reading Claude Code login…") ; $0.poll = PollState() }
        kick(.claude)
    }

    func disconnectClaude() {
        UserDefaults.standard.removeObject(forKey: Self.weeklyPauseKey)
        UserDefaults.standard.removeObject(forKey: Self.lastValueKey(.claude))
        UserDefaults.standard.removeObject(forKey: Self.claudePollKey)
        update(.claude) { $0.snapshot = nil }
        doubleUsageEnd = nil
        settings.claudeConnected = false
        claude.setKeychainAllowed(false)
        update(.claude) { $0.connection = .needsSetup(.claudeNotConnected) }
    }

    func setClaudeAutoRefresh(_ enabled: Bool) {
        settings.claudeAutoRefresh = enabled
        claude.setAutoRefresh(enabled)
        if enabled, case .needsSetup(.claudeExpired) = state(for: .claude).connection {
            // At once, like "Retry": waiting out the interval looks broken.
            connectClaude()
        }
    }

    /// Opens Terminal running `claude`, which starts its own sign-in when needed.
    func openClaudeSignIn() {
        let script = AppPaths.supportDirectory.appendingPathComponent("claude-sign-in.command")
        let contents = """
        #!/bin/zsh -l
        echo "Howmuchusage: signing in to Claude Code. If you are already signed in, type /login to switch accounts."
        exec claude

        """
        do {
            try FileManager.default.createDirectory(at: AppPaths.supportDirectory, withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: script, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            NSWorkspace.shared.open(script)
        } catch {
            update(.claude) { $0.connection = .failing(error.localizedDescription) }
        }
    }

    func connectCodex() {
        update(.codex) { $0.connection = .connecting("Starting ChatGPT sign-in…") }
        Task {
            do {
                let url = try await codex.startChatGPTLogin()
                NSWorkspace.shared.open(url)
                update(.codex) { $0.connection = .connecting("Finish signing in in your browser…") }
            } catch {
                update(.codex) { $0.connection = .failing(error.localizedDescription) }
            }
        }
    }

    func setCodexPath(_ path: String?) {
        settings.codexPath = path
        codex.setExecutableOverride(path)
        update(.codex) { $0.poll = PollState() }
        kick(.codex)
    }

    func setStatuslineBridge(enabled: Bool) throws {
        if enabled {
            let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
            try bridge.install(appExecutable: executable)
        } else {
            try bridge.uninstall()
        }
        objectWillChange.send()
    }

    // MARK: - Loop

    private func runLoop(_ provider: Provider) async {
        let launch = launchDelay(provider)
        if launch > 0 {
            update(provider) { $0.nextRefreshAt = Date().addingTimeInterval(launch) }
            await wakers[provider]?.sleep(launch)
        }
        while !Task.isCancelled {
            await refresh(provider)
            let policy = PollPolicy.for(provider)
            var delay = policy.nextDelay(for: state(for: provider).poll, now: Date())
            switch state(for: provider).connection {
            case .needsSetup(.claudeExpired), .needsSetup(.claudeNotSignedIn):
                // Re-checking the login is cheap; recover quickly once Claude Code
                // renews it or the user signs in again (no error backoff here).
                delay = min(delay, 60)
            default:
                break
            }
            if case .needsSetup(.claudeNotConnected) = state(for: provider).connection {
                delay = policy.idle
            }
            let current = state(for: provider)
            let nextReset = current.snapshot?.headlineWindows.compactMap(\.resetsAt).filter { $0 > Date() }.min()
            delay = policy.scheduledDelay(delay, state: current.poll, nextReset: nextReset, now: Date(), unit: Double.random(in: 0...1))
            update(provider) { $0.nextRefreshAt = Date().addingTimeInterval(delay) }
            await wakers[provider]?.sleep(delay)
        }
    }

    private func refresh(_ provider: Provider) async {
        guard !state(for: provider).isRefreshing else { return }
        let started = Date()
        update(provider) {
            $0.isRefreshing = true
            $0.poll.recordAttempt(at: started)
        }
        defer { update(provider) { $0.isRefreshing = false } }

        switch provider {
        case .codex: await refreshCodex(started: started)
        case .claude: await refreshClaude(started: started)
        case .antigravity: refreshAntigravity()
        }
    }

    private func refreshCodex(started: Date) async {
        do {
            let snapshot = try await codex.read(now: Date())
            apply(snapshot, to: .codex, countsAsPoll: true)
            update(.codex) { $0.connection = .connected }
        } catch {
            update(.codex) { $0.poll.recordFailure(at: Date()) }
            loadCodexLog()
            let connection: ConnectionState
            switch error as? CodexProviderError {
            case .notInstalled?: connection = .needsSetup(.codexNotInstalled)
            case .signedOut?: connection = .needsSetup(.codexSignedOut)
            case .apiKeyAccount?: connection = .needsSetup(.codexAPIKey)
            default: connection = .failing(error.localizedDescription)
            }
            update(.codex) { state in
                // Keep "finish sign-in" visible while the browser flow is open.
                if case .connecting = state.connection, connection == .needsSetup(.codexSignedOut) { return }
                state.connection = connection
            }
        }
    }

    /// Reads what the CLI last said; nothing is asked.
    private func refreshAntigravity() {
        guard antigravity.isInstalled else {
            return update(.antigravity) {
                $0.snapshot = nil
                $0.connection = .needsSetup(antigravity.isCLIPresent ? .antigravityNotConnected : .antigravityNotInstalled)
            }
        }
        guard let snapshot = antigravity.latestSnapshot() else {
            return update(.antigravity) { $0.connection = .needsSetup(.antigravityNoValue) }
        }
        // The file is the whole truth: nothing older is mixed in.
        update(.antigravity) {
            $0.poll.recordSuccess(at: Date(), usageChanged: snapshot.hasDifferentUsage(than: $0.snapshot))
            $0.snapshot = snapshot
            $0.connection = .connected
        }
    }

    private func refreshClaude(started: Date) async {
        loadBridge()
        guard settings.claudeConnected else {
            update(.claude) { $0.connection = .needsSetup(.claudeNotConnected) }
            return
        }

        do {
            let snapshot = try await claude.read(now: Date())
            if settings.claudeConnected { rememberWeeklyPause(snapshot) }
            bridge.discardIfContradicted(by: snapshot)
            apply(snapshot, to: .claude, countsAsPoll: true)
            if settings.claudeConnected { rememberClaudePoll() }
            Task { await checkDoubleUsage() }
            let warning = claude.writeBackProblem
            update(.claude) {
                $0.connection = .connected
                $0.warning = warning
            }
        } catch {
            let providerError = error as? ClaudeProviderError
            update(.claude) { $0.poll.recordFailure(at: Date(), retryAfter: providerError?.retryAfter) }
            if case .rateLimited? = providerError { rememberClaudePoll() }
            let connection: ConnectionState
            switch providerError {
            case .keychainNotAllowed?: connection = .needsSetup(.claudeNotConnected)
            case .notSignedIn?: connection = .needsSetup(.claudeNotSignedIn)
            case .tokenExpired?: connection = .needsSetup(.claudeExpired)
            case .unauthorized?, .refreshRejected?, .keychainDenied?, .storedLoginUnreadable?, .http(status: 403)?:
                connection = .needsSetup(.claudeRelogin(error.localizedDescription))
            default:
                connection = .failing(error.localizedDescription)
            }
            update(.claude) { $0.connection = connection }
        }
    }

    private func checkDoubleUsage() async {
        guard settings.claudeConnected else { return }
        let end = await claude.doubleUsageEnd()
        doubleUsageEnd = settings.claudeConnected ? end : nil
    }

    /// Newest observation wins; every source reports server-side values.
    private func apply(_ incoming: UsageSnapshot, to provider: Provider, countsAsPoll: Bool) {
        update(provider) { state in
            let previous = state.snapshot
            // Metadata and account-only rows survive a newer passive value.
            let merged = UsageSnapshot.merged(previous: previous, incoming: incoming)
            let changed = merged.hasDifferentUsage(than: previous)
            state.snapshot = merged
            if countsAsPoll {
                state.poll.recordSuccess(at: Date(), usageChanged: changed)
            } else if changed {
                state.poll.lastChangeAt = Date()
            }
        }
        // Saved as shown, so a known early reset survives a relaunch too.
        if countsAsPoll, incoming.source.isActiveAccountQuery,
           let shown = states[provider]?.snapshot, shown.source.isActiveAccountQuery {
            rememberLastValue(shown, for: provider)
        }
        now = Date()
    }

    // MARK: - Last good value

    /// The last account value survives a relaunch, so a server that is
    /// slowing requests down (429) right after launch shows the saved value
    /// ("12분 전 저장됨") instead of nothing. Newer values always win.
    private static func lastValueKey(_ provider: Provider) -> String { "lastValue.\(provider.rawValue)" }

    private func rememberLastValue(_ snapshot: UsageSnapshot, for provider: Provider) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: Self.lastValueKey(provider))
    }

    private func restoreLastValues() {
        for provider in Provider.allCases {
            guard provider != .antigravity, provider != .claude || settings.claudeConnected,
                  let data = UserDefaults.standard.data(forKey: Self.lastValueKey(provider)),
                  let snapshot = try? JSONDecoder().decode(UsageSnapshot.self, from: data),
                  Date().timeIntervalSince(snapshot.observedAt) < 8 * 86_400 else { continue }
            apply(snapshot, to: provider, countsAsPoll: false)
        }
    }

    private static let claudePollKey = "claudePoll"

    /// When the Claude server last answered, kept across relaunches. Failures
    /// without an answer (no network) are not kept: those may retry at once.
    private func rememberClaudePoll() {
        let poll = state(for: .claude).poll
        var saved: [String: Date] = [:]
        saved["answered"] = poll.lastAttemptAt
        saved["retryAfter"] = poll.retryAfterUntil
        UserDefaults.standard.set(saved, forKey: Self.claudePollKey)
    }

    private func restoreClaudePoll() {
        guard state(for: .claude).snapshot != nil,
              let saved = UserDefaults.standard.dictionary(forKey: Self.claudePollKey),
              // A time in the future means the clock was changed: ask at once.
              let answered = saved["answered"] as? Date, answered <= Date() else { return }
        update(.claude) {
            $0.poll.lastAttemptAt = answered
            $0.poll.retryAfterUntil = saved["retryAfter"] as? Date
        }
    }

    /// Codex reads are local and cheap; only Claude waits after a relaunch.
    private func launchDelay(_ provider: Provider) -> TimeInterval {
        guard provider == .claude else { return 0 }
        let current = state(for: provider)
        let policy = PollPolicy.for(provider)
        let now = Date()
        let delay = policy.launchDelay(state: current.poll, now: now)
        guard delay > 0 else { return 0 }
        let nextReset = current.snapshot?.headlineWindows.compactMap(\.resetsAt).filter { $0 > now }.min()
        return policy.scheduledDelay(delay, state: current.poll, nextReset: nextReset, now: now, unit: 0.5)
    }

    /// `-HMUActivity 0|1|2` holds the pals at rest, walking or running, for a check.
    private static let shownActivity = UserDefaults.standard.string(forKey: "HMUActivity").flatMap(Int.init)

    /// A session can work for minutes without writing a token.
    private func isWorking(_ provider: Provider) -> Bool {
        settings.menuBarStyle.runnerLook != nil && sessions.contains { $0.provider == provider && $0.state == .working }
    }

    /// What a pixel pal shows for a service: remaining quota of the two
    /// headline rows; a used-up or paused limit sleeps, no value waits.
    func palMood(for provider: Provider) -> (mood: PalMood, stale: Bool) {
        guard let snapshot = state(for: provider).snapshot, let freshness = freshness(for: provider) else {
            return (PalMood(session: 0, weekly: 0, waiting: true), false)
        }
        let lines = UsageDisplay.headlineLines(for: snapshot, freshness: freshness, now: now)
        let mood = PalMood(snapshot: snapshot, freshness: freshness, now: now, activity: Self.shownActivity ?? max(activityLevel[provider] ?? 0, isWorking(provider) ? 1 : 0))
        return (mood, lines.contains { $0.level == .stale })
    }

    /// The sessions of the services shown.
    var houseSessions: [AgentSession] { sessions.filter { settings.services.contains($0.provider) } }

    /// Subagents a service is running right now.
    func kittens(for provider: Provider) -> Int {
        sessions.filter { $0.provider == provider }.map(\.children.count).reduce(0, +)
    }

    private func checkSessions() {
        guard !scanningSessions, settings.showHouse || settings.floating || settings.menuBarStyle.runnerLook != nil else { return }
        scanningSessions = true
        let scanner = sessionScanner
        Task { [weak self] in
            let found = await Task.detached(priority: .utility) { scanner.scan() }.value
            guard let self else { return }
            self.scanningSessions = false
            if found != self.sessions { self.sessions = found }
        }
    }

    // MARK: - Local sources

    private static let weeklyPauseKey = "claudeWeeklyPause"

    // Keep only the observation and reset timestamps across app restarts.
    private func rememberWeeklyPause(_ snapshot: UsageSnapshot) {
        guard let weekly = snapshot.weekly, weekly.usedPercent >= 100,
              let reset = weekly.resetsAt, reset > Date() else {
            UserDefaults.standard.removeObject(forKey: Self.weeklyPauseKey)
            return
        }
        UserDefaults.standard.set(["observed": snapshot.observedAt.timeIntervalSince1970,
                                   "reset": reset.timeIntervalSince1970], forKey: Self.weeklyPauseKey)
    }

    private func loadLocalSources() {
        restoreLastValues()
        loadCodexLog()
        if settings.claudeConnected,
           let cache = UserDefaults.standard.dictionary(forKey: Self.weeklyPauseKey),
           let observed = cache["observed"] as? Double, let reset = cache["reset"] as? Double,
           observed <= Date().timeIntervalSince1970, reset > Date().timeIntervalSince1970 {
            let weekly = UsageWindow(kind: .weekly, usedPercent: 100, resetsAt: Date(timeIntervalSince1970: reset))
            apply(UsageSnapshot(provider: .claude, windows: [weekly], source: .claudeWeeklyCache,
                                observedAt: Date(timeIntervalSince1970: observed)), to: .claude, countsAsPoll: false)
        }
        loadBridge()
        restoreClaudePoll()
        lastCodexLogChange = codexLog.newestModificationDate()
        lastBridgeChange = bridge.bridgeFileModificationDate()
    }

    private func loadCodexLog() {
        let source = codexLog
        Task {
            let snapshot = await Task.detached(priority: .utility) { source.latestSnapshot() }.value
            if let snapshot { apply(snapshot, to: .codex, countsAsPoll: false) }
        }
    }

    private func loadBridge() {
        if let snapshot = bridge.latestSnapshot() {
            apply(snapshot, to: .claude, countsAsPoll: false)
        }
    }

    /// Cheap file-time checks: local use of Codex / Claude Code means usage
    /// is moving, so ask the servers soon.
    private func checkLocalActivity() {
        let source = codexLog
        let bridge = self.bridge, antigravity = self.antigravity
        Task {
            let (codexChange, bridgeChange, antigravityChange) = await Task.detached(priority: .utility) {
                (source.newestModificationDate(), bridge.bridgeFileModificationDate(), antigravity.modificationDate())
            }.value
            if antigravityChange != lastAntigravityChange {
                lastAntigravityChange = antigravityChange
                refreshAntigravity()
            }

            if let codexChange, codexChange != lastCodexLogChange {
                lastCodexLogChange = codexChange
                loadCodexLog()
                kick(.codex)
            }
            if let bridgeChange, bridgeChange != lastBridgeChange {
                lastBridgeChange = bridgeChange
                loadBridge()
                kickWhenDue(.claude)
            }
            // Reads every recent session log, so every other check is enough.
            measureActivity.toggle()
            if settings.menuBarStyle.hasCharacters, measureActivity {
                let meter = activityMeter
                let levels = await Task.detached(priority: .utility) {
                    Dictionary(uniqueKeysWithValues: Provider.allCases.map { ($0, meter.level($0)) })
                }.value
                if levels != activityLevel { activityLevel = levels }
            }
        }
    }

    private func networkChanged(satisfied: Bool) {
        if satisfied, networkWasDown {
            kickAll(after: 2)
        }
        networkWasDown = !satisfied
    }

    private func codexLoginFinished(success: Bool, error: String?) {
        if success {
            update(.codex) { $0.connection = .connecting("Signed in. Loading usage…"); $0.poll = PollState() }
            kick(.codex)
        } else {
            update(.codex) { $0.connection = .failing(error ?? "Sign-in did not complete.") }
        }
    }

    /// The Mac is busy: the cats make do with fewer frames.
    func checkWorkload() {
        // Nothing to spare where nothing moves.
        guard settings.easeWhenBusy, !settings.reduceMotion, settings.menuBarStyle.hasCharacters || HouseCanvas.isAnyVisible else {
            workload.forget()
            if takesItEasy { takesItEasy = false }
            return
        }
        let easy = workload.look()
        if easy != takesItEasy { takesItEasy = easy }
    }

    // MARK: - Helpers

    private func update(_ provider: Provider, _ body: (inout ProviderState) -> Void) {
        var state = states[provider] ?? ProviderState()
        body(&state)
        states[provider] = state
    }

    private func repeatingTimer(interval: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            Task { @MainActor in action() }
        }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}

/// An interruptible sleep: `wake(after:)` can only bring the wake-up closer.
@MainActor
final class Waker {
    private var continuation: CheckedContinuation<Void, Never>?
    private var timer: Timer?

    func sleep(_ seconds: TimeInterval) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.continuation = continuation
            schedule(after: seconds)
        }
    }

    func wake(after seconds: TimeInterval) {
        guard continuation != nil else { return }
        let target = Date().addingTimeInterval(max(0, seconds))
        if let fireDate = timer?.fireDate, fireDate <= target { return }
        schedule(after: seconds)
    }

    func cancel() {
        fire()
    }

    private func schedule(after seconds: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: max(0, seconds), repeats: false) { [weak self] _ in
            Task { @MainActor in self?.fire() }
        }
        timer.tolerance = min(5, max(0, seconds) * 0.05)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func fire() {
        timer?.invalidate()
        timer = nil
        let continuation = self.continuation
        self.continuation = nil
        continuation?.resume()
    }
}
