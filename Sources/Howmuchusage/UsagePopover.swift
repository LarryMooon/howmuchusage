import AppKit
import ServiceManagement
import SwiftUI
import UsageCore
import UsageProviders

/// Two screens, as in the menu bar design study (docs/menu-friends.html):
/// a short "남은 사용량" list first, and detailed settings behind ⚙.
struct UsagePopover: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var updates: UpdateController
    // `open Howmuchusage.app --args -HMUOpenSettings YES` starts on the
    // settings screen (launch argument only; used to check the screen).
    @State private var showSettings = UserDefaults.standard.bool(forKey: "HMUOpenSettings")

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showSettings {
                SettingsScreen(store: store, settings: settings, updates: updates) { showSettings = false }
            } else {
                mainScreen
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(width: 320)
    }

    private var mainScreen: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(UIText.t("남은 사용량", "Usage left"))
                    .font(.system(size: 13, weight: .bold))
                Spacer()
                Text(UIText.t("초기화 시각", "Resets"))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Button {
                    store.refreshNow()
                } label: {
                    if store.isAnyRefreshing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("r", modifiers: .command)
                .help(UIText.t("지금 다시 확인 (⌘R). 방금 확인한 서비스는 최소 간격을 기다려요.", "Check now (⌘R). Services checked moments ago wait out their minimum interval."))
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.borderless)
                .help(UIText.t("상세 설정", "Settings"))
            }

            if let note = store.refreshNote {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ForEach(Array(settings.displayMode.providers.enumerated()), id: \.element) { index, provider in
                if index > 0 { Divider() }
                ServiceSection(store: store, settings: settings, provider: provider)
            }

            UpdateBanner(updates: updates)

            let saved = savedNotes
            if !saved.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(saved, id: \.self) { Text($0) }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }

            HStack {
                Menu(UIText.t("공식 사용량", "Official usage")) {
                    ForEach(Provider.allCases, id: \.self) { provider in
                        Button(provider.displayName) { NSWorkspace.shared.open(provider.usageURL) }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer()
                Button(UIText.t("종료", "Quit")) { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.borderless)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
    }

    /// "Claude · 9분 전 저장됨" for values that are not live.
    private var savedNotes: [String] {
        settings.displayMode.providers.compactMap { provider in
            guard let snapshot = store.state(for: provider).snapshot,
                  let freshness = store.freshness(for: provider), freshness != .live else { return nil }
            return UIText.t("\(provider.displayName) · \(UIText.age(since: snapshot.observedAt, now: store.now)) 저장됨", "\(provider.displayName) · saved \(UIText.age(since: snapshot.observedAt, now: store.now))")
        }
    }
}

// MARK: - Main screen

struct ServiceSection: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var settings: AppSettings
    let provider: Provider
    @State private var expanded = false

    var body: some View {
        let state = store.state(for: provider)
        let freshness = store.freshness(for: provider)
        let lines = state.snapshot.map { UsageDisplay.headlineLines(for: $0, freshness: freshness ?? .stale, now: store.now) } ?? []

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                PalIcon(store: store, settings: settings, provider: provider)
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(provider.displayName)
                            .font(.system(size: 13, weight: .bold))
                        Chevron(open: expanded)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(UIText.t("출처와 자세한 정보 보기", "Show source and details"))
                Spacer()
                Text(statusText(state: state, lines: lines))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            if lines.isEmpty, state.snapshot == nil, !state.needsSetup {
                Text(UIText.t("값을 기다리는 중이에요.", "Waiting for a value."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            let doubled = store.doubleUsageEnd.flatMap { $0 > store.now ? $0 : nil }
            ForEach(lines.indices, id: \.self) { index in
                // Headline lines are the five-hour and weekly limits, the two
                // the Claude app marks; it leaves per-model limits unmarked.
                UsageRow(line: lines[index], now: store.now, hasDoubleColumn: doubled != nil,
                         doubledUntil: provider == .claude && !lines[index].isUnlimited ? doubled : nil)
            }
            ForEach(modelWindows, id: \.self) { window in
                // Thin and long, so it reads as a detail of the weekly limit.
                CompactUsageRow(window: window, name: window.modelName,
                                line: UsageDisplay.line(for: window, freshness: freshness ?? .stale, now: store.now),
                                now: store.now)
            }

            if expanded, let snapshot = state.snapshot {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(snapshot.extraWindows.filter { $0.isNamedModelLimit && !modelWindows.contains($0) }, id: \.self) { window in
                        CompactUsageRow(window: window,
                                        line: UsageDisplay.line(for: window, freshness: freshness ?? .stale, now: store.now),
                                        now: store.now)
                    }
                    ForEach(snapshot.credits, id: \.self) { credit in
                        CreditRow(credit: credit, now: store.now)
                    }
                    ForEach(snapshot.notes, id: \.self) { note in
                        Text(note).font(.caption2).foregroundStyle(.secondary)
                    }
                    SourceLine(snapshot: snapshot, state: state, now: store.now)
                }
                .padding(.top, 2)
            }

            if let warning = state.warning {
                Label(UIText.message(warning), systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ConnectionView(store: store, provider: provider, state: state)
        }
    }

    /// Claude's per-model limits (Fable) show without a click. Codex names
    /// are too long for a row, so those stay behind the chevron.
    private var modelWindows: [UsageWindow] {
        guard provider == .claude else { return [] }
        return store.state(for: provider).snapshot?.extraWindows.filter(\.isNamedModelLimit) ?? []
    }

    private func statusText(state: ProviderState, lines: [DisplayLine]) -> String {
        if state.isRefreshing { return UIText.t("확인 중…", "Checking…") }
        if lines.contains(where: \.isPaused) { return UIText.t("주간 한도 소진", "Weekly limit used up") }
        if state.snapshot == nil || (!lines.isEmpty && lines.allSatisfy(\.isUnknown)) {
            return state.needsSetup ? "" : UIText.t("새 값 대기 중", "Waiting for a fresh value")
        }
        return state.snapshot?.planName ?? ""
    }
}

/// The service's pal at menu bar size. Clicking it opens a dropdown with a
/// preview of every pal, drawn with the service's current gauges.
struct PalIcon: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var settings: AppSettings
    let provider: Provider
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false

    var body: some View {
        let (mood, stale) = store.palMood(for: provider)
        let dark = colorScheme == .dark
        let look = settings.menuBarStyle.runnerLook
        Menu {
            if let look {
                Picker(UIText.t("친구 바꾸기", "Change pal"), selection: provider == .claude ? $settings.claudeRunner : $settings.codexRunner) {
                    ForEach(RunnerKind.allCases) { kind in
                        Label { Text(UIText.title(kind)) } icon: {
                            Image(nsImage: RunnerImage.make(kind, look: look, provider: provider, mood: mood, stale: stale, dark: dark))
                        }
                        .tag(kind)
                    }
                }
                .pickerStyle(.inline)
            } else {
            Picker(UIText.t("친구 바꾸기", "Change pal"), selection: selection) {
                ForEach(PalKind.allCases) { kind in
                    Label {
                        Text(UIText.title(kind))
                    } icon: {
                        Image(nsImage: PalImage.make(kind, provider: provider, mood: mood, stale: stale, dark: dark))
                    }
                    .tag(kind)
                }
            }
            .pickerStyle(.inline)
            }
        } label: {
            if let look {
                Image(nsImage: RunnerImage.make(settings.runner(for: provider), look: look, provider: provider, mood: mood, stale: stale, dark: dark))
            } else {
                Image(nsImage: PalImage.make(settings.pal(for: provider), provider: provider, mood: mood, stale: stale, dark: dark))
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        // Looks pressable: a soft chip that brightens on hover, and the
        // pop-up badge macOS uses for choices.
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.14 : 0.06))
        )
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 6.5, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 11, height: 11)
                .background(Circle().fill(.background))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                .offset(x: 4, y: 3)
                .allowsHitTesting(false)
        }
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(UIText.t("눌러서 친구 바꾸기", "Click to change the pal"))
        .accessibilityLabel(UIText.t("\(provider.displayName) 친구: \(name)", "\(provider.displayName) pal: \(name)"))
    }

    private var name: String {
        settings.menuBarStyle.runnerLook == nil ? UIText.title(settings.pal(for: provider)) : UIText.title(settings.runner(for: provider))
    }

    private var selection: Binding<PalKind> {
        provider == .claude ? $settings.claudePal : $settings.codexPal
    }
}

