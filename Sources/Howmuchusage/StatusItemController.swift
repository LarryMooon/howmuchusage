import AppKit
import Combine
import os
import SwiftUI
import UsageCore

@MainActor
final class StatusItemController: NSObject {
    private let store: UsageStore
    private let statusItem: NSStatusItem
    private let statusView: UsageStatusView
    private let palView: PalStatusView
    private let pals = PalAnimator()
    private var palTimer: Timer?
    private var palTimerInterval: TimeInterval = 0
    private var screensAsleep = false
    /// Why nobody can be watching the pals right now; nil while they may be seen.
    private var unseen: String?
    private let popover = NSPopover()
    private var cancellables = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []

    // Auto size: full bars when they fit, numbers only when macOS hides the item.
    private var autoCompact = false
    private var lastDowngradeAt: Date?
    private var lastUpgradeAt: Date?
    private var failedUpgrades = 0
    private var fitTimer: Timer?
    private var fallbackPanel: NSPanel?
    private var lastLoggedFit: String?
    private let log = Logger(subsystem: "com.larrymoon.howmuchusage", category: "menubar")

    private let updates: UpdateController

    init(store: UsageStore, updates: UpdateController) {
        self.store = store
        self.updates = updates
        statusItem = NSStatusBar.system.statusItem(withLength: UsageStatusView.width(forBlocks: 2))
        statusView = UsageStatusView(frame: NSRect(x: 0, y: 0, width: UsageStatusView.width(forBlocks: 2), height: NSStatusBar.system.thickness))
        palView = PalStatusView(frame: statusView.frame)
        super.init()

        statusView.onClick = { [weak self] in self?.togglePopover() }
        palView.onClick = { [weak self] in self?.togglePopover() }
        if let button = statusItem.button {
            button.title = ""
            button.image = nil
            for view in [statusView, palView] as [NSView] {
                button.addSubview(view)
                view.frame = button.bounds
                view.autoresizingMask = [.width, .height]
            }
        }

        popover.behavior = .transient
        let hosting = NSHostingController(rootView: UsagePopover(store: store, settings: store.settings, updates: updates))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting

        store.objectWillChange
            .merge(with: store.settings.objectWillChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                // objectWillChange fires before the change lands.
                DispatchQueue.main.async { self?.render() }
            }
            .store(in: &cancellables)
        render()
        startFitMonitoring()
    }

    // MARK: - Auto size

    private var isCompact: Bool {
        // Pals are already smaller than the compact numbers.
        if store.settings.menuBarStyle == .pals { return false }
        switch store.settings.menuBarSize {
        case .full: return false
        case .compact: return true
        case .auto: return autoCompact
        }
    }

