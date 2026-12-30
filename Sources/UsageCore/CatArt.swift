import CoreGraphics
import Foundation

/// Markings in the service's color; the rest of a cat has no color.
public enum CatCoat: Int, CaseIterable, Sendable { case tabby, spots, socks, patch, saddle }

/// Colors of the house: tones between the background and the ink.
public struct HouseTheme: Hashable, Sendable {
    public var dark: Bool
    public var look: RunnerLook

    public init(dark: Bool, look: RunnerLook) { self.dark = dark; self.look = look }

    var line: Bool { look == .line }
    /// Evenings are warm: a dusky room, cream instead of white.
    var background: UInt32 { dark ? 0x22232B : 0xF2F4F7 }
    var ink: UInt32 { dark ? 0xFFF3E2 : 0x1C1F26 }

    /// The cats' own colors. In a dark room they stay light, with a dark
    /// outline: dark cats lose their faces there.
    var fur: CGColor { dark && line ? Runners.color(0xFFF6EA) : tone(0) }
    var contour: CGColor { dark && line ? Runners.color(0x14151B) : tone(1) }
    /// The far legs' outline: a little softer by day. In a dark room tones run
    /// toward cream, a pale rim around the paws, so there it is plain black too.
    var farContour: CGColor { dark && line ? contour : tone(0.72) }

    public func tone(_ t: CGFloat, alpha: CGFloat = 1) -> CGColor {
        func channel(_ shift: UInt32) -> CGFloat {
            let a = CGFloat((background >> shift) & 255), b = CGFloat((ink >> shift) & 255)
            return (a + (b - a) * t) / 255
        }
        return CGColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: alpha)
    }
}

/// Draws one animal of the house in the 40 × 22 box the menu bar runners use.
/// Outlines are strokes with the filled shape on top; joining the shapes for
/// every frame would cost ten times as much.
struct CatArt {
    var kind: RunnerKind = .cat
    var coat: CatCoat = .tabby
    var tint: UInt32
    var theme: HouseTheme
    /// Kittens have bigger heads.
    var headScale: CGFloat = 1
    var eyesShut = false
    /// Where the eyes point, -1 back ... 1 ahead.
    var gaze: CGFloat = 0