/// A runner sitting still, as an image.
enum RunnerImage {
    static func make(_ kind: RunnerKind, look: RunnerLook, provider: Provider, mood: PalMood, stale: Bool, dark: Bool) -> NSImage {
        var picture = RunnerPicture(look: look)
        picture.figures = [.init(provider: provider, kind: kind, mood: mood, pose: RunnerPose(move: mood.sleeping ? .sleep : .sit, step: 1), stale: stale)]
        return make(picture, dark: dark)
    }

    /// `scale` enlarges it for a preview.
    static func make(_ picture: RunnerPicture, dark: Bool, scale: CGFloat = 1) -> NSImage {
        let size = NSSize(width: picture.width * scale, height: (Runners.height + 3) * scale)
        return NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: 0, y: 2.5)
            picture.draw(in: context, darkBar: dark)
            return true
        }
    }
}

/// A pal as an image (menus show images, not custom views). Drawn lazily,
/// so it stays crisp at the screen's scale.
enum PalImage {
    static func make(_ kind: PalKind, provider: Provider, mood: PalMood, stale: Bool, dark: Bool) -> NSImage {
        let pixels = PixelPals.pixels(kind, mood: mood)
        let image = NSImage(size: NSSize(width: PixelPals.width, height: PixelPals.height + 2), flipped: true) { _ in
            for pixel in pixels {
                let rgb = PalPalette.rgb(pixel.ink, provider: provider, waiting: mood.waiting, darkBar: dark)
                NSColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                        blue: CGFloat(rgb & 0xFF) / 255, alpha: stale ? 0.55 : 1).setFill()
                NSRect(x: pixel.x, y: pixel.y + 1, width: pixel.width, height: pixel.height).fill()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}

struct UsageRow: View {
    let line: DisplayLine
    let now: Date
    /// Keeps the bars of every row aligned while some rows carry "2x".
    var hasDoubleColumn = false
    var doubledUntil: Date?

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 3) {
                Text(UIText.windowLabel(line.label))
                    .font(.system(size: 12))
                    .frame(width: 34, alignment: .leading)
                if hasDoubleColumn {
                    Text(doubledUntil == nil ? "" : "2x")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.blue)
                        .frame(width: 14, alignment: .leading)
                }
            }
            UsageBar(remaining: line.isPaused ? 0 : line.remainingPercent ?? 0, color: barColor)
            Text(percentText)
                .font(.system(size: 13, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(percentColor)
                .frame(width: 48, alignment: .trailing)
            Text(resetText)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(width: 62, alignment: .trailing)
        }
        .help(helpText)
    }

