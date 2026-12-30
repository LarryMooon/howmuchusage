import CoreGraphics
import Foundation

/// What a cat in the house can do. Every act is a loop over `u` (0...1).
public enum CatAct: String, CaseIterable, Sendable {
    case sit, loaf, sleep, walk, run, leap
    case stretch, crouch, bat, groom, knead, belly, sploot
    case reach, eat, yawn, scratchEar, shake, tumble
    /// A ball on the floor: hitting it, and hugging it on the back.
    case swat, hug
}

/// A pose as plain numbers, so any two can be blended: hip, chest, back,
/// head, tail, ears, legs and mouth.
struct CatPose: Equatable {
    var v: [CGFloat]

    static func mix(_ a: CatPose, _ b: CatPose, _ t: CGFloat) -> CatPose {
        CatPose(v: zip(a.v, b.v).map { $0 + ($1 - $0) * t })
    }

    init(v: [CGFloat]) { self.v = v }

    init(_ s: Runners.Skeleton, mouth: CGFloat = 0) {
        // Tucked legs stay inside the body, so they can slide out of it.
        let front = s.front.map { $0 ?? CGPoint(x: s.chest.x + 1, y: min(20, s.chest.y + 3)) }
        let hind = s.hind.map { $0 ?? CGPoint(x: s.hip.x, y: min(20, s.hip.y + 3)) }
        v = [s.hip.x, s.hip.y, s.hipR, s.chest.x, s.chest.y, s.chestR, s.arch, s.head.x, s.head.y, s.tilt,
             s.tailRoot.x, s.tailRoot.y, s.tailBend.x, s.tailBend.y, s.tailTip.x, s.tailTip.y, s.ears, s.bun ? 4.7 : 3.35,
             front[0].x, front[0].y, front[1].x, front[1].y, hind[0].x, hind[0].y, hind[1].x, hind[1].y, mouth]
    }

    private func at(_ i: Int) -> CGPoint { CGPoint(x: v[i], y: v[i + 1]) }
    var hip: CGPoint { at(0) }
    var hipR: CGFloat { v[2] }
    var chest: CGPoint { at(3) }
    var chestR: CGFloat { v[5] }
    var arch: CGFloat { v[6] }
    var head: CGPoint { at(7) }
    var tilt: CGFloat { v[9] }
    var tail: (CGPoint, CGPoint, CGPoint) { (at(10), at(12), at(14)) }
    var ears: CGFloat { v[16] }
    var middle: CGFloat { v[17] }
    var front: (CGPoint, CGPoint) { (at(18), at(20)) }
    var hind: (CGPoint, CGPoint) { (at(22), at(24)) }
    var mouth: CGFloat { v[26] }

    /// One walk or run loop moves the cat this far, per unit of size. The feet
    /// on the ground travel back exactly as fast, so they never slide.
    static let walkStride: CGFloat = 6.6 / 0.62
    static let runStride: CGFloat = 34

    /// Seconds per loop for acts that are not driven by distance.
    static func period(_ act: CatAct) -> CGFloat {
        switch act {
        case .sit, .loaf, .sleep: return 3.6
        case .stretch: return 2.6
        case .crouch: return 0.48
        case .bat: return 0.62
        case .groom: return 0.78
        case .knead: return 0.8
        case .belly: return 1.2
        case .sploot: return 3.2
        case .reach: return 0.5
        case .eat: return 0.55
        case .yawn: return 2.2
        case .scratchEar: return 0.17
        case .shake: return 0.22
        case .tumble: return 0.7
        case .swat: return 0.56
        case .hug: return 1.5
        case .walk, .run, .leap: return 1
        }
    }

    // MARK: Loops

    private static let kept: [RunnerPose.Move: [CatPose]] = Dictionary(uniqueKeysWithValues:
        [.sit, .loaf, .sleep, .run, .stretch].map { move in
            (move, (0..<RunnerPose.steps(move)).map { CatPose(Runners.skeleton(RunnerPose(move: move, step: $0))) })
        })

    /// A smooth closed curve through the drawn poses.
    private static func through(_ move: RunnerPose.Move, _ u: CGFloat) -> CatPose {
        let keys = kept[move]!, n = keys.count
        let x = (u - u.rounded(.down)) * CGFloat(n), i = min(n - 1, Int(x)), t = x - CGFloat(i)
        let a = keys[(i + n - 1) % n].v, b = keys[i].v, c = keys[(i + 1) % n].v, d = keys[(i + 2) % n].v
        let t2 = t * t, t3 = t2 * t
        return CatPose(v: b.indices.map { k in
            (2 * t3 - 3 * t2 + 1) * b[k] + (t3 - 2 * t2 + t) * (c[k] - a[k]) / 2 + (3 * t2 - 2 * t3) * c[k] + (t3 - t2) * (d[k] - b[k]) / 2
        })
    }

