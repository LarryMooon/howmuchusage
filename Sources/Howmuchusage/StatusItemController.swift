import AppKit
import Combine
import os
import SwiftUI
import UsageCore

@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate, NSViewToolTipOwner {
    private let store: UsageStore
    private let statusItem: NSStatusItem
    private let statusView: UsageStatusView
    private let palView: PalStatusView
    private let pals = PalAnimator()
    private var stage = RunnerStage()
    private let newsPopover = NSPopover()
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
    /// The usage taken out into a window; the item is then only an icon.
    private let floating: FloatingWindow
    private var iconKey: String?
    private var wasFloating = false
    private var toolTipBounds: NSRect?

    init(store: UsageStore, updates: UpdateController) {
        self.store = store
        self.updates = updates
        floating = FloatingWindow(store: store, updates: updates)
        statusItem = NSStatusBar.system.statusItem(withLength: UsageStatusView.width(forBlocks: 2))
        statusView = UsageStatusView(frame: NSRect(x: 0, y: 0, width: UsageStatusView.width(forBlocks: 2), height: NSStatusBar.system.thickness))
        palView = PalStatusView(frame: statusView.frame)
        super.init()

        statusView.onClick = { [weak self] in self?.togglePopover() }
        palView.onClick = { [weak self] in self?.togglePopover() }
        palView.onTouch = { [weak self] touch, provider in self?.play(touch, with: provider) }
        if let button = statusItem.button {
            button.title = ""
            button.image = nil
            // Reached only while the figures are away and the icon is alone.
            button.target = self
            button.action = #selector(iconPressed)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            for view in [statusView, palView, palView.canvas] as [NSView] {
                button.addSubview(view)
                view.frame = button.bounds
                view.autoresizingMask = [.width, .height]
            }
        }

        popover.behavior = .transient
        popover.delegate = self
        newsPopover.delegate = self
        let hosting = NSHostingController(rootView: UsagePopover(store: store, settings: store.settings, updates: updates) { [weak self] event in self?.takeOut(with: event) })
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        floating.isMenuBarSpot = { point in
            FloatingPlace.isMenuBar(point, screens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) })
        }
        floating.makeMenu = { [weak self] in self?.floatingMenu() }
        palView.onAppearance = { [weak self] in self?.showIcon() }

        statusItem.button?.postsFrameChangedNotifications = true
        observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: statusItem.button, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.placeToolTip() }
        })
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
        if store.settings.menuBarStyle.hasCharacters { return false }
        switch store.settings.menuBarSize {
        case .full: return false
        case .compact: return true
        case .auto: return autoCompact || (isFloating && !store.settings.floatFolded)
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
            Task { @MainActor in self?.tryFullSize(force: true); self?.render() }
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

    // MARK: - Out of the menu bar and back

    private var isFloating: Bool { store.settings.floating }

    /// Opening the app again always brings the usage to the front.
    func reopen() {
        if isFloating { store.popoverOpened(); floating.setAway(false); render() } else { showPopover() }
    }

    private func takeOut(with event: NSEvent?) {
        let from = popover.isShown ? popover.contentViewController?.view.window?.frame : nil
        popover.animates = false
        popover.close()
        fallbackPanel?.orderOut(nil)
        popover.animates = true
        // The icon appears before a drag begins, not when it ends.
        floating.takeOut(from: from, with: event) { self.render() }
    }

    @objc private func iconPressed() {
        guard isFloating else { return togglePopover() }
        if NSApp.currentEvent?.type == .rightMouseDown || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            guard let button = statusItem.button else { return }
            floatingMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 6), in: button)
            return
        }
        if floating.isAway { store.popoverOpened() }
        floating.setAway(!floating.isAway)
        render()
    }

    /// For the icon and the folded window, which have no room for buttons.
    private func floatingMenu() -> NSMenu {
        let settings = store.settings, menu = NSMenu()
        func add(_ title: String, on: Bool = false, _ action: @escaping () -> Void) {
            let item = MenuAction(title: title, action)
            item.state = on ? .on : .off
            menu.addItem(item)
        }
        add(UIText.t("메뉴바로 넣기", "Back into the menu bar")) { settings.floating = false }
        add(settings.floatFolded ? UIText.t("펼치기", "Open") : UIText.t("한 줄로 접기", "Fold to one line")) { [weak self] in settings.floatFolded.toggle(); self?.floating.setAway(false) }
        add(UIText.t("고양이 집", "Cat house"), on: settings.floatHouse) { settings.floatHouse.toggle() }
        let opacity = NSMenuItem(title: UIText.t("투명도", "Opacity"), action: nil, keyEquivalent: ""), steps = NSMenu()
        for step in [100, 85, 70, 55, 40] {
            let item = MenuAction(title: "\(step)%") { settings.floatOpacity = Double(step) / 100 }
            item.state = Int((settings.floatOpacity * 100).rounded()) == step ? .on : .off
            steps.addItem(item)
        }
        opacity.submenu = steps
        menu.addItem(opacity)
        menu.addItem(.separator())
        add(UIText.t("지금 다시 확인", "Check now")) { [weak self] in self?.store.refreshNow() }
        add(UIText.t("종료", "Quit")) { NSApp.terminate(nil) }
        return menu
    }

    /// One small face instead of figures and numbers.
    private func showIcon() {
        guard isFloating, let button = statusItem.button else { return }
        let kind = store.settings.claudeRunner
        if iconKey != kind.rawValue { iconKey = kind.rawValue; button.image = FaceIcon.make(kind) }
        // It still tells when something runs out.
        let levels = store.visibleProviders.compactMap { provider -> [UsageLevel]? in
            guard let snapshot = store.state(for: provider).snapshot, let freshness = store.freshness(for: provider) else { return nil }
            return UsageDisplay.headlineLines(for: snapshot, freshness: freshness, now: store.now).map(\.level)
        }.joined()
        let tint: NSColor? = levels.contains(.critical) ? UsageStatusView.critical : levels.contains(.warning) ? UsageStatusView.warning : nil
        if button.contentTintColor != tint { button.contentTintColor = tint }
        if statusItem.length != FaceIcon.width { statusItem.length = FaceIcon.width }
    }

    func showPopover() {
        guard let button = statusItem.button, !popover.isShown else { return }
        newsPopover.close()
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
        shownAt = Date()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        watchOutside()
    }

    // MARK: - Closing

    private var outsideClicks: Any?
    private var outsideObservers: [NSObjectProtocol] = []
    private var closedFromOutsideAt = Date.distantPast
    private var newsShownAt = Date.distantPast
    private var shownAt = Date.distantPast

    /// `.transient` only closes a popover while this app is active, and macOS
    /// may refuse to activate a menu bar app. So clicks in other apps, another
    /// app coming forward and a change of space are watched for here.
    private func watchOutside() {
        guard outsideClicks == nil else { return }
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.closeFromOutside() }
        }
        let center = NSWorkspace.shared.notificationCenter
        outsideObservers = [
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
                Task { @MainActor in
                    // News of the switch before this one can arrive just after opening.
                    guard let self, Date().timeIntervalSince(self.shownAt) > 0.5 else { return }
                    self.closeFromOutside()
                }
            },
            center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.closeFromOutside() }
            }
        ]
    }

    private func closeFromOutside() {
        if popover.isShown || fallbackPanel?.isVisible == true {
            closedFromOutsideAt = Date()
            popover.close()
            fallbackPanel?.orderOut(nil)
        }
        // It appears by itself, so a click already on its way must not hide it.
        if newsPopover.isShown, Date().timeIntervalSince(newsShownAt) > 3 { newsPopover.close() }
        stopWatchingOutsideIfClosed()
    }

    private func stopWatchingOutsideIfClosed() {
        guard !popover.isShown, !newsPopover.isShown, fallbackPanel?.isVisible != true else { return }
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        outsideObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        outsideObservers = []
    }

    func popoverDidClose(_ notification: Notification) { stopWatchingOutsideIfClosed() }

    private func showFallbackPanel() {
        store.popoverOpened()
        let panel: NSPanel
        if let existing = fallbackPanel {
            panel = existing
        } else {
            panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 360, height: 600),
                styleMask: [.titled, .closable, .utilityWindow],
                backing: .buffered,
                defer: true
            )
            panel.title = "Howmuchusage"
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            let hosting = NSHostingController(rootView: UsagePopover(store: store, settings: store.settings, updates: updates) { [weak self] event in self?.takeOut(with: event) })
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
        shownAt = Date()
        panel.makeKeyAndOrderFront(nil)
        watchOutside()
    }

    /// True while the popover or its fallback window is on screen.
    var isShowingUsage: Bool { popover.isShown || fallbackPanel?.isVisible == true }

    /// Not the moment for an update to relaunch the app.
    var isInUse: Bool { isShowingUsage || newsPopover.isShown || floating.isInUse }

    func showPopoverSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.showPopover() }
    }

    private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else if Date().timeIntervalSince(closedFromOutsideAt) > 0.3 {
            // Otherwise this very click has just closed it.
            showPopover()
        }
    }

    private func render() {
        placeToolTip()
        let summary = tooltip()
        // The item is drawn by hand, so without this VoiceOver has nothing to read.
        statusItem.button?.setAccessibilityLabel("Howmuchusage. " + summary.replacingOccurrences(of: "\n", with: ". "))

        floating.apply()
        if wasFloating != isFloating {
            wasFloating = isFloating
            // Switched on in the popover's settings: one of the two is enough.
            if isFloating, popover.isShown { popover.close() }
            if isFloating { fallbackPanel?.orderOut(nil) }
            // Another window is the one to be seen now.
            DispatchQueue.main.async { [weak self] in self?.checkSeen() }
        }
        let usePals = store.settings.menuBarStyle.hasCharacters, onItem = !isFloating
        // While they are away the item keeps only the icon.
        statusView.isHidden = usePals || !onItem
        palView.isHidden = !usePals || !onItem
        palView.canvas.isHidden = palView.isHidden || !palView.usesLayers
        if onItem {
            if iconKey != nil { iconKey = nil; statusItem.button?.image = nil; statusItem.button?.contentTintColor = nil }
        } else {
            showIcon()
            guard floating.showsFigures else { stopPalTimer(); return }
            let (bars, pals) = (floating.figures.bars, floating.figures.pals)
            bars.isHidden = usePals; pals.isHidden = !usePals; pals.canvas.isHidden = !usePals
        }
        if usePals {
            renderPals()
            return
        }
        stopPalTimer()
        let statusView = onItem ? statusView : floating.figures.bars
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
        setWidth(UsageStatusView.width(forBlocks: blocks.count, compact: compact))
        statusView.compact = compact
        statusView.blocks = blocks
    }

    /// The figures' width, on the item or in the folded window.
    private func setWidth(_ width: CGFloat) {
        if isFloating {
            floating.figuresChanged(width: width)
        } else if statusItem.length != width {
            statusItem.length = width
        }
    }

    /// Where the pals are drawn right now.
    private var figuresNow: PalStatusView { isFloating ? floating.figures.pals : palView }

    // MARK: - Pixel pals

    private func renderPals() {
        let palView = figuresNow
        let providers = store.visibleProviders
        let look = store.settings.menuBarStyle.runnerLook
        if let look {
            stage.look = look
            stage.still = reduceMotion
            stage.spread = store.settings.palNumbers && providers.count > 2 ? PalStatusView.numbersWidth : 0
            stage.update(providers.map { provider in
                let (mood, stale) = store.palMood(for: provider)
                return RunnerStage.Actor(provider: provider, kind: store.settings.runner(for: provider), mood: mood, stale: stale, kittens: store.kittens(for: provider))
            }, now: Date())
        } else {
            pals.still = reduceMotion
            pals.update(providers.map { provider in
                let (mood, stale) = store.palMood(for: provider)
                return PalAnimator.Pal(provider: provider, kind: store.settings.pal(for: provider), mood: mood, stale: stale)
            })
        }
        // Optional numbers sit outside a pair, and behind each one of three.
        let showNumbers = store.settings.palNumbers, spread = showNumbers && providers.count > 2
        palView.numbers = showNumbers ? Dictionary(uniqueKeysWithValues: providers.map { ($0, palNumbers(for: $0)) }) : [:]
        palView.numbersLeft = showNumbers && !spread && (providers.count > 1 || providers == [.claude])
        palView.numbersRight = showNumbers && !spread && (providers.count > 1 || providers != [.claude])
        let digits = CGFloat((palView.numbersLeft ? 1 : 0) + (palView.numbersRight ? 1 : 0)) * PalStatusView.numbersWidth
        palView.spread = spread ? PalStatusView.numbersWidth : 0
        palView.providers = providers
        palView.usesLayers = isFloating || NSScreen.screens.count == 1
        let figures = look == nil ? CGFloat(PixelPals.pairWidth(count: providers.count, spread: Int(palView.spread))) : RunnerPicture.width(count: providers.count, spread: palView.spread)
        setWidth(figures + 4 + digits)
        drawPals()
        schedulePalTimer()
    }

    /// Top: 5 hours, bottom: week, in the colors the bars use.
    private func palNumbers(for provider: Provider) -> [PalStatusView.Number] {
        guard let snapshot = store.state(for: provider).snapshot, let freshness = store.freshness(for: provider) else {
            return [.init(text: "--", level: .stale), .init(text: "--", level: .stale)]
        }
        let rows = PalMood.slots(snapshot, freshness: freshness, now: store.now)
        // One limit, one number, drawn larger.
        if rows[0]?.isUnlimited == true, let week = rows[1] { return [.init(text: week.percentText, level: week.level)] }
        return rows.map { row in
            guard let line = row else { return .init(text: "", level: .stale) }
            if line.isPaused { return .init(text: "Ⅱ", level: .critical) }
            return .init(text: line.percentText, level: line.level)
        }
    }

    private func drawPals() {
        let palView = figuresNow
        if store.settings.menuBarStyle.runnerLook != nil {
            palView.picture = stage.picture(at: Date())
        } else {
            palView.picture = nil
            palView.content = pals.content(now: Date(), spread: Int(palView.spread))
        }
    }

    /// A hand on the pet: hovering strokes it, Option-click brings a snack or
    /// a somersault. A plain click always opens the usage.
    private func play(_ touch: PalStatusView.Touch, with provider: Provider) {
        guard store.settings.menuBarStyle.runnerLook != nil, stage.scene == nil,
              let index = stage.actors.firstIndex(where: { $0.provider == provider }) else { return }
        stage.play(touch == .hover ? .pet : Bool.random() ? .snack : .hop, actor: index, now: Date())
        drawPals()
        schedulePalTimer()
    }

    // MARK: - News

    /// Shows once after an update, when someone is there to see it.
    private func showNewsIfDue() {
        guard store.settings.hasUnseenNews, !newsPopover.isShown, !isShowingUsage, unseen == nil, !screensAsleep,
              let button = statusItem.button, !isHiddenForSpace else { return }
        store.settings.markNewsSeen()
        let view = NewsView(store: store, settings: store.settings) { [weak self] in self?.newsPopover.close() }
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = [.preferredContentSize]
        newsPopover.contentViewController = hosting
        // Stays until it is answered; it does not take the keyboard.
        newsPopover.behavior = .applicationDefined
        newsPopover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        newsShownAt = Date()
        watchOutside()
        log.notice("news: shown")
    }

    func announceNewsSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.showNewsIfDue() }
    }

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || store.settings.reduceMotion
    }

    /// Every other picture is enough while the Mac is busy; they are drawn
    /// for the time, so nobody walks slower.
    private var tickInterval: TimeInterval {
        (store.settings.menuBarStyle.runnerLook != nil ? stage.tickInterval : pals.tickInterval) * (store.takesItEasy ? 2 : 1)
    }

    private func schedulePalTimer() {
        guard !reduceMotion else {
            pals.still = true
            stopPalTimer()
            return
        }
        pals.still = false
        // Nobody is watching: hold the current frame until the screen is back.
        guard !screensAsleep, unseen == nil, !isFloating || floating.showsFigures else {
            stopPalTimer()
            return
        }
        let interval = tickInterval
        guard palTimer == nil || abs(interval - palTimerInterval) > 0.001 else { return }
        stopPalTimer()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.store.settings.menuBarStyle.runnerLook != nil {
                    // Equal pictures are not drawn again.
                    self.stage.advance(to: Date())
                    self.drawPals()
                    if abs(self.tickInterval - self.palTimerInterval) > 0.001 { self.schedulePalTimer() }
                    return
                }
                if self.pals.tick(now: Date()) { self.drawPals() }
                if abs(self.tickInterval - self.palTimerInterval) > 0.001 { self.schedulePalTimer() }
            }
        }
        timer.tolerance = interval * 0.1
        RunLoop.main.add(timer, forMode: .common)
        palTimer = timer
        palTimerInterval = interval
    }

    private func checkSeen() {
        guard let window = statusItem.button?.window else { return }
        var reason: String?
        // A full-screen app hides the menu bar. With more displays a copy may
        // still be in view, and only this window reports its state.
        if isFloating ? !floating.isSeen : NSScreen.screens.count == 1 && !window.occlusionState.contains(.visible) {
            reason = "covered"
        } else if Attention.isGone {
            reason = "no input"
        }
        guard reason != unseen else { return }
        unseen = reason
        log.notice("pals: \(reason.map { "still, " + $0 } ?? "moving", privacy: .public)")
        render()
        if reason == nil { announceNewsSoon() }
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

    /// macOS asks for the text when the pointer rests on the item. Setting the
    /// button's `toolTip` with every change ("30s ago") made macOS show it anew
    /// each time, wherever the pointer was, once it had missed the pointer
    /// leaving the item.
    private func placeToolTip() {
        guard let button = statusItem.button, button.bounds != toolTipBounds else { return }
        toolTipBounds = button.bounds
        button.removeAllToolTips()
        button.addToolTip(button.bounds, owner: self, userData: nil)
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let item = view.window?.frame,
              FloatingPlace.isOnItem(NSEvent.mouseLocation, item: item, screens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) })
        else { return "" } // Nothing is shown.
        return tooltip()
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