    private var percentText: String {
        if line.isPaused || line.isUnlimited { return line.percentText }
        guard let remaining = line.remainingPercent else { return "—" }
        return (line.isApproximate ? "~" : "") + "\(remaining)%"
    }

    private var percentColor: Color {
        line.isPaused ? .red : barColor
    }

    private var barColor: Color {
        line.isUnlimited && line.level != .stale ? Color(nsColor: UsageColors.gold) : UsageColors.swiftUI(line.level)
    }

    private var resetText: String {
        if line.isPaused { return "" }
        if line.isUnlimited { return UIText.t("한도 없음", "No limit") }
        if line.isResetPassed && line.remainingPercent == nil { return UIText.t("확인 중", "confirming") }
        return line.resetsAt.map { UIText.resetTime($0, now: now) } ?? ""
    }

    private var helpText: String {
        guard let doubledUntil else { return resetHelp }
        let offer = UIText.t("2배 이벤트: 쓴 양이 절반만 계산돼요 (\(UIText.resetTime(doubledUntil, now: now))까지)",
                             "2x usage until \(UIText.resetTime(doubledUntil, now: now)): what you use counts half")
        return resetHelp.isEmpty ? offer : resetHelp + "\n" + offer
    }

    private var resetHelp: String {
        if line.isUnlimited {
            return UIText.t("이 요금제는 5시간 한도가 없고 주간 한도만 있어요", "This plan has no five-hour limit, only a weekly one")
        }
        if line.isPaused {
            return UIText.t("주간 한도를 다 써서 세션도 쉬는 중", "Weekly limit used up, so the session is paused") + (line.resetsAt.map { UIText.t(" · \(UIText.resetTime($0, now: now)) 초기화", " · resets \(UIText.resetTime($0, now: now))") } ?? "")
        }
        if line.isResetPassed {
            return line.remainingPercent == nil ? UIText.t("초기화가 지나 새 값을 기다리는 중", "Reset passed, waiting for a fresh value") : UIText.t("방금 초기화 · 확인 중", "Just reset · confirming")
        }
        guard let resetsAt = line.resetsAt else { return "" }
        return UIText.t("\(UIText.duration(resetsAt.timeIntervalSince(now))) 뒤 초기화", "Resets in \(UIText.duration(resetsAt.timeIntervalSince(now)))")
    }
}

struct UsageBar: View {
    let remaining: Int
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.18))
                Capsule()
                    .fill(color)
                    .frame(width: remaining > 0 ? max(6, proxy.size.width * CGFloat(min(100, remaining)) / 100) : 0)
            }
        }
        .frame(height: 6)
    }
}

