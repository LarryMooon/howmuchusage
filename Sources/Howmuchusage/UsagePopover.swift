import AppKit
import ServiceManagement
import SwiftUI
import UsageCore
import UsageProviders

/// Under the menu bar item: what is left with the cat house below it, and
/// settings behind the gear.
struct UsagePopover: View {
    static let width: CGFloat = 360

    @ObservedObject var store: UsageStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var updates: UpdateController
    /// Takes the usage out into its own window; with the event of a drag.
    var takeOut: ((NSEvent?) -> Void)?
    // `open Howmuchusage.app --args -HMUOpenSettings YES` starts on the
    // settings screen (launch argument only; used to check the screen).
    @State private var showSettings = UserDefaults.standard.bool(forKey: "HMUOpenSettings")

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showSettings {
                SettingsScreen(store: store, settings: settings, updates: updates) { showSettings = false }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
            } else {
                UsageScreen(store: store, settings: settings, updates: updates, width: Self.width, showHouse: settings.showHouse,
                            onDrag: { if WindowDrag.moves($0) { takeOut?($0) } }) {
                    HeaderButton("arrow.clockwise", UIText.t("지금 다시 확인 (⌘R). 방금 확인한 서비스는 최소 간격을 기다려요.", "Check now (⌘R). Services checked moments ago wait out their minimum interval."),
                                 busy: store.isAnyRefreshing) { store.refreshNow() }
                        .keyboardShortcut("r", modifiers: .command)
                    if takeOut != nil {
                        HeaderButton("pip.exit", UIText.t("창으로 꺼내 항상 위에 띄우기 (제목을 끌어도 돼요)", "Take out into a window that stays on top (or drag the title)")) { takeOut?(nil) }
                    }
                    HeaderButton("gearshape", UIText.t("설정, 공식 사용량, 종료", "Settings, official usage, quit")) { showSettings = true }
                }
            }
        }
        .frame(width: Self.width)
        .modifier(RoomColor(reach: 80))
    }
}

/// The same screens in the window that stays on top.
struct FloatingContent: View {
    static let width: CGFloat = 300

    @ObservedObject var store: UsageStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var updates: UpdateController
    @ObservedObject var state: FloatingState

    var body: some View {
        // Put away or folded there is nothing to lay out or animate.
        if state.isOut {
            content
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { space in
                    Color.clear
                        .onAppear { state.onSize(space.size) }
                        .onChange(of: space.size) { state.onSize($0) }
                })
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .modifier(RoomColor(reach: 0))
        }
    }

    @ViewBuilder private var content: some View {
        if state.showSettings {
            SettingsScreen(store: store, settings: settings, updates: updates) { state.showSettings = false }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .frame(width: UsagePopover.width)
        } else {
            UsageScreen(store: store, settings: settings, updates: updates, width: Self.width, showHouse: settings.floatHouse, onDrag: state.onDrag, houseMoves: true,
                        figures: settings.floatRows ? nil : state) {
                HeaderButton("circle.lefthalf.filled", UIText.t("투명도", "Opacity"), on: state.adjusting) { state.adjusting.toggle() }
                HeaderButton(settings.floatHouse ? "house.fill" : "house", settings.floatHouse ? UIText.t("고양이 집 숨기기", "Hide the cat house") : UIText.t("고양이 집 보기", "Show the cat house")) {
                    settings.floatHouse.toggle()
                }
                if settings.floatRows {
                    HeaderButton("gearshape", UIText.t("설정, 공식 사용량, 종료", "Settings, official usage, quit")) { state.adjusting = false; state.showSettings = true }
                }
                HeaderButton("minus", UIText.t("한 줄로 접기", "Fold to one line")) { state.adjusting = false; settings.floatFolded = true }
                HeaderButton("menubar.arrow.up.rectangle", UIText.t("메뉴바로 넣기", "Back into the menu bar")) { state.adjusting = false; settings.floating = false }
            } below: {
                if state.adjusting {
                    HStack(spacing: 8) {
                        Slider(value: $settings.floatOpacity, in: AppSettings.opacities)
                            .controlSize(.mini)
                            .accessibilityLabel(UIText.t("투명도", "Opacity"))
                        Text("\(Int((settings.floatOpacity * 100).rounded()))%")
                            .font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 32, alignment: .trailing)
                    }
                }
            }
        }
    }
}

