import AppKit
import SwiftUI
import UsageCore

/// The cat house in the popover. It only moves while it is on screen.
struct HouseView: NSViewRepresentable {
    let sessions: [AgentSession]
    let kinds: [Provider: RunnerKind]
    let look: RunnerLook
    let still: Bool
    var easy = false
    var width: CGFloat = CatHouse.size.width
    /// The house as a handle for its window; clicks still reach the cats.
    var onDrag: ((NSEvent) -> Void)?
    var onShow: () -> Void = {}
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> HouseCanvas { HouseCanvas(frame: CGRect(origin: .zero, size: size)) }

    private var size: CGSize { CGSize(width: width, height: (CatHouse.size.height * width / CatHouse.size.width).rounded()) }

    func updateNSView(_ view: HouseCanvas, context: Context) {
        view.onDrag = onDrag
        view.onShow = onShow
        view.still = still
        view.easy = easy
        view.theme = HouseTheme(dark: colorScheme == .dark, look: look)
        view.show(sessions, kinds: kinds)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: HouseCanvas, context: Context) -> CGSize? { size }
}

final class HouseCanvas: NSView {
    private var frameTime: TimeInterval { easy ? 1.0 / 8 : 1.0 / 20 }

    var theme = HouseTheme(dark: true, look: .silhouette) { didSet { if theme != oldValue { refresh() } } }
    /// Reduce Motion: one quiet picture.
    var still = false { didSet { if still != oldValue { runOrRest() } } }

    /// The Mac is busy: fewer frames, at the same pace.
    var easy = false { didSet { if easy != oldValue { runOrRest() } } }

    var onDrag: ((NSEvent) -> Void)?
    var onShow: () -> Void = {}

    private static let all = NSHashTable<HouseCanvas>.weakObjects()
    /// A house is on screen somewhere, so its sessions should be fresh.
    static var isAnyVisible: Bool { all.allObjects.contains { $0.window?.isVisible == true } }

    private var house = CatHouse()
    private var sessions: [AgentSession] = []
    private var kinds: [Provider: RunnerKind] = [:]
    private var timer: Timer?
    private var last = Date()
    private var pointer: CGPoint?
    private var pointed: CatHouse.Label?
    private var tagPicture: (label: CatHouse.Label, theme: HouseTheme, image: CGImage, size: CGSize)?
    private var extraPicture: (count: Int, theme: HouseTheme, image: CGImage, size: CGSize)?
    private var overCat = false

    /// The furniture below, and above it a layer for every cat and toy. Their
    /// pictures repeat, so a frame mostly moves layers and draws nothing.
    private let room = CALayer(), stage = CALayer(), nameTag = CALayer(), extra = CALayer()
    private var actors: [String: CALayer] = [:]
    private var roomKey: String?
    private var turn = 0
    private var nobodyThere = false
    /// Sessions came or went while nobody saw the house.
    private var outdated = false

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        for part in [room, stage] { layer?.addSublayer(part) }
        for part in [nameTag, extra] { part.zPosition = 10_000; part.isHidden = true; stage.addSublayer(part) }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        // `-HMUHousePoint 160,170` holds the pointer there, for a check.
        let held = (UserDefaults.standard.string(forKey: "HMUHousePoint") ?? "").split(separator: ",").compactMap { Double($0) }
        if held.count == 2 { pointer = CGPoint(x: held[0], y: held[1]) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ sessions: [AgentSession], kinds: [Provider: RunnerKind]) {
        // The first list of sessions finds them at home already.
        let first = self.kinds.isEmpty || (self.sessions.isEmpty && !sessions.isEmpty)
        guard first || sessions != self.sessions || kinds != self.kinds else { return }
        self.sessions = sessions; self.kinds = kinds
        // Unseen changes need no entrances. A closed popover keeps its window
        // and its timer, but the cats stand still: whoever left would pile up.
        if !first, !still, timer != nil, !isSeen { outdated = true } else if first || still || timer == nil { house.settle(sessions, kinds: kinds, greeting: !still && window != nil) } else { house.update(sessions, kinds: kinds) }
        let working = sessions.filter { $0.state != .resting }.count, kittens = sessions.map(\.children.count).reduce(0, +)
        setAccessibilityLabel(UIText.t("고양이 집: 일하는 세션 \(working)개, 쉬는 세션 \(sessions.count - working)개, 서브에이전트 \(kittens)개",
                                       "Cat house: \(working) sessions working, \(sessions.count - working) resting, \(kittens) subagents"))
        refresh()
    }

