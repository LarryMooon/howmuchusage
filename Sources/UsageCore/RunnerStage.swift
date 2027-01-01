import CoreGraphics
import CoreText
import Foundation

/// Worn on some days or hours.
public enum RunnerCostume: Hashable, Sendable {
    case none, santa, nightcap

    /// Santa hats from 24 to 26 December, nightcaps from 1 to 5 in the morning.
    public static func current(at date: Date, calendar: Calendar = .current) -> RunnerCostume {
        let now = calendar.dateComponents([.month, .day, .hour], from: date)
        if now.month == 12, let day = now.day, (24...26).contains(day) { return .santa }
        if let hour = now.hour, (1..<5).contains(hour) { return .nightcap }
        return .none
    }
}

public enum RunnerScene: String, CaseIterable, Sendable {
    case boop, ball, race, butterfly, stretch
    case wake, refill
    case pet, snack, hop
    case fireworks, ufo

    public var duration: TimeInterval {
        switch self {
        case .hop: return 1.2
        case .wake: return 1.6
        case .pet, .snack, .stretch: return 2.6
        case .boop, .refill: return 3
        case .race: return 3.2
        case .butterfly, .ball: return 4
        case .fireworks, .ufo: return 4.6
        }
    }

    /// Played now and then while both are awake.
    static let ambient: [RunnerScene] = [.boop, .ball, .race, .butterfly, .stretch]
}

/// One finished picture of the menu bar row. Equal pictures look the same, so
/// a drawn one can be kept.
public struct RunnerPicture: Hashable, Sendable {
    public struct Figure: Hashable, Sendable {
        public var provider: Provider
        public var kind: RunnerKind
        public var mood: PalMood
        public var pose: RunnerPose
        public var earTwitch: Bool
        public var stale: Bool
        /// Running subagents: little ones riding on the back, so the item
        /// never gets wider.
        public var kittens: Int

        public init(provider: Provider, kind: RunnerKind, mood: PalMood, pose: RunnerPose, earTwitch: Bool = false, stale: Bool = false, kittens: Int = 0) {
            self.provider = provider; self.kind = kind; self.mood = mood; self.pose = pose
            self.earTwitch = earTwitch; self.stale = stale; self.kittens = kittens
        }
    }

    public init(look: RunnerLook, figures: [Figure] = [], costume: RunnerCostume = .none) {
        self.look = look; self.figures = figures; self.costume = costume
    }

    public var look: RunnerLook
    public var figures: [Figure]
    public var scene: RunnerScene?
    /// Progress in ticks, so equal moments are equal pictures.
    public var sceneTick = 0
    /// The figure a scene is about.
    public var actor = 0
    public var costume: RunnerCostume
    /// Moves the ∞ gently.
    public var float = 0

    public static let gap: CGFloat = 2

    /// Room kept free behind every figure, for its numbers.
    public var spread: CGFloat = 0

    public static func width(count: Int, spread: CGFloat = 0) -> CGFloat {
        CGFloat(max(1, count)) * (Runners.width + spread) + CGFloat(max(0, count - 1)) * gap
    }

    public var width: CGFloat { Self.width(count: figures.count, spread: spread) }

    private func left(_ slot: Int) -> CGFloat { CGFloat(slot) * (Runners.width + Self.gap + spread) }
    /// A pair faces each other; three walk in a row.
    private func isMirrored(_ slot: Int) -> Bool { figures.count == 2 && slot == 1 }

    /// One figure without a scene, still in its place in the row. The two move
    /// at different speeds; kept apart, a few dozen pictures cover every pair.
    public func alone(_ slot: Int) -> RunnerPicture {
        var one = self
        one.only = slot
        one.scene = nil; one.sceneTick = 0; one.actor = 0
        for other in figures.indices where other != slot { one.figures[other] = figures[slot] }
        if !figures[slot].mood.unlimited && !figures[slot].mood.sleeping { one.float = 0 }
        return one
    }

    private var only: Int?