    private func startFitMonitoring() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.checkFit(); self?.checkSeen() }
        })
        // Another app coming forward changes how much menu bar space is left.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                // Let the new app's menus settle before trying full size.
                try? await Task.sleep(nanoseconds: 400_000_000)
                self?.tryFullSize()
            }
        })
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tryFullSize(force: true) }
        })
        // Occlusion notifications are not guaranteed for status items; poll lightly as a backstop.
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkFit(); self?.checkSeen() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        fitTimer = timer
        observeScreenSleep()
    }

    /// True when macOS left the item off the visible menu bar for lack of room.
    private var isHiddenForSpace: Bool {
        guard NSMenu.menuBarVisible(), let window = statusItem.button?.window else { return false }
        let frame = window.frame
        var reason: String?
        if !window.isVisible {
            reason = "window not visible"
        } else if !window.occlusionState.contains(.visible) {
            reason = "occluded"
        } else if let screen = window.screen ?? NSScreen.main {
            if !screen.frame.intersects(frame) {
                reason = "off screen"
            } else if let right = Self.rightOfNotch(on: screen), frame.minX < right.minX - 1 {
                // On notched Macs only items right of the notch are shown.
                reason = "left of notch area (minX \(Int(frame.minX)) < \(Int(right.minX)))"
            }
        }
        let summary = "frame=\(Int(frame.minX)),\(Int(frame.minY)) w=\(Int(frame.width)) compact=\(isCompact) hidden=\(reason ?? "no")"
        if summary != lastLoggedFit {
            lastLoggedFit = summary
            log.notice("fit: \(summary, privacy: .public)")
        }
        return reason != nil
    }

    /// The visible menu bar area to the right of the camera notch, in global
    /// coordinates, or nil on screens without a notch.
    private static func rightOfNotch(on screen: NSScreen) -> NSRect? {
        guard #available(macOS 12.0, *), let area = screen.auxiliaryTopRightArea, area.width > 0 else { return nil }
        // Documented relative to the screen; convert when it is not already global.
        if area.minX >= screen.frame.minX, area.maxX <= screen.frame.maxX + 1 { return area }
        return area.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
    }

    private func checkFit() {
        guard store.settings.menuBarSize == .auto, !autoCompact else { return }
        let now = Date()
        if isHiddenForSpace {
            // Hidden again right after trying full size: wait longer next time.
            if let lastUpgradeAt, now.timeIntervalSince(lastUpgradeAt) < 5 {
                failedUpgrades = min(failedUpgrades + 1, 5)
            }
            autoCompact = true
            lastDowngradeAt = now
            lastUpgradeAt = nil
            render()
        } else if let lastUpgradeAt, now.timeIntervalSince(lastUpgradeAt) > 5 {
            // Full size stayed visible: the space is really there.
            failedUpgrades = 0
            self.lastUpgradeAt = nil
        }
    }

    private func tryFullSize(force: Bool = false) {
        guard store.settings.menuBarSize == .auto, autoCompact else { return }
        let cooldown = force ? 0 : 20 * pow(2, Double(failedUpgrades))
        if let lastDowngradeAt, Date().timeIntervalSince(lastDowngradeAt) < cooldown { return }
        autoCompact = false
        lastUpgradeAt = Date()
        render()
        // If it does not fit, the next check shrinks it back within a moment.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.checkFit() }
    }

    func showPopover() {
        guard let button = statusItem.button, !popover.isShown else { return }
        if isHiddenForSpace {
            // Relaunching the app is the way back when macOS hides the item:
            // shrink it and show the same controls in a window instead.
            if store.settings.menuBarSize == .auto, !autoCompact {
                autoCompact = true
                lastDowngradeAt = Date()
                render()
            }
            showFallbackPanel()
            return
        }
        store.popoverOpened()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    private func showFallbackPanel() {
        store.popoverOpened()
        let panel: NSPanel
        if let existing = fallbackPanel {
            panel = existing
        } else {
            panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 320, height: 600),
                styleMask: [.titled, .closable, .utilityWindow],
                backing: .buffered,
                defer: true
            )
            panel.title = "Howmuchusage"
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            let hosting = NSHostingController(rootView: UsagePopover(store: store, settings: store.settings, updates: updates))
            hosting.sizingOptions = [.preferredContentSize]
            panel.contentViewController = hosting
            fallbackPanel = panel
        }
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            panel.layoutIfNeeded()
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: visible.maxX - size.width - 12, y: visible.maxY - size.height - 8))
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    /// True while the popover or its fallback window is on screen.
    var isShowingUsage: Bool { popover.isShown || fallbackPanel?.isVisible == true }

    func showPopoverSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.showPopover() }
    }

    private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func render() {
        let summary = tooltip()
        statusItem.button?.toolTip = summary
        // The item is drawn by hand, so without this VoiceOver has nothing to read.
        statusItem.button?.setAccessibilityLabel("Howmuchusage. " + summary.replacingOccurrences(of: "\n", with: ". "))

        let usePals = store.settings.menuBarStyle == .pals
        statusView.isHidden = usePals
        palView.isHidden = !usePals
        if usePals {
            renderPals()
            return
        }
        stopPalTimer()
        let now = store.now
        let blocks = store.visibleProviders.map { provider -> UsageStatusView.Block in
            let state = store.state(for: provider)
            guard let snapshot = state.snapshot, let freshness = store.freshness(for: provider) else {
                return UsageStatusView.Block(tag: provider.shortTag, rows: [nil, nil])
            }
            let lines = UsageDisplay.headlineLines(for: snapshot, freshness: freshness, now: now)
            if snapshot.session != nil || snapshot.weekly != nil {
                let session = lines.count == 1 && snapshot.session == nil ? nil : lines.first
                return UsageStatusView.Block(tag: provider.shortTag, rows: [session, snapshot.weekly == nil ? nil : lines.last])
            }
            // A plan without 5h/1w windows (Codex Free: one 30-day window)
            // shows what it has; an unused row stays blank instead of `1w --`.
            guard !lines.isEmpty else {
                return UsageStatusView.Block(tag: provider.shortTag, rows: [nil, nil])
            }
            let rows: [DisplayLine?] = [lines[0], lines.count > 1 ? lines[1] : nil]
            return UsageStatusView.Block(tag: provider.shortTag, rows: rows, placeholders: ["", ""])
        }

        let compact = isCompact
        let width = UsageStatusView.width(forBlocks: blocks.count, compact: compact)
        if statusItem.length != width { statusItem.length = width }
        statusView.compact = compact
        statusView.blocks = blocks
    }

    // MARK: - Pixel pals

    private func renderPals() {
        let providers = store.visibleProviders
        pals.still = reduceMotion
        pals.update(providers.map { provider in
            let (mood, stale) = store.palMood(for: provider)
            return PalAnimator.Pal(provider: provider, kind: store.settings.pal(for: provider), mood: mood, stale: stale)
        })
        // Optional numbers sit outside the pair: Claude's on the left, Codex's on the right.
        let showNumbers = store.settings.palNumbers
        palView.numbers = showNumbers ? Dictionary(uniqueKeysWithValues: providers.map { ($0, palNumbers(for: $0)) }) : [:]
        palView.numbersLeft = showNumbers && providers.contains(.claude)
        palView.numbersRight = showNumbers && providers.contains(.codex)
        let digits = CGFloat((palView.numbersLeft ? 1 : 0) + (palView.numbersRight ? 1 : 0)) * PalStatusView.numbersWidth
        let width = CGFloat(PixelPals.pairWidth(count: providers.count) + 4) + digits
        if statusItem.length != width { statusItem.length = width }
        drawPals()
        schedulePalTimer()
    }

    /// Top: 5 hours, bottom: week, in the colors the bars use.
    private func palNumbers(for provider: Provider) -> [PalStatusView.Number] {
        guard let snapshot = store.state(for: provider).snapshot, let freshness = store.freshness(for: provider) else {
            return [.init(text: "--", level: .stale), .init(text: "--", level: .stale)]
        }
        return PalMood.slots(snapshot, freshness: freshness, now: store.now).map { row in
            guard let line = row else { return .init(text: "", level: .stale) }
            if line.isPaused { return .init(text: "Ⅱ", level: .critical) }
            return .init(text: line.percentText, level: line.level)
        }
    }

    private func drawPals() {
        palView.content = pals.content(now: Date())
    }

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || store.settings.reduceMotion
    }

    private func schedulePalTimer() {
        guard !reduceMotion else {
            pals.still = true
            stopPalTimer()
            return
        }
        pals.still = false
        // Nobody is watching: hold the current frame until the screen is back.
        guard !screensAsleep, unseen == nil else {
            stopPalTimer()
            return
        }
        let interval = pals.tickInterval
        guard palTimer == nil || abs(interval - palTimerInterval) > 0.001 else { return }
        stopPalTimer()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.pals.tick(now: Date()) { self.drawPals() }
                if abs(self.pals.tickInterval - self.palTimerInterval) > 0.001 { self.schedulePalTimer() }
            }
        }
        timer.tolerance = interval * 0.1
        RunLoop.main.add(timer, forMode: .common)
        palTimer = timer
        palTimerInterval = interval
    }

    /// Without keyboard or mouse for this long, nobody is at the Mac. Also
    /// catches a display dimmed to black, which macOS still reports as on.
    /// `-HMUIdlePause <seconds>` shortens it for a check.
    private static let unattendedAfter: TimeInterval = {
        let override = UserDefaults.standard.double(forKey: "HMUIdlePause")
        return override > 0 ? override : 600
    }()

    private func checkSeen() {
        guard let window = statusItem.button?.window else { return }
        var reason: String?
        // A full-screen app hides the menu bar. With more displays a copy may
        // still be in view, and only this window reports its state.
        if NSScreen.screens.count == 1, !window.occlusionState.contains(.visible) {
            reason = "covered"
        } else if let any = CGEventType(rawValue: ~0),
                  CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any) > Self.unattendedAfter {
            reason = "no input"
        }
        guard reason != unseen else { return }
        unseen = reason
        log.notice("pals: \(reason.map { "still, " + $0 } ?? "moving", privacy: .public)")
        render()
    }

    private func observeScreenSleep() {
        let center = NSWorkspace.shared.notificationCenter
        for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.screensAsleep = asleep
                    self?.render()
                }
            })
        }
    }

    private func stopPalTimer() {
        palTimer?.invalidate()
        palTimer = nil
        palTimerInterval = 0
    }

    /// Same values the menu bar draws: a window whose reset has passed reads
    /// "unknown" here too, never the percentage from before the reset.
    private func tooltip() -> String {
        let now = store.now
        return store.visibleProviders.map { provider in
            let state = store.state(for: provider)
            guard let snapshot = state.snapshot, let freshness = store.freshness(for: provider) else {
                return "\(provider.displayName): not connected"
            }
            let lines = UsageDisplay.headlineLines(for: snapshot, freshness: freshness, now: now)
                .map { line in
                    "\(line.label) \(line.detailText)"
                }
                .joined(separator: ", ")
            return "\(provider.displayName): \(lines) · \(UsageFormat.age(since: snapshot.observedAt, now: now))"
        }
        .joined(separator: "\n")
    }
}

