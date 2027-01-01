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
        // Its CLI tells its state instead (see AntigravityBridge).
        case .antigravity: return 0
        }
    }

    /// Activity level 0...2 for the pals.
    public func level(_ provider: Provider, now: Date = Date()) -> Int {
        PalActivity.level(tokensPerMinute: outputTokens(provider, window: 60, now: now))
    }

    // MARK: Codex: the log keeps a running total per session; count its growth.

    func codexTokens(since start: Date, now: Date) -> Int {
        // Resuming a thread appends to the day it was created.
        var total = 0
        for file in recentFiles(in: codexRoot, since: start) {
            var previous: Int?
            for line in lines(of: file, containing: "\"token_count\"") {
                guard let entry = json(line),
                      let when = (entry["timestamp"] as? String).flatMap(ISO8601.parse),
                      let payload = entry["payload"] as? [String: Any],
                      payload["type"] as? String == "token_count",
                      let info = payload["info"] as? [String: Any],
                      let usage = info["total_token_usage"] as? [String: Any],
                      let output = JSONValue.double(usage["output_tokens"]) else { continue }
                guard when <= now, let count = Int(exactly: output), count >= 0 else { continue }
                defer { previous = count }
                guard when >= start else { continue }
                if let previous {
                    total += max(0, count - previous)
                } else if let turn = info["last_token_usage"] as? [String: Any],
                          let value = JSONValue.double(turn["output_tokens"]).flatMap(Int.init(exactly:)) {
                    total += min(count, max(0, value))
                }
            }
        }
        return total
    }

    // MARK: Claude Code: one count per response, sometimes logged more than once.

    func claudeTokens(since start: Date, now: Date) -> Int {
        var largest: [String: Int] = [:]
        for file in recentFiles(in: claudeRoot, since: start, claudeProjects: true) {
            for line in lines(of: file, containing: "\"output_tokens\"") {
                guard let entry = json(line),
                      let when = (entry["timestamp"] as? String).flatMap(ISO8601.parse),
                      when >= start, when <= now,
                      let message = entry["message"] as? [String: Any],
                      let usage = message["usage"] as? [String: Any] else { continue }
                func tokens(_ part: [String: Any]) -> Int {
                    max(0, JSONValue.double(part["output_tokens"]).flatMap(Int.init(exactly:)) ?? 0)
                }
                let iterations = usage["iterations"] as? [[String: Any]] ?? []
                let nested = iterations.map(tokens).reduce(0, +)
                let output = nested > 0 ? nested : tokens(usage)
                let key = (message["id"] as? String) ?? (entry["uuid"] as? String) ?? UUID().uuidString
                largest[key] = max(largest[key] ?? 0, output)
            }
        }
        return largest.values.reduce(0, +)
    }

    // MARK: Files

    private func recentFiles(in root: URL, since start: Date, claudeProjects: Bool = false) -> [URL] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var files: [URL] = []
        for case let url as URL in entries where url.pathExtension == "jsonl" {
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let modified = values.contentModificationDate, modified >= start else { continue }
            if claudeProjects && entries.level != 2 {
                let path = url.pathComponents.suffix(entries.level)
                guard path.dropFirst(2).dropLast().contains("subagents") else { continue }
            }
            files.append(url)
        }
        return files
    }

    /// Only the lines with `needle`. Searches the raw bytes: turning half a
    /// megabyte per session into text every few seconds cost more CPU than
    /// everything else the meter does.
    private func lines(of url: URL, containing needle: String) -> [Data] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return [] }
        let offset = size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0
        guard (try? handle.seek(toOffset: offset)) != nil,
              let data = try? handle.readToEnd() else { return [] }
        return Self.lines(in: data, containing: needle, startsMidLine: offset > 0)
    }

    static func lines(in data: Data, containing needle: String, startsMidLine: Bool) -> [Data] {
        let needle = Array(needle.utf8)
        let newline = UInt8(ascii: "\n")
        return data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> [Data] in
            guard let base = bytes.baseAddress else { return [] }
            var found: [Data] = []
            var position = 0
            while position < bytes.count,
                  let hit = memmem(base + position, bytes.count - position, needle, needle.count) {
                let match = base.distance(to: UnsafeRawPointer(hit))
                var start = match
                while start > 0, bytes[start - 1] != newline { start -= 1 }
                let end = memchr(base + match, Int32(newline), bytes.count - match)
                    .map { base.distance(to: UnsafeRawPointer($0)) } ?? bytes.count
                // The tail may begin inside a line; that one is incomplete.
                if start > 0 || !startsMidLine {
                    found.append(Data(bytes[start..<end]))
                }
                position = end + 1
            }
            return found
        }
    }

    private func json(_ line: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: line) as? [String: Any]
    }
}
