import Foundation

/// What the Antigravity CLI (`agy`) hands its statusline command, documented
/// at https://antigravity.google/docs/cli/statusline. Only limits, the folder's
/// name, the state and running subagents are taken: no e-mail, no titles, no
/// paths.
public enum AntigravityStatusline {
    /// One quota as the server last told a session.
    public struct Bucket: Codable, Equatable, Sendable {
        /// 0...1
        public var left: Double
        /// Unix seconds; nil when no reset is scheduled.
        public var resets: Double?
        public init(left: Double, resets: Double?) { self.left = left; self.resets = resets }
    }

    public struct Saved: Codable, Equatable, Sendable {
        public var observedAt: Double
        public var plan: String?
        public var buckets: [String: Bucket]
        public init(observedAt: Double, plan: String?, buckets: [String: Bucket]) { self.observedAt = observedAt; self.plan = plan; self.buckets = buckets }
    }

    /// One conversation, in a file of its own: sessions never write over each
    /// other.
    public struct Session: Codable, Equatable, Sendable {
        public struct Child: Codable, Equatable, Sendable { public var id: String, title: String }
        public var id: String
        public var project: String
        public var state: String
        public var children: [Child]
        public var updatedAt: Double
        /// The limits this session reported last.
        public var seen: [String: Bucket]?
    }

    public struct Report: Equatable, Sendable {
        public var buckets: [String: Bucket]?
        public var plan: String?
        public var session: Session
    }

    public static func report(from input: Data, now: Date) -> Report? {
        guard let root = try? JSONSerialization.jsonObject(with: input) as? [String: Any] else { return nil }
        let workspace = root["workspace"] as? [String: Any]
        let folder = [workspace?["project_dir"], workspace?["current_dir"], root["cwd"]].compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
        let project = folder.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        let id = [root["conversation_id"], root["session_id"]].compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
        let children = (root["subagents"] as? [[String: Any]] ?? []).enumerated().compactMap { index, one -> Session.Child? in
            guard one["status"] as? String == "running" else { return nil }
            let name = [one["name"], one["role"]].compactMap { $0 as? String }.first { !$0.isEmpty } ?? "Subagent"
            return .init(id: "\(index)-\(name)", title: name)
        }
        let plan = (root["plan_tier"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return Report(buckets: buckets(root["quota"], now: now), plan: plan,
                      session: Session(id: id, project: project, state: state(root).rawValue, children: children, updatedAt: now.timeIntervalSince1970, seen: nil))
    }

    private static func state(_ root: [String: Any]) -> AgentSession.State {
        if root["tool_confirmation_pending"] as? Bool == true { return .waiting }
        switch root["agent_state"] as? String {
        case "working", "tool_use", "reviewing": return .working
        default: return .resting
        }
    }

    private static func buckets(_ value: Any?, now: Date) -> [String: Bucket]? {
        guard let quota = value as? [String: Any] else { return nil }
        var found: [String: Bucket] = [:]
        for (id, one) in quota {
            // A count without its total says nothing about how much is left.
            guard let one = one as? [String: Any], one["disabled"] as? Bool != true,
                  let left = JSONValue.double(one["remaining_fraction"]), left >= 0, left <= 1.001 else { continue }
            var resets = (one["reset_time"] as? String).flatMap(ISO8601.parse)?.timeIntervalSince1970
            if resets == nil, let wait = JSONValue.double(one["reset_in_seconds"]), wait > 0 { resets = (now.timeIntervalSince1970 + wait).rounded() }
            // Zero and earlier stand for "no reset scheduled".
            if let at = resets, at < 946_684_800 { resets = nil }
            found[id] = Bucket(left: min(1, left), resets: resets)
        }
        return found.isEmpty ? nil : found
    }

    /// Whether a session tells something it has not told before. Every redraw
    /// carries its last-known limits, so an idle session repeats old values
    /// long after another one learned newer ones.
    public static func isNews(_ buckets: [String: Bucket], seen: [String: Bucket]?, saved: Saved?, now: Date) -> Bool {
        if let seen { return !isSame(buckets, seen) }
        guard let saved else { return true }
        // First words of a session may be old ones too: it was idle since
        // before this app listened, or is resumed from last week. Within one
        // window usage only grows, so more left than known is not believed
        // until the session reports a change.
        return !buckets.contains { id, one in
            guard let known = saved.buckets[id], let end = known.resets, end > now.timeIntervalSince1970 else { return false }
            if let at = one.resets, abs(at - end) > UsageSnapshot.sameWindowTolerance { return at < end }
            return one.left > known.left + 0.005
        }
    }

    static func isSame(_ a: [String: Bucket], _ b: [String: Bucket]) -> Bool {
        guard a.keys == b.keys || Set(a.keys) == Set(b.keys) else { return false }
        return a.allSatisfy { id, one in
            guard let other = b[id], abs(one.left - other.left) < 0.0005 else { return false }
            // An untouched window has no fixed end: it moves along with now.
            if one.left > 0.9995 { return true }
            return abs((one.resets ?? 0) - (other.resets ?? 0)) < 120
        }
    }

    // MARK: Snapshot

    public static func snapshot(from saved: Saved) -> UsageSnapshot? {
        var families: [String: [(WindowKind, Bucket)]] = [:]
        for (id, bucket) in saved.buckets {
            guard let (family, kind) = split(id) else { continue }
            families[family, default: []].append((kind, bucket))
        }
        guard let main = families["gemini"] != nil ? "gemini" : families.keys.sorted().first else { return nil }
        func window(_ kind: WindowKind, _ bucket: Bucket, _ minutes: Int) -> UsageWindow {
            UsageWindow(kind: kind, usedPercent: (1 - bucket.left) * 100, resetsAt: bucket.resets.map(Date.init(timeIntervalSince1970:)), durationMinutes: minutes)
        }
        func minutes(_ kind: WindowKind) -> Int { kind == .session ? 300 : 10_080 }
        var windows = families[main, default: []].map { window($0.0, $0.1, minutes($0.0)) }
        // Claude and GPT have limits of their own. They take a line once used.
        for (family, list) in families.sorted(by: { $0.key < $1.key }) where family != main {
            let name = family == "3p" ? "Claude·GPT" : family.capitalized
            windows += list.filter { $0.1.left < 0.995 }.map { window(.weeklyModel($0.0 == .session ? name + " 5h" : name), $0.1, minutes($0.0)) }
        }
        func rank(_ window: UsageWindow) -> String { window.kind == .session ? "0" : window.kind == .weekly ? "1" : "2" + window.shortLabel }
        windows.sort { rank($0) < rank($1) }
        return UsageSnapshot(provider: .antigravity, windows: windows, planName: saved.plan, source: .antigravityStatusline,
                             observedAt: Date(timeIntervalSince1970: saved.observedAt))
    }

    private static func split(_ id: String) -> (family: String, kind: WindowKind)? {
        for (suffix, kind) in [("-five-hour", WindowKind.session), ("-5h", .session), ("-session", .session), ("-weekly", .weekly)] where id.hasSuffix(suffix) {
            let family = String(id.dropLast(suffix.count))
            return family.isEmpty ? nil : (family, kind)
        }
        return nil
    }
}
