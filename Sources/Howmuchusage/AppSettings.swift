import Foundation
import UsageCore

enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.8.6-dev"
    }
}

enum DisplayMode: String, CaseIterable, Identifiable {
    case both
    case claude
    case codex

    var id: String { rawValue }

    var title: String {
        switch self {
        case .both: return "Both"
        case .claude: return "Claude"
        case .codex: return "Codex"
        }
    }

    var providers: [Provider] {
        switch self {
        case .both: return [.claude, .codex]
        case .claude: return [.claude]
        case .codex: return [.codex]
        }
    }
}

/// How much of the menu bar the item may take.
enum MenuBarSize: String, CaseIterable, Identifiable {
    /// Full bars when they fit; numbers only when macOS would hide the item.
    case auto
    case full
    case compact

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .full: return "Full"
        case .compact: return "Compact"
        }
    }
}

/// What the menu bar item draws.
enum MenuBarStyle: String, CaseIterable, Identifiable {
    /// The original two-row battery bars with numbers.
    case bars
    /// Pixel characters whose bodies are the gauges.
    case pals
    /// Smooth running animals, filled or drawn as one line.
    case silhouette
    case line

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bars: return "Bars"
        case .pals: return "Pixel pals"
        case .silhouette: return "Silhouette"
        case .line: return "Line art"
        }
    }

    var runnerLook: RunnerLook? {
        switch self {
        case .silhouette: return .silhouette
        case .line: return .line
        case .bars, .pals: return nil
        }
    }

    /// Every style but the bars has characters that move and rest.
    var hasCharacters: Bool { self != .bars }
}

@MainActor
final class AppSettings: ObservableObject {
    private enum Key {
        static let displayMode = "displayMode"
        static let menuBarSize = "menuBarSize"
        static let menuBarStyle = "menuBarStyle"
        static let claudePal = "claudePal"
        static let codexPal = "codexPal"
        static let claudeRunner = "claudeRunner"
        static let codexRunner = "codexRunner"
        static let seenNews = "seenNews"
        static let showHouse = "showHouse"
        static let floating = "floating"
        static let floatFolded = "floatFolded"
        static let floatHouse = "floatHouse"
        static let floatRows = "floatRows"
        static let floatAway = "floatAway"
        static let floatOpacity = "floatOpacity"
        static let floatPlace = "floatPlace"
        static let reduceMotion = "reduceMotion"
        static let easeWhenBusy = "easeWhenBusy"
        static let palNumbers = "palNumbers"
        static let autoUpdate = "autoUpdate"
        static let claudeConnected = "claudeConnected"
        // Renamed so everyone starts with renewal off: the first Keychain
        // write-back (via `security -i`) truncated logins longer than ~2 KB.
        static let claudeAutoRefresh = "claudeAutoRefreshV2"
        static let renewHint = "renewHint"
        static let codexPath = "codexPath"
        static let hasLaunchedBefore = "hasLaunchedBefore"
    }

    private let defaults: UserDefaults

    @Published var displayMode: DisplayMode {
        didSet { defaults.set(displayMode.rawValue, forKey: Key.displayMode) }
    }

    @Published var menuBarSize: MenuBarSize {
        didSet { defaults.set(menuBarSize.rawValue, forKey: Key.menuBarSize) }
    }

    @Published var menuBarStyle: MenuBarStyle {
        didSet { defaults.set(menuBarStyle.rawValue, forKey: Key.menuBarStyle) }
    }

    @Published var claudePal: PalKind {
        didSet { defaults.set(claudePal.rawValue, forKey: Key.claudePal) }
    }

    @Published var codexPal: PalKind {
        didSet { defaults.set(codexPal.rawValue, forKey: Key.codexPal) }
    }

    @Published var claudeRunner: RunnerKind {
        didSet { defaults.set(claudeRunner.rawValue, forKey: Key.claudeRunner) }
    }

    @Published var codexRunner: RunnerKind {
        didSet { defaults.set(codexRunner.rawValue, forKey: Key.codexRunner) }
    }

    func runner(for provider: Provider) -> RunnerKind {
        provider == .claude ? claudeRunner : codexRunner
    }

    /// Who lives in the house: the services shown.
    var houseKinds: [Provider: RunnerKind] {
        Dictionary(uniqueKeysWithValues: displayMode.providers.map { ($0, runner(for: $0)) })
    }

    /// The cat house at the bottom of the popover.
    @Published var showHouse: Bool {
        didSet { defaults.set(showHouse, forKey: Key.showHouse) }
    }

    /// The usage is out of the menu bar, in its own window on top.
    @Published var floating: Bool {
        didSet { if floating != oldValue { defaults.set(floating, forKey: Key.floating) } }
    }

    /// That window is folded to one line.
    @Published var floatFolded: Bool {
        didSet { if floatFolded != oldValue { defaults.set(floatFolded, forKey: Key.floatFolded) } }
    }

    /// It shows the cat house.
    @Published var floatHouse: Bool {
        didSet { if floatHouse != oldValue { defaults.set(floatHouse, forKey: Key.floatHouse) } }
    }

    /// It shows a bar for every limit; otherwise the menu bar's one line.
    @Published var floatRows: Bool {
        didSet { if floatRows != oldValue { defaults.set(floatRows, forKey: Key.floatRows) } }
    }

    static let opacities: ClosedRange<Double> = 0.25...1

