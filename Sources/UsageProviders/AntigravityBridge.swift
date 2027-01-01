import CryptoKit
import Foundation
import UsageCore

/// Antigravity's usage comes only from its CLI: `agy` runs the statusline
/// command whenever its state changes and hands over the limits it knows. The
/// app never starts `agy` and never talks to Google's servers.
public struct AntigravityBridge: Sendable {
    public static let launchArgument = "--antigravity-statusline"

    public let folder: URL
    public let hook: StatuslineBridge

    public init(
        folder: URL = AppPaths.supportDirectory.appendingPathComponent("antigravity", isDirectory: true),
        settingsFile: URL = BinaryLocator.home.appendingPathComponent(".gemini/antigravity-cli/settings.json")
    ) {
        self.folder = folder
        hook = StatuslineBridge(supportDirectory: folder, claudeSettingsFile: settingsFile, argument: Self.launchArgument, caller: "Antigravity CLI limits",
                                // Without a script of the user's own, the built-in line stays.
                                alone: ["stack_with_default": true], kept: ["stack_with_default"])
    }

    var quotaFile: URL { folder.appendingPathComponent("quota.json") }
    var sessionsFolder: URL { folder.appendingPathComponent("sessions", isDirectory: true) }

    /// The CLI has run on this Mac.
    public var isCLIPresent: Bool { FileManager.default.fileExists(atPath: hook.claudeSettingsFile.deletingLastPathComponent().path) }
    public var isInstalled: Bool { hook.isInstalled }

    public func latestSnapshot() -> UsageSnapshot? { saved().flatMap(AntigravityStatusline.snapshot) }

    public func modificationDate() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: quotaFile.path))?[.modificationDate] as? Date
    }

    public func forget() { try? FileManager.default.removeItem(at: folder) }

    private func saved() -> AntigravityStatusline.Saved? { read(quotaFile) }
    private func read<T: Decodable>(_ file: URL) -> T? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }

    // MARK: Inside agy's statusline call

    /// A session's file is rewritten for news, and now and then as a sign of life.
    static let signOfLife: TimeInterval = 20

    public func runBridge(input: Data, now: Date = Date()) -> Data {
        if let report = AntigravityStatusline.report(from: input, now: now) { save(report, now: now) }
        return hook.runPrevious(input: input) ?? Data()
    }

    private func save(_ report: AntigravityStatusline.Report, now: Date) {
        try? FileManager.default.createDirectory(at: sessionsFolder, withIntermediateDirectories: true)
        var session = report.session
        // Before the first message a conversation has no id yet.
        let name = session.id.isEmpty ? "new " + session.project : session.id
        let file = sessionsFolder.appendingPathComponent(SHA256.hash(data: Data(name.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".json")
        let before: AntigravityStatusline.Session? = read(file)
        session.seen = report.buckets ?? before?.seen
        if let buckets = report.buckets, AntigravityStatusline.isNews(buckets, seen: before?.seen, saved: saved(), now: now) {
            write(AntigravityStatusline.Saved(observedAt: now.timeIntervalSince1970, plan: report.plan, buckets: buckets), to: quotaFile)
        }
        if var old = before {
            let age = session.updatedAt - old.updatedAt
            old.updatedAt = session.updatedAt
            if old == session, age >= 0, age < Self.signOfLife { return }
        }
        write(session, to: file)
        if before == nil { sweep(now: now) }
    }

    private func write<T: Encodable>(_ value: T, to file: URL) { try? JSONEncoder().encode(value).write(to: file, options: .atomic) }

    private func sweep(now: Date) {
        for file in files() where now.timeIntervalSince(modified(file)) > 86_400 { try? FileManager.default.removeItem(at: file) }
    }

    private func files() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: sessionsFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).filter { $0.pathExtension == "json" }
    }

    private func modified(_ file: URL) -> Date { (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }

    // MARK: Sessions for the cat house

    /// agy does not say when it quits, so a session fades out by its silence.
    public func sessions(now: Date = Date()) -> [AgentSession] {
        files().compactMap { file -> AgentSession? in
            guard now.timeIntervalSince(modified(file)) < AgentSessionScanner.lingering,
                  let one: AntigravityStatusline.Session = read(file), !one.id.isEmpty else { return nil }
            let quiet = now.timeIntervalSince1970 - one.updatedAt > AgentSessionScanner.quiet
            let state = quiet ? .resting : AgentSession.State(rawValue: one.state) ?? .resting
            return AgentSession(id: "agy-" + one.id, provider: .antigravity, name: one.project.isEmpty ? "Antigravity" : one.project, project: one.project, state: state,
                                children: quiet ? [] : one.children.map { .init(id: $0.id, title: $0.title) })
        }.sorted { $0.id < $1.id }
    }
}