    /// y grows downward; props may reach a few points above the box.
    public func draw(in context: CGContext, darkBar: Bool) {
        let u = scene.map { min(1, CGFloat(sceneTick) * CGFloat(RunnerStage.tick) / CGFloat($0.duration)) } ?? 0
        let time = CGFloat(sceneTick) * CGFloat(RunnerStage.tick)
        // Comes together, stays, goes back.
        let near = u < 0.25 ? u / 0.25 : u > 0.8 ? (1 - u) / 0.2 : 1
        let ink = Runners.ink(darkBar: darkBar)

        for (slot, figure) in figures.enumerated() where only == nil || only == slot {
            var figure = figure
            let mine = slot == actor
            var shift = CGPoint.zero, turn: CGFloat = 0
            let t = sceneTick
            func pose(_ move: RunnerPose.Move, every: Int = 1) { figure.pose = RunnerPose(move: move, step: (t / every) % RunnerPose.steps(move)) }
            switch scene {
            case .boop?:
                shift.x = near * 3
                if near < 1 { pose(.walk, every: 1) } else { pose(.sit, every: 4); figure.mood.blinking = true }
            case .ball?:
                pose(.sit, every: 4)
                let turnOf = Int(u * 4), v = u * 4 - CGFloat(turnOf)
                if (turnOf % 2 == 0) == (slot == 0) ? v < 0.14 : v > 0.86 { shift.y = -1.3 }
            case .race?:
                pose(.run); shift.x = sin(u * .pi * 2 + CGFloat(slot) * 1.4) * 1.4
            case .butterfly?: pose(.sit, every: 4)
            case .stretch? where mine: u < 0.85 ? pose(.stretch, every: 4) : pose(.sit, every: 4)
            case .wake? where mine: pose(.sit, every: 4); shift.y = -abs(sin(u * .pi * 2)) * 2.4
            case .pet? where mine:
                pose(.sit, every: 4); figure.mood.blinking = true; turn = sin(time * 5) * 0.03
            case .snack? where mine:
                pose(.sit, every: 4); figure.mood.blinking = u > 0.45 && (t / 2) % 2 == 0
            case .hop? where mine:
                pose(.run); figure.pose.step = 0; shift.y = -sin(u * .pi) * 4.5
                turn = -2 * .pi * max(0, min(1, (u - 0.1) / 0.8))
            case .refill? where mine: shift.y = -abs(sin(u * .pi * 3)) * 1.6; pose(.sit, every: 4)
            case .ufo? where mine:
                pose(.sit, every: 4)
                shift.y = -2.6 * max(0, min(1, u < 0.6 ? (u - 0.28) / 0.18 : (0.9 - u) / 0.18))
                turn = shift.y < -0.2 ? sin(time * 6) * 0.1 : 0
            case .fireworks?: pose(.sit, every: 4)
            default: break
            }

            let left = left(slot), mirrored = isMirrored(slot)
            context.saveGState()
            context.translateBy(x: left, y: 0)
            if mirrored { context.translateBy(x: Runners.width, y: 0); context.scaleBy(x: -1, y: 1) }
            if figure.stale { context.setAlpha(0.6) }
            Runners.drawGround(figure.provider, mood: figure.mood, darkBar: darkBar, in: context)
            context.restoreGState()

            context.saveGState()
            context.translateBy(x: mirrored ? left - shift.x : left + shift.x, y: shift.y)
            if mirrored { context.translateBy(x: Runners.width, y: 0); context.scaleBy(x: -1, y: 1) }
            if turn != 0 {
                context.translateBy(x: 19, y: 13); context.rotate(by: turn); context.translateBy(x: -19, y: -13)
            }
            if figure.stale { context.setAlpha(0.6) }
            Runners.draw(.init(kind: figure.kind, look: look, provider: figure.provider, darkBar: darkBar), mood: figure.mood,
                         pose: figure.pose, earTwitch: figure.earTwitch, costume: costume, in: context)
            if figure.kittens > 0 { drawKittens(figure, darkBar: darkBar, mirrored: mirrored, in: context) }
            let head = Runners.skeleton(figure.pose).head
            if figure.mood.unlimited && !figure.mood.sleeping && figure.kittens == 0 {
                Props.infinity(CGPoint(x: 9, y: 4 + (float % 2 == 0 ? 0 : 0.6)), in: context)
            }
            if mine {
                if scene == .pet || (scene == .snack && u > 0.6) {
                    for i in 0..<2 {
                        let v = (u * 2 + CGFloat(i) * 0.5).truncatingRemainder(dividingBy: 1)
                        Props.heart(CGPoint(x: head.x - 9 - CGFloat(i) * 4, y: 9 - v * 8), 1.6, alpha: 1 - v, in: context)
                    }
                }
                if scene == .pet { Props.hand(CGPoint(x: head.x + sin(time * 6) * 1.8, y: head.y - 5.2), in: context) }
                if scene == .snack && u < 0.45 { Props.snack(figure.kind, CGPoint(x: head.x + 1.2, y: -4 + u * 30), in: context) }
            }
            context.restoreGState()
            // Letters are never mirrored.
            if figure.mood.sleeping { Props.snore(CGPoint(x: left + (mirrored ? 7 : 30), y: 7), float, ink, in: context) }
            if figure.mood.waiting { Props.question(CGPoint(x: left + (mirrored ? 30 : 10), y: 3), ink, in: context) }
        }
        props(u, time: time, near: near, in: context)
    }