/// The color of the cat house behind everything. `reach` goes past the edges,
/// so a popover's arrow has it too.
private struct RoomColor: ViewModifier {
    let reach: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.background(Color(cgColor: HouseTheme(dark: colorScheme == .dark, look: .silhouette).tone(0)).padding(-reach))
    }
}

private struct HeaderButton: View {
    let symbol: String, help: String, on: Bool, busy: Bool, action: () -> Void

    init(_ symbol: String, _ help: String, on: Bool = false, busy: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol; self.help = help; self.on = on; self.busy = busy; self.action = action
    }

    var body: some View {
        Button(action: action) {
            // The same box for every symbol, so nothing shifts.
            Group {
                if busy { ProgressView().controlSize(.mini) } else { Image(systemName: symbol).font(.system(size: 12, weight: .medium)) }
            }
            .frame(width: 20, height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        .help(help)
        .accessibilityLabel(help)
    }
}

/// What a press on the title does: drag the window, or the popover out.
private struct DragHandle: NSViewRepresentable {
    let onDrag: (NSEvent) -> Void

    final class Handle: NSView {
        var onDrag: (NSEvent) -> Void = { _ in }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { onDrag(event) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.onDrag = onDrag }
}

/// What the menu bar would show, in the window. Drag to move, click for bars.
private struct FigureLine: View {
    @ObservedObject var state: FloatingState

    private struct Stand: NSViewRepresentable {
        let stand: FigureStand
        func makeNSView(context: Context) -> FigureStand { stand }
        func updateNSView(_ view: FigureStand, context: Context) {}
    }

    var body: some View {
        DragHandle(onDrag: state.onFigures)
            .overlay { Stand(stand: state.figures).allowsHitTesting(false) }
            .frame(width: state.figuresWidth, height: FigureStand.height)
            .help(UIText.t("눌러서 막대 펼치기, 끌어서 옮기기", "Click for the usage bars, drag to move"))
    }
}

/// One line for each limit, and the house on the same background: the house
/// is the picture, so the numbers keep small.
private struct UsageScreen<Buttons: View, Below: View>: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var updates: UpdateController
    let width: CGFloat
    let showHouse: Bool
    let onDrag: (NSEvent) -> Void
    var houseMoves = false
    /// Set: one line of the menu bar's figures instead of the bars.
    var figures: FloatingState?
    var canFold: Bool { houseMoves }
    @ViewBuilder let buttons: Buttons
    @ViewBuilder let below: Below

    var body: some View {
        let margin: CGFloat = width < 340 ? 14 : 18
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if let figures, store.visibleProviders.count > 2 {
                    // Three take the whole width; the buttons go below.
                    HStack(spacing: 5) {
                        FigureLine(state: figures)
                        HeaderButton("chevron.down", UIText.t("사용량 막대 펼치기", "Show the usage bars")) { settings.floatRows = true }
                    }
                }
                HStack(spacing: 5) {
                    if let figures {
                        if store.visibleProviders.count < 3 {
                            FigureLine(state: figures)
                            HeaderButton("chevron.down", UIText.t("사용량 막대 펼치기", "Show the usage bars")) { settings.floatRows = true }
                        }
                        Spacer(minLength: 0)
                    } else {
                        DragHandle(onDrag: onDrag)
                            .overlay(alignment: .leading) {
                                Text(UIText.t("남은 사용량", "Usage left"))
                                    .font(.system(size: width < 340 ? 13 : 14, weight: .bold))
                                    .allowsHitTesting(false)
                            }
                            .frame(height: 20)
                        if canFold {
                            HeaderButton("chevron.up", UIText.t("막대 접기: 고양이와 숫자만", "Fold the bars: just the cats and numbers")) { settings.floatRows = false }
                        }
                    }
                    buttons
                }
                below

                if let note = store.refreshNote {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if figures == nil {
                    ForEach(settings.services, id: \.self) { provider in
                        ServiceLimits(store: store, provider: provider)
                    }
                }

                let saved = figures == nil ? savedNotes : []
                if !saved.isEmpty {
                    Text(saved.joined(separator: "  ·  "))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                UpdateBanner(updates: updates)
            }
            .padding(.horizontal, margin)
            .padding(.top, margin - 5)
            .padding(.bottom, showHouse ? 4 : margin - 2)

            if showHouse {
                HouseView(sessions: store.houseSessions, kinds: settings.houseKinds,
                          look: settings.menuBarStyle.runnerLook ?? .silhouette, still: reduceMotion, easy: store.takesItEasy, width: width, onDrag: houseMoves ? onDrag : nil, onShow: { store.houseShown() })
            }
        }
        .frame(width: width)
    }

    private var reduceMotion: Bool { settings.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// "Claude 9분 전 저장" for values that are not live.
    private var savedNotes: [String] {
        settings.services.compactMap { provider in
            guard let snapshot = store.state(for: provider).snapshot,
                  let freshness = store.freshness(for: provider), freshness != .live else { return nil }
            return UIText.t("\(provider.displayName) \(UIText.age(since: snapshot.observedAt, now: store.now)) 저장", "\(provider.displayName) saved \(UIText.age(since: snapshot.observedAt, now: store.now))")
        }
    }
}

extension UsageScreen where Below == EmptyView {
    init(store: UsageStore, settings: AppSettings, updates: UpdateController, width: CGFloat, showHouse: Bool, onDrag: @escaping (NSEvent) -> Void,
         @ViewBuilder buttons: () -> Buttons) {
        self.init(store: store, settings: settings, updates: updates, width: width, showHouse: showHouse, onDrag: onDrag, buttons: buttons, below: { EmptyView() })
    }
}

// MARK: - Main screen

/// One service: a line per limit. Clicking them shows the rest.
struct ServiceLimits: View {
    @ObservedObject var store: UsageStore
    let provider: Provider
    @State private var expanded = false

    var body: some View {
        let state = store.state(for: provider), freshness = store.freshness(for: provider) ?? .stale
        let all = state.snapshot.map { UsageDisplay.headlineLines(for: $0, freshness: freshness, now: store.now) } ?? []
        // A limit the plan does not have needs no line.
        let lines = all.filter { !$0.isUnlimited }
        let doubled = provider == .claude ? store.doubleUsageEnd.flatMap { $0 > store.now ? $0 : nil } : nil

        VStack(alignment: .leading, spacing: 7) {
            if !lines.isEmpty {
                Button { Disclosure<EmptyView>.toggle($expanded) } label: {
                    VStack(spacing: 7) {
                        ForEach(lines.indices, id: \.self) { LimitLine(provider: provider, line: lines[$0], now: store.now, doubledUntil: doubled) }
                        ForEach(modelWindows, id: \.self) { window in
                            LimitLine(provider: provider, line: UsageDisplay.line(for: window, freshness: freshness, now: store.now, assumesReset: provider == .antigravity), now: store.now, model: window.modelName)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(unlimitedNote(all) ?? UIText.t("눌러서 자세히 보기", "Click for details"))
            } else if state.snapshot == nil, !state.needsSetup {
                Text(UIText.t("\(provider.displayName): 값을 기다리는 중이에요.", "\(provider.displayName): waiting for a value."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            if expanded, let snapshot = state.snapshot {
                VStack(alignment: .leading, spacing: 6) {
                    if let note = unlimitedNote(all) { Text(note).font(.caption2).foregroundStyle(.secondary) }
                    ForEach(snapshot.extraWindows.filter { $0.isNamedModelLimit && !modelWindows.contains($0) }, id: \.self) { window in
                        CompactUsageRow(window: window, line: UsageDisplay.line(for: window, freshness: freshness, now: store.now), now: store.now)
                    }
                    ForEach(snapshot.credits, id: \.self) { CreditRow(credit: $0, now: store.now) }
                    ForEach(snapshot.notes, id: \.self) { Text($0).font(.caption2).foregroundStyle(.secondary) }
                    SourceLine(snapshot: snapshot, state: state, now: store.now)
                }
                .padding(.leading, 10)
            }

            if let warning = state.warning {
                Label(UIText.message(warning), systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ConnectionView(store: store, provider: provider, state: state)
            if provider == .claude { RenewHint(store: store, settings: store.settings, connection: state.connection) }
        }
    }

    private func unlimitedNote(_ lines: [DisplayLine]) -> String? {
        lines.contains(where: \.isUnlimited) ? UIText.t("이 요금제는 5시간 한도가 없고 주간 한도만 있어요", "This plan has no five-hour limit, only a weekly one") : nil
    }

    /// Claude's per-model limits (Fable) show without a click, and so do the
    /// other models' limits in Antigravity. Codex names are too long for a
    /// line, so those stay in the details.
    private var modelWindows: [UsageWindow] {
        guard provider != .codex else { return [] }
        return store.state(for: provider).snapshot?.extraWindows.filter(\.isNamedModelLimit) ?? []
    }
}

/// `Claude 주간  ━━━━━━──  69%  목 19:00`
struct LimitLine: View {
    let provider: Provider
    let line: DisplayLine
    let now: Date
    var doubledUntil: Date?
    /// A per-model limit: thinner, a detail of the weekly one.
    var model: String?

    var body: some View {
        let minor = model != nil
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                Text(model ?? "\(UIText.service(provider)) \(UIText.windowLabel(line.label))")
                    .font(.system(size: minor ? 10 : 12, weight: minor ? .regular : .medium))
                    .foregroundStyle(minor ? .secondary : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .layoutPriority(1)
                if doubledUntil != nil { Text("2x").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.blue).fixedSize() }
            }
            // Wide enough for "Claude 주간 2x" and "코덱스 5시간".
            .frame(width: 88, alignment: .leading)
            ZStack(alignment: .leading) {
                GeometryReader { space in
                    let left = line.isPaused ? 0 : CGFloat(line.remainingPercent ?? 0) / 100
                    Capsule().fill(Color.primary.opacity(0.12))
                    Capsule().fill(color.opacity(minor ? 0.65 : 1)).frame(width: left > 0 ? max(space.size.height, space.size.width * left) : 0)
                }
            }
            .frame(height: minor ? 2.5 : 5.5)
            Text(percent)
                .font(.system(size: minor ? 10 : 13, weight: minor ? .regular : .bold))
                .monospacedDigit()
                .foregroundStyle(minor ? AnyShapeStyle(.secondary) : line.level == .warning || line.level == .critical ? AnyShapeStyle(color) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .frame(width: 42, alignment: .trailing)
            Text(minor ? "" : reset)
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 58, alignment: .trailing)
        }
        // Text that may shrink to its width must not shrink when the window
        // is a fraction of a point short.
        .fixedSize(horizontal: false, vertical: true)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(provider.displayName) \(model ?? UIText.windowLabel(line.label)): \(line.isPaused ? percent : UIText.t("\(percent) 남음", "\(percent) left"))")
    }

    /// The service's color while there is enough; then the warning colors.
    private var color: Color {
        switch line.level {
        case .good: return Color(nsColor: HouseWords.color(provider))
        case .warning, .critical: return UsageColors.swiftUI(line.level)
        case .stale: return .secondary
        }
    }

    private var percent: String {
        if line.isPaused { return UIText.t("쉼", "Paused") }
        guard let remaining = line.remainingPercent else { return "—" }
        return (line.isApproximate ? "~" : "") + "\(remaining)%"
    }

    private var reset: String {
        if line.isPaused { return "" }
        if line.isResetPassed && line.remainingPercent == nil { return UIText.t("확인 중", "confirming") }
        return line.resetsAt.map { UIText.resetTime($0, now: now) } ?? ""
    }

    private var help: String {
        var parts = [line.resetsAt.map { UIText.t("\(UIText.resetTime($0, now: now))에 다시 차요", "Refills \(UIText.resetTime($0, now: now))") }].compactMap { $0 }
        if doubledUntil != nil { parts.append(UIText.t("이벤트 중이라 사용량이 절반만 계산돼요", "Usage counts half during Claude's offer")) }
        return parts.joined(separator: "\n")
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
                Text(UIText.t(next.timeIntervalSince(now) < 60 ? "곧 다시 확인" : "\(UIText.duration(next.timeIntervalSince(now))) 뒤 다시 확인", "Next check in \(UIText.duration(next.timeIntervalSince(now)))"))
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.middle)
    }

    private var sourceText: String {
        var parts = [UIText.t("출처: \(snapshot.source.displayName)", "Source: \(snapshot.source.displayName)"), UIText.age(since: snapshot.observedAt, now: now)]
        if !snapshot.source.isActiveAccountQuery || snapshot.source == .antigravityStatusline { parts.append(UIText.t("이 Mac만", "this Mac only")) }
        if let plan = snapshot.planName, !plan.isEmpty { parts.append(plan) }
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
        case .antigravityNotInstalled:
            Button(UIText.t("설치 안내 열기 ↗", "How to install ↗")) { NSWorkspace.shared.open(URL(string: "https://antigravity.google/docs/cli")!) }
            Button(UIText.t("다시 시도", "Retry")) { store.kick(.antigravity) }
        case .antigravityNotConnected:
            Button(UIText.t("Antigravity 연결", "Connect Antigravity")) { store.connectAntigravity() }
                .buttonStyle(.borderedProminent)
                .help(UIText.t("Antigravity CLI 설정의 상태줄에 이 앱을 연결해요. 로그인 정보는 읽지 않아요. 쓰던 상태줄은 그대로 보이고, 연결을 끊으면 원래대로 돌아가요.",
                               "Adds this app to the statusline in the Antigravity CLI's settings. No login is read. A statusline of your own keeps showing and comes back when you disconnect."))
        case .antigravityNoValue:
            EmptyView()
        }
    }
}

/// Small, until it is switched on or closed: without renewal the usage stops
/// whenever Claude Code has not been opened for some hours.
struct RenewHint: View {
    let store: UsageStore
    @ObservedObject var settings: AppSettings
    let connection: ConnectionState

    var body: some View {
        if settings.claudeConnected, !settings.claudeAutoRefresh, settings.renewHint, !isConnecting {
            let tip = UIText.t("로그인이 만료되면 앱이 갱신하고 Claude Code에도 저장해요.", "When the login expires, the app renews it and saves it for Claude Code too.")
            let hide = UIText.t("이 안내 숨기기", "Hide this hint")
            HStack(spacing: 7) {
                Text(UIText.t("로그인 자동 갱신이 꺼져 있어요", "Automatic login renewal is off"))
                    .foregroundStyle(.secondary)
                    .help(tip)
                Button(UIText.t("켜기", "Turn on")) { store.setClaudeAutoRefresh(true) }
                    .buttonStyle(.link)
                    .help(tip)
                Spacer(minLength: 0)
                Button { settings.renewHint = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 7.5, weight: .semibold))
                        .frame(width: 16, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(hide)
                .accessibilityLabel(hide)
            }
            .font(.system(size: 10))
            .lineLimit(1)
        }
    }

    private var isConnecting: Bool {
        if case .connecting = connection { return true }
        return false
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

/// Everything people actually change is on one screen: the look and the
/// animals as pictures to click, then four switches. The rest is folded away.
struct SettingsScreen: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var updates: UpdateController
    let onBack: () -> Void
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var bridgeInstalled = false
    @State private var antigravityConnected = false
    @State private var message: String?
    @State private var showMore = UserDefaults.standard.bool(forKey: "HMUOpenAdvanced")

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                Text(UIText.t("설정", "Settings")).font(.system(size: 13, weight: .bold))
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

            ServicePicker(settings: settings)
            StylePicker(settings: settings)
            if settings.menuBarStyle.hasCharacters {
                VStack(spacing: 6) {
                    ForEach(settings.services, id: \.self) { AnimalPicker(settings: settings, provider: $0) }
                }
            }

            VStack(spacing: 0) {
                if settings.menuBarStyle.hasCharacters {
                    SwitchRow("number", UIText.t("남은 % 숫자", "Percentages"), isOn: $settings.palNumbers)
                        .help(UIText.t("메뉴바에서 둘이면 양쪽 끝에, 셋이면 저마다 오른쪽에 보여요.", "In the menu bar, on both ends of two, and behind each of three."))
                } else {
                    SwitchRow("arrow.down.right.and.arrow.up.left", UIText.t("작게 표시", "Compact"), isOn: Binding(
                        get: { settings.menuBarSize == .compact },
                        set: { settings.menuBarSize = $0 ? .compact : .auto }
                    ))
                    .help(UIText.t("끄면 자리가 모자랄 때만 자동으로 작아져요.", "When off, it shrinks only when the menu bar runs out of room."))
                }
                SwitchRow("house", UIText.t("고양이 집", "Cat house"), isOn: settings.floating ? $settings.floatHouse : $settings.showHouse)
                    .help(HouseWords.hint)
                SwitchRow("macwindow", UIText.t("창으로 띄우기", "Floating window"), isOn: $settings.floating)
                    .help(UIText.t("메뉴바에는 아이콘만 남고, 사용량은 항상 위에 뜨는 창에 보여요.", "The usage moves to a window that stays on top; the menu bar keeps an icon."))
                SwitchRow("power", UIText.t("로그인할 때 켜기", "Open at login"), isOn: Binding(get: { launchAtLogin }, set: { setLaunchAtLogin($0) }))
                SwitchRow("arrow.down.circle", UIText.t("자동 업데이트", "Update automatically"), isOn: $settings.autoUpdate, last: true)
                    .help(UIText.t("새 버전을 받아 확인한 뒤 설치하고 다시 열어요. 팝오버가 열려 있을 땐 기다려요.",
                                   "Downloads, verifies and installs new versions, then reopens. Waits while the popover is open."))
            }
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.05)))

            if let message {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Disclosure(UIText.t("고급", "Advanced"), open: $showMore) { advanced }

            HStack(spacing: 12) {
                Text(UIText.t("공식 사용량", "Official usage"))
                ForEach(settings.services, id: \.self) { provider in
                    Button(provider.displayName) { NSWorkspace.shared.open(provider.usageURL) }.buttonStyle(.link)
                }
                Spacer()
                Button(UIText.t("종료", "Quit")) { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.borderless)
                    .keyboardShortcut("q", modifiers: .command)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .onAppear {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            bridgeInstalled = store.bridge.isInstalled
            antigravityConnected = store.antigravity.isInstalled
        }
    }

    @ViewBuilder private var advanced: some View {
        VStack(alignment: .leading, spacing: 10) {
            if settings.menuBarStyle.hasCharacters || settings.showHouse || settings.floating {
                Toggle(isOn: $settings.reduceMotion) {
                    Text(UIText.t("움직임 줄이기", "Reduce motion")).font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.small)
                if !settings.reduceMotion {
                    Toggle(isOn: $settings.easeWhenBusy) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(UIText.t("바쁠 때만 줄이기", "Ease off when busy")).font(.system(size: 12))
                            Text(store.takesItEasy ? UIText.t("지금 줄이는 중이에요", "Easing off right now")
                                 : UIText.t("Mac이 바쁘거나 저전력 모드면 덜 부드럽게", "Fewer frames while the Mac is busy or in Low Power Mode"))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch).controlSize(.small)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: Binding(get: { bridgeInstalled }, set: { setBridge($0) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(UIText.t("Claude Code statusline 힌트", "Claude Code statusline hint"))
                        Text(UIText.t("이 Mac에서 Claude Code를 쓸 때 바로 갱신", "Instant updates while Claude Code runs on this Mac")).font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.small)
                if settings.claudeConnected {
                    Toggle(isOn: Binding(get: { settings.claudeAutoRefresh }, set: { store.setClaudeAutoRefresh($0) })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(UIText.t("Claude 로그인 자동 갱신", "Renew Claude login automatically"))
                            Text(UIText.t("갱신한 로그인을 Claude Code에도 저장", "Saves the renewed login back for Claude Code")).font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch).controlSize(.small)
                    Button(UIText.t("Claude 연결 끊기", "Disconnect Claude")) { store.disconnectClaude() }
                        .buttonStyle(.link)
                } else {
                    Button(UIText.t("Claude 연결", "Connect Claude")) { store.connectClaude() }
                }
                if antigravityConnected {
                    Button(UIText.t("Antigravity 연결 끊기", "Disconnect Antigravity")) {
                        do { try store.setAntigravity(connected: false); message = nil } catch { message = error.localizedDescription }
                        antigravityConnected = store.antigravity.isInstalled
                    }
                    .buttonStyle(.link)
                }
                Button(UIText.t("codex 위치 지정…", "Locate codex…")) { CodexLocator.choose(store: store) }
                    .buttonStyle(.link)
            }
            .font(.system(size: 12))
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(UIText.t("버전 \(AppInfo.version)", "Version \(AppInfo.version)"))
                    Button(UIText.t("업데이트 확인", "Check for updates")) { updates.check(manual: true) }
                        .buttonStyle(.link)
                }
                if let line = UpdateBanner.statusLine(updates.status) {
                    Text(line)
                }
                ForEach(settings.services, id: \.self) { provider in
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

/// The menu bar styles as pictures.
struct StylePicker: View {
    @ObservedObject var settings: AppSettings
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 6) {
            ForEach([MenuBarStyle.silhouette, .line, .pals, .bars]) { style in
                PictureButton(title: UIText.title(style), chosen: settings.menuBarStyle == style) { settings.menuBarStyle = style } picture: { picture(style) }
            }
        }
    }

    @ViewBuilder private func picture(_ style: MenuBarStyle) -> some View {
        let dark = colorScheme == .dark, mood = PalMood(session: 100, weekly: 70)
        if let look = style.runnerLook {
            Image(nsImage: RunnerImage.make(settings.claudeRunner, look: look, provider: .claude, mood: mood, stale: false, dark: dark))
        } else if style == .pals {
            Image(nsImage: PalImage.make(settings.claudePal, provider: .claude, mood: PalMood(session: 78, weekly: 60), stale: false, dark: dark))
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach([26, 17] as [CGFloat], id: \.self) { width in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.2)).frame(width: 32, height: 4)
                        Capsule().fill(Color.green).frame(width: width, height: 4)
                    }
                }
            }
        }
    }
}

/// One service's animals, side by side.
/// Which services to show, as buttons to press in and out.
struct ServicePicker: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Provider.allCases, id: \.self) { provider in
                let shown = settings.services.contains(provider), last = shown && settings.services.count == 1
                Button { settings.setService(provider, shown: !shown) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: shown ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 11))
                            .foregroundStyle(shown ? AnyShapeStyle(Color(nsColor: HouseWords.color(provider))) : AnyShapeStyle(.tertiary))
                        Text(provider.displayName)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(shown ? .primary : .secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(shown ? 0.09 : 0.04)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(last ? UIText.t("하나는 남아 있어야 해요", "One has to stay")
                      : shown ? UIText.t("\(provider.displayName) 숨기기", "Hide \(provider.displayName)") : UIText.t("\(provider.displayName) 보이기", "Show \(provider.displayName)"))
                .accessibilityAddTraits(shown ? .isSelected : [])
            }
        }
    }
}

