import CoreGraphics
import Foundation

/// The smooth menu bar characters. One skeleton drives every animal and both
/// looks (a filled silhouette, or its outline as a single line), so they all
/// move the same way.
///
/// The gallop follows Eadweard Muybridge's "Cat; galloping" (Animal
/// Locomotion, plate 720, 1887): stretched flight, front feet land, the back
/// arches while the hind feet swing past the front ones, crouch, push off.
public enum RunnerKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case cat, puppy, bunny, fox
    public var id: String { rawValue }
}

public enum RunnerLook: String, CaseIterable, Codable, Sendable {
    case silhouette, line
}

public struct RunnerPose: Hashable, Sendable {
    public enum Move: Hashable, Sendable { case sit, loaf, sleep, walk, run, stretch, groom, belly }
    public var move: Move
    /// Position in the movement's loop.
    public var step: Int

    public init(move: Move, step: Int) {
        self.move = move
        self.step = step
    }

    public static func steps(_ move: Move) -> Int {
        switch move {
        case .run, .walk: return 8
        case .sit, .loaf: return 12
        case .sleep: return 6
        case .stretch: return 4
        case .groom, .belly: return 6
        }
    }
}

public enum Runners {
    public static let width: CGFloat = 40
    public static let height: CGFloat = 22
    static let ground: CGFloat = 20

    // MARK: - Skeleton

    struct Skeleton {
        var hip = CGPoint.zero, hipR: CGFloat = 3.7
        var chest = CGPoint.zero, chestR: CGFloat = 3.5
        /// How far the back bulges upward between hip and chest.
        var arch: CGFloat = 0
        var head = CGPoint.zero
        var tilt: CGFloat = 0
        /// Near and far feet; nil when tucked under the body.
        var front: [CGPoint?] = [nil, nil]
        var hind: [CGPoint?] = [nil, nil]
        /// Tail from its root: bend and tip.
        var tailRoot = CGPoint.zero, tailBend = CGPoint.zero, tailTip = CGPoint.zero
        /// 0 upright, 1 swept back.
        var ears: CGFloat = 0
        var bun = false
    }

    private static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    /// hip, chest, arch, head, front near/far, hind near/far, tail tip offset.
    private static let gallop: [[CGFloat]] = [
        // 0 stretched flight
        [11.6, 12.4, 23.0, 11.8, -0.3, 29.8, 8.9, 31.8, 16.6, 30.0, 17.8, 4.6, 17.8, 6.4, 18.8, -7.2, 0.4],
        // 1 first front foot lands
        [12.0, 11.7, 22.9, 12.5, 0.2, 29.5, 9.5, 27.6, 20.0, 30.8, 18.2, 6.0, 16.8, 8.0, 17.6, -7.4, 1.6],
        // 2 both front feet carry, rump up
        [13.4, 10.4, 22.5, 12.8, 1.0, 29.0, 9.9, 23.6, 20.0, 27.2, 20.0, 11.0, 17.0, 9.2, 16.2, -7.8, 2.2],
        // 3 gathered: the back arches, hind feet pass the front ones
        [15.0, 10.5, 21.9, 12.2, 2.3, 28.5, 9.9, 19.4, 18.8, 22.4, 19.8, 21.0, 18.2, 18.2, 17.4, -8.2, 1.8],
        // 4 hind feet land under the chest
        [14.7, 11.6, 21.7, 11.9, 2.0, 28.2, 9.5, 20.4, 16.8, 23.4, 17.6, 21.2, 20.0, 18.4, 20.0, -8.2, 0.2],
        // 5 crouch, front paws tucked
        [13.6, 12.7, 22.0, 11.7, 0.9, 28.5, 9.0, 24.6, 16.4, 26.2, 16.6, 17.0, 20.0, 14.4, 20.0, -7.8, -1.8],
        // 6 push
        [12.5, 12.5, 22.6, 10.9, 0.1, 29.2, 8.2, 28.4, 15.0, 27.2, 16.0, 11.6, 20.0, 9.4, 20.0, -7.2, -3.4],
        // 7 launch
        [11.8, 12.0, 23.0, 10.8, -0.3, 29.8, 8.0, 31.4, 14.4, 29.8, 15.8, 6.4, 19.4, 7.8, 19.8, -6.9, -2.4]
    ]