struct CompactUsageRow: View {
    let window: UsageWindow
    /// A short name in place of the full title leaves more room for the bar.
    var name: String?
    let line: DisplayLine
    let now: Date

    var body: some View {
        HStack(spacing: 6) {
            Text(name ?? window.title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: name == nil ? 96 : 34, alignment: .leading)
            BatteryBar(remaining: line.remainingPercent ?? 0, level: line.level, height: 3)
            Text(line.percentText)
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(name == nil ? .primary : .secondary)
                .frame(width: 32, alignment: .trailing)
        }
        .help(line.resetsAt.map { UIText.t("\(UIText.resetTime($0, now: now)) 초기화", "Resets \(UIText.resetTime($0, now: now))") } ?? "")
    }
}

struct BatteryBar: View {
    let remaining: Int
    let level: UsageLevel
    let height: CGFloat

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2).fill(Color.secondary.opacity(0.16))
                RoundedRectangle(cornerRadius: height / 2)
                    .fill(UsageColors.swiftUI(level))
                    .frame(width: remaining > 0 ? max(height, proxy.size.width * CGFloat(min(100, remaining)) / 100) : 0)
            }
        }
        .frame(height: height)
    }
}

struct SourceLine: View {
    let snapshot: UsageSnapshot
    let state: ProviderState
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(sourceText)
            if let next = state.nextRefreshAt, next > now {
                Text(UIText.t("다음 확인 \(UIText.duration(next.timeIntervalSince(now))) 뒤", "Next check in \(UIText.duration(next.timeIntervalSince(now)))"))
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.middle)
    }

    private var sourceText: String {
        var parts = [UIText.t("출처: \(snapshot.source.displayName)", "Source: \(snapshot.source.displayName)"), UIText.age(since: snapshot.observedAt, now: now)]
        if !snapshot.source.isActiveAccountQuery { parts.append(UIText.t("이 Mac만", "this Mac only")) }
        if let account = snapshot.accountLabel { parts.append(account) }
        return parts.joined(separator: " · ")
    }
}

struct ConnectionView: View {
    @ObservedObject var store: UsageStore
    let provider: Provider
    let state: ProviderState

    var body: some View {
        switch state.connection {
        case .idle, .connected:
            EmptyView()
        case .connecting(let message):
            Label(UIText.message(message), systemImage: "hourglass")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .failing(let message):
            Label(UIText.message(message), systemImage: "exclamationmark.triangle")
                .font(.caption2)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        case .needsSetup(let need):
            VStack(alignment: .leading, spacing: 6) {
                Text(UIText.message(need.message))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    actions(for: need)
                }
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private func actions(for need: SetupNeed) -> some View {
        switch need {
        case .codexNotInstalled:
            Button(UIText.t("설치 명령 복사", "Copy install command")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("brew install codex", forType: .string)
            }
            Button(UIText.t("codex 위치 지정…", "Locate codex…")) { CodexLocator.choose(store: store) }
        case .codexSignedOut:
            Button(UIText.t("ChatGPT로 로그인", "Sign in with ChatGPT")) { store.connectCodex() }
                .buttonStyle(.borderedProminent)
        case .codexAPIKey:
            Button(UIText.t("ChatGPT로 로그인", "Sign in with ChatGPT")) { store.connectCodex() }
        case .claudeNotConnected:
            Button(UIText.t("Claude 연결", "Connect Claude")) { store.connectClaude() }
                .buttonStyle(.borderedProminent)
                .help(UIText.t("Claude Code가 키체인에 둔 로그인을 읽어요. \"항상 허용\"을 한 번 골라 주세요.", "Reads the login Claude Code keeps in Keychain. Choose \"Always Allow\" once."))
        case .claudeNotSignedIn, .claudeRelogin:
            Button(UIText.t("Claude Code로 로그인", "Sign in via Claude Code")) { store.openClaudeSignIn() }
            Button(UIText.t("다시 시도", "Retry")) { store.connectClaude() }
        case .claudeExpired:
            Button(UIText.t("Claude Code 열기", "Open Claude Code")) { store.openClaudeSignIn() }
            Button(UIText.t("다시 시도", "Retry")) { store.kick(.claude) }
        }
    }
}

enum CodexLocator {
    @MainActor
    static func choose(store: UsageStore) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.message = UIText.t("codex 실행 파일을 골라 주세요", "Choose the codex executable")
        if panel.runModal() == .OK, let url = panel.url {
            store.setCodexPath(url.path)
        }
    }
}

/// Shown on the main screen only while there is something to act on or wait for.
struct UpdateBanner: View {
    @ObservedObject var updates: UpdateController