    /// Up to three, two on the back and one on top. From four on a number
    /// takes the top place: above it the menu bar ends.
    private func drawKittens(_ figure: Figure, darkBar: Bool, mirrored: Bool, in context: CGContext) {
        let s = Runners.skeleton(figure.pose), size: CGFloat = 0.45, seated = figure.pose.move == .sit
        func back(_ t: CGFloat) -> CGPoint {
            let m = 1 - t, bend = CGPoint(x: (s.hip.x + s.chest.x) / 2, y: (s.hip.y + s.chest.y) / 2 - s.arch * 2)
            let x = m * m * s.hip.x + 2 * m * t * bend.x + t * t * s.chest.x, y = m * m * s.hip.y + 2 * m * t * bend.y + t * t * s.chest.y
            return CGPoint(x: x, y: y - (s.hipR + (s.chestR - s.hipR) * t) * 0.9 + 0.8)
        }
        let low = seated ? CGPoint(x: 9.6, y: 12.6) : back(0.62), next = seated ? CGPoint(x: 4.6, y: 20) : back(0.02)
        let places = [low, CGPoint(x: next.x - (seated ? 0 : 1.6), y: next.y), CGPoint(x: (low.x + next.x) / 2 - 0.4, y: min(low.y, next.y) - (seated ? 0 : 4.8))]
            // The menu bar ends just above; ears must not be cut off.
            .map { CGPoint(x: $0.x, y: max($0.y, 9.2)) }
        let shown = figure.kittens > 3 ? 2 : figure.kittens
        for i in (0..<shown).reversed() {
            // One family, one color: asleep as faint as she is, red when she is.
            var mood = PalMood(session: figure.mood.sleeping ? 0 : 100, weekly: 100, blinking: (figure.pose.step + i * 3) % 11 == 0)
            mood.sleeping = figure.mood.sleeping
            let pose = RunnerPose(move: .loaf, step: (figure.pose.step + i * 4) % RunnerPose.steps(.loaf))
            context.saveGState()
            context.translateBy(x: places[i].x, y: places[i].y); context.scaleBy(x: size, y: size); context.translateBy(x: -17, y: -20)
            let style = Runners.Style(kind: figure.kind, look: look, provider: figure.provider, darkBar: darkBar)
            // Cut the mother away under her young: her outline must not run
            // through them, and white on white needs a gap to be seen.
            context.saveGState(); context.setBlendMode(.clear); context.setLineWidth(look == .line ? 0.1 : 3); context.setLineJoin(.round)
            for path in Runners.parts(figure.kind, pose).near { context.addPath(path); context.drawPath(using: .fillStroke) }
            context.restoreGState()
            Runners.draw(style, mood: mood, pose: pose, tint: Runners.body(figure.mood, darkBar: darkBar), lineWidth: 1.7, in: context)
            context.restoreGState()
        }
        guard figure.kittens > shown else { return }
        let text = "+\(figure.kittens - shown)" as CFString, font = CTFontCreateUIFontForLanguage(.emphasizedSystem, 6.2, nil)!
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text, [kCTFontAttributeName: font, kCTForegroundColorAttributeName: Runners.color(0xFFFFFF)] as CFDictionary))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil), box = CGRect(x: 0.4, y: 0, width: width + 4.4, height: 7.6)
        context.setFillColor(Runners.color(figure.provider == .claude ? 0xF07A22 : figure.provider == .codex ? 0x2F8FD8 : 0x7C5AD6))
        context.addPath(CGPath(roundedRect: box, cornerWidth: 3.8, cornerHeight: 3.8, transform: nil)); context.fillPath()
        context.saveGState()
        // Digits read left to right on both sides, and Core Text counts up.
        context.translateBy(x: mirrored ? box.maxX - 2.2 : box.minX + 2.2, y: box.maxY - 1.7); context.scaleBy(x: mirrored ? -1 : 1, y: -1)
        context.textMatrix = .identity; context.textPosition = .zero; CTLineDraw(line, context)
        context.restoreGState()
    }

    private func props(_ u: CGFloat, time: CGFloat, near: CGFloat, in context: CGContext) {
        let middle = width / 2, home = left(actor) + (isMirrored(actor) ? 21 : 19)
        switch scene {
        case .boop? where near >= 1:
            Props.heart(CGPoint(x: middle, y: 3.4 + sin(time * 5) * 0.5), 2.2, alpha: 1, in: context)
        case .ball?:
            let turn = Int(u * 4), v = u * 4 - CGFloat(turn), reach: CGFloat = 12
            let x = turn % 2 == 0 ? middle - reach + 2 * reach * v : middle + reach - 2 * reach * v
            Props.dot(CGPoint(x: x, y: 12 - sin(.pi * v) * 9), 1.9, 0xFF5A5F, in: context)
            Props.dot(CGPoint(x: x - 0.6, y: 11.3 - sin(.pi * v) * 9), 0.5, 0xFFFFFF, in: context)
        case .butterfly?:
            Props.butterfly(CGPoint(x: middle - 14 * cos(2 * .pi * u), y: 4 + 2 * sin(4 * .pi * u)), open: sceneTick % 2 == 0, in: context)
        case .wake?:
            for x in [-9.0, 0, 9] as [CGFloat] { Props.star(CGPoint(x: home + x, y: 8 - 7 * u - abs(x) * 0.1), 1.5, in: context) }
        case .refill? where u > 0.15:
            let colors: [UInt32] = [0xFF6B6B, 0xFFD34D, 0x62D57C, 0x4DABF7, 0xB197FC], v = (u - 0.15) / 0.85
            for i in 0..<16 {
                let k = CGFloat(i), x = home - 18 + (k * 7.7).truncatingRemainder(dividingBy: 36) + sin(v * 6 + k) * 1.5
                context.saveGState()
                context.translateBy(x: x, y: -4 + v * 28 * (0.6 + CGFloat(i % 5) * 0.14)); context.rotate(by: v * 9 + k)
                context.setFillColor(Runners.color(colors[i % 5])); context.fill(CGRect(x: -0.9, y: -0.5, width: 1.8, height: 1))
                context.restoreGState()
            }
        case .fireworks?:
            let colors: [UInt32] = [0xFF6B6B, 0xFFD34D, 0x62D57C, 0xB197FC, 0x4DABF7]
            for i in 0..<5 {
                let v = (u * 3 + CGFloat(i) * 0.23).truncatingRemainder(dividingBy: 1)
                let c = CGPoint(x: width * (0.08 + 0.21 * CGFloat(i)), y: [5, 3.5, 6, 3, 5.5][i])
                if v < 0.3 { Props.dot(CGPoint(x: c.x, y: 22 - (22 - c.y) * v / 0.3), 0.7, colors[i], in: context); continue }
                for m in 0..<12 {
                    let a = CGFloat(m) * .pi / 6, d = (v - 0.3) * (m % 2 == 0 ? 13 : 8)
                    Props.dot(CGPoint(x: c.x + cos(a) * d, y: c.y + sin(a) * d * 0.8 + (v - 0.3) * 3), 0.95, m % 3 == 0 ? 0xFFFFFF : colors[i], alpha: max(0, 1 - (v - 0.3) / 0.75), in: context)
                }
            }
        case .ufo?:
            let x = u < 0.25 ? home - 70 + 70 * u / 0.25 : u > 0.92 ? home + (u - 0.92) / 0.08 * 90 : home
            Props.ufo(CGPoint(x: x, y: 0), beam: u > 0.25 && u < 0.92, lit: sceneTick / 2, in: context)
        default: break
        }
    }
}

