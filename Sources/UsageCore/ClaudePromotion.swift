import Foundation

/// Claude's Holiday 2026 offer: what an eligible plan uses counts half toward
/// its five-hour and weekly limits.
/// Rules: https://support.claude.com/en/articles/19096155-holiday-2026-usage-promotion
///
/// The usage response already includes the effect but does not say that the
/// offer applies, so that is worked out from the account's own profile.
public enum ClaudePromotion {
    /// 21 December 2026, 11:00 PT.
    static let start = Date(timeIntervalSince1970: 1_797_879_600)
    /// 3 January 2027, 16:00 PT.
    static let end = Date(timeIntervalSince1970: 1_799_020_800)
    /// Accounts and organizations must be older than 21 December, 10:00 PT.
    static let createdBefore = Date(timeIntervalSince1970: 1_797_876_000)

    public static func isRunning(at now: Date) -> Bool {
        start <= now && now < end
    }

    /// When double usage ends for the account in `profile` (the response of
    /// `GET /api/oauth/profile`), or nil when it does not apply or that cannot
    /// be told.
    public static func doubleUsageEnd(profile: Data, now: Date) -> Date? {
        guard isRunning(at: now),
              let root = (try? JSONSerialization.jsonObject(with: profile)) as? [String: Any],
              let organization = root["organization"] as? [String: Any] else { return nil }

        if let status = organization["subscription_status"] as? String,
           !["active", "trialing"].contains(status) { return nil }

        let created: Date?
        switch organization["organization_type"] as? String {
        case "claude_pro"?, "claude_max"?, "claude_ultra"?:
            created = JSONValue.date((root["account"] as? [String: Any])?["created_at"])
        case "claude_team"?:
            // The organization's own age is not given. A subscription this old
            // proves it; a newer one leaves it open.
            created = JSONValue.date(organization["subscription_created_at"])
        default:
            // Free is not included. Only some Enterprise plans are, and the
            // profile does not say which.
            return nil
        }
        guard let created, created < createdBefore else { return nil }
        return end
    }
}
