import Foundation

/// The menu bar characters ("pixel pals"). Each pal is a 38×20 pixel sprite
/// whose body doubles as the gauge: the upper gauge is the 5-hour session,
/// the lower one the week. Pure geometry here; the app and the probe paint
/// the returned pixels with `PalPalette`.
public enum PalKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case fox
    case cat
    case whale
    case snail

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fox: return "Fox"
        case .cat: return "Long cat"
        case .whale: return "Whale"
        case .snail: return "Snail"
        }
    }

    /// Facing in the sprite grid. Pals are mirrored so the pair faces each other.
    var facesRight: Bool { self == .fox }
}

/// Paint tokens. `main`…`light` come from the service's palette.
public enum PalInk: Hashable, Sendable {
    /// Silhouette lines: dark on a light menu bar, light on a dark one.
    case outline
    case ink, cream, rose, gold, goldShade, dust, white, sleepZ, question, sweatLight, sweatDark
    case main, shade, empty, notch, light, warning, critical
}

public struct PalPixel: Hashable, Sendable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int
    public let ink: PalInk
    /// Which pal drew it (0 or 1), or -1 for scene props such as the ball.
    public let slot: Int

    public init(x: Int, y: Int, width: Int, height: Int, ink: PalInk, slot: Int = -1) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.ink = ink
        self.slot = slot
    }
}

/// What a pal shows: remaining quota and how it behaves.
public struct PalMood: Hashable, Sendable {
    /// Remaining percent, 0...100.
    public var session: Int?
    public var weekly: Int?
    /// A limit is used up: the pal sleeps whatever the activity.
    public var sleeping: Bool
    /// No trustworthy value yet: gray with a question mark.
    public var waiting: Bool
    /// 0 resting (breathing only), 1 working (walking), 2 busy (running).
    public var activity: Int
    public var frame: Int
    public var blinking: Bool
    /// No five-hour limit: one big gauge for the week, and a floating ∞.
    public var unlimited = false

    public init(session: Int?, weekly: Int?, sleeping: Bool = false, waiting: Bool = false,
                activity: Int = 0, frame: Int = 0, blinking: Bool = false) {
        self.session = session
        self.weekly = weekly
        self.sleeping = sleeping
        self.waiting = waiting
        self.activity = activity
        self.frame = frame
        self.blinking = blinking
    }

    public static func slots(_ snapshot: UsageSnapshot, freshness: Freshness, now: Date) -> [DisplayLine?] {
        let lines = UsageDisplay.headlineLines(for: snapshot, freshness: freshness, now: now)
        if lines.count == 1 && snapshot.session == nil && snapshot.weekly != nil {
            return [nil, lines.first]
        }
        return [lines.first, lines.dropFirst().first]
    }

    public init(snapshot: UsageSnapshot, freshness: Freshness, now: Date, activity: Int) {
        let rows = Self.slots(snapshot, freshness: freshness, now: now)
        let paused = rows[0]?.isPaused == true
        let top = paused ? 0 : rows[0]?.remainingPercent
        let bottom = rows[1]?.remainingPercent
        let exhausted = snapshot.headlineWindows.contains { $0.usedPercent >= 100 && !$0.isResetPassed(now: now) }
        self.init(session: top, weekly: bottom, sleeping: paused || exhausted,
                  waiting: !paused && rows.allSatisfy { $0?.isUnknown ?? true }, activity: activity)
        unlimited = rows[0]?.isUnlimited == true && !waiting
    }

    public var isLow: Bool { !sleeping && !waiting && [session, weekly].compactMap { $0 }.contains { $0 <= 10 } }
    var inhale: Int { !moving && !waiting && odd ? 1 : 0 }
    var moving: Bool { activity > 0 && !sleeping && !waiting }
    var odd: Bool { frame % 2 == 1 }
}

/// Two pals playing together now and then.
public enum PalScene: String, CaseIterable, Sendable {
    case boop
    case ball
    case race, butterfly, crown, blanket, stretch, wake

    public var duration: TimeInterval {
        switch self {
        case .boop: return 2.8
        case .ball: return 3.9
        case .race, .blanket: return 3.2
        case .butterfly: return 4
        case .stretch, .wake, .crown: return 2.4
        }
    }
}