/// A menu item that carries what it does.
private final class MenuAction: NSMenuItem {
    private let run: () -> Void

    init(title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(chosen), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError("not used") }
    @objc private func chosen() { run() }
}

/// The animal's face as a menu bar icon: one color, whatever the bar has.
enum FaceIcon {
    static let width: CGFloat = 26

    static func make(_ kind: RunnerKind) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
            let face = NSBezierPath()
            func ear(_ a: NSPoint, _ tip: NSPoint, _ b: NSPoint) {
                face.move(to: a); face.line(to: tip); face.line(to: b); face.close()
            }
            NSColor.black.set()
            face.lineJoinStyle = .round; face.lineWidth = 1.6
            let head = NSRect(x: 2.6, y: 5, width: 14.8, height: 11.2)
            switch kind {
            case .cat: ear(NSPoint(x: 3.4, y: 9), NSPoint(x: 3.8, y: 2.6), NSPoint(x: 9, y: 6)); ear(NSPoint(x: 16.6, y: 9), NSPoint(x: 16.2, y: 2.6), NSPoint(x: 11, y: 6))
            case .fox: ear(NSPoint(x: 3, y: 9), NSPoint(x: 2.8, y: 1.8), NSPoint(x: 9.4, y: 6)); ear(NSPoint(x: 17, y: 9), NSPoint(x: 17.2, y: 1.8), NSPoint(x: 10.6, y: 6))
            case .bunny:
                for x in [5.4, 11.2] as [CGFloat] { face.append(NSBezierPath(roundedRect: NSRect(x: x, y: 0.8, width: 3.4, height: 8), xRadius: 1.7, yRadius: 1.7)) }
            case .puppy:
                for x in [0.9, 15.1] as [CGFloat] { face.append(NSBezierPath(roundedRect: NSRect(x: x, y: 5.4, width: 4, height: 8.4), xRadius: 2, yRadius: 2)) }
            }
            face.fill(); if kind == .cat || kind == .fox { face.stroke() }
            NSBezierPath(roundedRect: head, xRadius: 6.4, yRadius: 5.6).fill()
            // Eyes and nose are holes.
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            for x in [5.9, 12.1] as [CGFloat] { NSBezierPath(ovalIn: NSRect(x: x, y: 9.4, width: 2, height: 2.7)).fill() }
            NSBezierPath(ovalIn: NSRect(x: 9.1, y: 12.4, width: 1.8, height: 1.2)).fill()
            return true
        }
        image.isTemplate = true
        return image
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
        case .warning: return warning
        case .critical: return critical
        case .stale: return dimmedText
        }
    }

    /// The red of the animals, so a number and its animal match.
    static let critical = NSColor(name: nil) { appearance in
        let rgb = Runners.critical(darkBar: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        return NSColor(srgbRed: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
    static let warning = NSColor(name: nil) { appearance in
        let rgb = Runners.warning(darkBar: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        return NSColor(srgbRed: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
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

    func content(now: Date, spread: Int = 0) -> PalStatusView.Content {
        let moods = pals.map { pal -> (kind: PalKind, mood: PalMood) in
            var mood = pal.mood
            mood.frame = still ? 0 : frames[pal.provider, default: 0]
            mood.blinking = !still && now < blinkUntil[pal.provider] ?? .distantPast
            return (pal.kind, mood)
        }
        let active = still ? nil : scene
        let progress = active.map { now.timeIntervalSince($0.start) / $0.0.duration } ?? 0
        return PalStatusView.Content(
            pixels: PixelPals.pixels(for: moods, scene: active?.0, progress: progress, actor: actor, spread: spread),
            providers: pals.map(\.provider),
            waiting: pals.map(\.mood.waiting),
            stale: pals.map(\.stale),
            spread: spread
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
        var spread = 0
    }

    var content = Content() {
        didSet { if content != oldValue { figuresChanged() } }
    }

    /// Runners instead of pixels.
    var picture: RunnerPicture? {
        didSet { if picture != oldValue { figuresChanged() } }
    }

    // MARK: Layers

    /// Redrawing a status item makes macOS rebuild every copy it keeps of it,
    /// about ten times the cost of the drawing itself. Swapping a layer's
    /// contents skips that (10% against 0.3% CPU at ten frames a second,
    /// measured 2026-12-30). The copies on other displays then stand still,
    /// so with more than one display the figures are drawn the usual way.
    var usesLayers = false {
        didSet {
            guard usesLayers != oldValue else { return }
            canvas.isHidden = !usesLayers || isHidden
            needsDisplay = true
            figuresChanged()
        }
    }

    /// Holds the layers. It must sit on the status item's button beside this
    /// view: as a subview of this one, macOS draws the whole item blank.
    final class Canvas: NSView {
        let figures = [CALayer(), CALayer(), CALayer()]

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            isHidden = true
            figures.forEach { layer?.addSublayer($0) }
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

        // Clicks belong to the view below.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    let canvas = Canvas(frame: .zero)

    override func layout() {
        super.layout()
        if usesLayers { updateLayers() }
    }

    private var darkBar: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    private func figuresChanged() {
        if usesLayers { updateLayers() } else { needsDisplay = true }
    }

    private func updateLayers() {
        let images = figureImages(darkBar: darkBar)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, layer) in canvas.figures.enumerated() {
            guard index < images.count else { layer.contents = nil; continue }
            let (image, rect, pixelated) = images[index]
            layer.contentsScale = scale
            layer.magnificationFilter = pixelated ? .nearest : .linear
            // This view counts from the top, layers from the bottom.
            layer.frame = CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
            layer.contents = image
        }
        CATransaction.commit()
    }

    /// What to show for the current picture or pixels, and where.
    private func figureImages(darkBar: Bool) -> [(CGImage, CGRect, pixelated: Bool)] {
        if let picture { return runnerImages(picture, darkBar: darkBar) }
        guard !content.pixels.isEmpty, let image = frame(for: content, darkBar: darkBar) else { return [] }
        let x = 2 + (numbersLeft ? Self.numbersWidth : 0) - CGFloat(Self.margin)
        let y = floor((bounds.height - CGFloat(PixelPals.height)) / 2) - CGFloat(Self.margin)
        return [(image, CGRect(x: x, y: y, width: CGFloat(image.width), height: CGFloat(image.height)), true)]
    }

    struct Number: Equatable {
        let text: String
        let level: UsageLevel
    }

    /// Fits "100%" (23.5 pt) plus the 2 pt inset; narrower drops the sign.
    static let numbersWidth: CGFloat = 26

    var numbers: [Provider: [Number]] = [:] {
        didSet { if numbers != oldValue { numberTexts = [:]; numbersPicture = nil; needsDisplay = true } }
    }
    var numbersLeft = false {
        didSet { if numbersLeft != oldValue { needsDisplay = true } }
    }
    var numbersRight = false {
        didSet { if numbersRight != oldValue { needsDisplay = true } }
    }
    /// Room behind each of three figures for its numbers; 0 for a pair.
    var spread: CGFloat = 0 {
        didSet { if spread != oldValue { numberTexts = [:]; numbersPicture = nil; needsDisplay = true } }
    }
    /// From one figure to the next. Pals and runners share it.
    private var cell: CGFloat { Runners.width + RunnerPicture.gap + spread }

    /// Finished frames; the animation cycles through the same few pictures.
    private var frames: [FrameKey: CGImage] = [:]
    private struct FrameKey: Hashable {
        let content: Content
        let darkBar: Bool
    }
    private var runnerFrames: [RunnerKey: CGImage] = [:]
    private struct RunnerKey: Hashable {
        let picture: RunnerPicture
        let darkBar: Bool
        let scale: CGFloat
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
    var onAppearance: () -> Void = {}

    enum Touch { case hover, play }
    /// Whose half of the item was touched.
    var onTouch: ((Touch, Provider) -> Void)?
    var providers: [Provider] = []
    private var hover: DispatchWorkItem?

    private func provider(at event: NSEvent) -> Provider? {
        guard providers.count > 1 else { return providers.first }
        if providers.count > 2 { return providers[max(0, min(providers.count - 1, Int((convert(event.locationInWindow, from: nil).x - 2) / cell)))] }
        let numbers = (numbersLeft ? Self.numbersWidth : 0, numbersRight ? Self.numbersWidth : 0)
        let middle = numbers.0 + (bounds.width - numbers.0 - numbers.1) / 2
        return convert(event.locationInWindow, from: nil).x < middle ? providers[0] : providers[1]
    }

    override var isFlipped: Bool { true }
    override func mouseDown(with event: NSEvent) {
        hover?.cancel()
        if picture != nil, event.modifierFlags.contains(.option), let provider = provider(at: event) {
            onTouch?(.play, provider)
        } else {
            onClick?()
        }
    }
    override func rightMouseDown(with event: NSEvent) { onClick?() }
    override func viewDidChangeEffectiveAppearance() {
        onAppearance()
        needsDisplay = true
        figuresChanged()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        guard picture != nil, let provider = provider(at: event) else { return }
        hover?.cancel()
        // Passing over on the way elsewhere is not petting.
        let work = DispatchWorkItem { [weak self] in self?.onTouch?(.hover, provider) }
        hover = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
    }

    override func mouseExited(with event: NSEvent) { hover?.cancel() }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // The menu bar follows the wallpaper; outlines flip to stay visible.
        let darkBar = darkBar
        drawNumbersOnce(darkBar: darkBar)
        guard !usesLayers else { return }
        for (image, rect, pixelated) in figureImages(darkBar: darkBar) { put(image, in: rect, smooth: !pixelated) }
    }

    private func runnerImages(_ picture: RunnerPicture, darkBar: Bool) -> [(CGImage, CGRect, pixelated: Bool)] {
        let top: CGFloat = 5
        let origin = CGPoint(x: 2 + (numbersLeft ? Self.numbersWidth : 0), y: floor((bounds.height - Runners.height) / 2) - top)
        let size = CGSize(width: picture.width, height: Runners.height + top)
        // Scenes mix the two and pass quickly; the rest is drawn once.
        let layers = picture.scene == nil ? picture.figures.indices.map(picture.alone) : [picture]
        return layers.compactMap { layer in
            let key = RunnerKey(picture: layer, darkBar: darkBar, scale: scale)
            let image: CGImage
            if let kept = runnerFrames[key] {
                image = kept
            } else {
                guard let made = bitmap(size, draw: { context in
                    context.translateBy(x: 0, y: top)
                    layer.draw(in: context, darkBar: darkBar)
                }) else { return nil }
                if layer.scene == nil {
                    if runnerFrames.count >= 240 { runnerFrames.removeAll() }
                    runnerFrames[key] = made
                }
                image = made
            }
            return (image, CGRect(origin: origin, size: size), false)
        }
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    /// A bitmap at the screen's scale, drawn with y growing downward.
    private func bitmap(_ size: CGSize, draw: (CGContext) -> Void) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: size.height); context.scaleBy(x: 1, y: -1)
        draw(context)
        return context.makeImage()
    }

    private func put(_ image: CGImage, in rect: CGRect, smooth: Bool = true) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        if !smooth { context.interpolationQuality = .none }
        // The view is flipped, images are not.
        context.translateBy(x: 0, y: rect.midY * 2); context.scaleBy(x: 1, y: -1)
        context.draw(image, in: rect)
        context.restoreGState()
    }

    /// Room around the grid for hops and props that reach past it.
    static let margin = 4

    /// One bitmap pixel per pal pixel; drawn without smoothing it stays crisp.
    private func frame(for content: Content, darkBar: Bool) -> CGImage? {
        let key = FrameKey(content: content, darkBar: darkBar)
        if let cached = frames[key] { return cached }
        let width = PixelPals.pairWidth(count: max(2, content.providers.count), spread: content.spread) + Self.margin * 2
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
    /// Text is slow to draw and changes every few minutes, so it is kept as a
    /// picture between frames.
    private func drawNumbersOnce(darkBar: Bool) {
        guard numbersLeft || numbersRight || spread > 0 else { return }
        let key = NumbersKey(size: bounds.size, scale: scale, left: numbersLeft, right: numbersRight, darkBar: darkBar)
        if numbersPicture?.key != key {
            let image = bitmap(bounds.size) { context in
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                effectiveAppearance.performAsCurrentDrawingAppearance { drawNumbers(darkBar: darkBar) }
                NSGraphicsContext.restoreGraphicsState()
            }
            numbersPicture = image.map { (key, $0) }
        }
        if let image = numbersPicture?.image { put(image, in: bounds) }
    }

    private struct NumbersKey: Equatable { let size: CGSize, scale: CGFloat, left: Bool, right: Bool, darkBar: Bool }
    private var numbersPicture: (key: NumbersKey, image: CGImage)?

    /// Two small rows like the compact bars: same font, color only when it matters.
    private func drawNumbers(darkBar: Bool) {
        let rowHeight = bounds.height / 2
        for (slot, provider) in providers.enumerated() {
            let left = spread == 0 && slot == 0 && numbersLeft
            guard left || numbersRight || spread > 0 else { continue }
            let x = spread > 0 ? 2 + CGFloat(slot) * cell + Runners.width + 1 : left ? 1 : bounds.width - Self.numbersWidth - 1
            let texts = styledNumbers(for: provider, left: left, darkBar: darkBar)
            if texts.count == 1 {
                let height = ceil(texts[0].size().height)
                texts[0].draw(in: NSRect(x: x, y: (bounds.height - height) / 2, width: Self.numbersWidth - 2, height: height))
                continue
            }
            for (index, text) in texts.enumerated() {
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
        let only = numbers[provider]?.count == 1
        let texts = (numbers[provider] ?? []).prefix(2).map { number in
            NSAttributedString(string: number.text, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: !only ? 7.4 : number.text.count > 3 ? 7.5 : 9.2, weight: .bold),
                .foregroundColor: number.level == .good ? NSColor.labelColor : UsageStatusView.color(for: number.level),
                .paragraphStyle: paragraph
            ])
        }
        numberTexts[key] = texts
        return texts
    }
}
