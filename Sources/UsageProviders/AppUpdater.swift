import CryptoKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// `Downloads/latest.json`, written by the publish workflow next to the zip
/// that `Scripts/install.sh` installs, so the app and the installer always
/// agree on what "latest" is.
public struct UpdateManifest: Codable, Equatable, Sendable {
    public let version: String
    public let build: Int?
    public let zip: String
    public let sha256: String

    public init(version: String, build: Int?, zip: String, sha256: String) {
        self.version = version
        self.build = build
        self.zip = zip
        self.sha256 = sha256
    }

    /// Only a plain release zip name and a real SHA-256 are accepted, so a
    /// manifest can never point outside `Downloads/` or skip the checksum.
    public var isWellFormed: Bool {
        let digits = CharacterSet(charactersIn: "0123456789.")
        return !version.isEmpty
            && version.unicodeScalars.allSatisfy(digits.contains)
            && zip == "Howmuchusage-\(version)-universal-macos.zip"
            && sha256.count == 64
            && sha256.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "0123456789abcdef").contains($0) }
    }
}

public enum AppVersion {
    /// "2.10.0" is newer than "2.9.1"; the same version with a higher build is newer too.
    public static func isNewer(_ version: String, build: Int?, than current: String, currentBuild: Int?) -> Bool {
        let a = parts(version), b = parts(current)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        if let build, let currentBuild { return build > currentBuild }
        return false
    }

    static func parts(_ version: String) -> [Int] {
        version.split(separator: "-").first.map { $0.split(separator: ".").map { Int($0) ?? 0 } } ?? []
    }
}

public enum UpdateError: Error, LocalizedError, Equatable {
    case http(Int)
    case badManifest
    case checksumMismatch
    case unzipFailed(String)
    case notTheApp
    case wrongVersion(String)

    public var errorDescription: String? {
        switch self {
        case .http(let status): return "Update check failed (HTTP \(status))."
        case .badManifest: return "The update information was not understood."
        case .checksumMismatch: return "The downloaded update did not match its checksum; nothing was installed."
        case .unzipFailed(let detail): return "The update could not be unpacked (\(detail))."
        case .notTheApp: return "The download was not Howmuchusage; nothing was installed."
        case .wrongVersion(let version): return "The download was version \(version), not the announced one; nothing was installed."
        }
    }
}

/// Finds, downloads and verifies a newer build. Replacing the running app
/// is done by `installScript` after the app quits.
public struct AppUpdater: Sendable {
    public static let defaultManifestURL = URL(string: "https://raw.githubusercontent.com/LarryMooon/howmuchusage/main/Downloads/latest.json")!
    public static let bundleIdentifier = "com.larrymoon.howmuchusage"

    public let manifestURL: URL
    private let session: URLSession

    public init(manifestURL: URL = AppUpdater.defaultManifestURL, session: URLSession? = nil) {
        self.manifestURL = manifestURL
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForResource = 300
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: configuration)
        }
    }

    public func fetchManifest() async throws -> UpdateManifest {
        let data = try await get(manifestURL)
        guard let manifest = try? JSONDecoder().decode(UpdateManifest.self, from: data), manifest.isWellFormed else {
            throw UpdateError.badManifest
        }
        return manifest
    }

    /// The zip sits next to the manifest.
    public func zipURL(for manifest: UpdateManifest) -> URL {
        manifestURL.deletingLastPathComponent().appendingPathComponent(manifest.zip)
    }

    /// Downloads the zip, checks its SHA-256, unpacks it into `directory` and
    /// checks it is Howmuchusage at the announced version. Returns the app.
    public func download(_ manifest: UpdateManifest, into directory: URL) async throws -> URL {
        let data = try await get(zipURL(for: manifest))
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == manifest.sha256 else { throw UpdateError.checksumMismatch }

        let fileManager = FileManager.default
        try? fileManager.removeItem(at: directory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let zip = directory.appendingPathComponent(manifest.zip)
        try data.write(to: zip)
        let unpacked = directory.appendingPathComponent("unpacked", isDirectory: true)
        let result = try await ProcessRunner.run(
            URL(fileURLWithPath: "/usr/bin/ditto"),
            arguments: ["-x", "-k", zip.path, unpacked.path],
            timeout: 120
        )
        guard result.status == 0 else {
            throw UpdateError.unzipFailed(result.stderrText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let app = unpacked.appendingPathComponent("Howmuchusage.app", isDirectory: true)
        try Self.verify(app: app, version: manifest.version)
        return app
    }

    static func verify(app: URL, version: String) throws {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
              info["CFBundleIdentifier"] as? String == bundleIdentifier,
              FileManager.default.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/Howmuchusage").path) else {
            throw UpdateError.notTheApp
        }
        let found = info["CFBundleShortVersionString"] as? String ?? "?"
        guard found == version else { throw UpdateError.wrongVersion(found) }
    }

    private func get(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw UpdateError.http(http.statusCode)
        }
        return data
    }

    /// Run as `zsh script <pid> <new app> <installed app> <relaunch 1|0>`.
    /// Waits for the app to quit, swaps the bundle (putting the old one back
    /// if anything fails), clears the download flag and reopens the app.
    public static let installScript = #"""
    #!/bin/zsh
    pid="$1"; new="$2"; target="$3"; relaunch="$4"
    for i in {1..150}; do kill -0 "$pid" 2>/dev/null || break; sleep 0.2; done
    if kill -0 "$pid" 2>/dev/null; then exit 3; fi
    backup="${target}.update-backup"
    rm -rf "$backup"
    mv "$target" "$backup" || exit 4
    if ! mv "$new" "$target"; then
      mv "$backup" "$target"
      [ "$relaunch" = 1 ] && open "$target"
      exit 5
    fi
    xattr -dr com.apple.quarantine "$target" 2>/dev/null
    rm -rf "$backup"
    [ "$relaunch" = 1 ] && open "$target"
    exit 0
    """#
}
