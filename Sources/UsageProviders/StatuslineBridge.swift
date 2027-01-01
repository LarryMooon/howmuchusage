import Foundation
import os
import UsageCore

/// Optional Claude Code statusline integration (officially documented input).
///
/// Installing points Claude Code's `statusLine.command` at a tiny script that
/// runs this app's binary in `--statusline-bridge` mode. The bridge saves only
/// `rate_limits` to a file the menu bar app watches, then runs the user's
/// previous statusline command so their terminal looks exactly the same.
public struct StatuslineBridge: Sendable {
    public enum BridgeError: Error, LocalizedError, Equatable {
        case unreadableSettings(String = "~/.claude/settings.json")
        case notInstalled

        public var errorDescription: String? {
            switch self {
            case .unreadableSettings(let file):
                return "\(file) is not valid JSON; left untouched."
            case .notInstalled:
                return "The statusline bridge is not installed."
            }
        }
    }

    public static let launchArgument = "--statusline-bridge"

    public let supportDirectory: URL
    public let claudeSettingsFile: URL
    private let argument: String
    private let caller: String
    /// Options of the `statusLine` object: set when the user had no script,
    /// and carried over from the script the user had.
    private let alone: [String: Bool]
    private let kept: [String]

    public init(supportDirectory: URL = AppPaths.supportDirectory, claudeSettingsFile: URL = AppPaths.claudeSettingsFile) {
        self.init(supportDirectory: supportDirectory, claudeSettingsFile: claudeSettingsFile, argument: Self.launchArgument,
                  caller: "Claude Code rate_limits", alone: [:], kept: ["refreshInterval"])
    }

    /// The same hook for another CLI with Claude Code's statusline format.
    init(supportDirectory: URL, claudeSettingsFile: URL, argument: String, caller: String, alone: [String: Bool], kept: [String]) {
        self.supportDirectory = supportDirectory
        self.claudeSettingsFile = claudeSettingsFile
        self.argument = argument; self.caller = caller; self.alone = alone; self.kept = kept
    }

    public var bridgeFile: URL { supportDirectory.appendingPathComponent("claude-statusline.json") }
    public var scriptFile: URL { supportDirectory.appendingPathComponent("claude-statusline-bridge.sh") }
    /// Previous `statusLine` object, restored on uninstall.
    public var previousSettingFile: URL { supportDirectory.appendingPathComponent("statusline-previous.json") }
    /// Previous command as plain text, chained by the bridge.
    public var previousCommandFile: URL { supportDirectory.appendingPathComponent("statusline-previous-command.txt") }

    var bridgeCommand: String { "\"\(scriptFile.path)\"" }

    // MARK: - Install state

    public var isInstalled: Bool {
        guard let settings = try? readSettings(),
              let statusLine = settings["statusLine"] as? [String: Any],
              let command = statusLine["command"] as? String else {
            return false
        }
        return command == bridgeCommand
    }

    public func install(appExecutable: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: supportDirectory, withIntermediateDirectories: true)