/// Draws the original two-row battery layout, once per provider:
/// `CL  5h [====  ] 64%`
///     `1w [======] 80%`
final class UsageStatusView: NSView {
    struct Block: Equatable {
        let tag: String
        /// Session row, weekly row. `nil` draws the placeholder with `--`.
        let rows: [DisplayLine?]
        /// Labels for missing rows; an empty one leaves the row blank.
        var placeholders: [String] = ["5h", "1w"]
    }

    static let tagWidth: CGFloat = 13
    static let rowsWidth: CGFloat = 84
    static let compactRowsWidth: CGFloat = 22
    static let blockGap: CGFloat = 5

    static func width(forBlocks count: Int, compact: Bool = false) -> CGFloat {
        let blocks = CGFloat(max(1, count))
        let rows = compact ? compactRowsWidth : rowsWidth
        return blocks * (tagWidth + rows) + (blocks - 1) * blockGap + 2
    }

    var blocks: [Block] = [] {
        didSet { if blocks != oldValue { needsDisplay = true } }
    }

    /// Numbers only (no labels or bars) to save menu bar space.
    var compact = false {
        didSet { if compact != oldValue { needsDisplay = true } }
    }

    var onClick: (() -> Void)?

    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func rightMouseDown(with event: NSEvent) { onClick?() }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        var x: CGFloat = 1
        for block in blocks {
            drawBlock(block, originX: x)
            x += Self.tagWidth + (compact ? Self.compactRowsWidth : Self.rowsWidth) + Self.blockGap
        }
    }

    private func drawBlock(_ block: Block, originX: CGFloat) {
        drawText(
            block.tag,
            rect: NSRect(x: originX, y: (bounds.height - 9) / 2, width: Self.tagWidth, height: 9),
            fontSize: 7.6,
            weight: .heavy,
            color: .labelColor,
            alignment: .left
        )

        let rowsX = originX + Self.tagWidth
        for (index, line) in block.rows.prefix(2).enumerated() {
            let placeholder = index < block.placeholders.count ? block.placeholders[index] : ""
            if line == nil, placeholder.isEmpty { continue }
            drawRow(line, placeholder: placeholder, row: index, originX: rowsX)
        }
    }

    private func drawRow(_ line: DisplayLine?, placeholder: String, row: Int, originX: CGFloat) {
        let rowHeight = bounds.height / 2
        let rowY = CGFloat(row) * rowHeight
        let textY = rowY + max(0, (rowHeight - 8.5) / 2)

        if let line, line.isPaused {
            let color = Self.color(for: line.level)
            drawText(compact ? "Paused" : "\(line.displayLabel)  Paused",
                     rect: NSRect(x: originX, y: textY, width: compact ? Self.compactRowsWidth : Self.rowsWidth, height: 8.5),
                     fontSize: compact ? 6 : 7.2, weight: .bold, color: color, alignment: compact ? .right : .left)
            return
        }
        if compact {
            // Row order (top 5h, bottom 1w) carries the meaning; color carries the level.
            let text: String
            let color: NSColor
            if let line {
                text = (line.isApproximate ? "~" : "") + line.percentText
                color = line.level == .good ? .labelColor : Self.color(for: line.level)
            } else {
                text = "--"
                color = Self.dimmedText
            }
            drawText(text, rect: NSRect(x: originX, y: textY, width: Self.compactRowsWidth, height: 8.5),
                     fontSize: 7.4, weight: .bold, color: color, alignment: .right)
            return
        }
        let barHeight: CGFloat = 3
        let barY = rowY + max(0, (rowHeight - barHeight) / 2)

        guard let line else {
            drawText("\(placeholder) --", rect: NSRect(x: originX + 1, y: textY, width: Self.rowsWidth - 2, height: 8.5),
                     fontSize: 7.2, weight: .semibold, color: Self.dimmedText, alignment: .left)
            return
        }

        let isStale = line.level == .stale
        let textColor: NSColor = isStale ? Self.dimmedText : .labelColor
        drawText(line.displayLabel, rect: NSRect(x: originX + 1, y: textY, width: 22, height: 8.5),
                 fontSize: 7.2, weight: .semibold, color: textColor, alignment: .left)
        drawBar(rect: NSRect(x: originX + 25, y: barY, width: 30, height: barHeight),
                remaining: line.remainingPercent ?? 0,
                color: line.isUnlimited && !isStale ? UsageColors.gold : Self.color(for: line.level))
        drawText(line.percentText, rect: NSRect(x: originX + 58, y: textY, width: 25, height: 8.5),
                 fontSize: 7.2, weight: .semibold, color: textColor, alignment: .right)
    }

    static func color(for level: UsageLevel) -> NSColor {
        switch level {
        case .good: return .systemGreen
        case .warning: return .systemYellow
        case .critical: return .systemRed
        case .stale: return dimmedText
        }
    }

    /// Old or unknown values: still clearly readable on tinted menu bars,
    /// just visibly weaker than live values.
    static var dimmedText: NSColor { NSColor.labelColor.withAlphaComponent(0.6) }

    private func drawBar(rect: NSRect, remaining: Int, color: NSColor) {
        let radius = rect.height / 2
        NSColor.labelColor.withAlphaComponent(0.25).setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()

        let fill = rect.width * CGFloat(max(0, min(100, remaining))) / 100
        guard fill > 0 else { return }
        color.setFill()
        NSBezierPath(
            roundedRect: NSRect(x: rect.minX, y: rect.minY, width: max(fill, rect.height), height: rect.height),
            xRadius: radius,
            yRadius: radius
        ).fill()
    }

    private func drawText(
        _ text: String,
        rect: NSRect,
        fontSize: CGFloat,
        weight: NSFont.Weight,
        color: NSColor,
        alignment: NSTextAlignment
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byClipping
        text.draw(in: rect, withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ])
    }
}