    private static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    /// A tube of changing width along a curve, as one outline.
    static func tube(_ path: CGMutablePath, _ f: (CGFloat) -> CGPoint, from r0: CGFloat, to r1: CGFloat, middle: CGFloat? = nil, count n: Int = 10) {
        func radius(_ t: CGFloat) -> CGFloat { r0 + (r1 - r0) * t + (middle.map { ($0 - (r0 + r1) / 2) * sin(t * .pi) } ?? 0) }
        var left: [CGPoint] = [], right: [CGPoint] = [], first: CGFloat = 0, last: CGFloat = 0
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n), c = f(t), a = f(max(0, t - 0.03)), b = f(min(1, t + 0.03))
            let angle = atan2(b.y - a.y, b.x - a.x), r = radius(t)
            if i == 0 { first = angle }
            if i == n { last = angle }
            left.append(p(c.x + sin(angle) * r, c.y - cos(angle) * r))
            right.append(p(c.x - sin(angle) * r, c.y + cos(angle) * r))
        }
        path.move(to: left[0])
        left.dropFirst().forEach { path.addLine(to: $0) }
        path.addArc(center: f(1), radius: radius(1), startAngle: last - .pi / 2, endAngle: last + .pi / 2, clockwise: false)
        right.reversed().forEach { path.addLine(to: $0) }
        path.addArc(center: f(0), radius: radius(0), startAngle: first + .pi / 2, endAngle: first + .pi * 1.5, clockwise: false)
        path.closeSubpath()
    }

    private static func quad(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> (CGFloat) -> CGPoint {
        { t in let m = 1 - t; return p(m * m * a.x + 2 * m * t * b.x + t * t * c.x, m * m * a.y + 2 * m * t * b.y + t * t * c.y) }
    }

    private static func leg(_ joint: CGPoint, _ foot: CGPoint, hind: Bool, thickness k: CGFloat = 1) -> CGPath {
        let path = CGMutablePath(), f = p(foot.x, min(foot.y, Runners.ground) - 0.95)
        let dx = f.x - joint.x, dy = f.y - joint.y, length = max(0.01, hypot(dx, dy)), fold = max(0.25, min(2.4, 7.6 - length)), n = p(dy / length, -dx / length)
        func at(_ t: CGFloat, _ side: CGFloat) -> CGPoint { p(joint.x + dx * t + n.x * side, joint.y + dy * t + n.y * side) }
        let b = hind ? at(0.35, fold * 0.9) : at(0.35, -fold * 0.55), c = hind ? at(0.72, -fold * 0.8) : at(0.7, -fold * 0.35)
        func curve(_ t: CGFloat) -> CGPoint {
            let m = 1 - t, x = m * m * m, y = 3 * m * m * t, z = 3 * m * t * t, w = t * t * t
            return p(x * joint.x + y * b.x + z * c.x + w * f.x, x * joint.y + y * b.y + z * c.y + w * f.y)
        }
        tube(path, curve, from: (hind ? 2.1 : 1.75) * k, to: 1.12 * k, count: 8)
        // On the floor and in low steps the paw lies flat; a raised one points
        // along its leg, and is rounder, or the leg would end like a finger.
        let up = max(0, min(1, (Runners.ground - foot.y - 3) / 4)), near = curve(0.85)
        let ex = f.x - near.x, ey = f.y - near.y, reach = max(0.01, hypot(ex, ey))
        // Blending directions, not angles: no sudden spin when a leg swings past the back.
        let angle = atan2(ey / reach * up, 1 - up + ex / reach * up)
        path.addEllipse(in: CGRect(x: -1.25, y: -1 - 0.55 * up, width: 3, height: 1.95 + 1.15 * up),
                        transform: CGAffineTransform(translationX: f.x, y: f.y).rotated(by: angle))
        return path
    }

    private static let skull: CGPath = {
        let path = CGMutablePath()
        for i in 0..<32 {
            let a = CGFloat(i) / 32 * 2 * .pi, c = cos(a), v = sin(a)
            let q = p(Runners.headRX * (c < 0 ? -1 : 1) * pow(abs(c), 0.86) * (1 + 0.05 * v), Runners.headRY * (v < 0 ? -1 : 1) * pow(abs(v), 0.9))
            i == 0 ? path.move(to: q) : path.addLine(to: q)
        }
        path.closeSubpath()
        return path
    }()

    private static func ear(_ a: CGPoint, _ tip: CGPoint, _ b: CGPoint, soft: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: a); path.addArc(tangent1End: tip, tangent2End: b, radius: soft); path.addLine(to: b); path.closeSubpath()
        return path
    }

    func draw(_ pose: CatPose, in c: CGContext) {
        typealias A = CatArt
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        let line = theme.line, ink = line ? theme.contour : theme.tone(1), paper = line ? theme.fur : theme.tone(0), color = Runners.color(tint), width: CGFloat = 2.3
        let hip = pose.hip, chest = pose.chest, head = pose.head
        let shoulder = p(chest.x + 0.4, chest.y + 1), haunch = p(hip.x + 0.2, hip.y + 0.6)

        func clipped(_ path: CGPath, _ body: () -> Void) { c.saveGState(); c.addPath(path); c.clip(); body(); c.restoreGState() }
        func dot(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat? = nil, _ fill: CGColor? = nil) {
            let ry = ry ?? rx
            c.setFillColor(fill ?? color); c.fillEllipse(in: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
        }
        func stroke(_ a: CGPoint, _ b: CGPoint, _ w: CGFloat) { c.setStrokeColor(color); c.setLineWidth(w); c.setLineCap(.round); c.move(to: a); c.addLine(to: b); c.strokePath() }
        func mass(_ paths: [CGPath], _ fill: CGColor, edge: CGColor) {
            if line {
                c.setStrokeColor(edge); c.setLineWidth(width); c.setLineJoin(.round)
                for path in paths { c.addPath(path); c.strokePath() }
            }
            c.setFillColor(line ? paper : fill)
            for path in paths { c.addPath(path); c.fillPath() }
        }
        /// Colored paws, but not on a leg tucked into the body.
        func sock(_ foot: CGPoint, _ path: CGPath, _ from: CGPoint, _ r: CGFloat) {
            guard coat == .socks, hypot(foot.x - from.x, foot.y - from.y) > r + 0.6 else { return }
            clipped(path) { dot(foot.x + 0.2, foot.y - 0.6, 2.5) }
        }

        // Far legs.
        let farFront = A.leg(p(shoulder.x + 0.8, shoulder.y), pose.front.1, hind: false, thickness: 0.92)
        let farHind = A.leg(p(haunch.x + 0.8, haunch.y), pose.hind.1, hind: true, thickness: 0.92)
        mass([farFront, farHind], theme.tone(0.66), edge: theme.farContour)
        c.saveGState(); c.setAlpha(line ? 1 : 0.7)
        sock(pose.front.1, farFront, chest, pose.chestR); sock(pose.hind.1, farHind, hip, pose.hipR)
        c.restoreGState()

        // Tail, trunk, neck, near legs.
        let tail = CGMutablePath(), t = pose.tail
        let tailCurve = A.quad(t.0, t.1, t.2)
        switch kind {
        case .cat: A.tube(tail, tailCurve, from: 1.3, to: 1, count: 9)
        case .fox: A.tube(tail, { tailCurve($0 * 0.94) }, from: 1.3, to: 0.8, middle: 2.4, count: 11)
        case .puppy:
            let tip = p(t.0.x + (t.2.x - t.0.x) * 0.55, t.0.y + min(-2.4, (t.2.y - t.0.y) * 0.6))
            A.tube(tail, A.quad(t.0, p(t.0.x - 2, t.0.y - 0.4), tip), from: 1.35, to: 0.95, count: 7)
        case .bunny: tail.addEllipse(in: CGRect(x: t.0.x - 2.4, y: t.0.y - 1.6, width: 3.8, height: 3.8))
        }
        let trunk = CGMutablePath(), mid = p((hip.x + chest.x) / 2, (hip.y + chest.y) / 2 - pose.arch * 2), back = A.quad(hip, mid, chest)
        A.tube(trunk, back, from: pose.hipR, to: pose.chestR, middle: pose.middle, count: 12)
        let neck = CGMutablePath()
        A.tube(neck, { p(chest.x + (head.x - chest.x) * $0, chest.y - 0.4 + (head.y + 0.8 - chest.y) * $0) }, from: 3, to: 2.9, count: 8)
        let nearFront = A.leg(shoulder, pose.front.0, hind: false), nearHind = A.leg(haunch, pose.hind.0, hind: true)
        mass([tail, trunk, neck, nearFront, nearHind], ink, edge: ink)

        clipped(tail) {
            switch coat {
            case .tabby: for k in [0.35, 0.65, 1] as [CGFloat] { let q = tailCurve(k); dot(q.x, q.y, 0.8, 1.9) }
            case .socks: for k in stride(from: 0.74 as CGFloat, through: 1, by: 0.05) { let q = tailCurve(k); dot(q.x, q.y, 2) }
            case .patch, .saddle: for k in stride(from: 0.12 as CGFloat, through: 1, by: 0.05) { let q = tailCurve(k); dot(q.x, q.y, 2.6) }
            case .spots: let q = tailCurve(1); dot(q.x, q.y, 2)
            }
        }
        let along = p(chest.x - hip.x, chest.y - hip.y), length = max(0.1, hypot(along.x, along.y)), side: CGFloat = pose.tilt > 0.5 ? -1 : 1
        func on(_ k: CGFloat, _ h: CGFloat) -> CGPoint { let q = back(k); return p(q.x + along.y / length * side * h, q.y - along.x / length * side * h) }
        clipped(trunk) {
            switch coat {
            case .tabby: for k in [0.05, 0.36, 0.67] as [CGFloat] { stroke(on(k, 5), on(k + 0.03, 1.5), 1.3) }
            case .spots: let a = on(0.08, 1.9), b = on(0.58, 2.5); dot(a.x, a.y, 2.2); dot(b.x, b.y, 1.6)
            case .socks: break
            case .patch: let a = on(0.1, 1.5); dot(a.x, a.y, 3.9, 3.4)
            case .saddle: for k in stride(from: -0.05 as CGFloat, through: 0.85, by: 0.1) { let a = on(k, 3); dot(a.x, a.y, 2.7) }
            }
        }
        sock(pose.hind.0, nearHind, hip, pose.hipR); sock(pose.front.0, nearFront, chest, pose.chestR)
        drawHead(pose, body: [trunk, neck], in: c)
    }

    private func drawHead(_ pose: CatPose, body: [CGPath], in c: CGContext) {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        let line = theme.line, ink = line ? theme.contour : theme.tone(1), paper = line ? theme.fur : theme.tone(0), color = Runners.color(tint), fold = pose.ears
        let turn = CGAffineTransform(translationX: pose.head.x, y: pose.head.y).rotated(by: pose.tilt).scaledBy(x: headScale, y: headScale)
        if !line {
            // White on white: a thin shade under the chin keeps the head apart.
            let edge = CGMutablePath(), under = CGMutablePath()
            edge.addPath(CatArt.skull, transform: turn); body.forEach { under.addPath($0) }
            c.saveGState(); c.addPath(under); c.clip()
            c.setStrokeColor(theme.tone(0.8)); c.setLineWidth(1); c.addPath(edge); c.strokePath()
            c.restoreGState()
        }
        c.saveGState(); defer { c.restoreGState() }
        c.concatenate(turn)
        func fill(_ path: CGPath, _ color: CGColor) { c.setFillColor(color); c.addPath(path); c.fillPath() }
        func dot(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ color: CGColor) { c.setFillColor(color); c.fillEllipse(in: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)) }

        var ears: [(CGPath, Bool)] = [], front: [(CGPath, Bool)] = [], face: [CGPath] = [CatArt.skull]
        let leftColored = coat != .patch, rightColored = coat != .spots
        switch kind {
        case .cat:
            ears = [(CatArt.ear(p(-5.1, -1), p(-4.6 - fold * 0.9, -7.3 + fold * 0.9), p(-0.9, -4.1), soft: 0.8), leftColored),
                    (CatArt.ear(p(1.2, -4.1), p(4.5 - fold * 0.9, -7.3 + fold * 0.9), p(5.1, -1), soft: 0.8), rightColored)]
        case .fox:
            ears = [(CatArt.ear(p(-5.2, -0.4), p(-5 - fold * 1.1, -7.8 + fold), p(-0.5, -3.9), soft: 0.75), leftColored),
                    (CatArt.ear(p(0.9, -3.9), p(4.7 - fold * 1.1, -7.8 + fold), p(5.2, -0.4), soft: 0.75), rightColored)]
            face.append(CatArt.ear(p(1.5, -0.8), p(7.2, 2.5), p(0.6, 4.4), soft: 1))
        case .bunny:
            for (x, lean, colored) in [(-2.3, -0.12, leftColored), (1.5, 0.12, rightColored)] as [(CGFloat, CGFloat, Bool)] {
                var t = CGAffineTransform(translationX: x, y: -2.4).rotated(by: lean - fold * 1.25)
                let one = CGPath(roundedRect: CGRect(x: -1.35, y: -6.6, width: 2.7, height: 7.4), cornerWidth: 1.35, cornerHeight: 1.35, transform: nil)
                ears.append((one.copy(using: &t) ?? one, colored))
            }
        case .puppy:
            face.append(CGPath(ellipseIn: CGRect(x: 1, y: -0.3, width: 5.7, height: 4.5), transform: nil))
            var t = CGAffineTransform(translationX: -3.6, y: -2.6).rotated(by: 0.18 + fold * 0.75)
            let flap = CGPath(ellipseIn: CGRect(x: -1.9, y: -0.9, width: 3.7, height: 7), transform: nil)
            front = [(flap.copy(using: &t) ?? flap, true)]
        }
        if line {
            c.setStrokeColor(ink); c.setLineWidth(2.3 / headScale); c.setLineJoin(.round)
            for path in ears.map(\.0) + face { c.addPath(path); c.strokePath() }
        }
        for (path, colored) in ears { fill(path, colored ? color : line ? paper : ink) }
        for path in face { fill(path, line ? paper : ink) }
        c.saveGState(); c.addPath(CatArt.skull); c.clip()
        switch coat {
        case .tabby:
            c.setStrokeColor(color); c.setLineWidth(0.95); c.setLineCap(.round)
            for x in [-0.7, 0.95, 2.6] as [CGFloat] { c.move(to: p(x, -5.2)); c.addLine(to: p(x, x == 0.95 ? -2.2 : -2.9)) }
            c.strokePath()
        case .spots: dot(-4, -3.2, 2.9, 2.9, color)
        case .socks: break
        case .patch: dot(4.1, -2.2, 3.2, 3.3, color)
        case .saddle: dot(-3.4, -4.2, 3.6, 3, color); dot(5.2, -4.2, 3.6, 3, color)
        }
        c.restoreGState()
        for (path, _) in front {
            fill(path, color); c.setStrokeColor(line ? ink : theme.tone(0.35)); c.setLineWidth(line ? 1.1 : 0.6); c.addPath(path); c.strokePath()
        }

        let feature = line ? ink : paper
        for x in [-1, 2.9] as [CGFloat] {
            if eyesShut || pose.mouth > 0.45 {
                c.setStrokeColor(feature); c.setLineWidth(0.75); c.setLineCap(.round)
                c.addArc(center: p(x, 0.5), radius: 0.85, startAngle: 0.25, endAngle: .pi - 0.25, clockwise: false); c.strokePath()
            } else {
                dot(x + gaze * 0.75, 0.7, 0.7, 0.98, feature)
            }
        }
        if pose.mouth > 0.2 { dot(1, 2.7, 0.9 * pose.mouth + 0.3, 1.35 * pose.mouth, feature) } else { dot(0.95 + gaze * 0.45, 2.3, 0.46, 0.34, feature) }
    }
}