struct AnimalPicker: View {
    @ObservedObject var settings: AppSettings
    let provider: Provider
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark, mood = PalMood(session: 100, weekly: 100)
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Circle().fill(Color(nsColor: HouseWords.color(provider))).frame(width: 6, height: 6)
                Text(provider.displayName).font(.system(size: 12, weight: .medium))
                Spacer(minLength: 0)
            }
            .frame(width: settings.services.contains(.antigravity) ? 82 : 66)
            if let look = settings.menuBarStyle.runnerLook {
                ForEach(RunnerKind.allCases) { kind in
                    PictureButton(title: UIText.title(kind), chosen: settings.runner(for: provider) == kind, small: true) {
                        settings.setRunner(kind, for: provider)
                    } picture: {
                        Image(nsImage: RunnerImage.make(kind, look: look, provider: provider, mood: mood, stale: false, dark: dark))
                    }
                }
            } else {
                ForEach(PalKind.allCases) { kind in
                    PictureButton(title: UIText.title(kind), chosen: settings.pal(for: provider) == kind, small: true) {
                        settings.setPal(kind, for: provider)
                    } picture: {
                        Image(nsImage: PalImage.make(kind, provider: provider, mood: PalMood(session: 78, weekly: 60), stale: false, dark: dark))
                    }
                }
            }
        }
    }
}

