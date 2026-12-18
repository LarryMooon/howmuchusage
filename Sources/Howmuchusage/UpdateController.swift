import AppKit
import os
import UsageProviders

/// Keeps the installed app current: checks `Downloads/latest.json` shortly
/// after launch and every six hours, and with automatic updates on, downloads,
/// verifies and installs a newer build, then relaunches. It never replaces the
/// app while the popover is open.
@MainActor
final class UpdateController: ObservableObject {
    enum Status: Equatable {
        case idle
        case checking
        case upToDate(Date)
        case available(UpdateManifest)
        case downloading(String)
        case installing(String)
        case failed(String)
    }

    @Published private(set) var status: Status = .idle

    private let settings: AppSettings
    /// False while the user is looking at the popover.
    var canInstallNow: () -> Bool = { true }
    private var timer: Timer?
    private var pending: (manifest: UpdateManifest, app: URL)?
    private let log = Logger(subsystem: "com.larrymoon.howmuchusage", category: "update")

    init(settings: AppSettings) {
        self.settings = settings
    }

    /// Hidden override for testing an update end to end, e.g.
    /// `defaults write com.larrymoon.howmuchusage updateManifestURL file:///…/latest.json`.
    private var updater: AppUpdater {
        if let override = UserDefaults.standard.string(forKey: "updateManifestURL"), let url = URL(string: override) {
            return AppUpdater(manifestURL: url)
        }
        return AppUpdater()
    }

    static var currentBuild: Int? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init)
    }

    func start() {
        // Leftovers of the download that this launch was installed from.
        try? FileManager.default.removeItem(at: AppPaths.supportDirectory.appendingPathComponent("Update", isDirectory: true))
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.check() }
        let timer = Timer(timeInterval: 6 * 3_600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        timer.tolerance = 600
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func check(manual: Bool = false) {
        switch status {
        case .checking, .downloading, .installing: return
        default: break
        }
        status = .checking
        let updater = self.updater
        Task {
            do {
                let manifest = try await updater.fetchManifest()
                guard AppVersion.isNewer(manifest.version, build: manifest.build,
                                         than: AppInfo.version, currentBuild: Self.currentBuild) else {
                    status = .upToDate(Date())
                    log.notice("up to date: \(AppInfo.version, privacy: .public), latest \(manifest.version, privacy: .public)")
                    return
                }
                log.notice("update available: \(manifest.version, privacy: .public)")
                if settings.autoUpdate {
                    await download(manifest, with: updater)
                } else {
                    status = .available(manifest)
                }
            } catch {
                status = manual ? .failed(error.localizedDescription) : .idle
                log.error("update check failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// The "Update to …" button when automatic updates are off.
    func installAvailable() {
        guard case .available(let manifest) = status else { return }
        let updater = self.updater
        Task { await download(manifest, with: updater) }
    }

    private func download(_ manifest: UpdateManifest, with updater: AppUpdater) async {
        status = .downloading(manifest.version)
        let directory = AppPaths.supportDirectory.appendingPathComponent("Update", isDirectory: true)
        do {
            let app = try await updater.download(manifest, into: directory)
            pending = (manifest, app)
            status = .installing(manifest.version)
            installWhenIdle()
        } catch {
            status = .failed(error.localizedDescription)
            log.error("update download failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func installWhenIdle() {
        guard let pending else { return }
        guard canInstallNow() else {
            // Wait for the popover to close.
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.installWhenIdle() }
            return
        }
        let target = Bundle.main.bundleURL
        guard target.pathExtension == "app",
              FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            status = .failed("Can't replace the app at \(target.path). Run the install command instead.")
            return
        }
        do {
            guard let build = pending.manifest.build else { throw UpdateError.badManifest }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-f", "-c", AppUpdater.installScript, "install-update",
                                 String(ProcessInfo.processInfo.processIdentifier), pending.app.path,
                                 target.path, "1", pending.manifest.version, String(build)]
            try process.run()
            log.notice("installing \(pending.manifest.version, privacy: .public) and relaunching")
            NSApp.terminate(nil)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }
}
