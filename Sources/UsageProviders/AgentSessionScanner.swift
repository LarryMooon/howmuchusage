import Foundation
import UsageCore

/// Finds the Claude Code and Codex sessions of this Mac and the subagents
/// they are running. Reads names, folders and states only, never what was
/// said. Sessions on other devices or in the cloud do not show here.
///
/// Neither format is documented, so everything is optional: what cannot be
/// read is left out, and the house simply has fewer cats.
public final class AgentSessionScanner: @unchecked Sendable {
    public let claudeHome: URL
    public let codexSessions: URL
    /// Nothing written for this long: it is not running any more, whatever
    /// its last word was.
    static let quiet: TimeInterval = 900
    /// A finished Codex session naps in the house this long.
    static let lingering: TimeInterval = 3_600

    private let antigravity: AntigravityBridge?
    private let isAlive: (Int32) -> Bool
    private let lock = NSLock()
    private var codexHeads: [String: CodexHead] = [:]

    public convenience init() {
        self.init(claudeHome: BinaryLocator.home.appendingPathComponent(".claude", isDirectory: true), codexSessions: AppPaths.codexSessionsDirectory, antigravity: AntigravityBridge())
    }

    init(claudeHome: URL, codexSessions: URL, antigravity: AntigravityBridge? = nil, isAlive: @escaping (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM }) {
        self.claudeHome = claudeHome; self.codexSessions = codexSessions; self.antigravity = antigravity; self.isAlive = isAlive
    }

    public func scan(now: Date = Date()) -> [AgentSession] {
        lock.lock(); defer { lock.unlock() }
        return claude(now: now) + codex(now: now) + (antigravity?.sessions(now: now) ?? [])
    }

    // MARK: Claude Code: one status file per running process

    private struct ClaudeStatus: Decodable {
        var pid: Int32
        var sessionId: String
        var cwd: String?
        var name: String?
        var status: String?
        var waitingFor: String?
        var startedAt: Double?
    }

