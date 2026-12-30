import AppKit
typealias F = CGFloat
func P(_ x: F, _ y: F) -> CGPoint { CGPoint(x: x, y: y) }
func mix(_ a: F, _ b: F, _ t: F) -> F { a + (b - a) * t }
func clamp(_ x: F, _ a: F = 0, _ b: F = 1) -> F { max(a, min(b, x)) }
func smooth(_ a: F, _ b: F, _ x: F) -> F { let t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t) }
/// 천천히 출발해 고르게 가다가 천천히 멈춘다
func glide(_ u: F) -> F { let a: F = 0.14, v = 1 / (1 - a), t = clamp(u); if t < a { return v * t * t / (2 * a) }; if t > 1 - a { let r = 1 - t; return 1 - v * r * r / (2 * a) }; return v * (t - a / 2) }
let TAU = F.pi * 2

enum Act { case sit, loaf, sleep, walk, run, stretch, crouch, bat, groom, knead, belly, leap }

/// 자세 하나를 숫자 26개로. 그래서 어떤 자세끼리도 이어 붙일 수 있다.
typealias Pose = [F]
func pose(_ s: Runners.Skeleton) -> Pose {
    let fr = s.front.map { $0 ?? P(s.chest.x + 1, min(20, s.chest.y + 3)) }, hi = s.hind.map { $0 ?? P(s.hip.x, min(20, s.hip.y + 3)) }
    return [s.hip.x, s.hip.y, s.hipR, s.chest.x, s.chest.y, s.chestR, s.arch, s.head.x, s.head.y, s.tilt, s.tailRoot.x, s.tailRoot.y, s.tailBend.x, s.tailBend.y, s.tailTip.x, s.tailTip.y, s.ears, s.bun ? 4.7 : 3.35,
            fr[0].x, fr[0].y, fr[1].x, fr[1].y, hi[0].x, hi[0].y, hi[1].x, hi[1].y] }
func between(_ keys: [Pose], _ u: F) -> Pose {   // 닫힌 고리를 부드럽게 잇는다
    let n = keys.count, x = (u - u.rounded(.down)) * F(n), i = Int(x), t = x - F(i), a = keys[(i + n - 1) % n], b = keys[i % n], c = keys[(i + 1) % n], d = keys[(i + 2) % n]
    return b.indices.map { k in let m1 = (c[k] - a[k]) / 2, m2 = (d[k] - b[k]) / 2, t2 = t * t, t3 = t2 * t; return (2 * t3 - 3 * t2 + 1) * b[k] + (t3 - 2 * t2 + t) * m1 + (3 * t2 - 2 * t3) * c[k] + (t3 - t2) * m2 } }
let cycles: [RunnerPose.Move: [Pose]] = Dictionary(uniqueKeysWithValues: [.sit, .loaf, .sleep, .run, .stretch].map { m in (m, (0..<RunnerPose.steps(m)).map { pose(Runners.skeleton(RunnerPose(move: m, step: $0))) }) })