    static func skeleton(_ pose: RunnerPose) -> Skeleton {
        let count = CGFloat(RunnerPose.steps(pose.move))
        let u = CGFloat(pose.step).truncatingRemainder(dividingBy: count) / count
        let wave = sin(u * 2 * .pi)
        var s = Skeleton()
        switch pose.move {
        case .run:
            let k = gallop[pose.step % gallop.count]
            let short = max(0, k[2] - k[0] - 8) * 0.45
            s.hip = p(k[0] + short, k[1]); s.chest = p(k[2], k[3]); s.arch = k[4]; s.head = p(k[5], k[6])
            s.front = [p(k[7], k[8]), p(k[9], k[10])]
            s.hind = [p(k[11] + short * 0.8, k[12]), p(k[13] + short * 0.8, k[14])]
            s.tailRoot = p(s.hip.x - 2.8, s.hip.y - 1.4)
            s.tailTip = p(s.tailRoot.x + k[15], s.tailRoot.y + k[16])
            s.tailBend = p(s.tailRoot.x + k[15] * 0.5, s.tailRoot.y + k[16] * 0.35 - 1.2)
            s.ears = 0.75
            s.tilt = (k[6] - k[3] + 2.6) * 0.05
        case .walk:
            // Four beats: hind, front, other hind, other front.
            let bob = cos(u * 4 * .pi) * 0.35
            s.hip = p(13.8, 12.0 + bob); s.chest = p(22.4, 12.0 - bob); s.arch = 0.5
            s.head = p(28.6, 8.6 - bob * 0.8)
            func foot(_ center: CGFloat, _ phase: CGFloat) -> CGPoint {
                let q = (u + phase).truncatingRemainder(dividingBy: 1), stance: CGFloat = 0.62, reach: CGFloat = 3.3
                if q < stance { return p(center + reach - 2 * reach * q / stance, ground) }
                let v = (q - stance) / (1 - stance)
                return p(center - reach + 2 * reach * (1 - cos(v * .pi)) / 2, ground - sin(v * .pi) * 2.1)
            }
            s.hind = [foot(13.2, 0), foot(14.0, 0.5)]
            s.front = [foot(23.0, 0.75), foot(23.8, 0.25)]
            s.tailRoot = p(11.0, 10.8)
            s.tailBend = p(6.8, 10.6 + wave * 0.6)
            s.tailTip = p(5.8 + wave * 0.8, 4.8 + wave * 0.5)
        case .sit:
            let breath = wave * 0.22
            s.hip = p(14.6, 15.5); s.hipR = 4.5 + breath * 0.4
            s.chest = p(19.4, 12.4 - breath); s.chestR = 3.7
            s.arch = 0.6
            s.head = p(21.4, 7.9 - breath)
            s.front = [p(20.3, ground), p(22.2, ground)]
            s.tailRoot = p(11.4, 18.6)
            s.tailBend = p(5.4, 20.6)
            s.tailTip = p(5.2 + wave * 1.5, 14.6 - abs(wave) * 0.4)
        case .groom:
            // Licks a paw, then wipes the face with it.
            let k = (1 - cos(u * 2 * .pi)) / 2
            s.hip = p(14.6, 15.5); s.hipR = 4.5; s.chest = p(19.4, 12.4); s.chestR = 3.7; s.arch = 0.6
            s.head = p(21.2 + k * 0.5, 8.4 + k * 0.9); s.tilt = 0.12 + k * 0.16
            s.front = [p(25.6 - k * 0.7, 12.2 - k * 3.6), p(20.6, ground)]
            s.tailRoot = p(11.4, 18.6); s.tailBend = p(5.4, 20.6); s.tailTip = p(5.2 + wave * 0.6, 14.8)
        case .belly:
            s.bun = true
            s.hip = p(13.6, 14.9); s.hipR = 4.4; s.chest = p(20.6, 15.2); s.chestR = 4.1; s.arch = -0.3
            s.head = p(26.6, 13.9); s.tilt = 0.75 + wave * 0.05
            s.front = [p(21.6 + wave * 0.7, 9.2), p(24 - wave * 0.6, 10)]; s.hind = [p(12.6 - wave * 0.5, 9.6), p(15.4 + wave * 0.5, 10)]
            s.tailRoot = p(9.8, 16.4); s.tailBend = p(6, 18); s.tailTip = p(3.4, 15 + wave)
        case .loaf:
            let breath = wave * 0.25
            s.bun = true
            s.hip = p(13.6, 15.6 - breath * 0.4); s.hipR = 4.6 + breath * 0.3
            s.chest = p(21.4, 15.7 - breath * 0.4); s.chestR = 4.5 + breath * 0.3
            s.arch = 0.4
            s.head = p(24.6, 10.8 - breath)
            s.tailRoot = p(10.4, 18.6); s.tailBend = p(6.4, 20.4); s.tailTip = p(5.6 + wave * 0.9, 17.0)
        case .sleep:
            let breath = wave * 0.35
            s.bun = true
            s.hip = p(13.4, 15.6 - breath * 0.5); s.hipR = 4.6 + breath * 0.4
            s.chest = p(20.4, 15.8 - breath * 0.4); s.chestR = 4.4 + breath * 0.3
            s.arch = 0.8 + breath * 0.4
            s.head = p(25.4, 15.7); s.tilt = 0.12
            s.tailRoot = p(9.8, 17.4); s.tailBend = p(10.5, 19.6); s.tailTip = p(17.5, 18.6)
            s.ears = 0.35
        case .stretch:
            // Front down, rump up, toes far ahead.
            s.hip = p(13.6, 10.4 - wave * 0.3); s.chest = p(21.8, 15.0 + wave * 0.2); s.arch = -0.5
            s.head = p(27.2, 13.6); s.tilt = -0.08
            s.front = [p(31.6, ground), p(33.0, ground)]
            s.hind = [p(12.6, ground), p(14.0, ground)]
            s.tailRoot = p(11.0, 9.0); s.tailBend = p(7.4, 8.2); s.tailTip = p(7.0 + wave * 0.6, 2.6)
            s.ears = 0.3
        }
        return s
    }