/// Small things around the animals.
enum Props {
    static func dot(_ c: CGPoint, _ r: CGFloat, _ rgb: UInt32, alpha: CGFloat = 1, in context: CGContext) {
        context.setFillColor(Runners.color(rgb, alpha))
        context.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }

    static func heart(_ c: CGPoint, _ s: CGFloat, alpha: CGFloat, in context: CGContext) {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: c.x, y: c.y + s * 0.95))
        path.addCurve(to: CGPoint(x: c.x, y: c.y - s * 0.35), control1: CGPoint(x: c.x - s * 1.7, y: c.y - s * 0.1), control2: CGPoint(x: c.x - s * 0.8, y: c.y - s * 1.3))
        path.addCurve(to: CGPoint(x: c.x, y: c.y + s * 0.95), control1: CGPoint(x: c.x + s * 0.8, y: c.y - s * 1.3), control2: CGPoint(x: c.x + s * 1.7, y: c.y - s * 0.1))
        context.setFillColor(Runners.color(0xFF6F86, alpha)); context.addPath(path); context.fillPath()
    }

    static func star(_ c: CGPoint, _ r: CGFloat, in context: CGContext) {
        let path = CGMutablePath()
        for i in 0..<8 {
            let a = CGFloat(i) * .pi / 4, d = i % 2 == 0 ? r : r * 0.38, q = CGPoint(x: c.x + cos(a) * d, y: c.y + sin(a) * d)
            i == 0 ? path.move(to: q) : path.addLine(to: q)
        }
        context.setFillColor(Runners.color(0xFFC83D)); context.addPath(path); context.fillPath()
    }

    static func infinity(_ c: CGPoint, in context: CGContext) {
        let path = CGMutablePath()
        path.move(to: c)
        for side in [1.0, -1.0] as [CGFloat] {
            path.addCurve(to: CGPoint(x: c.x + 4.2 * side, y: c.y), control1: CGPoint(x: c.x + 1.5 * side, y: c.y - 2.4), control2: CGPoint(x: c.x + 4.2 * side, y: c.y - 2.1))
            path.addCurve(to: c, control1: CGPoint(x: c.x + 4.2 * side, y: c.y + 2.1), control2: CGPoint(x: c.x + 1.5 * side, y: c.y + 2.4))
        }
        context.setLineCap(.round)
        for (w, rgb) in [(CGFloat(2.3), UInt32(0x4A3000)), (1.2, 0xFFD34D)] {
            context.setStrokeColor(Runners.color(rgb)); context.setLineWidth(w); context.addPath(path); context.strokePath()
        }
    }

    static func snore(_ c: CGPoint, _ tick: Int, _ ink: UInt32, in context: CGContext) {
        context.setLineWidth(0.8); context.setLineCap(.round); context.setLineJoin(.round)
        for i in 0..<2 {
            let k = CGFloat(i), size = 1.7 + k * 0.7, rise = CGFloat((tick + i) % 3)
            let o = CGPoint(x: c.x + k * 3.2, y: c.y - k * 3 - rise * 0.6)
            context.setStrokeColor(Runners.color(ink, 0.9 - k * 0.3))
            context.addLines(between: [CGPoint(x: o.x - size / 2, y: o.y - size / 2), CGPoint(x: o.x + size / 2, y: o.y - size / 2),
                                       CGPoint(x: o.x - size / 2, y: o.y + size / 2), CGPoint(x: o.x + size / 2, y: o.y + size / 2)])
            context.strokePath()
        }
    }

    /// One Z of a given size.
    static func snore(_ c: CGPoint, _ size: CGFloat, _ color: CGColor, in context: CGContext) {
        context.setStrokeColor(color); context.setLineWidth(0.95); context.setLineCap(.round); context.setLineJoin(.round)
        context.addLines(between: [CGPoint(x: c.x - size / 2, y: c.y - size / 2), CGPoint(x: c.x + size / 2, y: c.y - size / 2),
                                   CGPoint(x: c.x - size / 2, y: c.y + size / 2), CGPoint(x: c.x + size / 2, y: c.y + size / 2)])
        context.strokePath()
    }

    static func exclaim(_ c: CGPoint, _ color: CGColor, in context: CGContext) {
        context.setStrokeColor(color); context.setLineWidth(1.8); context.setLineCap(.round)
        context.move(to: CGPoint(x: c.x, y: c.y - 4)); context.addLine(to: CGPoint(x: c.x, y: c.y)); context.strokePath()
        context.setFillColor(color); context.fillEllipse(in: CGRect(x: c.x - 1, y: c.y + 2, width: 2, height: 2))
    }

    static func question(_ c: CGPoint, _ ink: UInt32, in context: CGContext) {
        context.setStrokeColor(Runners.color(ink, 0.8)); context.setLineWidth(1.1); context.setLineCap(.round)
        context.move(to: CGPoint(x: c.x - 1.6, y: c.y + 0.6))
        context.addCurve(to: CGPoint(x: c.x, y: c.y + 4), control1: CGPoint(x: c.x - 1.2, y: c.y - 2), control2: CGPoint(x: c.x + 4, y: c.y + 0.6))
        context.strokePath()
        dot(CGPoint(x: c.x, y: c.y + 6), 0.7, ink, alpha: 0.8, in: context)
    }

    static func hand(_ c: CGPoint, in context: CGContext) {
        context.setFillColor(Runners.color(0xFFE2C4))
        context.addPath(CGPath(roundedRect: CGRect(x: c.x - 3, y: c.y - 0.9, width: 6, height: 2.6), cornerWidth: 1.3, cornerHeight: 1.3, transform: nil)); context.fillPath()
        context.setStrokeColor(Runners.color(0xC98F62)); context.setLineWidth(0.35)
        for x in [-1.2, 0.3, 1.8] as [CGFloat] { context.move(to: CGPoint(x: c.x + x, y: c.y + 0.6)); context.addLine(to: CGPoint(x: c.x + x, y: c.y + 1.6)) }
        context.strokePath()
    }

    static func snack(_ kind: RunnerKind, _ c: CGPoint, in context: CGContext) {
        func triangle(_ a: CGPoint, _ b: CGPoint, _ d: CGPoint, _ rgb: UInt32) {
            context.setFillColor(Runners.color(rgb)); context.addLines(between: [a, b, d]); context.closePath(); context.fillPath()
        }
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: c.x + x, y: c.y + y) }
        switch kind {
        case .cat:
            context.setFillColor(Runners.color(0x8CCBE8)); context.fillEllipse(in: CGRect(x: c.x - 2.4, y: c.y - 1.5, width: 5.4, height: 3))
            triangle(at(-1.8, 0), at(-4.2, -1.7), at(-4.2, 1.7), 0x8CCBE8); dot(at(1.7, -0.3), 0.4, 0x22384A, in: context)
        case .puppy:
            context.setStrokeColor(Runners.color(0xF3E6CF)); context.setLineWidth(1.5)
            context.move(to: at(-2, 0.8)); context.addLine(to: at(2, -0.8)); context.strokePath()
            for (x, y) in [(-2.5, 0.2), (-1.8, 1.7), (2.5, -0.2), (1.8, -1.7)] as [(CGFloat, CGFloat)] { dot(at(x, y), 1, 0xF3E6CF, in: context) }
        case .bunny:
            triangle(at(-1.5, -1.4), at(1.5, -1.4), at(0, 3.4), 0xFF9040)
            triangle(at(-1.4, -3.6), at(1.4, -3.6), at(0, -1.2), 0x5CB85C)
        case .fox:
            for (x, y) in [(-1.2, 0.4), (1.2, 0.4), (0, -1.2)] as [(CGFloat, CGFloat)] { dot(at(x, y), 1.3, 0x7A5AC8, in: context) }
        }
    }

    static func butterfly(_ c: CGPoint, open: Bool, in context: CGContext) {
        let w: CGFloat = open ? 2.4 : 1.1
        context.setFillColor(Runners.color(0xFF9EC4))
        for side in [-1.0, 1.0] as [CGFloat] {
            context.fillEllipse(in: CGRect(x: side < 0 ? c.x - w : c.x, y: c.y - 1.9, width: w, height: 2.2))
            context.fillEllipse(in: CGRect(x: side < 0 ? c.x - w * 0.8 : c.x, y: c.y, width: w * 0.8, height: 1.5))
        }
        context.setStrokeColor(Runners.color(0x7A4A66)); context.setLineWidth(0.6)
        context.move(to: CGPoint(x: c.x, y: c.y - 1.6)); context.addLine(to: CGPoint(x: c.x, y: c.y + 1.4)); context.strokePath()
    }

    static func ufo(_ c: CGPoint, beam: Bool, lit: Int, in context: CGContext) {
        if beam {
            context.setFillColor(Runners.color(0xFFF48A, 0.35))
            context.addLines(between: [CGPoint(x: c.x - 3, y: c.y + 2), CGPoint(x: c.x + 3, y: c.y + 2), CGPoint(x: c.x + 10, y: 21), CGPoint(x: c.x - 10, y: 21)])
            context.closePath(); context.fillPath()
        }
        context.setFillColor(Runners.color(0xBFE6FF)); context.fillEllipse(in: CGRect(x: c.x - 3.2, y: c.y - 2.6, width: 6.4, height: 4.6))
        context.setFillColor(Runners.color(0x98A2B3)); context.fillEllipse(in: CGRect(x: c.x - 7.5, y: c.y - 0.4, width: 15, height: 3.2))
        for i in -1...1 { dot(CGPoint(x: c.x + CGFloat(i) * 4, y: c.y + 1.3), 0.65, (lit + i) % 2 == 0 ? 0xFFD34D : 0xFF5A5F, in: context) }
    }
}