    var body: some View {
        switch updates.status {
        case .available(let manifest):
            HStack {
                Image(systemName: "arrow.down.circle")
                Text(UIText.t("새 버전 \(manifest.version)", "Version \(manifest.version) is available"))
                Spacer()
                Button(UIText.t("업데이트", "Update")) { updates.installAvailable() }
                    .controlSize(.small)
            }
            .font(.system(size: 11))
        case .downloading(let version), .installing(let version):
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(UIText.t("\(version)(으)로 업데이트하는 중…", "Updating to \(version)…"))
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        default:
            EmptyView()
        }
    }

    static func statusLine(_ status: UpdateController.Status) -> String? {
        switch status {
        case .idle: return nil
        case .checking: return UIText.t("확인 중…", "Checking…")
        case .upToDate(let date):
            return UIText.t("최신 버전 · \(UIText.age(since: date, now: Date())) 확인", "Up to date · checked \(UIText.age(since: date, now: Date()))")
        case .available(let manifest): return UIText.t("새 버전 \(manifest.version)", "Version \(manifest.version) is available")
        case .downloading(let version), .installing(let version): return UIText.t("\(version)(으)로 업데이트하는 중…", "Updating to \(version)…")
        case .failed(let message): return UIText.t("업데이트 실패: ", "Update failed: ") + message
        }
    }
}

// MARK: - Settings screen

struct SettingsScreen: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var updates: UpdateController
    let onBack: () -> Void
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var bridgeInstalled = false
    @State private var message: String?
    @State private var showAccounts = false
    @State private var showDiagnostics = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Text(UIText.t("상세 설정", "Settings")).font(.system(size: 13, weight: .bold))
                HStack {
                    Button(action: onBack) {
                        Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.cancelAction)
                    .help(UIText.t("뒤로", "Back"))
                    Spacer()
                }
            }
            .padding(.bottom, 10)

            SettingRow(UIText.t("메뉴바 표시", "Menu bar")) {
                Picker("", selection: $settings.displayMode) {
                    ForEach(DisplayMode.allCases) { Text(UIText.title($0)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingRow(UIText.t("메뉴바 모양", "Style")) {
                Picker("", selection: $settings.menuBarStyle) {
                    ForEach(MenuBarStyle.allCases) { Text(UIText.title($0)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            if settings.menuBarStyle.hasCharacters {
                if settings.menuBarStyle.runnerLook != nil {
                    SettingRow(UIText.t("Claude 친구", "Claude pal")) { runnerPicker($settings.claudeRunner) }
                    SettingRow(UIText.t("Codex 친구", "Codex pal")) { runnerPicker($settings.codexRunner) }
                } else {
                    SettingRow(UIText.t("Claude 친구", "Claude pal")) { palPicker($settings.claudePal) }
                    SettingRow(UIText.t("Codex 친구", "Codex pal")) { palPicker($settings.codexPal) }
                }
                SettingRow(UIText.t("숫자 표시", "Show numbers")) {
                    Toggle("", isOn: $settings.palNumbers).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        .help(UIText.t("Claude는 왼쪽, Codex는 오른쪽에 남은 %를 표시해요.", "Shows the percent left: Claude's on the left, Codex's on the right."))
                }
                SettingRow(UIText.t("움직임 줄이기", "Reduce motion")) {
                    Toggle("", isOn: $settings.reduceMotion).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            } else {
                SettingRow(UIText.t("작게 표시", "Compact")) {
                    Toggle("", isOn: Binding(
                        get: { settings.menuBarSize == .compact },
                        set: { settings.menuBarSize = $0 ? .compact : .auto }
                    ))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .help(UIText.t("끄면 자리가 모자랄 때만 자동으로 작아져요.", "When off, it shrinks only when the menu bar runs out of room."))
                }
            }
            SettingRow(UIText.t("자동 업데이트", "Update automatically")) {
                Toggle("", isOn: $settings.autoUpdate).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .help(UIText.t("새 버전을 받아 확인한 뒤 설치하고 다시 열어요. 팝오버가 열려 있을 땐 기다려요.",
                                   "Downloads, verifies and installs new versions, then reopens. Waits while the popover is open."))
            }
            SettingRow(UIText.t("로그인 시 실행", "Launch at login"), divider: false) {
                Toggle("", isOn: Binding(get: { launchAtLogin }, set: { setLaunchAtLogin($0) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }

            Divider().padding(.vertical, 6)
            Disclosure(UIText.t("계정 및 연결", "Accounts and connections"), open: $showAccounts) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: Binding(get: { bridgeInstalled }, set: { setBridge($0) })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(UIText.t("Claude Code statusline 힌트", "Claude Code statusline hint"))
                            Text(UIText.t("이 Mac에서 Claude Code를 쓸 때 바로 갱신", "Instant updates while Claude Code runs on this Mac")).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch).controlSize(.small)
                    if settings.claudeConnected {
                        Toggle(isOn: Binding(get: { settings.claudeAutoRefresh }, set: { store.setClaudeAutoRefresh($0) })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(UIText.t("Claude 로그인 자동 갱신", "Renew Claude login automatically"))
                                Text(UIText.t("갱신한 로그인을 Claude Code에도 저장", "Saves the renewed login back for Claude Code")).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.switch).controlSize(.small)
                        Button(UIText.t("Claude 연결 끊기", "Disconnect Claude")) { store.disconnectClaude() }
                            .buttonStyle(.link)
                    } else {
                        Button(UIText.t("Claude 연결", "Connect Claude")) { store.connectClaude() }
                    }
                    Button(UIText.t("codex 위치 지정…", "Locate codex…")) { CodexLocator.choose(store: store) }
                        .buttonStyle(.link)
                }
                .font(.system(size: 12))
            }
            Disclosure(UIText.t("진단 정보", "Diagnostics"), open: $showDiagnostics) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(UIText.t("버전 \(AppInfo.version)", "Version \(AppInfo.version)"))
                        Button(UIText.t("업데이트 확인", "Check for updates")) { updates.check(manual: true) }
                            .buttonStyle(.link)
                    }
                    if let line = UpdateBanner.statusLine(updates.status) {
                        Text(line)
                    }
                    ForEach(Provider.allCases, id: \.self) { provider in
                        let state = store.state(for: provider)
                        if let snapshot = state.snapshot {
                            SourceLine(snapshot: snapshot, state: state, now: store.now)
                        } else {
                            Text(UIText.t("\(provider.displayName): 값 없음", "\(provider.displayName): no value"))
                        }
                    }
                    Text(UIText.t("활동: Claude \(UIText.activity(store.activityLevel[.claude] ?? 0)) · Codex \(UIText.activity(store.activityLevel[.codex] ?? 0))", "Activity: Claude \(UIText.activity(store.activityLevel[.claude] ?? 0)) · Codex \(UIText.activity(store.activityLevel[.codex] ?? 0))"))
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            if let message {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
        }
        .onAppear {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            bridgeInstalled = store.bridge.isInstalled
        }
    }

    private func runnerPicker(_ selection: Binding<RunnerKind>) -> some View {
        Picker("", selection: selection) {
            ForEach(RunnerKind.allCases) { Text(UIText.title($0)).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
    }

    private func palPicker(_ selection: Binding<PalKind>) -> some View {
        Picker("", selection: selection) {
            ForEach(PalKind.allCases) { Text(UIText.title($0)).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            message = SMAppService.mainApp.status == .requiresApproval
                ? UIText.t("시스템 설정 › 일반 › 로그인 항목에서 Howmuchusage를 허용해 주세요.", "Allow Howmuchusage in System Settings › General › Login Items.")
                : nil
        } catch {
            message = UIText.t("로그인 시 실행: \(error.localizedDescription) (앱을 /Applications에 먼저 설치해 주세요)", "Launch at login: \(error.localizedDescription) (install the app in /Applications first)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func setBridge(_ enabled: Bool) {
        do {
            try store.setStatuslineBridge(enabled: enabled)
            message = nil
        } catch {
            message = error.localizedDescription
        }
        bridgeInstalled = store.bridge.isInstalled
    }
}

/// Opens instantly so the popover's own resize is the only motion; the
/// chevron turns to show the state. (DisclosureGroup's slide animation
/// fought the popover resize and looked jumpy.)
struct Disclosure<Content: View>: View {
    let title: String
    @Binding var open: Bool
    let content: Content

    init(_ title: String, open: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.title = title
        self._open = open
        self.content = content()
    }

    static func toggle(_ open: Binding<Bool>) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { open.wrappedValue.toggle() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Self.toggle($open)
            } label: {
                HStack(spacing: 6) {
                    Chevron(open: open)
                    Text(title).font(.system(size: 12, weight: .semibold))
                    Spacer()
                }
                .frame(minHeight: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                content
                    .padding(.leading, 15)
                    .padding(.bottom, 4)
            }
        }
    }
}

/// The one disclosure arrow used everywhere, turning instead of swapping.
struct Chevron: View {
    let open: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.secondary)
            .rotationEffect(.degrees(open ? 90 : 0))
            .animation(.easeOut(duration: 0.12), value: open)
    }
}

struct SettingRow<Control: View>: View {
    let title: String
    let divider: Bool
    let control: Control

    init(_ title: String, divider: Bool = true, @ViewBuilder control: () -> Control) {
        self.title = title
        self.divider = divider
        self.control = control()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 12))
                Spacer()
                control
            }
            .frame(minHeight: 30)
            if divider { Divider() }
        }
    }
}

// MARK: - Shared

enum UsageColors {
    /// The bar of a limit the plan does not have.
    static let gold = NSColor(srgbRed: 0.91, green: 0.67, blue: 0.13, alpha: 1)

    static func swiftUI(_ level: UsageLevel) -> Color {
        switch level {
        case .good: return .green
        case .warning: return .yellow
        case .critical: return .red
        case .stale: return .secondary
        }
    }
}

struct CreditRow: View {
    let credit: CreditBalance
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(credit.name)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 96, alignment: .leading)
                BatteryBar(remaining: credit.remainingPercent, level: .forRemaining(credit.remainingPercent), height: 3)
                Text("\(credit.remainingPercent)%")
                    .font(.caption2)
                    .monospacedDigit()
                    .frame(width: 32, alignment: .trailing)
            }
            Text(detail)
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    private var detail: String {
        guard let expiresAt = credit.expiresAt else { return credit.amountText }
        if expiresAt <= now { return UIText.t("\(credit.amountText) · 만료됨", "\(credit.amountText) · expired") }
        return UIText.t("\(credit.amountText) · \(UIText.duration(expiresAt.timeIntervalSince(now))) 뒤 만료", "\(credit.amountText) · expires in \(UIText.duration(expiresAt.timeIntervalSince(now)))")
    }
}

/// Popover wording in the Mac's language (Korean or English).
enum UIText {
    /// Follows the Mac's language: Korean when it comes first, English otherwise.
    static let korean = Locale.preferredLanguages.first?.lowercased().hasPrefix("ko") ?? false

    static func t(_ ko: String, _ en: String) -> String { korean ? ko : en }

    static func windowLabel(_ label: String) -> String {
        guard korean else { return label }
        switch label {
        case "5h": return "5시간"
        case "1w": return "주간"
        default: return label.replacingOccurrences(of: "d", with: "일")
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let days = total / 86_400, hours = (total % 86_400) / 3_600, minutes = (total % 3_600) / 60
        if days > 0 { return t("\(days)일 \(hours)시간", "\(days)d \(hours)h") }
        if hours > 0 { return t("\(hours)시간 \(minutes)분", "\(hours)h \(minutes)m") }
        if minutes > 0 { return t("\(minutes)분", "\(minutes)m") }
        return t("1분 안", "<1m")
    }

    static func age(since date: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 60 { return t("방금", "just now") }
        if seconds < 3_600 { return t("\(seconds / 60)분 전", "\(seconds / 60)m ago") }
        if seconds < 86_400 { return t("\(seconds / 3_600)시간 전", "\(seconds / 3_600)h ago") }
        return t("\(seconds / 86_400)일 전", "\(seconds / 86_400)d ago")
    }

    /// "18:40" today, weekday and time within a week ("수 23:32", "Wed 23:32"), date later.
    static func resetTime(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: korean ? "ko_KR" : (Locale.preferredLanguages.first ?? "en_US"))
        formatter.calendar = calendar
        if calendar.isDate(date, inSameDayAs: now) {
            formatter.setLocalizedDateFormatFromTemplate("HHmm")
        } else if date.timeIntervalSince(now) < 7 * 86_400 {
            formatter.setLocalizedDateFormatFromTemplate("EEEHHmm")
        } else {
            formatter.setLocalizedDateFormatFromTemplate("Md")
        }
        return formatter.string(from: date)
    }

    static func title(_ mode: DisplayMode) -> String {
        switch mode {
        case .both: return t("둘 다", "Both")
        case .claude: return "Claude"
        case .codex: return "Codex"
        }
    }

    static func title(_ style: MenuBarStyle) -> String {
        switch style {
        case .bars: return t("막대", "Bars")
        case .pals: return t("픽셀 친구", "Pixel pals")
        case .silhouette: return t("실루엣", "Silhouette")
        case .line: return t("한 줄 그림", "Line art")
        }
    }

    static func title(_ kind: RunnerKind) -> String {
        switch kind {
        case .cat: return t("고양이", "Cat")
        case .puppy: return t("강아지", "Puppy")
        case .bunny: return t("토끼", "Bunny")
        case .fox: return t("여우", "Fox")
        }
    }

    static func title(_ kind: PalKind) -> String {
        switch kind {
        case .fox: return t("여우", "Fox")
        case .cat: return t("길쭉 고양이", "Long cat")
        case .whale: return t("고래", "Whale")
        case .snail: return t("달팽이", "Snail")
        }
    }

    /// Korean for the app's own English messages; anything else (server
    /// details, unknown errors) is shown as it came.
    static func message(_ english: String) -> String {
        guard korean else { return english }
        if english.hasPrefix("Network error: ") { return "네트워크 오류: " + english.dropFirst("Network error: ".count) }
        if english.hasPrefix("Keychain access was denied") { return "키체인 접근이 거부됐어요. 다시 시도하고 \"항상 허용\"을 골라 주세요." }
        if english.hasPrefix("Claude usage request failed (HTTP") {
            return "Claude 사용량 요청 실패 (" + english.drop { $0 != "H" }.dropLast(2) + ")"
        }
        return messages[english] ?? english
    }

    private static let messages: [String: String] = [
        "Connect Claude to allow reading the Claude Code login.": "Claude Code 로그인을 읽으려면 Claude를 연결해 주세요.",
        "Claude Code is signed out (no login, or it expired). Run `claude` and /login once.": "Claude Code가 로그아웃 상태예요. 터미널에서 `claude` 실행 후 /login을 한 번 해 주세요.",
        "Claude Code login expired. Open Claude Code once to renew it; this app picks it up automatically.": "Claude Code 로그인이 만료됐어요. Claude Code를 한 번 열면 자동으로 이어져요.",
        "Claude login could not be renewed (signed out or revoked). Run `claude` and /login once.": "Claude 로그인을 갱신하지 못했어요. `claude` 실행 후 /login을 한 번 해 주세요.",
        "Claude rejected the stored login. Run `claude` and /login again.": "Claude가 저장된 로그인을 거부했어요. `claude` 실행 후 /login을 다시 해 주세요.",
        "Claude's usage server is limiting requests for this login. Showing the last value; it retries automatically.": "Claude 사용량 서버가 요청을 제한하고 있어요. 저장된 값을 보여주고 자동으로 다시 시도해요.",
        "Claude Code's saved login can't be read (it may be damaged). Run `claude` and /login once.": "Claude Code의 저장된 로그인을 읽을 수 없어요. `claude` 실행 후 /login을 한 번 해 주세요.",
        "Claude's usage response changed format. This app needs an update; showing the last value.": "Claude 사용량 응답 형식이 바뀌었어요. 앱 업데이트가 필요해요. 저장된 값을 보여줘요.",
        "Claude's login renewal answer was not understood; the login was not changed.": "Claude 로그인 갱신 응답을 이해하지 못했어요. 로그인은 그대로예요.",
        "Claude usage response was not understood.": "Claude 사용량 응답을 이해하지 못했어요.",
        "Codex CLI not found in the usual places or inside Codex/ChatGPT apps. Install it (brew install codex) or locate it.": "Codex CLI를 찾지 못했어요. 설치(brew install codex)하거나 위치를 지정해 주세요.",
        "Not signed in to Codex.": "Codex에 로그인돼 있지 않아요.",
        "Codex is signed in with an API key; plan limits need a ChatGPT sign-in.": "Codex가 API 키로 로그인돼 있어요. 요금제 한도를 보려면 ChatGPT로 로그인해 주세요.",
        "Codex returned no usage windows yet.": "Codex가 아직 사용량을 주지 않았어요.",
        "Sign in with ChatGPT to show Codex usage.": "Codex 사용량을 보려면 ChatGPT로 로그인해 주세요.",
        "Connect to read your Claude plan usage (all devices).": "연결하면 모든 기기의 Claude 요금제 사용량을 보여줘요.",
        "Reading Claude Code login…": "Claude Code 로그인 읽는 중…",
        "Starting ChatGPT sign-in…": "ChatGPT 로그인 시작하는 중…",
        "Finish signing in in your browser…": "브라우저에서 로그인을 마쳐 주세요…",
        "Signed in. Loading usage…": "로그인됨. 사용량 불러오는 중…",
    ]

    static func activity(_ level: Int) -> String {
        let index = max(0, min(2, level))
        return korean ? ["쉬는 중", "일하는 중", "바쁨"][index] : ["resting", "working", "busy"][index]
    }
}