        var settings = try readSettings() ?? [:]
        if fileManager.fileExists(atPath: claudeSettingsFile.path) {
            let backup = claudeSettingsFile.appendingPathExtension("howmuchusage-backup")
            try? fileManager.removeItem(at: backup)
            try fileManager.copyItem(at: claudeSettingsFile, to: backup)
        } else {
            try fileManager.createDirectory(at: claudeSettingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        }

        let previous = settings["statusLine"] as? [String: Any]
        // A script that was switched off stays off.
        let previousCommand = previous?["enabled"] as? Bool == false ? nil : previous?["command"] as? String
        if previousCommand != bridgeCommand {
            // Remember what the user had so it keeps rendering and can be restored.
            let record: [String: Any] = previous.map { ["statusLine": $0] } ?? [:]
            try JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys])
                .write(to: previousSettingFile, options: .atomic)
            try Data((previousCommand ?? "").utf8).write(to: previousCommandFile, options: .atomic)
        }

        try Data(Self.script(appExecutable: appExecutable, previousCommandFile: previousCommandFile, argument: argument, caller: caller).utf8)
            .write(to: scriptFile, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptFile.path)

        var statusLine: [String: Any] = ["type": "command", "command": bridgeCommand]
        statusLine["padding"] = previous?["padding"] ?? 0
        if (previousCommand ?? "").isEmpty { for (key, value) in alone { statusLine[key] = value } }
        for key in kept { if let value = previous?[key], previousCommand != nil { statusLine[key] = value } }
        settings["statusLine"] = statusLine
        try writeSettings(settings)
    }

    public func uninstall() throws {
        guard var settings = try readSettings(), isInstalled else { throw BridgeError.notInstalled }
        if let data = try? Data(contentsOf: previousSettingFile),
           let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let previous = record["statusLine"] {
            settings["statusLine"] = previous
        } else {
            settings.removeValue(forKey: "statusLine")
        }
        try writeSettings(settings)
        try? FileManager.default.removeItem(at: previousSettingFile)
        try? FileManager.default.removeItem(at: previousCommandFile)
    }

    // MARK: - Reading captured values

    public func latestSnapshot() -> UsageSnapshot? {
        guard let data = try? Data(contentsOf: bridgeFile) else { return nil }
        return ClaudeStatuslineParser.snapshot(fromBridgeFile: data)
    }

    /// Drops the saved value when a newer account query shows less usage in
    /// the same window (an early reset). `runBridge` refuses values below the
    /// saved one, so it would otherwise refuse every live value until the
    /// window's regular reset.
    public func discardIfContradicted(by account: UsageSnapshot) {
        guard account.source.isActiveAccountQuery, let saved = latestSnapshot(),
              saved.observedAt < account.observedAt,
              saved.windows.contains(where: { old in
                  account.windows.contains { $0.isSameWindow(as: old) && $0.usedPercent < old.usedPercent - 0.5 }
              }) else { return }
        try? FileManager.default.removeItem(at: bridgeFile)
    }

    public func bridgeFileModificationDate() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: bridgeFile.path))?[.modificationDate] as? Date
    }

    // MARK: - Bridge mode (runs inside Claude Code's statusline call)

    /// Captures `rate_limits`, then returns what the statusline should print.
    public func runBridge(input: Data, now: Date = Date()) -> Data {
        let limits = ClaudeStatuslineParser.rateLimits(fromStatuslineInput: input)
        if let limits {
            let existing = try? Data(contentsOf: bridgeFile)
            // Unchanged values keep their older timestamp: never overclaim
            // freshness. With several Claude Code sessions open, an idle one
            // redraws with its old values; those must not replace newer ones.
            let stale = ClaudeStatuslineParser.isStale(limits, comparedToBridgeFile: existing, now: now)
            if stale {
                Logger(subsystem: "com.larrymoon.howmuchusage", category: "statusline")
                    .notice("ignored an older value from an idle Claude Code session")
            }
            if !stale,
               !ClaudeStatuslineParser.bridgeFile(existing, hasSameRateLimitsAs: limits),
               let data = try? ClaudeStatuslineParser.bridgeFileData(rateLimits: limits, observedAt: now) {
                try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
                try? data.write(to: bridgeFile, options: .atomic)
            }
        }

        return runPrevious(input: input) ?? Data((ClaudeStatuslineParser.defaultStatusText(rateLimits: limits) + "\n").utf8)
    }

    /// What the user's own statusline prints, if there is one.
    func runPrevious(input: Data) -> Data? {
        let previousCommand = (try? String(contentsOf: previousCommandFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !previousCommand.isEmpty else { return nil }
        return (try? ProcessRunner.runBlocking(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", previousCommand],
            stdin: input,
            timeout: 10
        ))?.stdout
    }

    // MARK: - Helpers

    static func script(appExecutable: URL, previousCommandFile: URL, argument: String = launchArgument, caller: String = "Claude Code rate_limits") -> String {
        """
        #!/bin/sh
        # Installed by Howmuchusage. Saves \(caller) for the menu bar
        # app, then runs your previous statusline command. Remove it from the app.
        APP=\(shellQuote(appExecutable.path))
        if [ -x "$APP" ]; then
          exec "$APP" \(argument)
        fi
        PREVIOUS=\(shellQuote(previousCommandFile.path))
        if [ -s "$PREVIOUS" ]; then
          exec /bin/sh -c "$(cat "$PREVIOUS")"
        fi
        cat >/dev/null

        """
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func readSettings() throws -> [String: Any]? {
        guard let data = try? Data(contentsOf: claudeSettingsFile) else { return nil }
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BridgeError.unreadableSettings((claudeSettingsFile.path as NSString).abbreviatingWithTildeInPath)
        }
        return object
    }

    private func writeSettings(_ settings: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        try data.write(to: claudeSettingsFile, options: .atomic)
    }
}