    private var isSeen: Bool { window.map { $0.isVisible && $0.occlusionState.contains(.visible) } == true && !nobodyThere }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        Self.all.add(self)
        if window != nil {
            DispatchQueue.main.async { [weak self] in self?.onShow() }
        } else {
            // The last house has closed: its pictures are of no use now.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { if !Self.isAnyVisible { CatHouse.forgetPictures() } }
        }
        matchScreen()
        if window != nil, !kinds.isEmpty { house.settle(sessions, kinds: kinds, greeting: !still) }
        runOrRest()
    }

    private func runOrRest() {
        timer?.invalidate(); timer = nil
        refresh()
        guard window != nil, !still else { return }
        last = Date()
        let timer = Timer(timeInterval: frameTime, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timer.tolerance = frameTime * 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let now = Date(), passed = now.timeIntervalSince(last)
        turn += 1
        // Nobody can see it: the house waits, and wakes without a jump.
        guard let window, window.isVisible, window.occlusionState.contains(.visible) else { last = now; return }
        if turn % 60 == 0 { nobodyThere = Attention.isGone }
        if nobodyThere, turn % 20 != 0 { last = now; return }
        if nobodyThere { nobodyThere = Attention.isGone }
        if outdated, !nobodyThere {
            outdated = false
            house.settle(sessions, kinds: kinds, greeting: true)
        }
        // Sleepers breathe slowly; every other frame will do.
        if house.isQuiet, pointer == nil, turn % 2 == 1 { return }
        last = now
        // Small steps, however few pictures there are.
        let steps = max(1, Int((min(0.3, passed) / 0.07).rounded(.up)))
        for _ in 0..<steps { house.advance(by: min(0.3, passed) / Double(steps)) }
        point()
        refresh()
    }

    override func layout() { super.layout(); refresh() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); matchScreen(); refresh() }

    private func matchScreen() {
        guard let space = (window?.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace, space.model == .rgb else { return }
        guard !CFEqual(space, HouseBitmap.space) else { return }
        HouseBitmap.space = space
        roomKey = nil; tagPicture = nil; extraPicture = nil
    }

    // MARK: Drawing

    private var zoom: CGFloat { max(0.1, bounds.width / CatHouse.size.width) }

    private func refresh() {
        guard bounds.width > 1, !kinds.isEmpty else { return }
        let pixels = (window?.backingScaleFactor ?? 2) * zoom, now = Date()
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        // The clock on the wall belongs to the furniture: once a minute.
        let key = "\(theme) \(pixels) \(Int(now.timeIntervalSinceReferenceDate / 60))"
        if key != roomKey {
            roomKey = key
            let size = CatHouse.size
            if let c = HouseBitmap.make(width: Int((size.width * pixels).rounded()), height: Int((size.height * pixels).rounded())) {
                c.translateBy(x: 0, y: CGFloat(c.height)); c.scaleBy(x: pixels, y: -pixels)
                house.drawRoom(in: c, theme: theme, scale: pixels, date: now)
                room.contents = c.makeImage()
            }
        }
        if room.frame != bounds { room.frame = bounds; stage.frame = bounds }

        var gone = Set(actors.keys)
        for (order, sprite) in house.sprites(theme: theme, scale: pixels, date: now).enumerated() {
            gone.remove(sprite.id)
            let actor = actors[sprite.id] ?? {
                let layer = CALayer()
                layer.anchorPoint = .zero
                actors[sprite.id] = layer
                stage.addSublayer(layer)
                return layer
            }()
            place(actor, sprite.image, size: sprite.frame.size, order: CGFloat(order), alpha: Float(sprite.alpha),
                  at: CGAffineTransform(translationX: sprite.frame.minX, y: sprite.frame.minY).concatenating(sprite.transform))
        }
        for id in gone { actors.removeValue(forKey: id)?.removeFromSuperlayer() }
        showTag(scale: pixels)
        showExtra(scale: pixels)
    }

    /// Only what changed is set: an untouched layer costs nothing.
    private func place(_ layer: CALayer, _ image: CGImage, size: CGSize, order: CGFloat, alpha: Float, at transform: CGAffineTransform) {
        let transform = transform.concatenating(CGAffineTransform(scaleX: zoom, y: zoom))
        if (layer.contents as AnyObject?) !== image { layer.contents = image }
        if layer.bounds.size != size { layer.bounds = CGRect(origin: .zero, size: size) }
        if layer.zPosition != order { layer.zPosition = order }
        if abs(layer.opacity - alpha) > 0.02 { layer.opacity = alpha }
        if layer.affineTransform() != transform { layer.setAffineTransform(transform) }
        if layer.isHidden { layer.isHidden = false }
    }

    private func showTag(scale: CGFloat) {
        guard var label = pointed else { if !nameTag.isHidden { nameTag.isHidden = true }; return }
        let anchor = label.anchor
        label.anchor = .zero
        if tagPicture?.label != label || tagPicture?.theme != theme { tagPicture = tagImage(label, scale: scale).map { (label, theme, $0.0, $0.1) } }
        guard let picture = tagPicture else { return }
        let x = min(CatHouse.size.width - picture.size.width, max(0, anchor.x - picture.size.width / 2)), y = max(0, anchor.y - picture.size.height + 3)
        nameTag.anchorPoint = .zero
        place(nameTag, picture.image, size: picture.size, order: 10_000, alpha: 1, at: CGAffineTransform(translationX: x.rounded(), y: y.rounded()))
    }

    /// "+3" for the sessions the house has no room for.
    private func showExtra(scale: CGFloat) {
        guard house.hiddenAdults > 0 else { if !extra.isHidden { extra.isHidden = true }; return }
        if extraPicture?.count != house.hiddenAdults || extraPicture?.theme != theme {
            let text = styled("+\(house.hiddenAdults)", 9, .semibold, 0.6), size = CGSize(width: ceil(text.size().width), height: 12)
            extraPicture = picture(size, scale: scale) { _ in text.draw(at: .zero) }.map { (house.hiddenAdults, theme, $0, size) }
        }
        guard let picture = extraPicture else { return }
        extra.anchorPoint = .zero
        place(extra, picture.image, size: picture.size, order: 9_999, alpha: 1, at: CGAffineTransform(translationX: 314 - picture.size.width, y: 176))
    }

    private func picture(_ size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) -> CGImage? {
        guard let c = HouseBitmap.make(width: Int((size.width * scale).rounded(.up)), height: Int((size.height * scale).rounded(.up))) else { return nil }
        c.translateBy(x: 0, y: CGFloat(c.height)); c.scaleBy(x: CGFloat(c.width) / size.width, y: -CGFloat(c.height) / size.height)
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        draw(c)
        return c.makeImage()
    }

    private func styled(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ tone: CGFloat) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(cgColor: theme.tone(tone)) ?? .labelColor])
    }

    /// Text is slow to draw, and the tag moves along with its cat.
    private func tagImage(_ label: CatHouse.Label, scale: CGFloat) -> (CGImage, CGSize)? {
        let words = HouseWords.tag(label)
        let name = styled(HouseWords.short(words.title, 24), 10, .bold, 1), more = styled(HouseWords.short(words.detail, 34), 9, .medium, 0.68)
        let width = max(name.size().width + 9, more.size().width) + 14, height: CGFloat = words.detail.isEmpty ? 17 : 29, margin: CGFloat = 5
        let size = CGSize(width: ceil(width + margin * 2), height: height + margin * 2)
        let image = picture(size, scale: scale) { context in
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -1), blur: 4 * scale, color: CGColor(gray: 0, alpha: 0.3))
            context.setFillColor(theme.tone(theme.dark ? 0.16 : 0, alpha: 0.97))
            context.addPath(CGPath(roundedRect: CGRect(x: margin, y: margin, width: width, height: height), cornerWidth: 7, cornerHeight: 7, transform: nil)); context.fillPath()
            context.restoreGState()
            context.setFillColor(HouseWords.color(label.provider).cgColor); context.fillEllipse(in: CGRect(x: margin + 7, y: margin + 6, width: 5, height: 5))
            name.draw(at: CGPoint(x: margin + 16, y: margin + 2))
            if !words.detail.isEmpty { more.draw(at: CGPoint(x: margin + 7, y: margin + 15)) }
        }
        return image.map { ($0, size) }
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    private func place(_ event: NSEvent) -> CGPoint {
        let at = convert(event.locationInWindow, from: nil)
        return CGPoint(x: at.x / zoom, y: at.y / zoom)
    }

    /// Looks who is under the pointer. The cursor is set only when that
    /// changes; setting it for every movement cost more than the drawing.
    private func point() {
        pointed = pointer.flatMap { house.label(at: $0) }
        guard (pointed != nil) != overCat else { return }
        overCat = pointed != nil
        (overCat ? NSCursor.pointingHand : .arrow).set()
    }

    override func mouseMoved(with event: NSEvent) {
        pointer = place(event)
        if still { point(); refresh() }
    }

    override func mouseExited(with event: NSEvent) { pointer = nil; point(); if still { refresh() } }

    override func mouseDown(with event: NSEvent) {
        let at = place(event)
        guard let onDrag else { return tap(at) }
        // Moved: the window goes along. Let go in place: a click.
        WindowDrag.moves(event, by: 5) ? onDrag(event) : tap(at)
    }

    private func tap(_ point: CGPoint) {
        guard !still else { return }
        house.tap(at: point)
        refresh()
    }
}

