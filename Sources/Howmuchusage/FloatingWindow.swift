import AppKit
import Combine
import SwiftUI
import UsageCore

/// The usage taken out of the menu bar: a small window that stays on top.
/// Whether it is out, folded or see-through is kept in the settings, and this
/// class only follows them, so every button and gesture takes the same path.
@MainActor
final class FloatingWindow: NSObject {
    /// Clicks must not take the keyboard from the app being worked in.
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private let store: UsageStore
    private let settings: AppSettings
    private let state = FloatingState()
    private let panel: NSPanel
    private let box = FloatingBox(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    private let hosting: NSHostingView<FloatingContent>
    /// The menu bar's figures: in the folded window, or above the house while
    /// the usage bars are folded.
    private let foldFigures = FigureStand()
    var figures: FigureStand { settings.floatFolded ? foldFigures : state.figures }
    private let fold = FoldedBar()
    private var openSize = CGSize(width: 300, height: 200)
    private var hovering = false
    private var dragging = false
    private var observers: [NSObjectProtocol] = []
    private var opacity: AnyCancellable?

    /// Put away with a click on the menu bar icon, until the next click.
    private(set) var isAway: Bool {
        get { settings.floatAway }
        set { if settings.floatAway != newValue { settings.floatAway = newValue } }
    }
    /// Being moved, pointed at or set up right now.
    var isInUse: Bool { panel.isVisible && (dragging || hovering || state.showSettings) }
    /// Whether a point on the screen is the place to drop the window back.
    var isMenuBarSpot: (NSPoint) -> Bool = { _ in false }
    var makeMenu: () -> NSMenu? = { nil }

    init(store: UsageStore, updates: UpdateController) {
        self.store = store
        settings = store.settings
        panel = Panel(contentRect: box.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        hosting = NSHostingView(rootView: FloatingContent(store: store, settings: store.settings, updates: updates, state: state))
        super.init()

        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.title = "Howmuchusage"
        panel.contentView = box

        hosting.sizingOptions = []
        hosting.frame = box.bounds
        hosting.autoresizingMask = [.width, .height]
        box.addSubview(hosting)
        fold.isHidden = true
        fold.addSubview(foldFigures, positioned: .below, relativeTo: nil)
        box.addSubview(fold)

        box.onHover = { [weak self] inside in self?.hovering = inside; self?.fade() }
        fold.onPress = { [weak self] event in
            self?.drag(event) { self?.settings.floatFolded = false }
        }
        fold.onOpen = { [weak self] in self?.settings.floatFolded = false }
        fold.onMenu = { [weak self] in self?.makeMenu() }
        state.onSize = { [weak self] size in self?.contentChanged(to: size) }
        state.onDrag = { [weak self] event in self?.drag(event) }
        state.onFigures = { [weak self] event in self?.drag(event) { self?.settings.floatRows = true } }
        state.onAdjust = { [weak self] in self?.fade() }
        // Directly, not with the next redraw: those wait until the slider is
        // let go, and the window has to follow it meanwhile.
        opacity = settings.$floatOpacity.sink { [weak self] value in
            guard let self, self.state.adjusting, !self.dragging else { return }
            self.panel.alphaValue = CGFloat(value)
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stayOnScreen() }
        })
    }

    var isVisible: Bool { panel.isVisible }
    /// False behind a full-screen app's window or on a sleeping display.
    var isSeen: Bool { panel.isVisible && panel.occlusionState.contains(.visible) }
    var showsFigures: Bool { settings.floating && !isAway && (settings.floatFolded || !settings.floatRows) }

    // MARK: Following the settings

    /// Makes the window what the settings say. Safe to call at any time.
    func apply() {
        guard settings.floating, !isAway else {
            if panel.isVisible { panel.orderOut(nil) }
            state.isOut = false; state.showSettings = false; state.adjusting = false
            hovering = false
            // Whenever it comes out again, it is there to be seen.
            if !settings.floating { isAway = false }
            return
        }
        state.isOut = !settings.floatFolded
        let folded = settings.floatFolded
        if fold.isHidden == folded { fold.isHidden = !folded; hosting.isHidden = folded }
        fit()
        fade()
        guard !panel.isVisible else { return }
        if !dragging { restorePlace() }
        panel.orderFrontRegardless()
    }

    func setAway(_ away: Bool) { isAway = away; apply() }

    /// Out of the menu bar, under the pointer when it is being dragged.
    func takeOut(from popover: NSRect?, with event: NSEvent?, shown: () -> Void) {
        isAway = false
        settings.floatFolded = false
        settings.floating = true
        let size = openSize
        if let popover {
            // Where the popover was: the same place, already loose.
            corner = nil
            var origin = NSPoint(x: popover.maxX - size.width, y: popover.maxY - size.height)
            if let event {
                let at = WindowDrag.location(of: event)
                origin.x = min(max(at.x - size.width + 40, popover.minX), at.x - 60)
            }
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
        } else {
            restorePlace()
        }
        dragging = event != nil
        apply()
        panel.orderFrontRegardless()
        shown()
        if let event { dragging = false; drag(event, at: 0) } else { stayOnScreen(); rememberPlace() }
    }

