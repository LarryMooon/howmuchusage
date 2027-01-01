import Foundation

public enum Provider: String, Codable, CaseIterable, Hashable, Sendable {
    case claude
    case codex
    case antigravity

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }

    /// Two-letter tag drawn next to each menu bar block.
    public var shortTag: String {
        switch self {
        case .claude: return "CL"
        case .codex: return "CX"
        case .antigravity: return "AG"
        }
    }

    /// Official usage page, the fallback source of truth.
    public var usageURL: URL {
        switch self {
        case .claude: return URL(string: "https://claude.ai/settings/usage")!
        case .codex: return URL(string: "https://chatgpt.com/codex/settings/usage")!
        // There is no web page for it; this says where to look.
        case .antigravity: return URL(string: "https://antigravity.google/docs/plans#check-your-usage-and-quota")!
        }
    }
}

public enum WindowKind: Codable, Hashable, Sendable {
    /// Rolling short window (5 hours for both providers today).
    case session
    /// Rolling weekly window.
    case weekly
    /// Model-specific weekly cap, e.g. Claude "Opus" or "Sonnet".
    case weeklyModel(String)
    case other(String)
}

public struct UsageWindow: Codable, Hashable, Sendable {
    public var kind: WindowKind
    /// 0–100 as reported by the server. Can exceed 100 for spend-style limits.
    public var usedPercent: Double
    public var resetsAt: Date?
    public var durationMinutes: Int?

    public init(kind: WindowKind, usedPercent: Double, resetsAt: Date?, durationMinutes: Int? = nil) {
        self.kind = kind
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.durationMinutes = durationMinutes
    }

    /// Visible numbers are always remaining quota, never used quota.
    public var remainingPercent: Int {
        let remaining = 100 - usedPercent.rounded()
        return Int(max(0, min(100, remaining)))
    }

    public func isResetPassed(now: Date) -> Bool {
        guard let resetsAt else { return false }
        return resetsAt <= now
    }

    /// The same quota window: same kind, reset times that agree.
    public func isSameWindow(as other: UsageWindow) -> Bool {
        guard kind == other.kind, let resetsAt, let otherResets = other.resetsAt else { return false }
        return abs(resetsAt.timeIntervalSince(otherResets)) <= UsageSnapshot.sameWindowTolerance
    }

    public var shortLabel: String {
        switch kind {
        case .session:
            return durationMinutes.map(Self.durationLabel(minutes:)) ?? "5h"
        case .weekly:
            return "1w"
        case .weeklyModel(let name):
            return name
        case .other(let name):
            return durationMinutes.map(Self.durationLabel(minutes:)) ?? name
        }
    }

    /// Per-model weekly caps are shown in the app; other API-specific
    /// windows (often internal codenames) are only listed by the probe.
    public var isNamedModelLimit: Bool { modelName != nil }

    /// "Fable" for a weekly limit that covers one model.
    public var modelName: String? {
        if case .weeklyModel(let name) = kind { return name }
        return nil
    }

    public var title: String {
        switch kind {
        case .session: return "\(shortLabel) session"
        case .weekly: return "Weekly"
        case .weeklyModel(let name): return "Weekly · \(name)"
        case .other(let name): return name
        }
    }

    public static func durationLabel(minutes: Int) -> String {
        if minutes >= 10_080, minutes % 10_080 == 0 { return "\(minutes / 10_080)w" }
        if minutes >= 1_440, minutes % 1_440 == 0 { return "\(minutes / 1_440)d" }
        if minutes >= 60, minutes % 60 == 0 { return "\(minutes / 60)h" }
        return "\(minutes)m"
    }

    /// Classifies a window from its duration when the source does not name it.
    public static func kind(forDurationMinutes minutes: Int?, fallback: WindowKind) -> WindowKind {
        guard let minutes else { return fallback }
        if minutes <= 24 * 60 { return .session }
        if minutes >= 6 * 24 * 60, minutes <= 8 * 24 * 60 { return .weekly }
        return .other(durationLabel(minutes: minutes))
    }
}

public enum SourceKind: String, Codable, Hashable, Sendable {
    case codexAppServer
    case codexSessionLog
    case claudeOAuth
    case claudeStatusline
    case claudeWeeklyCache
    case antigravityStatusline

    public var displayName: String {
        switch self {
        case .codexAppServer: return "app-server"
        case .codexSessionLog: return "local Codex log"
        case .claudeOAuth: return "account usage API"
        case .claudeStatusline: return "Claude Code statusline"
        case .claudeWeeklyCache: return "Cached weekly limit"
        case .antigravityStatusline: return "Antigravity CLI statusline"
        }
    }

    /// True when the source asks the server for the whole account right now.
    /// Passive sources only change when a tool runs on this Mac.
    public var isActiveAccountQuery: Bool {
        switch self {
        // Passive too, but it carries every limit, and the bridge lets only
        // news from the server through: lower values are real here.
        case .codexAppServer, .claudeOAuth, .antigravityStatusline: return true
        case .codexSessionLog, .claudeStatusline, .claudeWeeklyCache: return false
        }
    }
}