/// Frame counters, blinks and the occasional scene for the pixel pals.
@MainActor
final class PalAnimator {
    struct Pal: Equatable {
        let provider: Provider
        let kind: PalKind
        var mood: PalMood
        let stale: Bool
    }

    private(set) var pals: [Pal] = []
    /// Reduce Motion: hold the first frame, no scenes.
    var still = false
    private var frames: [Provider: Int] = [:]
    private var lastStep: [Provider: Date] = [:]
    private var blinkUntil: [Provider: Date] = [:]
    private var nextBlink: [Provider: Date] = [:]
    private var scene: (PalScene, start: Date)?
    private var nextScene = Date().addingTimeInterval(.random(in: 20...40))

    private var deck = PalSceneDeck()
    private var actor = 0
    private var sleepers: Set<Provider> = []

    func update(_ pals: [Pal]) {
        let old = self.pals
        self.pals = pals
        guard !still, pals.count == 2, old.map(\.provider) == pals.map(\.provider) else {
            scene = nil
            sleepers = Set(pals.filter { $0.mood.sleeping }.map(\.provider))
            return
        }
        for pal in pals where pal.mood.sleeping { sleepers.insert(pal.provider) }
        guard !pals.contains(where: { $0.mood.waiting || $0.stale }) else { scene = nil; return }
        if !awake {
            if pals.allSatisfy({ $0.mood.sleeping }) || scene?.0 != .blanket || !pals[actor].mood.sleeping { scene = nil }
            if let i = pals.indices.first(where: { pals[$0].mood.sleeping && !old[$0].mood.sleeping }),
               !pals[1 - i].mood.sleeping {
                actor = i
                scene = (.blanket, Date())
            }
            return
        }
        if let i = pals.indices.first(where: { sleepers.contains(pals[$0].provider) }) {
            sleepers.removeAll()
            actor = i
            scene = (.wake, Date())
        } else if pals.allSatisfy({ $0.mood.activity == 2 }) && old.contains(where: { $0.mood.activity < 2 }) {
            scene = (.race, Date())
        } else if let i = pals.indices.first(where: { old[$0].mood.activity > 0 && pals[$0].mood.activity == 0 }) {
            actor = i
            scene = (.stretch, Date())
        }
    }