    // MARK: Size and place

    /// The corner that stays put when the window changes its size: the one
    /// nearest to the edges of the screen.
    private var corner: (right: Bool, bottom: Bool)?

    private var size: CGSize { settings.floatFolded ? fold.fit(foldFigures) : openSize }

    private func contentChanged(to size: CGSize) {
        guard size.width > 50, size.height > 20, size != openSize else { return }
        openSize = size
        if settings.floating, !settings.floatFolded { fit() }
    }

    /// The folded bar's figures got wider or narrower.
    func figuresChanged(width: CGFloat) {
        guard figures.width != width else { return }
        figures.width = width
        if settings.floatFolded { fit() } else { state.figuresWidth = width }
    }

    private func fit() {
        let size = size, old = panel.frame
        guard old.size != size else { return }
        // While it is held, the title stays under the pointer.
        let corner = dragging ? (right: false, bottom: false) : corner ?? nearestCorner(of: old)
        let frame = NSRect(x: corner.right ? old.maxX - size.width : old.minX, y: corner.bottom ? old.minY : old.maxY - size.height, width: size.width, height: size.height)
        panel.setFrame(dragging ? frame : onScreen(frame), display: true)
        panel.invalidateShadow()
    }

    private func nearestCorner(of frame: NSRect) -> (right: Bool, bottom: Bool) {
        guard let area = screen(for: frame)?.visibleFrame else { return (true, false) }
        return (frame.midX > area.midX, frame.midY < area.midY)
    }

    private func screen(for frame: NSRect) -> NSScreen? {
        let center = NSPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.screens.max { a, b in
            func shared(_ s: NSScreen) -> CGFloat { let r = s.frame.intersection(frame); return r.isNull ? 0 : r.width * r.height }
            return shared(a) < shared(b)
        } ?? NSScreen.main
    }

    private func onScreen(_ frame: NSRect) -> NSRect {
        guard let area = screen(for: frame)?.visibleFrame else { return frame }
        var frame = frame
        frame.origin.x = max(area.minX, min(frame.minX, area.maxX - frame.width))
        frame.origin.y = max(area.minY, min(frame.minY, area.maxY - frame.height))
        return frame
    }

    private func stayOnScreen() {
        guard !dragging else { return }
        let frame = onScreen(panel.frame)
        if frame != panel.frame { panel.setFrame(frame, display: true) }
    }

    /// Near an edge it lines up with it, a little inside.
    private func settle() {
        guard let area = screen(for: panel.frame)?.visibleFrame else { return }
        let reach: CGFloat = 28, gap: CGFloat = 12
        var frame = onScreen(panel.frame)
        if frame.minX - area.minX < reach { frame.origin.x = area.minX + gap } else if area.maxX - frame.maxX < reach { frame.origin.x = area.maxX - gap - frame.width }
        if frame.minY - area.minY < reach { frame.origin.y = area.minY + gap } else if area.maxY - frame.maxY < reach { frame.origin.y = area.maxY - gap - frame.height }
        corner = nearestCorner(of: frame)
        if frame != panel.frame {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
            }
        }
        remember(frame)
    }

    private func rememberPlace() { corner = nearestCorner(of: panel.frame); remember(panel.frame) }

    private func remember(_ frame: NSRect) {
        let corner = corner ?? nearestCorner(of: frame)
        settings.floatPlace = [corner.right ? 1 : 0, corner.bottom ? 1 : 0, corner.right ? frame.maxX : frame.minX, corner.bottom ? frame.minY : frame.maxY]
    }

    private func restorePlace() {
        let size = size
        guard settings.floatPlace.count == 4 else {
            guard let area = NSScreen.main?.visibleFrame else { return }
            corner = (true, false)
            panel.setFrame(NSRect(x: area.maxX - size.width - 12, y: area.maxY - size.height - 12, width: size.width, height: size.height), display: true)
            return
        }
        let place = settings.floatPlace, right = place[0] == 1, bottom = place[1] == 1
        corner = (right, bottom)
        panel.setFrame(onScreen(NSRect(x: right ? place[2] - size.width : place[2], y: bottom ? place[3] : place[3] - size.height, width: size.width, height: size.height)), display: true)
    }

    // MARK: Dragging

    private func drag(_ event: NSEvent, at threshold: CGFloat = 4, click: @escaping () -> Void = {}) {
        var over = false
        WindowDrag.follow(event, threshold: threshold, begin: { [panel] in
            self.dragging = true
            return panel
        }, move: { point in
            // Over the menu bar it shows that letting go puts it back.
            let now = self.isMenuBarSpot(point)
            guard now != over else { return }
            over = now
            self.panel.alphaValue = now ? 0.45 : 1
        }, end: { moved in
            self.dragging = false
            guard moved else { return click() }
            if over { self.settings.floating = false } else { self.settle() }
            self.fade()
        })
    }

    // MARK: Opacity

    /// See-through while working elsewhere, solid under the pointer. While
    /// the slider is out it shows what it does.
    private func fade() {
        guard !dragging else { return }
        let target = hovering && !state.adjusting ? 1 : CGFloat(settings.floatOpacity)
        guard abs(panel.alphaValue - target) > 0.005 else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = state.adjusting ? 0 : 0.18
            panel.animator().alphaValue = target
        }
    }
}