/// Decides what the runners do. Time comes in from outside, so the whole
/// thing can be tested without waiting.
public struct RunnerStage {
    /// The animation clock. A gallop changes on every tick, everything else on
    /// a whole number of them, so both animals change in the same redraw.
    public static let tick: TimeInterval = 0.1

    public struct Actor: Equatable, Sendable {
        public var provider: Provider
        public var kind: RunnerKind
        public var mood: PalMood
        public var stale: Bool
        public var kittens: Int

        public init(provider: Provider, kind: RunnerKind, mood: PalMood, stale: Bool, kittens: Int = 0) {
            self.provider = provider; self.kind = kind; self.mood = mood; self.stale = stale; self.kittens = kittens
        }
    }

    public var look: RunnerLook = .silhouette
    /// Reduce Motion: hold still, no scenes.
    public var still = false
    public var spread: CGFloat = 0
    public private(set) var actors: [Actor] = []
    public private(set) var scene: (kind: RunnerScene, start: Date, actor: Int)?
    private var nextScene: Date
    private var deck: [RunnerScene] = []
    private let random: (ClosedRange<Double>) -> Double

    public init(now: Date = Date(), random: @escaping (ClosedRange<Double>) -> Double = { .random(in: $0) }) {
        self.random = random
        nextScene = now.addingTimeInterval(random(20...40))
    }