func pose(_ act: Act, _ u: F) -> Pose {
    var s = Runners.Skeleton(); let g: F = 20, w = sin(u * TAU)
    switch act {
    case .sit: return between(cycles[.sit]!, u)
    case .loaf: return between(cycles[.loaf]!, u)
    case .sleep: return between(cycles[.sleep]!, u)
    case .run: return between(cycles[.run]!, u)
    case .stretch: return between(cycles[.stretch]!, u)
    case .leap: return between(cycles[.run]!, u)
    case .walk:
        // 네 박자 걸음. 디딘 발은 몸이 나아간 만큼 뒤로 가서 바닥에 붙어 있다
        let bob = cos(u * 2 * TAU), roll = sin(u * TAU)
        s.hip = P(13.8, 12.0 + bob * 0.35 + roll * 0.18); s.chest = P(22.4, 12.0 - bob * 0.35 - roll * 0.18); s.arch = 0.5 + bob * 0.12; s.head = P(28.6 + roll * 0.12, 8.6 - bob * 0.16); s.tilt = bob * 0.02
        func foot(_ c: F, _ ph: F, _ lift: F) -> CGPoint { let q = (u + ph) - (u + ph).rounded(.down), st: F = 0.62, r: F = 3.3
            if q < st { return P(c + r - 2 * r * q / st, g) }; let v = (q - st) / (1 - st); return P(c - r + 2 * r * smooth(0, 1, v), g - sin(v * .pi) * lift) }
        s.hind = [foot(13.2, 0, 1.9), foot(14.0, 0.5, 1.9)]; s.front = [foot(23.0, 0.75, 2.5), foot(23.8, 0.25, 2.5)]
        s.tailRoot = P(11.0, 10.8); s.tailBend = P(6.8, 10.4 + sin(u * TAU - 0.6) * 0.5); s.tailTip = P(6.0 + sin(u * TAU - 1.4) * 1.1, 4.6 + cos(u * TAU) * 0.4)
    case .crouch:
        // 엉덩이를 흔들며 노린다
        s.hip = P(13.2 + w * 0.75, 12.8 - abs(w) * 0.25); s.hipR = 4.2; s.chest = P(21.2, 15.6); s.chestR = 3.6; s.arch = 0.1; s.head = P(26.0, 13.2); s.tilt = 0.05; s.ears = 0.3
        s.front = [P(26.4, g), P(28.2, g)]; s.hind = [P(12.6 + w * 0.5, g - max(0, w) * 0.8), P(15.4 + w * 0.5, g - max(0, -w) * 0.8)]
        s.tailRoot = P(9.8 + w * 0.75, 12.2); s.tailBend = P(5.6, 14.0); s.tailTip = P(3.0, 11.2 + sin(u * TAU - 1) * 2)
    case .bat:
        s = Runners.skeleton(RunnerPose(move: .sit, step: 0)); let hit = pow(max(0, w), 0.6), back = max(0, -w)
        s.chest.y -= 0.5; s.head = P(22.0 + hit * 0.5, 7.2 + hit * 0.3); s.tilt = -0.06 + hit * 0.1; s.front = [P(24.6 + hit * 4.6 - back * 0.6, 12.6 - hit * 3.4), P(21.2, g)]; s.tailTip = P(5.2 + sin(u * TAU * 0.5) * 1.8, 14.4)
    case .groom:
        // 앞발을 핥고 얼굴을 문지른다
        s = Runners.skeleton(RunnerPose(move: .sit, step: 0)); let k = (1 - cos(u * TAU)) / 2
        s.head = P(21.2 + k * 0.5, 8.4 + k * 0.9); s.tilt = 0.12 + k * 0.16; s.front = [P(25.6 - k * 0.7, 12.2 - k * 3.6), P(20.6, g)]; s.tailTip = P(5.2 + sin(u * TAU * 0.5) * 0.8, 14.8)
    case .knead:
        // 앞발 꾹꾹이
        s.hip = P(13.6, 13.2 - abs(w) * 0.15); s.hipR = 4.3; s.chest = P(21.4, 13.6 + w * 0.3); s.chestR = 3.6; s.arch = 0.9; s.head = P(26.4, 10.6 + w * 0.35); s.tilt = 0.1 + w * 0.03; s.ears = 0.1
        s.front = [P(25.4, g - 0.2 - max(0, w) * 2.6), P(27.0, g - 0.2 - max(0, -w) * 2.6)]; s.hind = [P(12.4, g), P(15.0, g)]
        s.tailRoot = P(10.2, 12.0); s.tailBend = P(5.8, 11.0); s.tailTip = P(5.4 + sin(u * TAU * 0.5) * 1.6, 5.2)
    case .belly:
        s.hip = P(13.6, 15.6); s.hipR = 4.5; s.chest = P(20.6, 15.9); s.chestR = 4.2; s.arch = -0.6; s.bun = true; s.head = P(26.6, 15.9); s.tilt = 0.75 + w * 0.05
        s.front = [P(21.6 + w * 0.7, 9.2 + cos(u * TAU) * 0.5), P(24.0 - w * 0.6, 10.0)]; s.hind = [P(12.6 - w * 0.5, 9.6), P(15.4 + w * 0.5, 10.0 + cos(u * TAU) * 0.4)]
        s.tailRoot = P(9.6, 17.6); s.tailBend = P(6.0, 19.6); s.tailTip = P(3.4, 17.0 + w * 1.2)
    }
    return pose(s)
}