/// Follows the pointer until the button is let go. One loop for the whole
/// drag, so it does not matter that the popover it began in closes meanwhile.
@MainActor
enum WindowDrag {
    /// Where on the screen an event happened, whatever its window does since.
    static func location(of event: NSEvent) -> NSPoint {
        guard let point = event.cgEvent?.location, let main = NSScreen.screens.first else { return NSEvent.mouseLocation }
        return NSPoint(x: point.x, y: main.frame.maxY - point.y)
    }

    /// Waits for the press to become a drag; false when it was just a click.
    static func moves(_ event: NSEvent, by threshold: CGFloat = 4) -> Bool {
        let from = location(of: event)
        while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
            if next.type == .leftMouseUp { return false }
            let at = location(of: next)
            if hypot(at.x - from.x, at.y - from.y) > threshold { return true }
        }
        return false
    }

    static func follow(_ event: NSEvent, threshold: CGFloat, begin: () -> NSWindow, move: (NSPoint) -> Void, end: (_ moved: Bool) -> Void) {
        let from = location(of: event)
        var window: NSWindow?, grip = NSPoint.zero
        func start(at point: NSPoint) {
            let taken = begin()
            grip = NSPoint(x: point.x - taken.frame.minX, y: taken.frame.maxY - point.y)
            window = taken
        }
        if threshold <= 0 { start(at: from) }
        while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
            let at = location(of: next)
            if window == nil, hypot(at.x - from.x, at.y - from.y) > threshold { start(at: from) }
            if let window {
                window.setFrameTopLeftPoint(NSPoint(x: at.x - grip.x, y: at.y + grip.y))
                move(at)
            }
            if next.type == .leftMouseUp { break }
        }
        end(window != nil)
    }
}

/// What the window and its content tell each other.
@MainActor
final class FloatingState: ObservableObject {
    /// Open and on screen; otherwise nothing is laid out or animated.
    @Published var isOut = false
    @Published var showSettings = false
    @Published var adjusting = false { didSet { if adjusting != oldValue { onAdjust() } } }
    var onSize: (CGSize) -> Void = { _ in }
    var onDrag: (NSEvent) -> Void = { _ in }
    /// A press on the one line of figures: a click brings the bars back.
    var onFigures: (NSEvent) -> Void = { _ in }
    let figures = FigureStand()
    @Published var figuresWidth: CGFloat = 60
    var onAdjust: () -> Void = {}
}

/// Rounded, in the room's color, and it knows when the pointer is inside.
private final class FloatingBox: NSView {
    var onHover: (Bool) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        paint()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    private func paint() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, theme = HouseTheme(dark: dark, look: .silhouette)
        layer?.backgroundColor = theme.tone(0)
        layer?.borderColor = theme.tone(dark ? 0.24 : 0.16)
    }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paint() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
}

/// The window folded to one line: the figures and numbers the menu bar would
/// show. A click opens it, a drag moves it.
private final class FoldedBar: NSView {
    static let height: CGFloat = 32
    var onPress: (NSEvent) -> Void = { _ in }
    var onMenu: () -> NSMenu? = { nil }
    var onOpen: () -> Void = {}
    private let arrow = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        arrow.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8.5, weight: .bold))
        arrow.contentTintColor = .tertiaryLabelColor
        addSubview(arrow)
        toolTip = UIText.t("눌러서 펼치기, 끌어서 옮기기", "Click to open, drag to move")
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(UIText.t("사용량 창 펼치기", "Open the usage window"))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    /// Lays itself out around the figures; answers the size it needs.
    func fit(_ figures: FigureStand) -> CGSize {
        let size = CGSize(width: figures.width + 38, height: Self.height)
        if frame.size != size {
            frame = NSRect(origin: .zero, size: size)
            figures.frame = NSRect(x: 11, y: (size.height - FigureStand.height) / 2, width: figures.width, height: FigureStand.height)
            arrow.frame = NSRect(x: size.width - 24, y: (size.height - 14) / 2, width: 14, height: 14)
        }
        return size
    }

    // The figures only draw; the pointer belongs to the bar.
    override func hitTest(_ point: NSPoint) -> NSView? { !isHidden && frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onPress(event) }
    override func menu(for event: NSEvent) -> NSMenu? { onMenu() }
    override func accessibilityPerformPress() -> Bool { onOpen(); return true }
}

/// The two ways the menu bar draws its figures, on one view for the window.
final class FigureStand: NSView {
    static let height = NSStatusBar.system.thickness

    let bars: UsageStatusView
    let pals: PalStatusView
    var width: CGFloat = 60

    init() {
        let frame = NSRect(x: 0, y: 0, width: 60, height: Self.height)
        bars = UsageStatusView(frame: frame)
        pals = PalStatusView(frame: frame)
        super.init(frame: frame)
        for view in [bars, pals, pals.canvas] as [NSView] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    // The pointer belongs to what is around the figures.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