struct PictureButton<Picture: View>: View {
    let title: String
    let chosen: Bool
    var small = false
    let action: () -> Void
    @ViewBuilder let picture: () -> Picture
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                picture().frame(height: small ? 26 : 30)
                if !small { Text(title).font(.system(size: 10, weight: chosen ? .bold : .regular)).lineLimit(1).minimumScaleFactor(0.8) }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, small ? 4 : 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(chosen ? 0.12 : hovering ? 0.09 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(chosen ? Color.accentColor : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

struct SwitchRow: View {
    let symbol: String
    let title: String
    @Binding var isOn: Bool
    let last: Bool

    init(_ symbol: String, _ title: String, isOn: Binding<Bool>, last: Bool = false) {
        self.symbol = symbol; self.title = title; self._isOn = isOn; self.last = last
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 18)
                Text(title).font(.system(size: 12))
                Spacer()
                Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            .frame(minHeight: 32)
            .padding(.horizontal, 10)
            if !last { Divider().padding(.leading, 37) }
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

    static func service(_ provider: Provider) -> String { provider == .codex ? t("코덱스", "Codex") : provider.displayName }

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
            // The Korean template puts the day in brackets.
            if korean { formatter.dateFormat = "EEE HH:mm" } else { formatter.setLocalizedDateFormatFromTemplate("EEEHHmm") }
        } else {
            formatter.setLocalizedDateFormatFromTemplate("Md")
        }
        return formatter.string(from: date)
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
        "Antigravity CLI (agy) has not run on this Mac yet.": "이 Mac에서 Antigravity CLI(agy)를 쓴 적이 없어요.",
        "Connect to get the limits from the Antigravity CLI while you use it.": "연결하면 Antigravity CLI를 쓸 때 사용량을 받아와요.",
        "Connected. Use the Antigravity CLI once and its limits appear.": "연결됐어요. Antigravity CLI(agy)를 한 번 쓰면 사용량이 나와요.",
    ]

    static func activity(_ level: Int) -> String {
        let index = max(0, min(2, level))
        return korean ? ["쉬는 중", "일하는 중", "바쁨"][index] : ["resting", "working", "busy"][index]
    }
}