    private func claude(now: Date) -> [AgentSession] {
        let folder = claudeHome.appendingPathComponent("sessions", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var seen = Set<String>()
        // The files beside them hold keys; only the .json ones are opened.
        return files.filter { $0.pathExtension == "json" }.compactMap { file -> AgentSession? in
            guard let data = try? Data(contentsOf: file), let status = try? JSONDecoder().decode(ClaudeStatus.self, from: data),
                  isAlive(status.pid), seen.insert(status.sessionId).inserted else { return nil }
            let project = Self.folderName(status.cwd)
            let children = subagents(of: status, now: now)
            let state: AgentSession.State = status.waitingFor != nil || status.status == "waiting" ? .waiting
                : status.status == "idle" && children.isEmpty ? .resting : status.status == nil ? .resting : .working
            return AgentSession(id: status.sessionId, provider: .claude, name: Self.firstFilled(status.name, project, "Claude"), project: project, state: state, children: children)
        }
    }

    private struct ClaudeAgent: Decodable {
        var description: String?
        var agentType: String?
        var finished: Bool?
    }

    private func subagents(of status: ClaudeStatus, now: Date) -> [AgentSession.Child] {
        let projects = claudeHome.appendingPathComponent("projects", isDirectory: true)
        // Claude Code names the folder after the path, other characters as "-".
        let slug = String((status.cwd ?? "").map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        var root = projects.appendingPathComponent(slug).appendingPathComponent(status.sessionId).appendingPathComponent("subagents", isDirectory: true)
        if !FileManager.default.fileExists(atPath: root.path) {
            // The session may have started in another folder.
            let all = (try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
            guard let other = all.map({ $0.appendingPathComponent(status.sessionId).appendingPathComponent("subagents", isDirectory: true) })
                .first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { return [] }
            root = other
        }
        let started = Date(timeIntervalSince1970: (status.startedAt ?? 0) / 1000), oldest = max(started, now.addingTimeInterval(-Self.quiet))
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: .skipsHiddenFiles) else { return [] }
        var found: [(Date, AgentSession.Child)] = []
        for case let log as URL in files where log.pathExtension == "jsonl" {
            // Left-over logs of interrupted agents never say "finished", but
            // they are older than this process or long quiet.
            guard let written = try? log.resourceValues(forKeys: Set(keys)).contentModificationDate, written >= oldest else { continue }
            let id = log.deletingPathExtension().lastPathComponent, about = log.deletingLastPathComponent().appendingPathComponent(id + ".meta.json")
            guard let data = try? Data(contentsOf: about), let agent = try? JSONDecoder().decode(ClaudeAgent.self, from: data), agent.finished != true else { continue }
            let created = (try? about.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? written
            found.append((created, .init(id: id, title: Self.firstFilled(agent.description, agent.agentType, "Subagent"))))
        }
        return found.sorted { ($0.0, $0.1.id) < ($1.0, $1.1.id) }.map(\.1)
    }

    // MARK: Codex: a session log that says when a turn starts and ends

    private struct CodexHead {
        var id: String
        var folder: String
        var parent: String?
        var nickname: String?
    }

    private func codex(now: Date) -> [AgentSession] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        guard let files = FileManager.default.enumerator(at: codexSessions, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) else { return [] }
        var sessions: [AgentSession] = [], children: [String: [AgentSession.Child]] = [:]
        for case let file as URL in files where file.pathExtension == "jsonl" {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true, let written = values.contentModificationDate,
                  written >= now.addingTimeInterval(-Self.lingering), let head = head(of: file) else { continue }
            let running = written >= now.addingTimeInterval(-Self.quiet) && isRunning(file)
            if let parent = head.parent {
                if running { children[parent, default: []].append(.init(id: head.id, title: head.nickname ?? "Subagent")) }
                continue
            }
            // Scratch folders have no name worth showing.
            let scratch = head.folder.hasPrefix("/private/var/") || head.folder.hasPrefix("/var/") || head.folder.hasPrefix("/tmp") || head.folder.hasPrefix("/private/tmp")
            let project = scratch ? "" : Self.folderName(head.folder)
            sessions.append(AgentSession(id: head.id, provider: .codex, name: Self.firstFilled(project, "Codex"), project: project, state: running ? .working : .resting))
        }
        for i in sessions.indices {
            guard let own = children[sessions[i].id] else { continue }
            sessions[i].children = own.sorted { $0.id < $1.id }; sessions[i].state = .working
        }
        return sessions
    }

    private func head(of file: URL) -> CodexHead? {
        if let kept = codexHeads[file.path] { return kept }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var line = Data()
        while line.count < 2_000_000, let part = try? handle.read(upToCount: 65_536), !part.isEmpty {
            if let end = part.firstIndex(of: UInt8(ascii: "\n")) { line.append(part[..<end]); break }
            line.append(part)
        }
        guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let payload = entry["payload"] as? [String: Any],
              let id = payload["id"] as? String else { return nil }
        let spawn = ((payload["source"] as? [String: Any])?["subagent"] as? [String: Any])?["thread_spawn"] as? [String: Any]
        let head = CodexHead(id: id, folder: payload["cwd"] as? String ?? "", parent: spawn?["parent_thread_id"] as? String,
                             nickname: (payload["agent_nickname"] ?? spawn?["agent_nickname"]) as? String)
        codexHeads[file.path] = head
        return head
    }

    private func isRunning(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file), let size = try? handle.seekToEnd() else { return false }
        defer { try? handle.close() }
        // The last start or end of a turn decides. Look at the tail first;
        // a long turn may have started far back.
        for reach in [UInt64(262_144), 8_388_608] {
            guard (try? handle.seek(toOffset: size > reach ? size - reach : 0)) != nil, let data = try? handle.readToEnd() else { return false }
            func last(_ marker: String) -> Int { data.range(of: Data("\"type\":\"\(marker)\"".utf8), options: .backwards)?.lowerBound ?? -1 }
            let start = last("task_started"), end = max(last("task_complete"), last("turn_aborted"))
            if start >= 0 || end >= 0 { return start > end }
            if size <= reach { return false }
        }
        return true
    }

    // MARK: Names

    private static func folderName(_ path: String?) -> String {
        guard let path, !path.isEmpty, path != "/", path != NSHomeDirectory() else { return "" }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    private static func firstFilled(_ names: String?...) -> String {
        names.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
    }
}