/// Whether anybody can be looking at the Mac.
enum Attention {
    /// Without keyboard or mouse for this long, nobody is there. Also catches
    /// a display dimmed to black, which macOS still reports as on.
    /// `-HMUIdlePause <seconds>` shortens it for a check.
    static let patience: TimeInterval = {
        let override = UserDefaults.standard.double(forKey: "HMUIdlePause")
        return override > 0 ? override : 600
    }()

    static var isGone: Bool {
        guard let any = CGEventType(rawValue: ~0) else { return false }
        return CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any) > patience
    }
}

/// What the house calls its residents.
enum HouseWords {
    static func color(_ provider: Provider) -> NSColor {
        switch provider {
        case .claude: return NSColor(srgbRed: 1, green: 0.58, blue: 0.25, alpha: 1)
        case .codex: return NSColor(srgbRed: 0.31, green: 0.68, blue: 0.95, alpha: 1)
        case .antigravity: return NSColor(srgbRed: 0.69, green: 0.55, blue: 1, alpha: 1)
        }
    }

    static var hint: String {
        UIText.t("이 Mac에서 돌아가는 세션이 고양이로 살아요. 고양이를 누르면 쓰다듬고, 바닥을 누르면 레이저를 쫓아와요.",
                 "Sessions on this Mac live here as cats. Click a cat to pet it, or the floor for a laser to chase.")
    }