    private var awake: Bool { !actors.isEmpty && actors.allSatisfy { !$0.mood.sleeping && !$0.mood.waiting && !$0.stale } }

    public mutating func update(_ actors: [Actor], now: Date) {
        let old = self.actors
        self.actors = actors
        guard !still, old.map(\.provider) == actors.map(\.provider) else { scene = nil; return }
        if !awake { scene = nil; return }
        guard scene == nil else { return }
        for (i, actor) in actors.enumerated() {
            let before = old[i].mood, after = actor.mood
            if !before.unlimited, !before.waiting, !old[i].stale, let from = before.session, let to = after.session, to >= 99, to - from >= 20 {
                return play(.refill, actor: i, now: now)
            }
            if before.sleeping { return play(.wake, actor: i, now: now) }
            if before.activity == 2, after.activity == 0 { return play(.stretch, actor: i, now: now) }
        }
    }

    /// Plays a scene now, for a click or a hover.
    public mutating func play(_ kind: RunnerScene, actor: Int, now: Date) {
        guard !still, actors.indices.contains(actor), !actors[actor].mood.waiting, !actors[actor].mood.sleeping else { return }
        scene = (kind, now, actor)
    }

    /// How often the clock has to be looked at right now.
    public var tickInterval: TimeInterval {
        scene != nil || actors.contains { $0.mood.activity == 2 && !$0.mood.sleeping && !$0.mood.waiting } ? Self.tick : Self.tick * 2
    }