    @Published var floatOpacity: Double {
        didSet { defaults.set(floatOpacity, forKey: Key.floatOpacity) }
    }

    /// Put away with a click on the menu bar icon; kept over a relaunch.
    var floatAway: Bool {
        get { defaults.bool(forKey: Key.floatAway) }
        set { defaults.set(newValue, forKey: Key.floatAway) }
    }

    /// Which corner of it stays put (right, bottom) and where that is.
    var floatPlace: [Double] {
        get { defaults.array(forKey: Key.floatPlace) as? [Double] ?? [] }
        set { defaults.set(newValue, forKey: Key.floatPlace) }
    }

    /// Hold the pals still even when the system allows motion.
    @Published var reduceMotion: Bool {
        didSet { defaults.set(reduceMotion, forKey: Key.reduceMotion) }
    }

    /// Fewer frames while the Mac is busy, hot or saving power. Off unless asked for.
    @Published var easeWhenBusy: Bool {
        didSet { defaults.set(easeWhenBusy, forKey: Key.easeWhenBusy) }
    }

    /// Percentages beside the pals: Claude's on the left, Codex's on the right.
    @Published var palNumbers: Bool {
        didSet { defaults.set(palNumbers, forKey: Key.palNumbers) }
    }

    /// Download and install new versions by itself (relaunches the app).
    @Published var autoUpdate: Bool {
        didSet { defaults.set(autoUpdate, forKey: Key.autoUpdate) }
    }

    func pal(for provider: Provider) -> PalKind {
        provider == .claude ? claudePal : codexPal
    }

    /// The user agreed to let the app read Claude Code's login from Keychain.
    @Published var claudeConnected: Bool {
        didSet { defaults.set(claudeConnected, forKey: Key.claudeConnected) }
    }

    /// Renew an expired Claude Code login here and save it back to Keychain.
    @Published var claudeAutoRefresh: Bool {
        didSet { defaults.set(claudeAutoRefresh, forKey: Key.claudeAutoRefresh) }
    }

    /// Offer that in the popover while it is off. Closing the hint keeps it away.
    @Published var renewHint: Bool {
        didSet { defaults.set(renewHint, forKey: Key.renewHint) }
    }

    @Published var codexPath: String? {
        didSet { defaults.set(codexPath, forKey: Key.codexPath) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Someone new starts with the line cats and their numbers. It is kept
        // like a choice, so whoever already uses the app sees no change.
        if !defaults.bool(forKey: Key.hasLaunchedBefore) {
            for (key, value) in [(Key.menuBarStyle, MenuBarStyle.line.rawValue as Any), (Key.palNumbers, true)] where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
        displayMode = DisplayMode(rawValue: defaults.string(forKey: Key.displayMode) ?? "") ?? .both
        menuBarSize = MenuBarSize(rawValue: defaults.string(forKey: Key.menuBarSize) ?? "") ?? .auto
        menuBarStyle = MenuBarStyle(rawValue: defaults.string(forKey: Key.menuBarStyle) ?? "") ?? .bars
        claudePal = PalKind(rawValue: defaults.string(forKey: Key.claudePal) ?? "") ?? .fox
        codexPal = PalKind(rawValue: defaults.string(forKey: Key.codexPal) ?? "") ?? .cat
        claudeRunner = RunnerKind(rawValue: defaults.string(forKey: Key.claudeRunner) ?? "") ?? .cat
        codexRunner = RunnerKind(rawValue: defaults.string(forKey: Key.codexRunner) ?? "") ?? .cat
        showHouse = defaults.object(forKey: Key.showHouse) as? Bool ?? true
        floating = defaults.bool(forKey: Key.floating)
        floatFolded = defaults.bool(forKey: Key.floatFolded)
        floatHouse = defaults.object(forKey: Key.floatHouse) == nil || defaults.bool(forKey: Key.floatHouse)
        floatRows = defaults.object(forKey: Key.floatRows) == nil || defaults.bool(forKey: Key.floatRows)
        floatOpacity = min(1, max(Self.opacities.lowerBound, defaults.object(forKey: Key.floatOpacity) as? Double ?? 1))
        reduceMotion = defaults.bool(forKey: Key.reduceMotion)
        easeWhenBusy = defaults.bool(forKey: Key.easeWhenBusy)
        palNumbers = defaults.bool(forKey: Key.palNumbers)
        autoUpdate = defaults.object(forKey: Key.autoUpdate) as? Bool ?? true
        claudeConnected = defaults.bool(forKey: Key.claudeConnected)
        claudeAutoRefresh = defaults.object(forKey: Key.claudeAutoRefresh) as? Bool ?? false
        renewHint = defaults.object(forKey: Key.renewHint) as? Bool ?? true
        codexPath = defaults.string(forKey: Key.codexPath)
    }

    /// True exactly once, on the very first launch.
    func consumeFirstLaunch() -> Bool {
        guard !defaults.bool(forKey: Key.hasLaunchedBefore) else { return false }
        defaults.set(true, forKey: Key.hasLaunchedBefore)
        return true
    }

    /// Counts releases with something worth announcing. 1: the new styles.
    /// 2: the cat house.
    static let news = 2

    /// `-HMUShowNews YES` shows it again, for a check.
    var hasUnseenNews: Bool {
        defaults.integer(forKey: Key.seenNews) < Self.news || defaults.bool(forKey: "HMUShowNews")
    }

    func markNewsSeen() { defaults.set(Self.news, forKey: Key.seenNews) }
}