    static func short(_ text: String, _ limit: Int) -> String { text.count > limit ? text.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…" : text }

    static func babies(_ kind: RunnerKind, _ count: Int) -> String {
        switch kind {
        case .cat: return UIText.t("아깽이 \(count)마리", count == 1 ? "1 kitten" : "\(count) kittens")
        case .puppy: return UIText.t("꼬물이 \(count)마리", count == 1 ? "1 puppy" : "\(count) puppies")
        case .bunny: return UIText.t("아기 토끼 \(count)마리", count == 1 ? "1 baby bunny" : "\(count) baby bunnies")
        case .fox: return UIText.t("아기 여우 \(count)마리", count == 1 ? "1 fox cub" : "\(count) fox cubs")
        }
    }

    static func tag(_ label: CatHouse.Label) -> (title: String, detail: String) {
        // A kitten is named after its errand.
        if label.isKitten { return (label.detail, label.name) }
        var parts: [String] = []
        if !label.detail.isEmpty, label.detail != label.name { parts.append(label.detail) }
        switch label.state {
        case .working: parts.append(label.kittens > 0 ? babies(label.kind, label.kittens) : UIText.t("일하는 중", "Working"))
        case .waiting: parts.append(UIText.t("답을 기다려요", "Waiting for you"))
        case .resting: parts.append(UIText.t("쉬는 중", "Resting"))
        }
        return (label.name, parts.joined(separator: " · "))
    }
}