/// Event scenes are triggered by transitions. Ambient scenes use a shuffle bag.
public struct PalSceneDeck {
    private var pending: [PalScene] = []
    private var last: PalScene?
    public init() {}

    public mutating func next() -> PalScene {
        if pending.isEmpty {
            pending = [.boop, .ball, .race, .butterfly, .crown].shuffled()
            if pending.last == last { pending.swapAt(0, pending.count - 1) }
        }
        let picked = pending.removeLast()
        last = picked
        return picked
    }
}

public enum PalActivity {
    /// Output tokens per minute on this Mac → 0 resting, 1 working, 2 busy.
    public static func level(tokensPerMinute: Int) -> Int {
        tokensPerMinute <= 0 ? 0 : tokensPerMinute < 2_000 ? 1 : 2
    }

    /// One beat of the animation clock. macOS redraws the menu bar item and
    /// its copies for every change (about 13 ms of CPU each), so nothing moves
    /// faster than this, and every interval is a whole number of beats: two
    /// pals then change in the same redraw instead of two.
    public static let beat: TimeInterval = 0.2

    /// Seconds per animation frame at each level; sleeping pals breathe slowly.
    public static func frameInterval(level: Int, sleeping: Bool) -> TimeInterval {
        beat * Double(beats(level: level, sleeping: sleeping))
    }

    public static func beats(level: Int, sleeping: Bool) -> Int {
        if sleeping { return 8 }
        switch level {
        case 2: return 1
        case 1: return 2
        default: return 4
        }
    }
}

public enum PixelPals {
    public static let width = 38
    public static let height = 20
    public static let gap = 4

    /// `spread` is room behind every pal, for its numbers.
    public static func pairWidth(count: Int, spread: Int = 0) -> Int {
        max(1, count) * (width + spread) + max(0, count - 1) * gap
    }

    /// One pal in its own 38×20 grid.
    public static func pixels(_ kind: PalKind, mood: PalMood, mirrored: Bool = false) -> [PalPixel] {
        let canvas = PalCanvas(originX: 0, originY: 0, mirrored: mirrored, slot: 0)
        canvas.draw(kind, mood: mood)
        return canvas.pixels
    }