    static func at(_ act: CatAct, _ u: CGFloat) -> CatPose {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        let turn = 2 * CGFloat.pi, w = sin(u * turn), k = (1 - cos(u * turn)) / 2, ground: CGFloat = 20
        var s = Runners.Skeleton(), mouth: CGFloat = 0
        func seated() -> Runners.Skeleton { Runners.skeleton(RunnerPose(move: .sit, step: 0)) }
        switch act {
        case .sit: return through(.sit, u)
        case .loaf: return through(.loaf, u)
        case .sleep: return through(.sleep, u)
        case .run, .leap: return through(.run, u)
        case .stretch: return through(.stretch, u)
        case .walk:
            let bob = cos(u * 2 * turn)
            s.hip = p(13.8, 12 + bob * 0.35 + w * 0.18); s.chest = p(22.4, 12 - bob * 0.35 - w * 0.18); s.arch = 0.5 + bob * 0.12
            s.head = p(28.6 + w * 0.12, 8.6 - bob * 0.16); s.tilt = bob * 0.02
            func foot(_ center: CGFloat, _ phase: CGFloat, _ lift: CGFloat) -> CGPoint {
                let q = (u + phase) - (u + phase).rounded(.down), stance: CGFloat = 0.62, reach: CGFloat = 3.3
                if q < stance { return p(center + reach - 2 * reach * q / stance, ground) }
                let v = (q - stance) / (1 - stance)
                return p(center - reach + 2 * reach * v * v * (3 - 2 * v), ground - sin(v * .pi) * lift)
            }
            s.hind = [foot(13.2, 0, 1.9), foot(14, 0.5, 1.9)]; s.front = [foot(23, 0.75, 2.5), foot(23.8, 0.25, 2.5)]
            s.tailRoot = p(11, 10.8); s.tailBend = p(6.8, 10.4 + sin(u * turn - 0.6) * 0.5); s.tailTip = p(6 + sin(u * turn - 1.4) * 1.1, 4.6 + cos(u * turn) * 0.4)
        case .crouch:
            // Hindquarters wiggle before the jump.
            s.hip = p(13.2 + w * 0.75, 12.8 - abs(w) * 0.25); s.hipR = 4.2; s.chest = p(21.2, 15.6); s.chestR = 3.6; s.arch = 0.1
            s.head = p(26, 13.2); s.tilt = 0.05; s.ears = 0.3
            s.front = [p(26.4, ground), p(28.2, ground)]
            s.hind = [p(12.6 + w * 0.5, ground - max(0, w) * 0.8), p(15.4 + w * 0.5, ground - max(0, -w) * 0.8)]
            s.tailRoot = p(9.8 + w * 0.75, 12.2); s.tailBend = p(5.6, 14); s.tailTip = p(3, 11.2 + sin(u * turn - 1) * 2)
        case .bat:
            s = seated()
            let hit = pow(max(0, w), 0.6), back = max(0, -w)
            s.chest.y -= 0.5; s.head = p(22 + hit * 0.5, 7.2 + hit * 0.3); s.tilt = -0.06 + hit * 0.1
            s.front = [p(24.6 + hit * 4.6 - back * 0.6, 12.6 - hit * 3.4), p(21.2, ground)]; s.tailTip = p(5.2 + w * 0.9, 14.4)
        case .groom:
            // Licks a paw, then wipes the face with it.
            s = seated()
            s.head = p(21.2 + k * 0.5, 8.4 + k * 0.9); s.tilt = 0.12 + k * 0.16; s.front = [p(25.6 - k * 0.7, 12.2 - k * 3.6), p(20.6, ground)]; s.tailTip = p(5.2 + w * 0.4, 14.8)
        case .knead:
            s.hip = p(13.6, 13.2 - abs(w) * 0.15); s.hipR = 4.3; s.chest = p(21.4, 13.6 + w * 0.3); s.chestR = 3.6; s.arch = 0.9
            s.head = p(26.4, 10.6 + w * 0.35); s.tilt = 0.1 + w * 0.03; s.ears = 0.1
            s.front = [p(25.4, ground - 0.2 - max(0, w) * 2.6), p(27, ground - 0.2 - max(0, -w) * 2.6)]; s.hind = [p(12.4, ground), p(15, ground)]
            s.tailRoot = p(10.2, 12); s.tailBend = p(5.8, 11); s.tailTip = p(5.4 + w * 0.8, 5.2)
        case .belly:
            s.hip = p(13.6, 15.6); s.hipR = 4.5; s.chest = p(20.6, 15.9); s.chestR = 4.2; s.arch = -0.6; s.bun = true
            s.head = p(26.6, 15.9); s.tilt = 0.75 + w * 0.05
            s.front = [p(21.6 + w * 0.7, 9.2 + cos(u * turn) * 0.5), p(24 - w * 0.6, 10)]; s.hind = [p(12.6 - w * 0.5, 9.6), p(15.4 + w * 0.5, 10 + cos(u * turn) * 0.4)]
            s.tailRoot = p(9.6, 17.6); s.tailBend = p(6, 19.6); s.tailTip = p(3.4, 17 + w * 1.2)
        case .sploot:
            // Flat on the floor, legs straight out behind.
            s.hip = p(13.4, 16.2 - k * 0.3); s.hipR = 3.7; s.chest = p(21.4, 16 - k * 0.3); s.chestR = 3.7; s.arch = -0.2
            s.head = p(27, 13.8 - k * 0.3); s.front = [p(30.6, ground), p(32, ground)]; s.hind = [p(6.4, ground), p(7.6, ground)]
            s.tailRoot = p(10.4, 15); s.tailBend = p(6, 14.4); s.tailTip = p(3.4, 11.4 + w * 1.4)
        case .reach:
            // Up on the hind legs, claws working in turn.
            s.hip = p(14.6, 14.2); s.hipR = 4.1; s.chest = p(19.6, 6.4 + w * 0.3); s.arch = -0.5
            s.head = p(20.6, 0.2 + w * 0.3); s.tilt = -0.18
            s.front = [p(27, 1.6 + w * 2.2), p(27.2, 1.6 - w * 2.2)]; s.hind = [p(15.6, ground), p(18.4, ground)]
            s.tailRoot = p(11.4, 16.4); s.tailBend = p(6.6, 19.6); s.tailTip = p(4.6 + w * 0.8, 15.2)
        case .eat:
            s.hip = p(13.6, 12.6); s.hipR = 4; s.chest = p(21, 14.6); s.chestR = 3.6; s.arch = 0.7
            s.head = p(27.2, 14.6 + k * 0.9); s.tilt = 0.3 + k * 0.06
            s.front = [p(22.4, ground), p(24, ground)]; s.hind = [p(12.6, ground), p(15, ground)]
            s.tailRoot = p(10.6, 11.6); s.tailBend = p(6.4, 12.6); s.tailTip = p(4.4 + w * 0.5, 9.6)
        case .yawn:
            s = seated()
            s.head = p(21.2, 7.6 - k * 0.8); s.tilt = -0.28 * k; s.ears = 0.55 * k; mouth = k
        case .scratchEar:
            // A hind paw drums behind the ear.
            s = seated()
            s.head = p(20.4, 9 + w * 0.15); s.tilt = -0.3; s.ears = 0.4; s.hind = [p(21.8 + w * 0.5, 11.4 - w * 0.9), p(15, ground)]
        case .shake:
            s = seated()
            s.tilt = w * 0.3; s.head.x += w * 0.5; s.ears = abs(w) * 0.6
        case .swat:
            // Low in front, one paw drawn back and then down on the ball at 0.25.
            let hit = max(0, w), back = max(0, -w)
            s.hip = p(13.4 + hit * 0.4, 12); s.hipR = 4.1; s.chest = p(21 + hit * 0.7, 14.2); s.chestR = 3.6; s.arch = 0.4
            s.head = p(26.6 + hit * 0.8 - back * 0.5, 11.8 + hit * 0.6 - back * 0.5); s.tilt = 0.2; s.ears = 0.12
            s.front = [p(27.2 + hit * 5.2 - back * 0.6, 17.6 - back * 4.2 - hit * 0.3), p(23, ground)]
            s.hind = [p(12.2, ground), p(15, ground)]
            s.tailRoot = p(10, 10.8); s.tailBend = p(6.2, 9.4); s.tailTip = p(5.4 + w * 1.1, 3.8)
        case .hug:
            // On its back, front paws around the ball, kicking it with the hind legs.
            let burst = u < 0.62 ? sin(u / 0.62 * .pi).squareRoot() : 0, kick = sin(u * turn * 5) * burst
            s.hip = p(13.4, 15.6); s.hipR = 4.5; s.chest = p(20.6, 15.9); s.chestR = 4.2; s.arch = -0.6; s.bun = true
            s.head = p(26.4, 14.6 - burst * 0.5); s.tilt = 0.5 + burst * 0.06; s.ears = 0.15 + burst * 0.2
            s.front = [p(21.8, 7.6 + kick * 0.2), p(23, 9.6)]; s.hind = [p(14 - kick * 1.3, 8.4 + kick * 1.7), p(15.2 + kick * 0.6, 9.4 - kick * 1.7)]
            s.tailRoot = p(9.6, 17.6); s.tailBend = p(6, 19.6); s.tailTip = p(3.4, 17 + sin(u * turn * 2) * 1.4)
        case .tumble:
            // On top in a play fight.
            s.hip = p(13.2, 10.8 - abs(w) * 0.8); s.chest = p(21, 12.6 + w * 0.5); s.arch = 1.6
            s.head = p(26, 14.2 + w * 0.7); s.tilt = 0.25; s.ears = 0.5
            s.front = [p(26.8, 17.4 + w), p(24.4, 18 - w)]; s.hind = [p(11.4, ground), p(13.6, ground)]
            s.tailRoot = p(10.4, 9.4); s.tailBend = p(7.4, 8.4); s.tailTip = p(6 + w, 3.2)
        }
        return CatPose(s, mouth: mouth)
    }
}
