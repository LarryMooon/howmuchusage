import Foundation
import UsageCore

/// How hard Codex and Claude Code are working on this Mac right now, from
/// the output-token counts their session logs record. Only counts and
/// timestamps are read; prompts and responses never leave the log lines.
/// Usage on other devices is not visible here (it still shows in the
/// remaining quota).
public struct LocalActivityMeter: Sendable {
    public let codexRoot: URL
    public let claudeRoot: URL
    public let tailBytes: Int

    public init(
        codexRoot: URL = AppPaths.codexSessionsDirectory,
        claudeRoot: URL = BinaryLocator.home.appendingPathComponent(".claude/projects", isDirectory: true),
        tailBytes: Int = 512_000
    ) {
        self.codexRoot = codexRoot
        self.claudeRoot = claudeRoot
        self.tailBytes = tailBytes
    }

    /// Output tokens written in the last `window` seconds.
    public func outputTokens(_ provider: Provider, window: TimeInterval = 120, now: Date = Date()) -> Int {
        let start = now.addingTimeInterval(-window)
        switch provider {
        case .codex: return codexTokens(since: start, now: now)
        case .claude: return claudeTokens(since: start, now: now)
        }
    }

    /// Activity level 0...2 for the pals.
    public func level(_ provider: Provider, now: Date = Date()) -> Int {
        PalActivity.level(tokensPerMinute: outputTokens(provider, window: 120, now: now) / 2)
    }

    // MARK: Codex: the log keeps a running total per session; count its growth.

    func codexTokens(since start: Date, now: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        var directories: [URL] = []
        for offset in 0...1 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            guard let year = parts.year, let month = parts.month, let dayOfMonth = parts.day else { continue }
            directories.append(codexRoot
                .appendingPathComponent(String(format: "%04d", year))
                .appendingPathComponent(String(format: "%02d", month))
                .appendingPathComponent(String(format: "%02d", dayOfMonth)))
        }
        var total = 0
        for file in recentFiles(in: directories, since: start) {
            var before: Int?
            var first: Int?
            var last: Int?
            for line in lines(of: file) where line.contains("\"token_count\"") {
                guard let entry = json(line),
                      let when = (entry["timestamp"] as? String).flatMap(ISO8601.parse),
                      let payload = entry["payload"] as? [String: Any],
                      let info = payload["info"] as? [String: Any],
                      let usage = info["total_token_usage"] as? [String: Any],
                      let output = JSONValue.double(usage["output_tokens"]) else { continue }
                if when < start {
                    before = Int(output)
                } else if when <= now {
                    if first == nil { first = Int(output) }
                    last = Int(output)
                }
            }
            if let last, let baseline = before ?? first, last > baseline {
                total += last - baseline
            }
        }
        return total
    }

    // MARK: Claude Code: one count per response, sometimes logged more than once.

    func claudeTokens(since start: Date, now: Date) -> Int {
        let projects = (try? FileManager.default.contentsOfDirectory(
            at: claudeRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var largest: [String: Int] = [:]
        for file in recentFiles(in: projects, since: start) {
            for line in lines(of: file) where line.contains("\"output_tokens\"") {
                guard let entry = json(line),
                      let when = (entry["timestamp"] as? String).flatMap(ISO8601.parse),
                      when >= start, when <= now,
                      let message = entry["message"] as? [String: Any],
                      let usage = message["usage"] as? [String: Any],
                      let output = JSONValue.double(usage["output_tokens"]) else { continue }
                let key = (message["id"] as? String) ?? (entry["uuid"] as? String) ?? UUID().uuidString
                largest[key] = max(largest[key] ?? 0, Int(output))
            }
        }
        return largest.values.reduce(0, +)
    }

    // MARK: Files

    private func recentFiles(in directories: [URL], since start: Date) -> [URL] {
        let fileManager = FileManager.default
        var files: [URL] = []
        for directory in directories {
            guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else { continue }
            for name in names where name.hasSuffix(".jsonl") {
                let url = directory.appendingPathComponent(name)
                let modified = (try? fileManager.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
                if modified >= start { files.append(url) }
            }
        }
        return files
    }

    private func lines(of url: URL) -> [Substring] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return [] }
        let offset = size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0
        guard (try? handle.seek(toOffset: offset)) != nil,
              let data = try? handle.readToEnd() else { return [] }
        var text = Substring(String(decoding: data, as: UTF8.self))
        if offset > 0, let newline = text.firstIndex(of: "\n") {
            text = text[text.index(after: newline)...] // drop the partial first line
        }
        return text.split(separator: "\n", omittingEmptySubsequences: true)
    }

    private func json(_ line: Substring) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    }
}