    // MARK: - Shapes

    /// A soft tube along a curve: overlapping discs, so joints never crease.
    private static func tube(_ path: CGMutablePath, _ point: (CGFloat) -> CGPoint, from r0: CGFloat, to r1: CGFloat,
                             middle: CGFloat? = nil, count: Int = 26) {
        for i in 0...count {
            let t = CGFloat(i) / CGFloat(count)
            var r = r0 + (r1 - r0) * t
            if let middle { r += (middle - (r0 + r1) / 2) * sin(t * .pi) }
            let c = point(t)
            path.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        }
    }

    private static func quad(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> (CGFloat) -> CGPoint {
        { t in
            let m = 1 - t
            return p(m * m * a.x + 2 * m * t * b.x + t * t * c.x, m * m * a.y + 2 * m * t * b.y + t * t * c.y)
        }
    }

    private static func cubic(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> (CGFloat) -> CGPoint {
        { t in
            let m = 1 - t, x = m * m * m, y = 3 * m * m * t, z = 3 * m * t * t, w = t * t * t
            return p(x * a.x + y * b.x + z * c.x + w * d.x, x * a.y + y * b.y + z * c.y + w * d.y)
        }
    }

    private static func leg(_ joint: CGPoint, _ foot: CGPoint, hind: Bool, thickness: CGFloat = 1) -> CGPath {
        let path = CGMutablePath()
        let f = p(foot.x, min(foot.y, ground) - 0.95)
        let dx = f.x - joint.x, dy = f.y - joint.y, length = max(0.01, hypot(dx, dy))
        // The shorter the reach, the more the leg folds.
        let fold = max(0.25, min(2.4, 7.6 - length))
        let n = p(dy / length, -dx / length)
        func along(_ t: CGFloat, _ side: CGFloat) -> CGPoint { p(joint.x + dx * t + n.x * side, joint.y + dy * t + n.y * side) }
        let curve = hind
            ? cubic(joint, along(0.35, fold * 0.9), along(0.72, -fold * 0.8), f)
            : cubic(joint, along(0.35, -fold * 0.55), along(0.7, -fold * 0.35), f)
        tube(path, curve, from: (hind ? 2.1 : 1.75) * thickness, to: 1.12 * thickness, count: 18)
        path.addEllipse(in: CGRect(x: f.x - 1.25, y: f.y - 1.0, width: 3.0, height: 1.95))
        return path
    }

    /// A triangle with a soft tip.
    private static func ear(_ a: CGPoint, _ tip: CGPoint, _ b: CGPoint, soft: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: a)
        path.addArc(tangent1End: tip, tangent2End: b, radius: soft)
        path.addLine(to: b)
        path.closeSubpath()
        return path
    }

    struct Parts {
        /// Behind the body: the far legs.
        var far: [CGPath] = []
        var near: [CGPath] = []
        /// Lines cut out of the fill, such as a floppy ear's edge.
        var cuts: [CGPath] = []
        var head = CGPoint.zero
        var tilt: CGFloat = 0
    }

    static let headRX: CGFloat = 5.45, headRY: CGFloat = 4.55

    static func parts(_ kind: RunnerKind, _ pose: RunnerPose, earTwitch: Bool = false) -> Parts {
        let s = skeleton(pose)
        var out = Parts(head: s.head, tilt: s.tilt)
        let shoulder = p(s.chest.x + 0.4, s.chest.y + 1.0), haunch = p(s.hip.x + 0.2, s.hip.y + 0.6)
        if let f = s.front[1] { out.far.append(leg(p(shoulder.x + 0.8, shoulder.y), f, hind: false, thickness: 0.92)) }
        if let f = s.hind[1] { out.far.append(leg(p(haunch.x + 0.8, haunch.y), f, hind: true, thickness: 0.92)) }

        // Tail.
        let seated = pose.move == .sit || pose.move == .groom
        let tail = CGMutablePath(), curve = quad(s.tailRoot, s.tailBend, s.tailTip)
        switch kind {
        case .cat: tube(tail, curve, from: 1.25, to: 0.95)
        case .fox:
            let lift: CGFloat = s.front.allSatisfy({ $0 == nil }) || seated ? 1.5 : 0
            tube(tail, { p(curve($0 * 0.94).x, curve($0 * 0.94).y - lift * sin(min(1, $0 * 2) * .pi / 2)) }, from: 1.3, to: 0.8, middle: 2.4)
        case .puppy:
            let tip = p(s.tailRoot.x + (s.tailTip.x - s.tailRoot.x) * 0.55, s.tailRoot.y + min(-2.4, (s.tailTip.y - s.tailRoot.y) * 0.6))
            let root = s.bun || seated ? p(s.hip.x - s.hipR + 0.9, s.hip.y + 1.2) : s.tailRoot
            let sway = seated ? sin(CGFloat(pose.step) * 2.1) * 0.9 : 0
            tube(tail, quad(root, p(root.x - 2.4, root.y + 0.2), s.bun || seated ? p(root.x - 2.6 + sway, root.y - 3.4) : tip), from: 1.35, to: 0.95)
        case .bunny:
            let c = p(s.hip.x - s.hipR - 0.1, s.hip.y + (s.bun || seated ? 1.4 : -0.8))
            tail.addEllipse(in: CGRect(x: c.x - 1.9, y: c.y - 1.9, width: 3.8, height: 3.8))
        }
        out.near.append(tail)

        // Trunk and neck.
        let trunk = CGMutablePath()
        let mid = p((s.hip.x + s.chest.x) / 2, (s.hip.y + s.chest.y) / 2 - s.arch * 2)
        tube(trunk, quad(s.hip, mid, s.chest), from: s.hipR, to: s.chestR, middle: s.bun ? 4.7 : 3.35, count: 34)
        out.near.append(trunk)
        let neck = CGMutablePath()
        tube(neck, { p(s.chest.x + (s.head.x - s.chest.x) * $0, s.chest.y - 0.4 + (s.head.y + 0.8 - s.chest.y) * $0) }, from: 3.0, to: 2.9, count: 12)
        out.near.append(neck)
        if let f = s.hind[0] { out.near.append(leg(haunch, f, hind: true)) }
        if let f = s.front[0] { out.near.append(leg(shoulder, f, hind: false)) }

        // Head: big, wide and low-cheeked. Everything below turns with it.
        let turn = CGAffineTransform(translationX: s.head.x, y: s.head.y).rotated(by: s.tilt)
        func place(_ path: CGPath) -> CGPath {
            var t = turn
            return path.copy(using: &t) ?? path
        }
        let skull = CGMutablePath()
        // Between an ellipse and a box, widest below the middle: chubby cheeks.
        for i in 0..<72 {
            let a = CGFloat(i) / 72 * 2 * .pi, c = cos(a), v = sin(a)
            let x = headRX * (c < 0 ? -1 : 1) * pow(abs(c), 0.86) * (1 + 0.05 * v), y = headRY * (v < 0 ? -1 : 1) * pow(abs(v), 0.9)
            i == 0 ? skull.move(to: p(x, y)) : skull.addLine(to: p(x, y))
        }
        skull.closeSubpath()
        if kind == .fox { skull.addPath(ear(p(1.5, -0.8), p(7.2, 2.5), p(0.6, 4.4), soft: 1.0)) }
        if kind == .puppy { skull.addEllipse(in: CGRect(x: 1.0, y: -0.3, width: 5.7, height: 4.5)) }
        out.near.append(place(skull))

        let back = s.ears, flick: CGFloat = earTwitch ? 0.9 : 0
        switch kind {
        case .cat:
            out.near.append(place(ear(p(-5.1, -1.0), p(-4.6 - back * 0.9 - flick, -7.3 + back * 0.9 + flick), p(-0.9, -4.1), soft: 0.8)))
            out.near.append(place(ear(p(1.2, -4.1), p(4.5 - back * 0.9, -7.3 + back * 0.9), p(5.1, -1.0), soft: 0.8)))
        case .fox:
            out.near.append(place(ear(p(-5.2, -0.4), p(-5.0 - back * 1.1 - flick, -7.8 + back + flick), p(-0.5, -3.9), soft: 0.75)))
            out.near.append(place(ear(p(0.9, -3.9), p(4.7 - back * 1.1, -7.8 + back), p(5.2, -0.4), soft: 0.75)))
        case .bunny:
            for (x, lean) in [(CGFloat(-2.3), CGFloat(-0.12)), (1.5, 0.12)] {
                let lie = pose.move == .sleep ? 1.25 : back * 1.25
                var t = CGAffineTransform(translationX: x, y: -2.4).rotated(by: lean - lie - (x < 0 ? flick * 0.25 : 0))
                let one = CGPath(roundedRect: CGRect(x: -1.35, y: -6.6 + (back > 0 ? 0 : 0.5), width: 2.7, height: 7.4), cornerWidth: 1.35, cornerHeight: 1.35, transform: nil)
                out.near.append(place(one.copy(using: &t) ?? one))
            }
        case .puppy:
            var t = CGAffineTransform(translationX: -3.6, y: -2.6).rotated(by: 0.18 + back * 0.75 + flick * 0.2)
            let flap = CGPath(ellipseIn: CGRect(x: -1.9, y: -0.9, width: 3.7, height: 7.0), transform: nil)
            let placed = place(flap.copy(using: &t) ?? flap)
            out.near.append(placed)
            out.cuts.append(placed)
        }
        return out
    }

    // MARK: - Drawing

    public struct Style: Hashable, Sendable {
        public var kind: RunnerKind
        public var look: RunnerLook
        public var provider: Provider
        /// White figures for a dark menu bar.
        public var darkBar: Bool

        public init(kind: RunnerKind, look: RunnerLook, provider: Provider, darkBar: Bool) {
            self.kind = kind; self.look = look; self.provider = provider; self.darkBar = darkBar
        }
    }

    static func color(_ rgb: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }

    public static func accent(_ provider: Provider) -> UInt32 {
        switch provider {
        case .claude: return 0xFF9C52
        case .codex: return 0x5CBCF7
        case .antigravity: return 0xB99BFF
        }
    }

    public static func ink(darkBar: Bool) -> UInt32 { darkBar ? 0xFFFFFF : 0x16181D }

    /// Little left. Menu bars take the wallpaper's color: a pure red sinks into
    /// a blue one, so it is lighter on dark bars and deeper on light ones.
    public static func critical(darkBar: Bool) -> UInt32 { darkBar ? 0xFF766E : 0xD11F2A }
    public static func warning(darkBar: Bool) -> UInt32 { darkBar ? 0xFFB84D : 0xB85C00 }

    /// The color of a limit with this much left; nil while there is plenty.
    static func alarm(_ left: Int?, darkBar: Bool) -> UInt32? {
        guard let left, left <= 10 else { return nil }
        return left <= 5 ? critical(darkBar: darkBar) : warning(darkBar: darkBar)
    }

    /// What the whole animal is drawn in, and the little ones on its back.
    static func body(_ mood: PalMood, darkBar: Bool) -> UInt32 {
        let main = mood.unlimited ? mood.weekly : mood.session ?? mood.weekly
        return mood.waiting || mood.sleeping ? ink(darkBar: darkBar) : alarm(main, darkBar: darkBar) ?? ink(darkBar: darkBar)
    }

    /// Draws one animal facing right in a 40 × 22 box, y growing downward.
    /// `tint` replaces the color its mood would give it.
    public static func draw(_ style: Style, mood: PalMood, pose: RunnerPose, earTwitch: Bool = false,
                            costume: RunnerCostume = .none, tint: UInt32? = nil, lineWidth: CGFloat = 1.3, in context: CGContext) {
        let parts = parts(style.kind, pose, earTwitch: earTwitch)
        let main = mood.unlimited ? mood.weekly : mood.session ?? mood.weekly
        let body = tint ?? body(mood, darkBar: style.darkBar)
        // With this little left the color says it. A faint red could not be seen.
        let left = body != ink(darkBar: style.darkBar) ? 1 : CGFloat(mood.waiting ? 0 : main ?? 0) / 100

        // The remaining part, counted from the head, is solid; the rest is faint.
        func figure(_ rgb: UInt32) {
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            switch style.look {
            case .silhouette:
                context.setFillColor(color(rgb, 0.62))
                let far = CGMutablePath()
                parts.far.forEach { far.addPath($0) }
                context.addPath(far); context.fillPath()
                context.setBlendMode(.copy)
                context.setFillColor(color(rgb))
                for path in parts.near { context.addPath(path); context.fillPath() }
                context.setBlendMode(.destinationOut)
                for cut in parts.cuts { context.addPath(cut); context.setLineWidth(0.7); context.strokePath() }
                context.setBlendMode(.normal)
            case .line:
                context.addPath(outline(style.kind, pose, earTwitch, parts))
                parts.cuts.forEach { context.addPath($0) }
                context.setStrokeColor(color(rgb)); context.setLineWidth(lineWidth); context.setLineJoin(.round)
                context.strokePath()
            }
            // Without eyes here, a half-faded face would lose its look.
            if style.look == .silhouette { face(parts, style: style, mood: mood, ink: rgb, in: context) }
            context.endTransparencyLayer()
        }
        // Measured along the animal itself, whatever pose it is in.
        var bounds = CGRect.null
        for path in parts.near { bounds = bounds.union(path.boundingBoxOfPath) }
        // The line is drawn half outside the shape: all or nothing cuts nowhere.
        let edge = left >= 1 ? -2 : left <= 0 ? width + 2 : bounds.maxX - bounds.width * left
        if left < 1 {
            context.saveGState()
            context.clip(to: CGRect(x: -2, y: -4, width: edge + 2, height: height + 8))
            context.setAlpha(mood.sleeping ? 0.55 : 0.38)
            figure(body)
            context.restoreGState()
        }
        if left > 0 {
            context.saveGState()
            context.clip(to: CGRect(x: edge, y: -4, width: width - edge + 2, height: height + 8))
            figure(body)
            context.restoreGState()
        }
        if style.look == .line { face(parts, style: style, mood: mood, ink: body, in: context) } else { cheeks(parts, style: style, mood: mood, in: context) }
        hat(costume, parts, in: context)
    }

    /// The ground is the week. It stays put while the animal hops or turns.
    public static func drawGround(_ provider: Provider, mood: PalMood, darkBar: Bool, in context: CGContext) {
        // A plan with one limit shows it in the body.
        if !mood.unlimited, let weekly = mood.weekly, mood.session != nil, !mood.waiting {
            let y: CGFloat = 20.7, h: CGFloat = 1.3, x: CGFloat = 1, w = width - 2
            func bar(_ x: CGFloat, _ w: CGFloat, _ c: CGColor) {
                guard w > 0 else { return }
                context.setFillColor(c)
                context.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: max(w, h), height: h), cornerWidth: h / 2, cornerHeight: h / 2, transform: nil))
                context.fillPath()
            }
            bar(x, w, color(ink(darkBar: darkBar), 0.24))
            let n = w * CGFloat(max(0, min(100, weekly))) / 100
            bar(x + w - n, n, color(alarm(weekly, darkBar: darkBar) ?? accent(provider)))
        }
    }

    /// Joining the shapes into one line is the slow part, and there are only a
    /// few dozen poses, so each result is kept.
    private static func outline(_ kind: RunnerKind, _ pose: RunnerPose, _ twitch: Bool, _ parts: Parts) -> CGPath {
        let key = OutlineKey(kind: kind, pose: pose, twitch: twitch)
        outlineLock.lock()
        defer { outlineLock.unlock() }
        if let kept = outlines[key] { return kept }
        var path: CGPath = parts.near[0]
        for next in parts.near.dropFirst() + parts.far[...] { path = path.union(next.normalized(using: .winding), using: .winding) }
        outlines[key] = path
        return path
    }

    private struct OutlineKey: Hashable { let kind: RunnerKind, pose: RunnerPose, twitch: Bool }
    private static let outlineLock = NSLock()
    nonisolated(unsafe) private static var outlines: [OutlineKey: CGPath] = [:]

    private static func hat(_ costume: RunnerCostume, _ parts: Parts, in context: CGContext) {
        guard costume != .none else { return }
        let santa = costume == .santa
        context.saveGState()
        context.translateBy(x: parts.head.x, y: parts.head.y)
        context.rotate(by: parts.tilt)
        let cap = CGMutablePath()
        cap.move(to: p(-3.6, -3.3))
        cap.addQuadCurve(to: p(-5.0, santa ? -6.8 : -5.6), control: p(-3.4, santa ? -7.6 : -6.6))
        cap.addQuadCurve(to: p(3.4, -3.3), control: p(1.6, santa ? -8.0 : -6.8))
        cap.closeSubpath()
        context.setFillColor(color(santa ? 0xE23B3F : 0x6675CF)); context.addPath(cap); context.fillPath()
        context.setFillColor(color(santa ? 0xFFFFFF : 0xFFF1DC))
        context.addPath(CGPath(roundedRect: CGRect(x: -4.3, y: -4.2, width: 8.4, height: 1.8), cornerWidth: 0.9, cornerHeight: 0.9, transform: nil)); context.fillPath()
        context.fillEllipse(in: CGRect(x: -6.3, y: santa ? -7.7 : -6.5, width: 2.3, height: 2.3))
        context.restoreGState()
    }

    private static func face(_ parts: Parts, style: Style, mood: PalMood, ink: UInt32, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: parts.head.x, y: parts.head.y)
        context.rotate(by: parts.tilt)
        // Wide-set, low eyes read as young; two of them, although it runs sideways.
        let filled = style.look == .silhouette
        context.setBlendMode(filled ? .destinationOut : .normal)
        context.setFillColor(color(ink)); context.setStrokeColor(color(ink))
        context.setLineWidth(0.75); context.setLineCap(.round)
        let eyes: [CGFloat] = [-1.0, 2.9], y: CGFloat = 0.7
        for x in eyes {
            if mood.sleeping || mood.blinking {
                context.addArc(center: CGPoint(x: x, y: y - 0.2), radius: 0.85, startAngle: 0.25, endAngle: .pi - 0.25, clockwise: false)
                context.strokePath()
            } else {
                context.fillEllipse(in: CGRect(x: x - 0.68, y: y - 0.95, width: 1.36, height: 1.9))
            }
        }
        context.fillEllipse(in: CGRect(x: 0.5, y: 1.95, width: 0.95, height: 0.7))
        context.restoreGState()
        if !filled { cheeks(parts, style: style, mood: mood, in: context) }
    }

    /// Cheeks carry the service's color.
    private static func cheeks(_ parts: Parts, style: Style, mood: PalMood, in context: CGContext) {
        guard !mood.waiting else { return }
        context.saveGState()
        context.translateBy(x: parts.head.x, y: parts.head.y)
        context.rotate(by: parts.tilt)
        context.setFillColor(color(accent(style.provider)))
        for x in [-2.85, 3.65] as [CGFloat] { context.fillEllipse(in: CGRect(x: x - 0.4, y: 1.75, width: 1.5, height: 1.0)) }
        context.restoreGState()
    }
}