    private var awake: Bool { pals.count == 2 && pals.allSatisfy { !$0.mood.sleeping && !$0.mood.waiting && !$0.stale } }

    /// The timer runs as fast as the liveliest pal needs.
    var tickInterval: TimeInterval {
        // Eyes reopen after one beat, whatever the pals are doing.
        if scene != nil || !blinkUntil.isEmpty { return PalActivity.beat }
        let resting = PalActivity.frameInterval(level: 0, sleeping: false)
        let fastest = pals.map { PalActivity.frameInterval(level: $0.mood.activity, sleeping: $0.mood.sleeping) }.min() ?? resting
        return min(fastest, resting)
    }

    /// Advances what is due; true when the picture changed.
    func tick(now: Date) -> Bool {
        guard !still else { return false }
        var changed = false
        for (provider, until) in blinkUntil where now >= until {
            blinkUntil[provider] = nil
            changed = true
        }
        for pal in pals {
            let interval = PalActivity.frameInterval(level: pal.mood.activity, sleeping: pal.mood.sleeping)
            if now.timeIntervalSince(lastStep[pal.provider] ?? .distantPast) >= interval - PalActivity.beat / 2 {
                frames[pal.provider, default: 0] += 1
                lastStep[pal.provider] = now
                changed = true
            }
            if now >= nextBlink[pal.provider] ?? .distantPast {
                blinkUntil[pal.provider] = now.addingTimeInterval(PalActivity.beat * 0.75)
                nextBlink[pal.provider] = now.addingTimeInterval(.random(in: 3...7))
                changed = true
            }
        }
        if let current = scene, now.timeIntervalSince(current.start) > current.0.duration {
            scene = nil
            nextScene = now.addingTimeInterval(.random(in: 30...60))
            changed = true
        } else if scene == nil, now >= nextScene {
            if awake {
                actor = Int.random(in: 0...1)
                scene = (deck.next(), now)
            } else {
                nextScene = now.addingTimeInterval(.random(in: 30...60))
            }
        }
        return changed || scene != nil
    }