/// 굵기가 변하는 부드러운 관. 다각형 하나라 원을 겹쳐 그리는 것보다 훨씬 가볍다.
func tube(_ path: CGMutablePath, _ f: (F) -> CGPoint, from r0: F, to r1: F, middle: F? = nil, count n: Int = 10) {
    var l: [CGPoint] = [], r: [CGPoint] = []; func rad(_ t: F) -> F { r0 + (r1 - r0) * t + (middle.map { ($0 - (r0 + r1) / 2) * sin(t * .pi) } ?? 0) }
    var first: F = 0, last: F = 0
    for i in 0...n { let t = F(i) / F(n), c = f(t), a = f(max(0, t - 0.03)), b = f(min(1, t + 0.03)), an = atan2(b.y - a.y, b.x - a.x), q = rad(t); if i == 0 { first = an }; if i == n { last = an }
        l.append(P(c.x + sin(an) * q, c.y - cos(an) * q)); r.append(P(c.x - sin(an) * q, c.y + cos(an) * q)) }
    let c0 = f(0), c1 = f(1); path.move(to: l[0]); for q in l.dropFirst() { path.addLine(to: q) }
    path.addArc(center: c1, radius: rad(1), startAngle: last - .pi / 2, endAngle: last + .pi / 2, clockwise: false); for q in r.reversed() { path.addLine(to: q) }
    path.addArc(center: c0, radius: rad(0), startAngle: first + .pi / 2, endAngle: first + .pi * 1.5, clockwise: false); path.closeSubpath() }
func leg(_ j: CGPoint, _ foot: CGPoint, hind: Bool, thickness k: F = 1) -> CGPath {
    let path = CGMutablePath(), f = P(foot.x, min(foot.y, 20) - 0.95), dx = f.x - j.x, dy = f.y - j.y, len = max(0.01, hypot(dx, dy)), fold = max(0.25, min(2.4, 7.6 - len)), n = P(dy / len, -dx / len)
    func at(_ t: F, _ s: F) -> CGPoint { P(j.x + dx * t + n.x * s, j.y + dy * t + n.y * s) }
    tube(path, hind ? Runners.cubic(j, at(0.35, fold * 0.9), at(0.72, -fold * 0.8), f) : Runners.cubic(j, at(0.35, -fold * 0.55), at(0.7, -fold * 0.35), f), from: (hind ? 2.1 : 1.75) * k, to: 1.12 * k, count: 8)
    path.addEllipse(in: CGRect(x: f.x - 1.25, y: f.y - 1.0, width: 3.0, height: 1.95)); return path }
let skullPath: CGPath = { let p = CGMutablePath(); for i in 0..<32 { let a = F(i) / 32 * TAU, co = cos(a), si = sin(a), v = P(Runners.headRX * (co < 0 ? -1 : 1) * pow(abs(co), 0.86) * (1 + 0.05 * si), Runners.headRY * (si < 0 ? -1 : 1) * pow(abs(si), 0.9)); i == 0 ? p.move(to: v) : p.addLine(to: v) }; p.closeSubpath(); return p }()

enum Coat { case tabby, spots, socks, patch, saddle }
enum Look { case silhouette, line }
struct Theme { var bg: UInt32, ink: UInt32, look: Look
    func tone(_ t: F) -> CGColor { func ch(_ s: UInt32) -> F { mix(F((bg >> s) & 255), F((ink >> s) & 255), t) / 255 }; return CGColor(srgbRed: ch(16), green: ch(8), blue: ch(0), alpha: 1) } }