public struct UsageSnapshot: Codable, Equatable, Sendable {
    public var provider: Provider
    public var windows: [UsageWindow]
    public var planName: String?
    public var accountLabel: String?
    public var source: SourceKind
    /// When the server-reported values were observed (fetch time for live
    /// queries, log time for passive sources).
    public var observedAt: Date
    /// Short extra facts such as credit balance or extra-usage state.
    public var notes: [String]
    /// Dollar-denominated balances (e.g. Claude cloud session credits).
    public var credits: [CreditBalance]
    /// Windows whose usage the account query saw drop before their reset
    /// time: a one-time reset, a plan change. Optional so values saved by
    /// older versions still decode. See `merged`.
    public var earlyResets: [UsageWindow]?
    /// The account query listed a weekly limit and no five-hour one. Passive
    /// sources leave out windows for other reasons, so only an account query
    /// sets this. Optional for the same reason as `earlyResets`.
    var sessionLimitAbsent: Bool?

    public init(
        provider: Provider,
        windows: [UsageWindow],
        planName: String? = nil,
        accountLabel: String? = nil,
        source: SourceKind,
        observedAt: Date,
        notes: [String] = [],
        credits: [CreditBalance] = []
    ) {
        self.provider = provider
        self.windows = windows
        self.planName = planName
        self.accountLabel = accountLabel
        self.source = source
        self.observedAt = observedAt
        self.notes = notes
        self.credits = credits
        if source.isActiveAccountQuery, provider != .antigravity { sessionLimitAbsent = weekly != nil && session == nil }
    }

    /// The plan has no five-hour limit, only a weekly one (Claude Ultra,
    /// Codex Pro). Read from what the server lists rather than the plan name,
    /// which both services change more often.
    public var hasNoSessionLimit: Bool {
        sessionLimitAbsent == true && weekly != nil && session == nil
    }

    public func window(_ kind: WindowKind) -> UsageWindow? {
        windows.first { $0.kind == kind }
    }

    public var session: UsageWindow? { window(.session) }
    public var weekly: UsageWindow? { window(.weekly) }

    /// The rows drawn in the menu bar and at the top of the popover: session
    /// and weekly when the plan has them. A plan with neither (Codex Free has
    /// a single 30-day window) shows its own time windows instead of two
    /// empty rows. Windows without a duration are internal codenames and are
    /// never promoted.
    public var headlineWindows: [UsageWindow] {
        let standard = [session, weekly].compactMap { $0 }
        if !standard.isEmpty { return standard }
        let timed = windows.filter { window in
            if case .other = window.kind { return window.durationMinutes != nil }
            return false
        }
        return Array(timed.prefix(2))
    }

    /// Windows other than the two headline rows.
    public var extraWindows: [UsageWindow] {
        windows.filter { $0.kind != .session && $0.kind != .weekly }
    }

    /// True when the quota numbers (not metadata) differ.
    public func hasDifferentUsage(than other: UsageSnapshot?) -> Bool {
        guard let other else { return true }
        let lhs = windows.map { [$0.usedPercent, $0.resetsAt?.timeIntervalSince1970 ?? 0] }
        let rhs = other.windows.map { [$0.usedPercent, $0.resetsAt?.timeIntervalSince1970 ?? 0] }
        return lhs != rhs
    }

    /// What to show after `incoming` arrives while `previous` is on screen.
    ///
    /// The newest observation wins. What only an account query knows is kept
    /// when a newer passive value (statusline, local log) takes over: plan,
    /// account, credits, notes and windows the passive source never reports,
    /// such as per-model weekly caps. Without that those rows vanish each
    /// time Claude Code updates its statusline and return on the next poll.
    /// A kept window still carries its own reset time, so it turns unknown
    /// once that passes; the next account query replaces all of it.
    public static func merged(previous: UsageSnapshot?, incoming: UsageSnapshot) -> UsageSnapshot {
        guard let previous else { return incoming }
        // A passive value can be old news stamped as new (see isStale).
        if incoming.isStale(comparedTo: previous) { return previous }
        let earlyResets = knownEarlyResets(previous: previous, incoming: incoming)
        // After an early reset "higher means newer" no longer holds: an idle
        // session still carries the value from before it. Until the regular
        // reset a passive value counts only close to what is already known.
        if !incoming.source.isActiveAccountQuery,
           incoming.windows.contains(where: { window in
               guard earlyResets.contains(where: { $0.isSameWindow(as: window) }),
                     let known = previous.windows.first(where: { $0.isSameWindow(as: window) }) else { return false }
               return window.usedPercent > known.usedPercent + earlyResetGrowthLimit
           }) {
            return previous
        }
        var merged = newest([previous, incoming]) ?? incoming
        merged.earlyResets = earlyResets.isEmpty ? nil : earlyResets
        if merged.planName == nil { merged.planName = incoming.planName ?? previous.planName }
        if merged.accountLabel == nil { merged.accountLabel = incoming.accountLabel ?? previous.accountLabel }
        if merged.credits.isEmpty { merged.credits = incoming.credits.isEmpty ? previous.credits : incoming.credits }

        if !merged.source.isActiveAccountQuery, previous.provider == incoming.provider {
            merged.sessionLimitAbsent = previous.sessionLimitAbsent
            // Only the snapshot on screen can hold more than the winner does.
            let kinds = Set(merged.windows.map(\.kind))
            merged.windows += previous.windows.filter { !kinds.contains($0.kind) }
            if merged.notes.isEmpty { merged.notes = previous.notes }
        }
        return merged
    }