    func content(now: Date) -> PalStatusView.Content {
        let moods = pals.map { pal -> (kind: PalKind, mood: PalMood) in
            var mood = pal.mood
            mood.frame = still ? 0 : frames[pal.provider, default: 0]
            mood.blinking = !still && now < blinkUntil[pal.provider] ?? .distantPast
            return (pal.kind, mood)
        }
        let active = still ? nil : scene
        let progress = active.map { now.timeIntervalSince($0.start) / $0.0.duration } ?? 0
        return PalStatusView.Content(
            pixels: PixelPals.pixels(for: moods, scene: active?.0, progress: progress, actor: actor),
            providers: pals.map(\.provider),
            waiting: pals.map(\.mood.waiting),
            stale: pals.map(\.stale)
        )
    }
}

/// Paints pal pixels at one point per pixel, centered in the menu bar.
final class PalStatusView: NSView {
    struct Content: Hashable {
        var pixels: [PalPixel] = []
        var providers: [Provider] = []
        var waiting: [Bool] = []
        var stale: [Bool] = []
    }

    var content = Content() {
        didSet { if content != oldValue { needsDisplay = true } }
    }

    struct Number: Equatable {
        let text: String
        let level: UsageLevel
    }

    /// Fits "100%" (23.5 pt) plus the 2 pt inset; narrower drops the sign.
    static let numbersWidth: CGFloat = 26

    var numbers: [Provider: [Number]] = [:] {
        didSet { if numbers != oldValue { numberTexts = [:]; needsDisplay = true } }
    }
    var numbersLeft = false {
        didSet { if numbersLeft != oldValue { needsDisplay = true } }
    }
    var numbersRight = false {
        didSet { if numbersRight != oldValue { needsDisplay = true } }
    }