    /// The menu bar row: one pal, or two facing each other, optionally in a scene.
    /// `progress` runs 0...1 through the scene.
    public static func pixels(for pals: [(kind: PalKind, mood: PalMood)], scene: PalScene? = nil, progress: Double = 0, actor: Int = 0, spread: Int = 0) -> [PalPixel] {
        guard pals.count >= 2 else {
            return pals.first.map { pixels($0.kind, mood: $0.mood) } ?? []
        }
        // Three walk in a row and do not play together.
        guard pals.count == 2 else {
            return pals.enumerated().flatMap { slot, pal -> [PalPixel] in
                let canvas = PalCanvas(originX: slot * (width + gap + spread), originY: pal.mood.moving && pal.mood.odd && pal.kind != .snail ? -1 : 0,
                                       mirrored: !pal.kind.facesRight, slot: slot)
                canvas.draw(pal.kind, mood: pal.mood)
                return canvas.pixels
            }
        }
        let u = max(0, min(1, progress))
        var shift = 0
        var heart = false
        var ball: (Int, Int)?
        var jump = [0, 0]
        let target = actor == 1 ? 1 : 0
        let center = target == 0 ? 31 : 48
        var activityOverride: Int?
        switch scene {
        case .boop?:
            let approach = u < 0.3 ? u / 0.3 : u < 0.72 ? 1 : max(0, (1 - u) / 0.28)
            shift = jsRound(approach * 3)
            heart = u > 0.32 && u < 0.75
            activityOverride = (u < 0.3 || u > 0.72) ? 1 : 0
        case .race?:
            activityOverride = 2
        case .ball?:
            let pass = min(2, Int(u * 3))
            let v = u * 3 - Double(pass)
            let fromLeft = pass % 2 == 0
            let x = fromLeft ? 32 + 13 * v : 45 - 13 * v
            ball = (jsRound(x), jsRound(8 - 7 * sin(Double.pi * v)))
            if v > 0.9 { jump[fromLeft ? 1 : 0] = -1 }
        case .wake?:
            jump[target] = -jsRound(abs(sin(u * .pi * 2)) * 2)
        case .butterfly?:
            jump[u < 0.5 ? 0 : 1] = -jsRound(abs(sin(u * .pi * 2)))
        case .stretch?, .blanket?, .crown?, nil:
            break
        }

        var result: [PalPixel] = []
        for (slot, pal) in pals.prefix(2).enumerated() {
            var mood = pal.mood
            if let activityOverride { mood.activity = activityOverride }
            // The scene clock keeps the stride independent of the idle timer.
            if let scene, activityOverride != nil {
                mood.frame = Int(u * scene.duration / PalActivity.frameInterval(level: mood.activity, sleeping: false))
            }
            if scene == .stretch && slot == target {
                mood.blinking = u > 0.2 && u < 0.75
                mood.activity = 0
                mood.frame = u > 0.15 && u < 0.8 ? 1 : 0
            }
            // The left pal faces right and the right pal faces left.
            let mirrored = (slot == 0) != pal.kind.facesRight
            let bob = mood.moving && mood.odd && pal.kind != .snail ? -1 : 0
            let canvas = PalCanvas(originX: slot == 0 ? shift : width + gap - shift,
                                   originY: bob + jump[slot], mirrored: mirrored, slot: slot)
            canvas.draw(pal.kind, mood: mood)
            result += canvas.pixels
        }
        func prop(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ ink: PalInk) {
            result.append(PalPixel(x: x, y: y, width: w, height: h, ink: ink))
        }
        switch scene {
        case .butterfly?:
            let x = jsRound(40 - 11 * cos(2 * .pi * u))
            let y = jsRound(4 + 2 * sin(4 * .pi * u))
            let wing = Int(u * 20) % 2 + 1
            prop(x - wing, y, wing, 2, .rose)
            prop(x + 1, y, wing, 2, .rose)
            prop(x, y + 1, 1, 2, .goldShade)
        case .crown?:
            let y = jsRound(2 * abs(cos(u * .pi)))
            prop(center - 3, y + 2, 7, 2, .goldShade)
            prop(center - 3, y + 2, 7, 1, .gold)
            for dx in [-3, 0, 3] { prop(center + dx, y, 1, 2, .gold) }
        case .blanket?:
            let width = max(1, jsRound(min(1, u * 3, (1 - u) * 5) * 15))
            let x = target == 0 ? 37 - width : 43
            prop(x, 14, width, 4, .sleepZ)
            prop(x, 14, width, 1, .cream)
            for col in stride(from: 1, to: width, by: 3) { prop(x + col, 16, 1, 1, .white) }
        case .wake?, .stretch?:
            let y = 7 - jsRound(5 * u)
            for dx in [-6, 6] {
                prop(center + dx - 1, y, 3, 1, .gold)
                prop(center + dx, y - 1, 1, 3, .gold)
            }
        default: break
        }
        if let (bx, by) = ball {
            result.append(PalPixel(x: bx, y: by, width: 2, height: 2, ink: .gold))
            result.append(PalPixel(x: bx, y: by + 1, width: 1, height: 1, ink: .goldShade))
        }
        if heart {
            let hx = pairWidth(count: 2) / 2 - 2
            for (x, y, w) in [(1, 0, 1), (3, 0, 1), (0, 1, 5), (1, 2, 3), (2, 3, 1)] {
                result.append(PalPixel(x: hx + x, y: y, width: w, height: 1, ink: .rose))
            }
        }
        return result
    }

    /// JavaScript's Math.round, which the mockups were drawn with (halves round up).
    static func jsRound(_ value: Double) -> Int { Int((value + 0.5).rounded(.down)) }
}

/// RGB colors for the paint tokens, shared by the app and the probe.
public enum PalPalette {
    public static func rgb(_ ink: PalInk, provider: Provider, waiting: Bool, darkBar: Bool = false) -> UInt32 {
        switch ink {
        case .outline: return darkBar ? 0xF4EFE4 : 0x272842
        case .ink: return 0x272842
        case .cream: return 0xFFF4D7
        case .rose: return 0xF38787
        case .gold: return 0xFFCB53
        case .goldShade: return 0xE0A020
        case .dust: return 0xC9BFAE
        case .white: return 0xFFFFFF
        case .sleepZ: return 0x8F9BD0
        case .question: return 0x7D8585
        case .sweatLight: return 0xBFE6FF
        case .sweatDark: return 0x7CC7F2
        case .warning: return 0xF0A020
        case .critical: return 0xE5484D
        case .main, .shade, .empty, .notch, .light:
            let set = waiting ? waitingSet : provider == .claude ? claudeSet : provider == .codex ? codexSet : antigravitySet
            switch ink {
            case .shade: return set.shade
            case .empty: return set.empty
            case .notch: return set.notch
            case .light: return set.light
            default: return set.main
            }
        }
    }

