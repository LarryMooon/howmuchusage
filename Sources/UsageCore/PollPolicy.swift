import Foundation

/// How often each provider is asked for fresh usage, and how failures back off.
public struct PollPolicy: Equatable, Sendable {
    /// Interval while usage is changing (someone is actively using the tool).
    public var active: TimeInterval
    /// Normal interval.
    public var base: TimeInterval
    /// Interval after usage has been flat for `idleAfter`.
    public var idle: TimeInterval
    /// Lower bound between any two requests, manual refreshes included.
    public var minimumSpacing: TimeInterval
    public var backoffStart: TimeInterval
    public var backoffMax: TimeInterval
    /// Lower bound for a server "slow down" (HTTP 429) without Retry-After.
    public var rateLimitedMinimum: TimeInterval
    public var activeWindow: TimeInterval
    public var idleAfter: TimeInterval

    public init(
        active: TimeInterval,
        base: TimeInterval,
        idle: TimeInterval,
        minimumSpacing: TimeInterval,
        backoffStart: TimeInterval = 30,
        backoffMax: TimeInterval = 900,
        rateLimitedMinimum: TimeInterval = 300,
        activeWindow: TimeInterval = 600,
        idleAfter: TimeInterval = 1_800
    ) {
        self.active = active
        self.base = base
        self.idle = idle
        self.minimumSpacing = minimumSpacing
        self.backoffStart = backoffStart
        self.backoffMax = backoffMax
        self.rateLimitedMinimum = rateLimitedMinimum
        self.activeWindow = activeWindow
        self.idleAfter = idleAfter
    }

    /// app-server reads are cheap and do not consume quota.
    public static let codex = PollPolicy(active: 30, base: 60, idle: 120, minimumSpacing: 10)

    /// The Claude usage endpoint is unofficial and rate limits aggressive
    /// clients. Measured 2026-12-22 over 326 requests: with one success in the
    /// last five minutes 3% were refused, with two 23%, with three 64%, and
    /// each refusal costs five minutes. Every minute was too often.
    public static let claude = PollPolicy(active: 180, base: 240, idle: 300, minimumSpacing: 45)

    /// Only a small file is read, and its changes are watched for. What it says
    /// stays true while nobody uses the plan, so it ages slowly.
    public static let antigravity = PollPolicy(active: 600, base: 3_540, idle: 3_540, minimumSpacing: 1)

    public static func `for`(_ provider: Provider) -> PollPolicy {
        switch provider {
        case .claude: return .claude
        case .codex: return .codex
        case .antigravity: return .antigravity
        }
    }

    /// A value observed within this age counts as live: polling is healthy.
    public var liveWindow: TimeInterval { idle + 60 }
    /// Older than this it is not to be trusted.
    public var staleAfter: TimeInterval { self == .antigravity ? 43_200 : Freshness.staleAfter }

    public func nextDelay(for state: PollState, now: Date) -> TimeInterval {
        var delay: TimeInterval
        if state.consecutiveFailures > 0 {
            let exponent = Double(min(state.consecutiveFailures - 1, 10))
            delay = min(backoffMax, backoffStart * pow(2, exponent))
        } else if let changed = state.lastChangeAt, now.timeIntervalSince(changed) <= activeWindow {
            delay = active
        } else if let reference = state.lastChangeAt ?? state.firstSuccessAt,
                  now.timeIntervalSince(reference) >= idleAfter {
            delay = idle
        } else {
            delay = base
        }

        // "Slow down" already names its wait; doubling on top of it would only
        // keep an old value on screen longer.
        if let until = state.retryAfterUntil, until > now {
            delay = until.timeIntervalSince(now)
        }
        return max(delay, minimumSpacing)
    }

    /// The delay to sleep: spread by jitter, but never shorter than a wait the
    /// server asked for, and ending just after the next window reset so the
    /// new window's value replaces the assumed one right away.
    public func scheduledDelay(
        _ delay: TimeInterval,
        state: PollState,
        nextReset: Date?,
        now: Date,
        unit: Double
    ) -> TimeInterval {
        var result = Self.jitter(delay, unit: unit)
        if state.consecutiveFailures == 0, let nextReset, nextReset > now {
            let afterReset = nextReset.timeIntervalSince(now) + Self.resetSettle
            result = min(result, max(afterReset, minimumSpacing))
        }
        if let until = state.retryAfterUntil, until > now {
            // Later by up to a fifth, never earlier. A fixed five minutes ran
            // in step with another five-minute poller of the same login.
            let wait = until.timeIntervalSince(now)
            result = max(wait + 1, wait * (1 + 0.2 * max(0, min(1, unit))))
        }
        return result
    }

    /// Time the server gets to roll a window over before it is asked.
    public static let resetSettle: TimeInterval = 5

    /// Wait before the first request after a launch. A relaunch (an update,
    /// say) seconds after the last answer used to ask at once, which the
    /// Claude server often refused; the saved value is still fresh then.
    public func launchDelay(state: PollState, now: Date) -> TimeInterval {
        var wait: TimeInterval = 0
        if let last = state.lastAttemptAt {
            wait = active - now.timeIntervalSince(last)
        }
        if let until = state.retryAfterUntil {
            wait = max(wait, until.timeIntervalSince(now))
        }
        return max(0, wait)
    }

    /// Seconds to wait before an out-of-schedule request is allowed.
    public func waitBeforeManualRequest(state: PollState, now: Date) -> TimeInterval {
        var wait: TimeInterval = 0
        if let last = state.lastAttemptAt {
            wait = max(wait, minimumSpacing - now.timeIntervalSince(last))
        }
        if let until = state.retryAfterUntil {
            wait = max(wait, until.timeIntervalSince(now))
        }
        return max(0, wait)
    }

    /// Spreads requests by ±fraction so wake-ups do not line up. `unit` is 0...1.
    public static func jitter(_ delay: TimeInterval, fraction: Double = 0.1, unit: Double) -> TimeInterval {
        let clamped = max(0, min(1, unit))
        return delay * (1 + fraction * (2 * clamped - 1))
    }
}

/// Mutable bookkeeping the scheduler keeps per provider.
public struct PollState: Equatable, Sendable {
    public var lastAttemptAt: Date?
    public var lastSuccessAt: Date?
    public var firstSuccessAt: Date?
    public var lastChangeAt: Date?
    public var consecutiveFailures: Int
    public var retryAfterUntil: Date?

    public init() {
        consecutiveFailures = 0
    }

    public mutating func recordAttempt(at date: Date) {
        lastAttemptAt = date
    }

    public mutating func recordSuccess(at date: Date, usageChanged: Bool) {
        lastSuccessAt = date
        if firstSuccessAt == nil { firstSuccessAt = date }
        if usageChanged { lastChangeAt = date }
        consecutiveFailures = 0
        retryAfterUntil = nil
    }

    public mutating func recordFailure(at date: Date, retryAfter: TimeInterval? = nil) {
        consecutiveFailures += 1
        if let retryAfter {
            retryAfterUntil = date.addingTimeInterval(retryAfter)
        }
    }
}