    /// Finished frames; the animation cycles through the same few pictures.
    private var frames: [FrameKey: CGImage] = [:]
    private struct FrameKey: Hashable {
        let content: Content
        let darkBar: Bool
    }
    /// The numbers change every few minutes, the pals up to five times a
    /// second, so their styled text is kept between frames.
    /// Dimmed colors are resolved when made, so each bar color has its own.
    private var numberTexts: [NumberKey: [NSAttributedString]] = [:]
    private struct NumberKey: Hashable {
        let provider: Provider
        let darkBar: Bool
    }

    var onClick: (() -> Void)?

    override var isFlipped: Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func rightMouseDown(with event: NSEvent) { onClick?() }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // The menu bar follows the wallpaper; outlines flip to stay visible.
        let darkBar = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        drawNumbers(darkBar: darkBar)
        guard !content.pixels.isEmpty, let context = NSGraphicsContext.current?.cgContext,
              let image = frame(for: content, darkBar: darkBar) else { return }
        let originX = 2 + (numbersLeft ? Self.numbersWidth : 0) - CGFloat(Self.margin)
        let originY = floor((bounds.height - CGFloat(PixelPals.height)) / 2) - CGFloat(Self.margin)
        let rect = CGRect(x: originX, y: originY, width: CGFloat(image.width), height: CGFloat(image.height))
        context.saveGState()
        context.interpolationQuality = .none
        // The view is flipped, images are not.
        context.translateBy(x: 0, y: rect.midY * 2)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: rect)
        context.restoreGState()
    }

    /// Room around the grid for hops and props that reach past it.
    static let margin = 4

    /// One bitmap pixel per pal pixel; drawn without smoothing it stays crisp.
    private func frame(for content: Content, darkBar: Bool) -> CGImage? {
        let key = FrameKey(content: content, darkBar: darkBar)
        if let cached = frames[key] { return cached }
        let width = PixelPals.pairWidth(count: 2) + Self.margin * 2
        let height = PixelPals.height + Self.margin * 2
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: CGFloat(Self.margin), y: CGFloat(height - Self.margin))
        context.scaleBy(x: 1, y: -1)
        for pixel in content.pixels {
            let slot = pixel.slot >= 0 && pixel.slot < content.providers.count ? pixel.slot : 0
            let provider = content.providers.indices.contains(slot) ? content.providers[slot] : .claude
            let waiting = pixel.slot >= 0 && content.waiting.indices.contains(slot) && content.waiting[slot]
            let stale = pixel.slot >= 0 && content.stale.indices.contains(slot) && content.stale[slot]
            let rgb = PalPalette.rgb(pixel.ink, provider: provider, waiting: waiting, darkBar: darkBar)
            context.setFillColor(CGColor(
                srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
                green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255,
                alpha: stale ? 0.55 : 1
            ))
            context.fill(CGRect(x: pixel.x, y: pixel.y, width: pixel.width, height: pixel.height))
        }
        guard let image = context.makeImage() else { return nil }
        if frames.count >= 64 { frames.removeAll() }
        frames[key] = image
        return image
    }
    /// Two small rows like the compact bars: same font, color only when it matters.
    private func drawNumbers(darkBar: Bool) {
        let rowHeight = bounds.height / 2
        let sides: [(Provider, Bool)] = [(.claude, numbersLeft), (.codex, numbersRight)]
        for (provider, shown) in sides where shown {
            let left = provider == .claude
            let x = left ? 1 : bounds.width - Self.numbersWidth - 1
            for (index, text) in styledNumbers(for: provider, left: left, darkBar: darkBar).enumerated() {
                let y = CGFloat(index) * rowHeight + max(0, (rowHeight - 8.5) / 2)
                text.draw(in: NSRect(x: x, y: y, width: Self.numbersWidth - 2, height: 8.5))
            }
        }
    }

    private func styledNumbers(for provider: Provider, left: Bool, darkBar: Bool) -> [NSAttributedString] {
        let key = NumberKey(provider: provider, darkBar: darkBar)
        if let kept = numberTexts[key] { return kept }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = left ? .right : .left
        let texts = (numbers[provider] ?? []).prefix(2).map { number in
            NSAttributedString(string: number.text, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 7.4, weight: .bold),
                .foregroundColor: number.level == .good ? NSColor.labelColor : UsageStatusView.color(for: number.level),
                .paragraphStyle: paragraph
            ])
        }
        numberTexts[key] = texts
        return texts
    }
}