    private typealias BodySet = (main: UInt32, shade: UInt32, empty: UInt32, notch: UInt32, light: UInt32)
    private static let waitingSet: BodySet = (0xAAB1B1, 0x8B9292, 0x5F6565, 0x5F6565, 0xD5D9D9)
    private static let claudeSet: BodySet = (0xFF9C52, 0xE0702F, 0x5A3A2E, 0x80594A, 0xFFE0BD)
    private static let codexSet: BodySet = (0x5CBCF7, 0x2F86D0, 0x26374F, 0x46607F, 0xD9F1FF)
    private static let antigravitySet: BodySet = (0xB99BFF, 0x8660D6, 0x3A2E58, 0x63538A, 0xE9DEFF)
}

/// Collects pixels in a pal's grid, mirrored and offset as asked.
final class PalCanvas {
    private(set) var pixels: [PalPixel] = []
    let originX: Int
    let originY: Int
    let mirrored: Bool
    let slot: Int

    init(originX: Int, originY: Int, mirrored: Bool, slot: Int) {
        self.originX = originX
        self.originY = originY
        self.mirrored = mirrored
        self.slot = slot
    }

    func px(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ ink: PalInk) {
        guard w > 0, h > 0 else { return }
        let gridX = mirrored ? PixelPals.width - x - w : x
        pixels.append(PalPixel(x: originX + gridX, y: originY + y, width: w, height: h, ink: ink, slot: slot))
    }

    // MARK: Building blocks