/// 자세 → 그림. 도형 합치기 없이 "굵은 선을 먼저, 안쪽을 나중에" 그려서 가볍다.
func drawCat(_ c: CGContext, _ q: Pose, coat: Coat, tint: UInt32, theme: Theme, headK: F = 1, shut: F = 0, gaze: F = 0, points: Bool = true) {
    typealias R = Runners
    let ink = theme.tone(1), bg = theme.tone(0), tone = R.color(tint), line = theme.look == .line, far = line ? bg : theme.tone(0.66), lw: F = 2.3
    let hip = P(q[0], q[1]), chest = P(q[3], q[4]), head = P(q[7], q[8]), shoulder = P(chest.x + 0.4, chest.y + 1), haunch = P(hip.x + 0.2, hip.y + 0.6)
    let fr = [P(q[18], q[19]), P(q[20], q[21])], hi = [P(q[22], q[23]), P(q[24], q[25])]
    func clipped(_ p: CGPath, _ f: () -> Void) { c.saveGState(); c.addPath(p); c.clip(); f(); c.restoreGState() }
    func dot(_ x: F, _ y: F, _ r: F, _ ry: F? = nil, _ col: CGColor? = nil) { let v = ry ?? r; c.setFillColor(col ?? tone); c.fillEllipse(in: CGRect(x: x - r, y: y - v, width: r * 2, height: v * 2)) }
    func stroke(_ a: CGPoint, _ b: CGPoint, _ w: F) { c.setStrokeColor(tone); c.setLineWidth(w); c.setLineCap(.round); c.move(to: a); c.addLine(to: b); c.strokePath() }
    /// 여러 도형을 한 덩어리로 칠한다
    func mass(_ paths: [CGPath], _ fill: CGColor, edge: CGColor? = nil) {
        if line { c.setStrokeColor(edge ?? ink); c.setLineWidth(lw); c.setLineJoin(.round); for p in paths { c.addPath(p); c.strokePath() } }
        c.setFillColor(line ? bg : fill); for p in paths { c.addPath(p); c.fillPath() } }
    func sock(_ f: CGPoint, _ p: CGPath, _ j: CGPoint = P(-99, 0), _ r: F = 0) { if points && coat == .socks && hypot(f.x - j.x, f.y - j.y) > r + 0.6 { clipped(p) { dot(f.x + 0.2, f.y - 0.6, 2.5) } } }
    let fl = leg(P(shoulder.x + 0.8, shoulder.y), fr[1], hind: false, thickness: 0.92), hl = leg(P(haunch.x + 0.8, haunch.y), hi[1], hind: true, thickness: 0.92)
    mass([fl, hl], far, edge: theme.tone(0.72)); c.saveGState(); c.setAlpha(line ? 1 : 0.7); sock(fr[1], fl); sock(hi[1], hl); c.restoreGState()
    let tail = CGMutablePath(), tq = R.quad(P(q[10], q[11]), P(q[12], q[13]), P(q[14], q[15])); tube(tail, tq, from: 1.3, to: 1.0, count: 9)
    let trunk = CGMutablePath(), mid = P((hip.x + chest.x) / 2, (hip.y + chest.y) / 2 - q[6] * 2), back = R.quad(hip, mid, chest); tube(trunk, back, from: q[2], to: q[5], middle: q[17], count: 12)
    let neck = CGMutablePath(); tube(neck, { P(chest.x + (head.x - chest.x) * $0, chest.y - 0.4 + (head.y + 0.8 - chest.y) * $0) }, from: 3.0, to: 2.9, count: 10)
    let nf = leg(shoulder, fr[0], hind: false), nh = leg(haunch, hi[0], hind: true)
    mass([tail, trunk, neck, nf, nh], ink)
    if points {
        clipped(tail) { switch coat { case .tabby: for t in [0.35, 0.65, 1.0] as [F] { dot(tq(t).x, tq(t).y, 0.8, 1.9) }; case .socks: for t in stride(from: 0.74 as F, through: 1, by: 0.05) { dot(tq(t).x, tq(t).y, 1.6) }; case .patch, .saddle: for t in stride(from: 0.12 as F, through: 1, by: 0.05) { dot(tq(t).x, tq(t).y, 1.7) }; case .spots: dot(tq(1).x, tq(1).y, 1.7) } }
        let a = P(chest.x - hip.x, chest.y - hip.y), len = max(0.1, hypot(a.x, a.y)), flip: F = q[9] > 0.5 ? -1 : 1, up = P(a.y / len * flip, -a.x / len * flip)
        func on(_ t: F, _ h: F) -> CGPoint { let v = back(t); return P(v.x + up.x * h, v.y + up.y * h) }
        clipped(trunk) { switch coat { case .tabby: for t in [0.05, 0.36, 0.67] as [F] { stroke(on(t, 5), on(t + 0.03, 1.5), 1.3) }; case .spots: let u = on(0.08, 1.9), v = on(0.58, 2.5); dot(u.x, u.y, 2.2); dot(v.x, v.y, 1.6); case .socks: break; case .patch: let u = on(0.1, 1.5); dot(u.x, u.y, 3.9, 3.4); case .saddle: for t in stride(from: -0.05 as F, through: 0.85, by: 0.05) { let u = on(t, 3.0); dot(u.x, u.y, 2.6) } } }
        sock(hi[0], nh, hip, q[2]); sock(fr[0], nf, chest, q[5]) }
    // 머리
    let turn = CGAffineTransform(translationX: head.x, y: head.y).rotated(by: q[9]).scaledBy(x: headK, y: headK)
    let skull = skullPath
    let b = q[16], el = R.ear(P(-5.1, -1), P(-4.6 - b * 0.9, -7.3 + b * 0.9), P(-0.9, -4.1), soft: 0.8), er = R.ear(P(1.2, -4.1), P(4.5 - b * 0.9, -7.3 + b * 0.9), P(5.1, -1), soft: 0.8)
    if !line { let edge = CGMutablePath(); edge.addPath(skull, transform: turn); let body = CGMutablePath(); body.addPath(trunk); body.addPath(neck); clipped(body) { c.setStrokeColor(theme.tone(0.8)); c.setLineWidth(1.0); c.addPath(edge); c.strokePath() } }
    c.saveGState(); c.concatenate(turn); let k2 = lw / headK; if line { c.setStrokeColor(ink); c.setLineWidth(k2); c.setLineJoin(.round); for p in [el, er, skull] as [CGPath] { c.addPath(p); c.strokePath() } }
    let both = coat == .tabby || coat == .socks || coat == .saddle; func fill(_ p: CGPath, _ col: CGColor) { c.setFillColor(col); c.addPath(p); c.fillPath() }
    fill(el, points && (both || coat == .spots) ? tone : line ? bg : ink); fill(er, points && (both || coat == .patch) ? tone : line ? bg : ink); fill(skull, line ? bg : ink)
    if points { clipped(skull) { switch coat { case .tabby: for x in [-0.7, 0.95, 2.6] as [F] { stroke(P(x, -5.2), P(x, x == 0.95 ? -2.2 : -2.9), 0.95) }; case .spots: dot(-4, -3.2, 2.9); case .socks: break; case .patch: dot(4.1, -2.2, 3.2, 3.3); case .saddle: dot(-3.4, -4.2, 3.6, 3.0); dot(5.2, -4.2, 3.6, 3.0) } } }
    let eye = line ? ink : bg; for x in [-1.0, 2.9] as [F] { if shut > 0.5 { c.setStrokeColor(eye); c.setLineWidth(0.75); c.setLineCap(.round); c.addArc(center: P(x, 0.5), radius: 0.85, startAngle: 0.25, endAngle: .pi - 0.25, clockwise: false); c.strokePath() } else { dot(x + gaze, 0.7, 0.7, 0.98 * (1 - shut), eye) } }
    dot(0.95 + gaze * 0.6, 2.3, 0.46, 0.34, eye); c.restoreGState()
}