    /// Growth between two account queries a passive value may claim after an
    /// early reset, in percent points.
    static let earlyResetGrowthLimit: Double = 5

    /// Early resets still in force after `incoming` arrives: known ones whose
    /// window is still running, plus windows this account query shows lower
    /// than the value on screen (by more than rounding). 2026-12-21 10:55: weekly went from 97%
    /// to 48% and Fable from 99% to 0% three days before their reset time.
    private static func knownEarlyResets(previous: UsageSnapshot, incoming: UsageSnapshot) -> [UsageWindow] {
        var known = previous.earlyResets ?? []
        guard previous.provider == incoming.provider, incoming.source.isActiveAccountQuery,
              incoming.observedAt >= previous.observedAt else { return known }
        known.removeAll { old in
            incoming.windows.contains { $0.kind == old.kind && !$0.isSameWindow(as: old) }
        }
        for window in incoming.windows {
            guard let before = previous.windows.first(where: { $0.isSameWindow(as: window) }),
                  window.usedPercent < before.usedPercent - 2,
                  !known.contains(where: { $0.isSameWindow(as: window) }) else { continue }
            known.append(window)
        }
        return known
    }

    /// Two reset times this close belong to the same quota window. Server
    /// times differ slightly by source (whole seconds vs. microseconds), and
    /// a new window resets at least five hours after the one before it.
    public static let sameWindowTolerance: TimeInterval = 3_600

    /// True when this passive value (statusline, local log) is older news
    /// than `reference`, although it may carry a newer time.
    ///
    /// Claude Code passes each session's last-known `rate_limits` to the
    /// statusline, and the bridge stamps them with the time of writing. An
    /// idle session that redraws its statusline therefore reports an old
    /// value as "just observed". Within one window usage does not go down on
    /// its own, so a lower value for the same window, or a value for an older
    /// window, is stale. Early resets are the exception; only an account
    /// query can tell those apart (see `merged`).
    /// Account queries are never judged stale: they are the server's answer.
    public func isStale(comparedTo reference: UsageSnapshot) -> Bool {
        guard !source.isActiveAccountQuery, provider == reference.provider else { return false }
        for window in windows {
            guard let resets = window.resetsAt,
                  let known = reference.windows.first(where: { $0.kind == window.kind }),
                  let knownResets = known.resetsAt else { continue }
            let shift = resets.timeIntervalSince(knownResets)
            if shift < -Self.sameWindowTolerance { return true }
            if abs(shift) <= Self.sameWindowTolerance, window.usedPercent < known.usedPercent - 0.5 {
                return true
            }
        }
        return false
    }

    /// All sources report server-side values, so the most recently observed
    /// one wins. Ties go to active account queries.
    public static func newest(_ candidates: [UsageSnapshot?]) -> UsageSnapshot? {
        candidates.compactMap { $0 }.max { lhs, rhs in
            if lhs.observedAt != rhs.observedAt {
                return lhs.observedAt < rhs.observedAt
            }
            return !lhs.source.isActiveAccountQuery && rhs.source.isActiveAccountQuery
        }
    }
}

public enum PlanNames {
    public static func display(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw != "unknown" else { return nil }
        switch raw.lowercased() {
        case "prolite": return "Pro Lite"
        case "max": return "Max"
        case "pro": return "Pro"
        case "plus": return "Plus"
        case "free": return "Free"
        default:
            return raw
                .replacingOccurrences(of: "_", with: " ")
                .split(separator: " ")
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")
        }
    }
}

/// A prepaid or included dollar balance with an expiry.
public struct CreditBalance: Codable, Hashable, Sendable {
    public var name: String
    public var limitDollars: Double
    public var remainingDollars: Double
    public var expiresAt: Date?

    public init(name: String, limitDollars: Double, remainingDollars: Double, expiresAt: Date?) {
        self.name = name
        self.limitDollars = limitDollars
        self.remainingDollars = remainingDollars
        self.expiresAt = expiresAt
    }

    public var remainingPercent: Int {
        guard limitDollars > 0 else { return 0 }
        return Int(max(0, min(100, (remainingDollars / limitDollars * 100).rounded())))
    }

    public var amountText: String {
        String(format: "$%.2f of $%.0f left", remainingDollars, limitDollars)
    }
}