    /// A rectangle with a one-pixel outline and rounded corners.
    func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ fill: PalInk) {
        px(x + 1, y, w - 2, h, .outline)
        px(x, y + 1, w, h - 2, .outline)
        px(x + 1, y + 1, w - 2, h - 2, fill)
    }

    /// A silhouette from (y, x0, x1) rows, outlined one pixel all round.
    func blob(_ rows: [(Int, Int, Int)], _ fill: PalInk) {
        for (y, a, b) in rows { px(a - 1, y - 1, b - a + 3, 3, .outline) }
        for (y, a, b) in rows { px(a, y, b - a + 1, 1, fill) }
    }

    static func gaugeInk(_ remaining: Int) -> PalInk {
        remaining <= 5 ? .critical : remaining <= 10 ? .warning : .main
    }

    /// Readability rules shared by every gauge: solid fill with a top
    /// highlight and a bright cap on the leading edge; a darker empty part
    /// with a faint halfway notch, so "more or less than half" reads at
    /// menu bar size. Low values keep their warning color to the edge.
    private func cell(_ x: Int, _ y: Int, _ h: Int, index: Int, length: Int, filled: Int, fill: PalInk) {
        guard index < filled else {
            px(x, y, 1, h, .empty)
            if index == length / 2 { px(x, y, 1, h, .notch) }
            return
        }
        let cap = index == filled - 1 && filled < length && fill == .main
        px(x, y, 1, h, cap ? .light : fill)
        if !cap { px(x, y, 1, 1, .light) }
    }

    /// A horizontal gauge growing away from the body: `x` is the body end,
    /// `direction` the growth direction, `wave` a per-column vertical offset.
    func gauge(_ x: Int, _ y: Int, length: Int, height h: Int, remaining n: Int?, direction: Int,
               wave: ((Int, Int) -> Int)? = nil) {
        guard let n else { return }
        let filled = max(n > 0 ? 1 : 0, PixelPals.jsRound(Double(length * max(0, n)) / 100))
        let fill = Self.gaugeInk(n)
        for i in 0...length {
            let cx = x + direction * i
            let dy = wave?(i, length) ?? 0
            if i == length {
                px(cx, y + dy, 1, h, .outline)
                continue
            }
            px(cx, y - 1 + dy, 1, h + 2, .outline)
            cell(cx, y + dy, h, index: i, length: length, filled: filled, fill: fill)
        }
    }

    /// Seven wide, bobbing, with a glint that runs along it.
    func infinity(_ x: Int, _ y: Int, _ frame: Int) {
        let y = y + (frame % 4 < 2 ? 0 : 1)
        let parts = [(1, 0, 2), (4, 0, 2), (0, 1, 1), (3, 1, 1), (6, 1, 1), (1, 2, 2), (4, 2, 2)]
        for (dx, dy, w) in parts { px(x + dx - 1, y + dy, w + 2, 1, .ink); px(x + dx, y + dy - 1, w, 3, .ink) }
        for (dx, dy, w) in parts { px(x + dx, y + dy, w, 1, .gold) }
        let lit = [(1, 0), (3, 1), (5, 2), (6, 1), (5, 0), (3, 1), (1, 2), (0, 1)][frame % 8]
        px(x + lit.0, y + lit.1, 1, 1, .white)
    }

    func eyes(_ mood: PalMood, _ a: Int, _ b: Int, _ y: Int) {
        if mood.sleeping || mood.blinking {
            px(a - 1, y + 1, 2, 1, .ink); px(b, y + 1, 2, 1, .ink)
        } else if mood.waiting {
            px(a, y + 1, 1, 1, .ink); px(b, y + 1, 1, 1, .ink)
        } else {
            px(a, y, 1, 2, .ink); px(b, y, 1, 2, .ink)
        }
    }

    func legs(_ mood: PalMood, _ xs: [Int], _ y: Int) {
        let step = mood.frame % 4
        for (k, x) in xs.enumerated() {
            let lift = mood.moving && ((k % 2 == 0 && step == 0) || (k % 2 == 1 && step == 2))
            let dx = lift && mood.activity == 2 ? 1 : 0
            let dy = lift ? -1 : 0
            px(x + dx, y + dy, 2, 1, .shade)
            px(x + dx, y + 1 + dy, 2, 1, .outline)
        }
    }

    func sleepZ(_ x: Int, _ y: Int, _ frame: Int) {
        let k = frame % 3
        px(x, y - k, 3, 1, .sleepZ); px(x + 1, y + 1 - k, 1, 1, .sleepZ); px(x, y + 2 - k, 3, 1, .sleepZ)
    }

    func question(_ x: Int, _ y: Int) {
        px(x, y, 3, 1, .question); px(x + 2, y + 1, 1, 1, .question)
        px(x + 1, y + 2, 1, 1, .question); px(x + 1, y + 4, 1, 1, .question)
    }

    func sweat(_ x: Int, _ y: Int) {
        px(x, y, 1, 1, .sweatLight); px(x, y + 1, 1, 1, .sweatDark)
    }

    // MARK: Sprites (natural facing)

    func draw(_ kind: PalKind, mood: PalMood) {
        switch kind {
        case .fox: fox(mood)
        case .cat: cat(mood)
        case .whale: whale(mood)
        case .snail: snail(mood)
        }
    }

    /// Two tails are the gauges; they swish harder the busier the fox is.
    private func fox(_ t: PalMood) {
        func wave(_ phase: Double) -> (Int, Int) -> Int {
            { i, length in
                if t.sleeping || t.waiting { return 0 }
                if t.activity == 0 { return t.odd && i > length - 4 ? -1 : 0 }
                if i < 4 { return 0 }
                return PixelPals.jsRound(sin(Double(t.frame) * .pi / 2 + Double(i) * 0.5 + phase) * (t.activity == 2 ? 1.4 : 0.8))
            }
        }
        if t.unlimited {
            gauge(20, 6, length: 17, height: 6, remaining: t.weekly, direction: -1, wave: wave(0.8))
            infinity(6, 0, t.frame)
        } else {
            gauge(20, 5, length: 17, height: 3, remaining: t.session, direction: -1, wave: wave(0))
            gauge(20, 10, length: 17, height: 3, remaining: t.weekly, direction: -1, wave: wave(1.6))
        }
        box(19, 7 - t.inhale, 9, 8 + t.inhale, .main); px(21, 12, 5, 2, .cream)
        legs(t, [20, 23, 28, 31], 15)
        box(26, 4, 11, 10, .main)
        px(27, 1, 1, 3, .outline); px(28, 2, 1, 2, .outline); px(29, 3, 1, 1, .outline); px(28, 3, 1, 1, .shade)
        px(35, 1, 1, 3, .outline); px(34, 2, 1, 2, .outline); px(33, 3, 1, 1, .outline); px(34, 3, 1, 1, .shade)
        eyes(t, 29, 33, 7)
        px(28, 10, 1, 1, .rose); px(34, 10, 1, 1, .rose); px(30, 10, 3, 3, .cream); px(31, 10, 1, 1, .ink)
        if t.activity == 2 && t.moving && t.odd { px(15, 16, 2, 1, .dust) }
        if t.isLow { sweat(37, 5) }
        if t.sleeping { sleepZ(33, 0, t.frame) }
        if t.waiting { question(22, 0) }
    }

    /// The long body carries two stripes as gauges; the tail tip flicks while walking.
    private func cat(_ t: PalMood) {
        box(9, 6 - t.inhale, 26, 9 + t.inhale, .main)
        if t.unlimited {
            gauge(11, 8, length: 21, height: 5, remaining: t.weekly, direction: 1)
            infinity(17, 1, t.frame)
        } else {
            gauge(11, 8, length: 21, height: 2, remaining: t.session, direction: 1)
            gauge(11, 11, length: 21, height: 2, remaining: t.weekly, direction: 1)
        }
        let tip = t.moving ? t.frame % 2 : 0
        box(33, 3, 3, 6, .main); box(34 + tip, 1, 3, 4, .main)
        legs(t, [11, 15, 27, 31], 15)
        box(1, 4, 10, 10, .main)
        px(2, 1, 1, 3, .outline); px(3, 2, 1, 2, .outline); px(4, 3, 1, 1, .outline); px(3, 3, 1, 1, .shade)
        px(9, 1, 1, 3, .outline); px(8, 2, 1, 2, .outline); px(7, 3, 1, 1, .outline); px(8, 3, 1, 1, .shade)
        px(5, 5, 1, 1, .shade); px(4, 6, 1, 1, .shade); px(6, 6, 1, 1, .shade)
        eyes(t, 3, 7, 8)
        px(2, 10, 1, 1, .rose); px(8, 10, 1, 1, .rose); px(4, 10, 3, 2, .cream); px(5, 10, 1, 1, .ink)
        if t.activity == 2 && !t.sleeping && t.odd { px(36, 16, 2, 1, .dust) }
        if t.isLow { sweat(0, 4) }
        if t.sleeping { sleepZ(4, 0, t.frame) }
        if t.waiting { question(16, 1) }
    }

    /// Two arching water streams from the blowhole are the gauges.
    private func whale(_ t: PalMood) {
        let fy = t.moving ? [0, -1, 0, 1][t.frame % 4] * (t.activity == 2 ? 2 : 1) : (t.odd && !t.sleeping ? -1 : 0)
        blob([(4, 9, 10), (5, 9, 10), (6, 9, 10), (7, 9, 10)], .light)
        func arc(_ lift: Double, _ fall: Double) -> (Int, Int) -> Int {
            { i, length in
                let u = Double(i) / Double(length)
                let spray = t.moving && i > length - 3 ? ((t.frame + i) % 2 == 1 ? -1 : 0) : 0
                return PixelPals.jsRound(-lift * 4 * u * (1 - u) + fall * u) + spray
            }
        }
        func stream(_ y: Int, _ length: Int, _ n: Int?, _ lift: Double, _ fall: Double) {
            guard let n else { return }
            let w = arc(lift, fall)
            let filled = PixelPals.jsRound(Double(length * max(0, n)) / 100)
            gauge(11, y, length: length, height: 2, remaining: n, direction: 1, wave: w)
            // Shimmer travels along the water; drops fall from the tip.
            if filled > 1 {
                for i in 0..<(filled - 1) where (i + (t.sleeping ? 0 : t.frame)) % 4 == 0 {
                    px(11 + i, y + 1 + w(i, length), 1, 1, .white)
                }
            }
            let tx = 11 + length, ty = y + w(length, length) + 2
            let k = t.sleeping || t.waiting ? -1 : t.frame % 3
            if filled > 0 && k >= 0 {
                px(tx + (k > 0 ? 1 : 0), ty + k, 1, 1, .light)
                if k == 2 { px(tx - 2, ty + 1, 1, 1, .light) }
            }
        }
        if t.unlimited {
            gauge(11, 3, length: 20, height: 4, remaining: t.weekly, direction: 1, wave: arc(1.6, 0))
        } else {
            stream(2, 21, t.session, 1.6, 0)
            stream(6, 14, t.weekly, 1, 0)
        }
        blob([(10, 27, 30), (11, 27, 31), (12, 27, 31), (13, 26, 30)], .main)
        blob([(6 + fy, 30, 31), (6 + fy, 35, 36), (7 + fy, 30, 32), (7 + fy, 34, 36), (8 + fy, 31, 35), (9 + fy, 32, 34)], .main)
        blob([(8, 5, 17), (9, 3, 21), (10, 2, 24), (11, 1, 27), (12, 1, 27), (13, 1, 27), (14, 1, 27),
              (15, 2, 26), (16, 3, 23), (17, 6, 19)], .main)
        px(4, 15 - t.inhale, 19, 1 + t.inhale, .cream); px(6, 16, 15, 1, .cream)
        eyes(t, 6, 6, 10)
        px(7, 13, 1, 1, .rose); px(2, 13, 3, 1, .ink); px(9, 8, 2, 1, .ink)
        if t.unlimited { infinity(1, 2, t.frame) }
        if t.isLow { sweat(1, 7) }
        if t.sleeping { sleepZ(4, 3, t.frame) }
        if t.waiting { question(17, 3) }
    }

    /// Shell: outer ring = 5 hours, inner pie = week, one start line at 12 o'clock.
    private func snail(_ t: PalMood) {
        let bob = t.moving && t.odd ? -1 : -t.inhale
        let wiggle = t.moving ? t.frame % 2 : 0
        box(1, 14, 33, 4, .light)
        if t.moving { px(4 + (t.frame % 4) * 7, 16, 3, 1, .main) }
        box(1, 8, 7, 8, .main); px(5, 12, 1, 1, .rose); px(2, 13, 2, 1, .ink)
        px(2, 4, 1, 4, .outline); px(6, 4, 1, 4, .outline)
        box(0 - wiggle, 0, 4, 4, .main); box(5 + wiggle, 0, 4, 4, .main)
        if t.sleeping || t.blinking {
            px(1 - wiggle, 2, 2, 1, .ink); px(6 + wiggle, 2, 2, 1, .ink)
        } else {
            px(1 - wiggle, 1, 1, 2, .ink); px(6 + wiggle, 1, 1, 2, .ink)
        }
        func part(_ n: Int?, _ fraction: Double, _ edge: Double) -> PalInk {
            guard let n else { return .shade }
            let share = Double(n) / 100
            if n <= 0 || fraction >= share { return fraction < 0.5 && fraction > 0.47 ? .notch : .empty }
            return n > 10 && fraction > share - edge ? .light : Self.gaugeInk(n)
        }
        for y in 0..<18 {
            for x in 11..<30 {
                let dx = Double(x) + 0.5 - 20, dy = Double(y) + 0.5 - 8
                let d = (dx * dx + dy * dy).squareRoot()
                let fraction = (atan2(dx, -dy) + 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi) / (2 * .pi)
                var ink: PalInk?
                if d <= 8.3 && d > 7.3 { ink = .outline }
                else if t.unlimited && d <= 7.3 { ink = part(t.weekly, fraction, 0.05) }
                else if d > 4.6 && d <= 7.3 { ink = part(t.session, fraction, 0.05) }
                else if d > 3.7 && d <= 4.6 { ink = .outline }
                else if d <= 3.7 { ink = part(t.weekly, fraction, 0.09) }
                if ink != nil && dx > -0.6 && dx < 0 && dy < 0 && d <= 7.3 { ink = .outline }
                if let ink { px(x, y + bob, 1, 1, ink) }
            }
        }
        px(19, 7 + bob, 2, 2, .outline)
        if t.moving && t.activity == 2 && t.odd { px(34, 17, 2, 1, .dust) }
        if t.unlimited { infinity(30, 6, t.frame) }
        if t.isLow { sweat(9, 8) }
        if t.sleeping { sleepZ(10, 4, t.frame) }
        if t.waiting { question(9, 3) }
    }
}