    public mutating func advance(to now: Date, calendar: Calendar = .current) {
        guard !still else { scene = nil; return }
        if let current = scene, now.timeIntervalSince(current.start) >= current.kind.duration || now < current.start {
            scene = nil
            nextScene = now.addingTimeInterval(random(30...60))
        }
        guard scene == nil, now >= nextScene else { return }
        nextScene = now.addingTimeInterval(random(30...60))
        // With little ones on her back she keeps walking.
        guard actors.count == 2, awake, actors.allSatisfy({ $0.kittens == 0 }) else { return }
        let day = calendar.dateComponents([.month, .day], from: now)
        if day.month == 1, day.day == 1, random(0...1) < 0.6 { return play(.fireworks, actor: 0, now: now) }
        let lead = random(0...1) < 0.5 ? 0 : 1
        if random(0...1) < 1.0 / 200 { return play(.ufo, actor: lead, now: now) }
        if deck.isEmpty {
            var left = RunnerScene.ambient
            while !left.isEmpty { deck.append(left.remove(at: min(left.count - 1, Int(random(0...1) * Double(left.count))))) }
        }
        play(deck.removeLast(), actor: lead, now: now)
    }

    public func picture(at now: Date, calendar: Calendar = .current) -> RunnerPicture {
        let clock = still ? 0 : Int((now.timeIntervalSinceReferenceDate / Self.tick).rounded(.down))
        var picture = RunnerPicture(look: look, costume: RunnerCostume.current(at: now, calendar: calendar))
        picture.spread = spread
        picture.figures = actors.enumerated().map { index, actor in
            var mood = actor.mood
            let clock = clock + index * 5
            let pose: RunnerPose
            func step(_ move: RunnerPose.Move, every: Int) -> RunnerPose { RunnerPose(move: move, step: (clock / every) % RunnerPose.steps(move)) }
            if mood.sleeping { pose = step(.sleep, every: 8) }
            else if mood.waiting { pose = step(.sit, every: 8) }
            else if mood.activity == 2 { pose = step(.run, every: 1) }
            else if mood.activity == 1 || actor.kittens > 0 { pose = step(.walk, every: 2) }
            // Resting: a little of everything, half a minute each.
            else {
                let turn = [RunnerPose.Move.sit, .groom, .loaf, .sit, .belly, .loaf][(clock / 300) % 6]
                pose = step(turn, every: turn == .groom ? 2 : 4)
            }
            mood.blinking = !still && !mood.sleeping && (clock / 2 + index * 11) % 23 == 0
            mood.frame = 0; mood.activity = 0
            return RunnerPicture.Figure(provider: actor.provider, kind: actor.kind, mood: mood, pose: pose,
                                        earTwitch: !still && !mood.sleeping && (clock / 2 + 7) % 61 == 0, stale: actor.stale,
                                        kittens: mood.waiting ? 0 : actor.kittens)
        }
        if actors.contains(where: { $0.mood.unlimited || $0.mood.sleeping }) { picture.float = (clock / 8) % 6 }
        if let scene, !still {
            picture.scene = scene.kind
            picture.sceneTick = max(0, Int((now.timeIntervalSince(scene.start) / Self.tick).rounded(.down)))
            picture.actor = scene.actor
        }
        return picture
    }
}
