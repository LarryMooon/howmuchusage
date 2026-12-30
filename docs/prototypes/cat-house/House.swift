import AppKit
let FPS = 20, T: F = 22, N = Int(T) * FPS, ORANGE: UInt32 = 0xFF9440, BLUE: UInt32 = 0x4FAEF2

struct Shot { var x: F = 0, y: F = 0, lift: F = 0, rot: F = 0, right = true, act = Act.sit, u: F = 0, shut: F = 0, gaze: F = 0 }
/// 한 마리의 한 바퀴. 위치를 먼저 정하고, 걸음은 움직인 거리에서 만든다.
struct Track { var shots: [Shot], size: F, head: F = 1
    init(size: F, head: F = 1, _ f: (F) -> Shot) { self.size = size; self.head = head; shots = (0..<N).map { f(F($0) / F(FPS)) }
        var d: F = 0, dist: [F] = []; for i in 0..<N { let p = shots[(i + N - 1) % N]; if i > 0 { d += abs(shots[i].x - p.x) }; dist.append(d) }; d += abs(shots[0].x - shots[N - 1].x)
        for (a, len) in [(Act.walk, 10.6 * size), (.run, 34 * size)] { let k = max(1, (d / len).rounded()); for i in 0..<N where shots[i].act == a { shots[i].u = dist[i] / max(0.01, d) * k } } }
    /// 지난 0.25초의 자세를 섞어, 동작이 바뀔 때 끊기지 않는다
    func draw(_ c: CGContext, _ i: Int, _ coat: Coat, _ tint: UInt32, _ th: Theme, shadow: Bool = true) {
        let s = shots[i % N], K = 6; var q = pose(s.act, s.u); var face: F = s.right ? 1 : -1
        for k in 1..<K { let o = shots[(i + N - k) % N], v = o.act == s.act ? pose(s.act, s.u) : pose(o.act, o.u); for j in q.indices { q[j] += v[j] }; face += o.right ? 1 : -1 }
        for j in q.indices { q[j] /= F(K) }; face /= F(K)
        // 꼬리 끝은 몸보다 조금 늦게 따라온다
        let lag = shots[(i + N - 3) % N]; if lag.act == s.act { let v = pose(lag.act, lag.u); q[14] = mix(q[14], v[14], 0.7); q[15] = mix(q[15], v[15], 0.7) }
        if shadow && s.lift < 30 { c.setFillColor(th.tone(th.look == .line ? 0.12 : 0.04)); let r = 12.5 * size * (1 - s.lift / 60); if th.look == .line { c.setFillColor(th.tone(0.1)) }; c.fillEllipse(in: CGRect(x: s.x - r, y: s.y - 1.2, width: r * 2, height: 3)) }
        c.saveGState(); c.translateBy(x: s.x, y: s.y - s.lift); let sx = (face < 0 ? -1 : 1) * max(0.3, abs(face)); c.scaleBy(x: sx * size, y: size); if s.rot != 0 { c.translateBy(x: 0, y: -8); c.rotate(by: s.rot); c.translateBy(x: 0, y: 8) }
        c.translateBy(x: -19, y: -20); drawCat(c, q, coat: coat, tint: tint, theme: th, headK: head, shut: s.shut, gaze: s.gaze); c.restoreGState() } }

func blink(_ t: F, _ k: F) -> F { let v = (t * 1.0 + k * 1.37).truncatingRemainder(dividingBy: 3.7); return v < 0.13 ? 1 : 0 }
func keys(_ t: F, _ k: [(F, F)]) -> F { if t <= k[0].0 { return k[0].1 }; for i in 1..<k.count where t < k[i].0 { return mix(k[i - 1].1, k[i].1, glide((t - k[i - 1].0) / (k[i].0 - k[i - 1].0))) }; return k.last!.1 }

let LANE: F = 172
func momX(_ t: F) -> F { let v = (t.truncatingRemainder(dividingBy: T) + T).truncatingRemainder(dividingBy: T); return keys(v, [(0.4, 98), (6.4, 226), (7.8, 226), (12.0, 150), (18.6, 150), (21.8, 98)]) }
let mother = Track(size: 1.32) { t in var s = Shot(x: momX(t), y: LANE); let v = abs(momX(t + 0.05) - momX(t - 0.05)) * 10; s.right = t < 7.3 || t > 21.85
    if v > 1.5 { s.act = .walk } else if t > 12.3 && t < 18.3 { s.act = .loaf; s.u = t / 3.67; s.shut = t > 14.6 && t < 17.6 ? 1 : 0 } else { s.act = .sit; s.u = t / 3.67 }
    if s.shut == 0 { s.shut = blink(t, 0) }; return s }
let spotX: [F] = [152, 188, 112, 208], spotRight = [false, false, true, false], delay: [F] = [1.0, 1.85, 2.7, 3.55]
let kittens: [Track] = (0..<4).map { i in Track(size: 0.74, head: 1.2) { t in
    func at(_ t: F) -> (F, F) { let w = smooth(12.0 + F(i) * 0.45, 13.6 + F(i) * 0.5, t) * (1 - smooth(18.4 + F(i) * 0.35, 19.8 + F(i) * 0.4, t)); return (mix(momX(t - delay[i] - 0.12 * sin(t * TAU * 5 / T + F(i))), i == 0 ? mix(170, 153, smooth(14.5, 14.95, t)) : spotX[i], w), w) }
    let (x, w) = at(t), v = (at(t + 0.05).0 - at(t - 0.05).0) * 10; var s = Shot(x: x, y: LANE + mix(1.5, [0.5, 4.5, 5, 0][i], w)); s.right = abs(v) > 3 ? v > 0 : (w > 0.5 ? spotRight[i] : momX(t) >= x)
    s.act = abs(v) > 40 ? .run : abs(v) > 3 ? .walk : .sit; s.u = t / 3.67 + F(i) * 0.3
    if w > 0.96 { switch i {
        case 0: if t < 14.5 { s.act = .crouch; s.u = t * 2.2 } else if t < 14.95 { s.act = .leap; s.u = 0.9 + (t - 14.5); s.lift = 16.5 * smooth(14.5, 14.95, t) + sin(clamp((t - 14.5) / 0.45) * .pi) * 6; s.right = false } else { s.act = t < 15.6 ? .crouch : .loaf; s.u = t < 15.6 ? 0 : t / 3.67; s.lift = 16.5; s.right = false; s.shut = t > 16.4 ? 1 : 0 }
        case 1: s.act = .bat; s.u = t * 1.5
        case 2: s.act = .belly; s.u = t * 0.9
        default: s.act = t < 15.6 ? .groom : .loaf; s.u = t < 15.6 ? t * 1.4 : t / 3.67; if t > 16.6 { s.shut = 1 } } }
    if i == 0 && t >= 18.3 && t < 18.75 { s.act = .leap; let k = (t - 18.3) / 0.45; s.lift = 16.5 * (1 - k * k); s.u = 0.05 + k * 0.4; s.right = false } else if i == 0 && t >= 14.95 && t < 18.3 { s.lift = 16.5 }
    if s.shut == 0 { s.shut = blink(t, F(i) + 1) }; return s } }
/// 뛰어오르기: 웅크림 → 포물선 → 착지하며 눌림
func hop(_ s: inout Shot, _ t: F, _ t0: F, _ t1: F, _ a: CGPoint, _ b: CGPoint, _ h: F) -> Bool { guard t >= t0 && t < t1 else { return false }; let k = (t - t0) / (t1 - t0); s.x = mix(a.x, b.x, k); s.y = mix(a.y, b.y, k) - 4 * h * k * (1 - k); s.act = .leap; s.u = 0.88 + k * 0.6
    let vy = (b.y - a.y) - 4 * h * (1 - 2 * k); s.rot = atan2(vy, abs(b.x - a.x) + 26) * 0.85; s.right = b.x > a.x; return true }
let climber = Track(size: 1.22) { t in var s = Shot(x: 208, y: 154); let A = P(208, 154), B = P(245, 84.4), C = P(281, 60.4); s.u = t / 3.67
    if hop(&s, t, 2.2, 2.68, A, B, 16) || hop(&s, t, 6.0, 6.42, B, C, 13) || hop(&s, t, 12.8, 13.36, C, A, 9) { return s }
    if t < 2.2 { s.act = t < 1.1 ? .sit : .crouch; if t >= 1.1 { s.u = t * 1.9 } }
    else if t < 6.0 { s.x = B.x; s.y = B.y; s.act = t < 3.1 ? .crouch : t < 5.1 ? .sit : .crouch; if s.act == .crouch { s.u = t < 3.1 ? 0 : t * 1.9 } }
    else if t < 12.8 { s.x = C.x; s.y = C.y; s.right = t < 6.8; s.act = t < 6.9 ? .crouch : t < 10.6 ? .bat : t < 12.0 ? .sit : .crouch; s.u = s.act == .bat ? t * 1.6 : s.act == .crouch ? (t < 7 ? 0 : t * 1.9) : t / 3.67 }
    else { s.right = t > 16.2; s.act = t < 13.9 ? .crouch : t < 15.8 ? .stretch : t < 17 ? .sit : t < 20.6 ? .groom : .sit; s.u = s.act == .groom ? t * 1.35 : s.act == .crouch ? 0 : t / 3 }
    s.shut = blink(t, 5); return s }
/// 꾹꾹이 하다가 갑자기 우다다
let zoomer = Track(size: 1.22) { t in var s = Shot(x: 46, y: 176.4); func dash(_ a: F, _ b: F, _ k: F, _ r: Bool) { s.x = mix(a, b, k); s.y = mix(176.4, 161, smooth(0, 0.25, r ? k : 1 - k)); s.act = .run; s.right = r }
    if t < 7.0 { s.act = .knead; s.u = t * 1.35 } else if t < 7.8 { s.act = .crouch; s.u = t * 2.6 } else if t < 9.4 { dash(46, 242, glide((t - 7.8) / 1.6), true) }
    else if t < 15.4 { s.x = 242; s.y = 161; s.right = t < 9.9; s.act = t < 9.9 ? .crouch : t < 10.8 ? .sit : t < 14.4 ? .groom : .crouch; s.u = s.act == .groom ? t * 1.35 : s.act == .crouch ? (t < 10 ? 0 : t * 2.6) : t / 3 }
    else if t < 17.0 { dash(242, 46, glide((t - 15.4) / 1.6), false) } else { s.right = t > 17.5; s.act = t < 18.2 ? .sit : .knead; s.u = s.act == .knead ? t * 1.35 : t / 3 }
    s.shut = s.act == .knead ? 1 : blink(t, 7); return s }

final class Room {
    let c: CGContext, th: Theme
    init(_ c: CGContext, _ th: Theme) { self.c = c; self.th = th }
    var line: Bool { th.look == .line }
    /// 가구: 실루엣은 옅은 면, 한 줄 그림은 옅은 선
    func put(_ p: CGPath, _ t: F) { if line { c.setFillColor(th.tone(0)); c.addPath(p); c.fillPath(); c.setStrokeColor(th.tone(0.4)); c.setLineWidth(0.9); c.setLineJoin(.round); c.addPath(p); c.strokePath() } else { c.setFillColor(th.tone(t)); c.addPath(p); c.fillPath() } }
    func rr(_ x: F, _ y: F, _ w: F, _ h: F, _ r: F, _ t: F) { put(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: min(r, w / 2), cornerHeight: min(r, h / 2), transform: nil), t) }
    func el(_ x: F, _ y: F, _ rx: F, _ ry: F, _ t: F) { put(CGPath(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2), transform: nil), t) }
    func poly(_ p: [CGPoint], _ t: F) { let q = CGMutablePath(); q.addLines(between: p); q.closeSubpath(); put(q, t) }
    func ln(_ p: [CGPoint], _ w: F, _ t: F) { c.setStrokeColor(th.tone(t)); c.setLineWidth(w); c.setLineCap(.round); c.setLineJoin(.round); c.addLines(between: p); c.strokePath() }
    func bend(_ a: CGPoint, _ b: CGPoint, _ d: CGPoint, _ w: F, _ t: F) { c.setStrokeColor(th.tone(t)); c.setLineWidth(w); c.setLineCap(.round); c.move(to: a); c.addQuadCurve(to: d, control: b); c.strokePath() }
    func still(_ act: Act, _ u: F, _ coat: Coat, _ tint: UInt32, x: F, y: F, size: F, left: Bool = false, shut: F = 1) { c.saveGState(); c.translateBy(x: x, y: y); c.scaleBy(x: left ? -size : size, y: size); c.translateBy(x: -19, y: -20); drawCat(c, pose(act, u), coat: coat, tint: tint, theme: th, shut: shut); c.restoreGState() }
    func peek(_ coat: Coat, _ tint: UInt32, x: F, y: F, size: F, left: Bool, shut: F, gaze: F, head: F = 1) { c.saveGState(); c.clip(to: CGRect(x: x - 7.2 * size, y: y - 12 * size, width: 14.4 * size, height: 18 * size)); c.translateBy(x: x, y: y); c.scaleBy(x: left ? -size : size, y: size); let q = pose(.sit, 0); c.translateBy(x: -q[7], y: -q[8]); drawCat(c, q, coat: coat, tint: tint, theme: th, headK: head, shut: shut, gaze: gaze); c.restoreGState() }
    func text(_ s: String, _ x: F, _ y: F, _ z: F, _ col: CGColor, _ w: NSFont.Weight = .semibold, align: Int = 0) { let t = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: z, weight: w), .foregroundColor: NSColor(cgColor: col)!]), n = t.size().width; t.draw(at: NSPoint(x: align == 1 ? x - n / 2 : align == 2 ? x - n : x, y: y)) }
    func tag(_ s: String, _ tint: UInt32, _ x: F, _ y: F) { let w = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 7.2, weight: .semibold)]).size().width, x0 = clamp(x - w / 2 - 4, 6, 314 - w - 8); c.setFillColor(th.tone(0.1)); c.addPath(CGPath(roundedRect: CGRect(x: x0 - 5, y: y - 2.4, width: w + 16, height: 13.4), cornerWidth: 6.7, cornerHeight: 6.7, transform: nil)); c.fillPath(); c.setFillColor(Runners.color(tint)); c.fillEllipse(in: CGRect(x: x0, y: y + 3, width: 3.6, height: 3.6)); text(s, x0 + 6, y, 7.2, th.tone(0.92)) }

    /// 움직이지 않는 가구. 한 번 그려 그림으로 둔다
    var backdrop: CGImage?
    /// 가는 선 디테일. 실루엣에서는 톤 차이, 한 줄 그림에서는 옅은 선
    func d(_ p: [CGPoint], _ sil: F, _ w: F = 0.6, l: F = 0.27) { ln(p, line ? min(w, 0.6) : w, line ? l : sil) }
    func dc(_ a: CGPoint, _ b: CGPoint, _ e: CGPoint, _ sil: F, _ w: F = 0.6, l: F = 0.27) { bend(a, b, e, line ? min(w, 0.6) : w, line ? l : sil) }
    func spot(_ x: F, _ y: F, _ r: F, _ sil: F, ry: F? = nil, l: F = 0.36) { c.setFillColor(th.tone(line ? l : sil)); let v = ry ?? r; c.fillEllipse(in: CGRect(x: x - r, y: y - v, width: r * 2, height: v * 2)) }
    func paw(_ x: F, _ y: F, _ k: F, _ sil: F) { spot(x, y + 0.8 * k, 1.7 * k, sil, ry: 1.3 * k); for (a, b) in [(-1.9, -0.7), (-0.7, -1.7), (0.7, -1.7), (1.9, -0.7)] as [(F, F)] { spot(x + a * k, y + b * k, 0.62 * k, sil) } }
    func clip(_ p: CGPath, _ f: () -> Void) { c.saveGState(); c.addPath(p); c.clip(); f(); c.restoreGState() }
    func round(_ x: F, _ y: F, _ w: F, _ h: F, _ r: F) -> CGPath { CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: min(r, w / 2), cornerHeight: min(r, h / 2), transform: nil) }
    func path(_ f: (CGMutablePath) -> Void) -> CGPath { let q = CGMutablePath(); f(q); return q }

    func furniture() { let W: F = 320, H: F = 190
        c.setFillColor(th.tone(0)); c.fill(CGRect(x: 0, y: 0, width: W, height: H)); if !line { c.setFillColor(th.tone(0.045)); c.fill(CGRect(x: 0, y: 104, width: W, height: H - 104)) }
        // 벽과 마루
        ln([P(0, 104), P(W, 104)], 0.9, line ? 0.4 : 0.15); d([P(0, 99.6), P(W, 99.6)], 0.08, 0.7, l: 0.18)
        for (k, y) in [113, 125, 140, 158, 179].enumerated() as EnumeratedSequence<[F]> { d([P(0, y), P(W, y)], 0.075, 0.5, l: 0.1); let hh: F = [12, 15, 18, 21, 11][k]; for j in 0..<5 { let x = F(j) * 74 + F((k * 31) % 60) + 6; d([P(x, y), P(x + (x - 160) * 0.025, y + hh)], 0.075, 0.5, l: 0.1) } }
        // 햇살이 드는 자리
        if !line { c.setFillColor(CGColor(gray: th.ink > 0x888888 ? 1 : 0, alpha: 0.028)); c.addLines(between: [P(108, 104), P(168, 104), P(212, 190), P(116, 190)]); c.closePath(); c.fillPath() }
        // 러그
        let rug = path { $0.addEllipse(in: CGRect(x: 94, y: 156, width: 140, height: 31)) }; for k in 0..<44 { let a = F(k) / 44 * TAU, x = 164 + cos(a) * 70, y = 171.5 + sin(a) * 15.5; d([P(x, y), P(x + cos(a) * 3, y + sin(a) * 1.6)], 0.13, 0.7, l: 0.2) }
        put(rug, 0.095); for (k, v) in [(0.86, 0.15), (0.6, 0.13)] as [(F, F)] { c.setStrokeColor(th.tone(line ? 0.2 : v)); c.setLineWidth(line ? 0.6 : 1); if k < 0.7 { c.setLineDash(phase: 0, lengths: [3, 2.4]) }; c.strokeEllipse(in: CGRect(x: 164 - 70 * k, y: 171.5 - 15.5 * k, width: 140 * k, height: 31 * k)); c.setLineDash(phase: 0, lengths: []) }
        // 창밖: 달, 별, 지붕들
        let glass = round(108, 16, 60, 54, 1.5); rr(105.5, 13.5, 65, 59, 3, 0.2); put(glass, 0.07)
        clip(glass) { for (x, y, r) in [(116, 24, 0.7), (127, 33, 0.5), (122, 45, 0.6), (146, 22, 0.5), (162, 40, 0.6), (133, 20, 0.5), (157, 49, 0.45)] as [(F, F, F)] { spot(x, y, r, 0.4, l: 0.4) }
            for (x, h, w) in [(106, 13, 14), (119, 19, 11), (129, 11, 13), (141, 16, 10), (150, 22, 9), (158, 12, 13)] as [(F, F, F)] { put(path { $0.addRect(CGRect(x: x, y: 70 - h, width: w, height: h + 4)) }, 0.115); for yy in stride(from: 72 - h, to: 68, by: 4.4) { for xx in stride(from: x + 2.4, to: x + w - 2, by: 3.6) where (Int(xx * 7) + Int(yy * 3)) % 3 != 0 { c.setFillColor(th.tone(line ? 0.3 : 0.3)); c.fill(CGRect(x: xx, y: yy, width: 1.3, height: 1.7)) } } } }
        el(154, 28, 6, 6, 0.44); spot(152.2, 26.6, 1.3, 0.36, l: 0.24); spot(156, 30, 0.9, 0.36, l: 0.24); spot(155.4, 25.4, 0.6, 0.36, l: 0.24)
        rr(136.8, 15, 2.4, 56, 0, 0.2); rr(107, 41.4, 62, 2.2, 0, 0.2); rr(101, 72, 74, 4, 1.6, 0.27); d([P(104, 77.2), P(172, 77.2)], 0.1, 0.6)
        // 커튼: 고리, 주름, 묶는 끈
        ln([P(91, 8), P(185, 8)], 1.7, line ? 0.4 : 0.3); spot(90.6, 8, 1.9, 0.34, l: 0.4); spot(185.4, 8, 1.9, 0.34, l: 0.4)
        for (x, s) in [(98, 1), (178, -1)] as [(F, F)] { put(path { $0.move(to: P(x, 10)); $0.addLine(to: P(x + 18 * s, 10)); $0.addQuadCurve(to: P(x + 6 * s, 56), control: P(x + 17 * s, 40)); $0.addQuadCurve(to: P(x + 11 * s, 91), control: P(x + 8 * s, 72)); $0.addLine(to: P(x - 3 * s, 91)); $0.closeSubpath() }, 0.165)
            for (a, b, e) in [(3.6, 1.4, 0.6), (8, 3, 3.6), (12.6, 4.6, 7.4)] as [(F, F, F)] { dc(P(x + a * s, 11), P(x + (a + 0.6) * s, 40), P(x + b * s, 56), 0.09, 0.7); dc(P(x + b * s, 58), P(x + (b + e) / 2 * s, 74), P(x + e * s, 90), 0.09, 0.7) }
            rr(min(x - 1.6 * s, x + 7 * s), 54.6, 8.6, 3.4, 1.7, 0.33); for k in 0..<4 { spot(x + (1.6 + F(k) * 5) * s, 9.4, 1, 0.34, l: 0.4) } }
        // 창턱 화분 둘
        rr(116.4, 63.4, 9, 8.6, 2, 0.3); rr(115.4, 62.2, 11, 2.6, 1.2, 0.36); for (dx, dy) in [(-5.6, -7), (-2.6, -12), (1.6, -13), (5.4, -8.4)] as [(F, F)] { put(path { $0.move(to: P(120.6, 62)); $0.addQuadCurve(to: P(120.9 + dx, 62 + dy), control: P(119 + dx * 0.9, 57 + dy * 0.35)); $0.addQuadCurve(to: P(121.6, 62), control: P(122.4 + dx * 0.5, 58 + dy * 0.3)); $0.closeSubpath() }, 0.29) }
        rr(147, 66, 7, 6, 1.6, 0.3); rr(148.4, 58.4, 4.2, 8, 2.1, 0.36); for (x, y) in [(149.4, 60.6), (151.2, 62.6), (149.8, 64.4)] as [(F, F)] { spot(x, y, 0.35, 0.2, l: 0.4) }
        // 시계와 액자
        el(204, 21, 9, 9, 0.24); el(204, 21, 7.2, 7.2, 0.1); for k in 0..<12 { let a = F(k) / 12 * TAU; spot(204 + sin(a) * 5.8, 21 - cos(a) * 5.8, k % 3 == 0 ? 0.62 : 0.36, 0.42, l: 0.4) }; ln([P(204, 21), P(204 + sin(3.33 / 12 * TAU) * 3, 21 - cos(3.33 / 12 * TAU) * 3)], 1, line ? 0.5 : 0.55); ln([P(204, 21), P(204 + sin(TAU / 3) * 4.6, 21 - cos(TAU / 3) * 4.6)], 0.7, line ? 0.5 : 0.55)
        rr(228, 14, 20, 16, 1.6, 0.24); rr(230, 16, 16, 12, 0.8, 0.09); put(path { $0.addEllipse(in: CGRect(x: 232.4, y: 19.4, width: 8, height: 4.8)); $0.addLines(between: [P(239.8, 21.8), P(243.4, 19.4), P(243.4, 24.2)]); $0.closeSubpath() }, 0.34); spot(234.6, 21.2, 0.45, 0.1, l: 0.4)
        rr(232, 34, 13, 15, 1.4, 0.24); rr(233.6, 35.6, 9.8, 11.8, 0.8, 0.09); paw(238.5, 41.4, 1.25, 0.34)
        // 벽 선반: 책, 사진, 늘어진 덩굴
        rr(186, 60, 40, 3.2, 1.2, 0.29); d([P(192, 63.2), P(192, 67), P(196, 63.4)], 0.22, 0.9, l: 0.36); d([P(220, 63.2), P(220, 67), P(216, 63.4)], 0.22, 0.9, l: 0.36)
        for (x, w, h, v) in [(189, 3.4, 14, 0.2), (192.8, 2.6, 12, 0.32), (195.8, 3.8, 15.5, 0.25), (200, 2.8, 11.4, 0.36)] as [(F, F, F, F)] { rr(x, 60 - h, w, h, 0.7, v); d([P(x + 0.9, 60 - h + 2.4), P(x + w - 0.9, 60 - h + 2.4)], 0.1, 0.5) }
        c.saveGState(); c.translateBy(x: 205.4, y: 60); c.rotate(by: 0.24); rr(-1.4, -12.6, 3, 12.4, 0.7, 0.22); c.restoreGState(); rr(212, 53.4, 8.4, 6.6, 1.8, 0.33); for (dx, ln2) in [(-2.6, 13), (1.4, 19), (4.6, 10)] as [(F, F)] { dc(P(216, 54), P(216 + dx * 1.9, 52), P(216 + dx * 1.7, 54 + ln2), 0.27, 0.8, l: 0.36); for k in stride(from: 3 as F, through: ln2, by: 3.2) { spot(216 + dx * 1.7 + (Int(k * 10) % 2 == 0 ? 1.1 : -1.1), 53.4 + k, 1.15, 0.3, ry: 0.8, l: 0.3) } }
        // 스탠드
        rr(16.4, 32, 1.8, 40, 0.9, 0.27); if !line { c.setFillColor(CGColor(gray: th.ink > 0x888888 ? 1 : 0, alpha: 0.03)); c.addLines(between: [P(6, 32), P(28.6, 32), P(46, 72), P(-10, 72)]); c.closePath(); c.fillPath() }
        poly([P(10.4, 14), P(24.2, 14), P(29.4, 32), P(5.2, 32)], 0.36); for x in [12.6, 17.3, 22] as [F] { d([P(x, 15), P(17.3 + (x - 17.3) * 1.72, 31)], 0.28, 0.6) }; ln([P(24, 32), P(24, 38)], 0.5, line ? 0.4 : 0.3); spot(24, 38.6, 0.9, 0.36, l: 0.4)
        // 소파
        if !line { spot(52, 126.4, 50, 0.02, ry: 2.6) }; for x in [13, 86] as [F] { put(path { $0.addLines(between: [P(x, 121), P(x + 5, 121), P(x + 4, 127.6), P(x + 1.2, 127.6)]); $0.closeSubpath() }, 0.34) }
        rr(9, 63, 86, 56, 12, 0.135); rr(12.6, 66.4, 38.6, 36, 8, 0.165); rr(52.8, 66.4, 38.6, 36, 8, 0.165)
        for x in [25, 38.6, 65.4, 79] as [F] { spot(x, 78, 0.95, 0.09, l: 0.32); dc(P(x - 4.4, 75.4), P(x - 1.6, 77.8), P(x - 1, 78), 0.11, 0.6, l: 0.2); dc(P(x + 4.4, 75.4), P(x + 1.6, 77.8), P(x + 1, 78), 0.11, 0.6, l: 0.2) }
        rr(12.6, 97.6, 39, 14.6, 5, 0.215); rr(52.4, 97.6, 39, 14.6, 5, 0.215); d([P(17, 108.6), P(47.6, 108.6)], 0.15, 0.6, l: 0.2); d([P(56.6, 108.6), P(87, 108.6)], 0.15, 0.6, l: 0.2); rr(10, 110.6, 84, 13, 5, 0.17); c.setLineDash(phase: 0, lengths: [1.6, 1.6]); d([P(20, 120.4), P(84, 120.4)], 0.27, 0.5, l: 0.24); c.setLineDash(phase: 0, lengths: [])
        for x in [4, 86] as [F] { rr(x, 85, 14.4, 38.6, 7.2, 0.25); el(x + 7.2, 92.2, 5.2, 5.2, 0.22); dc(P(x + 7.2, 92.2), P(x + 10, 90.4), P(x + 7.4, 89.4), 0.32, 0.6); d([P(x + 3.2, 100), P(x + 3.2, 119)], 0.19, 0.6, l: 0.2); d([P(x + 11.2, 100), P(x + 11.2, 119)], 0.19, 0.6, l: 0.2) }
        // 팔걸이에 걸친 뜨개 담요와 쿠션 둘
        let throwP = path { $0.move(to: P(84.6, 87)); $0.addQuadCurve(to: P(101.6, 87), control: P(93, 81.4)); $0.addLine(to: P(102.4, 109)); $0.addLine(to: P(85.4, 110)); $0.closeSubpath() }; put(throwP, 0.36); clip(throwP) { for k in 0..<8 { let y = 86 + F(k) * 3.4; for j in 0..<6 { let x = 84 + F(j) * 3.4; d([P(x, y), P(x + 1.7, y + 1.7), P(x + 3.4, y)], 0.27, 0.5, l: 0.22) } } }; for k in 0..<9 { d([P(86 + F(k) * 2, 110 - F(k) * 0.1), P(85.7 + F(k) * 2.05, 113.6)], 0.36, 0.7, l: 0.36) }
        c.saveGState(); c.translateBy(x: 27, y: 89.4); c.rotate(by: -0.18); rr(-8.8, -8.8, 17.6, 17.6, 4.6, 0.37); for k in [-4.4, 0, 4.4] as [F] { d([P(-7.6, k), P(7.6, k)], 0.28, 0.9, l: 0.2) }; c.restoreGState(); c.saveGState(); c.translateBy(x: 40, y: 92.4); c.rotate(by: 0.2); rr(-6.6, -6.6, 13.2, 13.2, 3.8, 0.29); paw(0, 0.2, 1.15, 0.42); c.restoreGState()
        // 캣타워
        if !line { spot(270, 137.4, 48, 0.02, ry: 2.6) }; rr(225, 130.6, 90, 6, 3, 0.29); d([P(229, 134.2), P(311, 134.2)], 0.22, 0.6, l: 0.2)
        func pole(_ x: F, _ a: F, _ b: F) { let q = round(x, a, 7.6, b - a, 1.4); put(q, 0.2); clip(q) { for y in stride(from: a - 1, to: b + 3, by: 2.1) { d([P(x - 0.5, y + 1.2), P(x + 8, y - 0.9)], 0.13, 0.6, l: 0.24) } }; rr(x - 0.8, a - 0.4, 9.2, 2.6, 1, 0.32); rr(x - 0.8, b - 2.2, 9.2, 2.6, 1, 0.32) }
        pole(239.8, 87, 131); pole(299.2, 34, 131)
        // 사다리
        for x in [228, 236] as [F] { ln([P(x, 131), P(x + 4, 89.6)], 1.2, line ? 0.4 : 0.26) }; for k in 0..<6 { let y = 125 - F(k) * 6.4, o = (131 - y) / 41.4 * 4; ln([P(228.4 + o, y), P(235.6 + o, y)], 1, line ? 0.34 : 0.32) }
        rr(265, 89.4, 33, 42, 6, 0.24); rr(267.4, 91.8, 28.2, 37.2, 4.4, 0.2); for (x, y) in [(269.4, 94), (293.6, 94), (269.4, 126.8), (293.6, 126.8)] as [(F, F)] { spot(x, y, 0.6, 0.34, l: 0.34) }; el(281.5, 110, 11.8, 12.4, 0.32); el(281.5, 110, 10, 10.8, 0.03)
        func shelf(_ x: F, _ y: F, _ w: F) { rr(x, y, w, 5, 2.5, 0.31); for k in stride(from: x + 1.6, to: x + w - 1, by: 1.9) { d([P(k, y + 0.5), P(k + (Int(k) % 2 == 0 ? 0.5 : -0.5), y - 1.5)], 0.38, 0.8, l: 0.34) }; d([P(x + 3, y + 3.2), P(x + w - 3, y + 3.2)], 0.22, 0.6, l: 0.2) }
        shelf(226.6, 84.6, 37); shelf(257.6, 60.6, 53)
        rr(271.4, 26.6, 44, 9.4, 4.7, 0.31); for k in stride(from: 274 as F, to: 311, by: 3.6) { dc(P(k, 27.6), P(k + 1.8, 30.4), P(k + 3.6, 27.6), 0.4, 0.8, l: 0.3) }; d([P(277, 33.4), P(310, 33.4)], 0.22, 0.6, l: 0.2)
        // 밥그릇 매트
        rr(110, 111.6, 34, 4.6, 2.3, 0.13); for (x, fish) in [(119, true), (135, false)] as [(F, Bool)] { if fish { for (a, b) in [(-3.4, 0.2), (-1.4, -1), (0.6, -0.4), (2.6, -1), (4, 0.2), (-0.4, -2)] as [(F, F)] { spot(x + a, 107.4 + b, 1.25, 0.42, l: 0.34) } } else { el(x, 107.6, 5.4, 1.3, 0.42) }; poly([P(x - 6.8, 107.6), P(x + 6.8, 107.6), P(x + 5.4, 113.6), P(x - 5.4, 113.6)], 0.3); if fish { paw(x, 110.6, 0.72, 0.16) } else { dc(P(x - 1.6, 110), P(x, 113), P(x + 1.6, 110), 0.18, 0.7, l: 0.32) } }
        // 방석: 단추와 술
        for k in 0..<4 { let x: F = k < 2 ? 14.6 : 61.4, y: F = k % 2 == 0 ? 145 : 149; d([P(x, y), P(x + (k < 2 ? -3 : 3), y + 1.6)], 0.3, 1.1, l: 0.34) }; el(38, 147.4, 24, 6.6, 0.17); el(38, 145.8, 22.4, 5.4, 0.24); el(38, 145.4, 16, 3.4, 0.2)
        // 골판지 스크래처
        let wave = path { $0.move(to: P(17, 182)); $0.addCurve(to: P(46, 176.5), control1: P(24, 167), control2: P(34, 178)); $0.addCurve(to: P(75, 174), control1: P(56, 175), control2: P(66, 165)); $0.addLine(to: P(77, 182)); $0.closeSubpath() }; put(wave, 0.24); clip(wave) { for x in stride(from: 16 as F, to: 80, by: 2.2) { d([P(x, 164), P(x + 1.1, 173), P(x, 183)], 0.17, 0.5, l: 0.2) } }; c.setStrokeColor(th.tone(line ? 0.4 : 0.34)); c.setLineWidth(1.1); c.move(to: P(17, 181.6)); c.addCurve(to: P(46, 176.5), control1: P(24, 167), control2: P(34, 178)); c.addCurve(to: P(75, 174), control1: P(56, 175), control2: P(66, 165)); c.strokePath()
        // 장난감 쥐와 낚싯대
        put(path { $0.move(to: P(240, 185.4)); $0.addQuadCurve(to: P(252, 185.4), control: P(242.6, 178)); $0.closeSubpath() }, 0.36); el(243.4, 180.8, 1.5, 1.5, 0.4); spot(241.6, 183.4, 0.45, 0.1, l: 0.45); dc(P(252, 185.2), P(257, 187.6), P(258.6, 183), 0.34, 0.8, l: 0.4)
        ln([P(305, 158), P(317, 143)], 1.1, line ? 0.4 : 0.3); dc(P(317, 143), P(311, 139), P(309.6, 147), 0.24, 0.5, l: 0.34); for (a, b) in [(-2.4, 6), (0, 7), (2.2, 5.6)] as [(F, F)] { dc(P(309.6, 147), P(309.6 + a, 149), P(309.6 + a, 147 + b), 0.38, 1.1, l: 0.36) }
    }
    /// 앞에 겹치는 가구도 그림으로 둔다
    static var kept: [String: CGImage] = [:]
    func sprite(_ name: String, _ r: CGRect, _ body: (Room) -> Void) { let key = name + (line ? "l" : "s") + String(th.bg), k: F = 3
        if Room.kept[key] == nil { let m = CGContext(data: nil, width: Int(r.width * k), height: Int(r.height * k), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; m.translateBy(x: 0, y: r.height * k); m.scaleBy(x: k, y: -k); m.translateBy(x: -r.minX, y: -r.minY); body(Room(m, th)); Room.kept[key] = m.makeImage() }
        c.saveGState(); c.translateBy(x: r.minX, y: r.maxY); c.scaleBy(x: 1, y: -1); c.draw(Room.kept[key]!, in: CGRect(origin: .zero, size: r.size)); c.restoreGState() }
    func basket() { let body = path { $0.addLines(between: [P(152, 116), P(190, 116), P(187.6, 151), P(154.4, 151)]); $0.closeSubpath() }; put(body, 0.24)
        clip(body) { for r in 0..<9 { for q in 0..<9 { let x = 151 + F(q) * 4.6 + (r % 2 == 0 ? 0 : 2.3), y = 119 + F(r) * 3.7; dc(P(x, y + 1), P(x + 1.6, y - 1.1), P(x + 3.4, y + 1), 0.33, 1, l: 0.22) } } }
        put(path { $0.move(to: P(160, 151)); $0.addLine(to: P(160, 134)); $0.addArc(center: P(171, 134), radius: 11, startAngle: .pi, endAngle: 0, clockwise: false); $0.addLine(to: P(182, 151)); $0.closeSubpath() }, 0.36); put(path { $0.move(to: P(162, 151)); $0.addLine(to: P(162, 134)); $0.addArc(center: P(171, 134), radius: 9, startAngle: .pi, endAngle: 0, clockwise: false); $0.addLine(to: P(180, 151)); $0.closeSubpath() }, 0.03); put(path { $0.addEllipse(in: CGRect(x: 162.4, y: 146, width: 17.2, height: 5.6)) }, 0.3)
        rr(148.4, 109, 45.2, 9, 4.5, 0.33); for k in 0..<12 { d([P(150.6 + F(k) * 3.6, 116.6), P(153.4 + F(k) * 3.6, 110.4)], 0.24, 0.9, l: 0.24) }; d([P(151, 150.6), P(191, 150.6)], 0.33, 1.4, l: 0.4) }
    func box() { poly([P(262, 166), P(304, 166), P(302.6, 187), P(263.4, 187)], 0.27); poly([P(262, 166), P(250, 171.4), P(252.4, 175), P(263, 170.4)], 0.35); poly([P(304, 166), P(316, 171.4), P(313.6, 175), P(303, 170.4)], 0.35); d([P(253.4, 172), P(262, 168.2)], 0.28, 0.6); d([P(312.6, 172), P(304, 168.2)], 0.28, 0.6)
        put(path { $0.addLines(between: [P(278.6, 166), P(287.4, 166), P(287.2, 175.6), P(285.4, 174.4), P(283, 175.8), P(280.6, 174.4), P(278.8, 175.6)]); $0.closeSubpath() }, 0.38)
        for x in [268.4, 273] as [F] { d([P(x, 183.4), P(x, 178.4)], 0.46, 0.8, l: 0.4); d([P(x - 1.4, 179.8), P(x, 178), P(x + 1.4, 179.8)], 0.46, 0.8, l: 0.4) }; rr(290, 177, 10, 7, 0.8, 0.4); for y in [179, 180.8, 182.4] as [F] { d([P(291.4, y), P(291.4 + (y > 182 ? 4 : 7), y)], 0.24, 0.5, l: 0.3) } }
    func draw(_ i: Int, pointer: Bool = true) {
        let t = F(i) / F(FPS), W: F = 320, H: F = 190
        if backdrop == nil { let k: F = 3, m = CGContext(data: nil, width: Int(W * k), height: Int(H * k), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; m.translateBy(x: 0, y: H * k); m.scaleBy(x: k, y: -k); Room(m, th).furniture(); backdrop = m.makeImage() }
        c.saveGState(); c.translateBy(x: 0, y: H); c.scaleBy(x: 1, y: -1); c.draw(backdrop!, in: CGRect(x: 0, y: 0, width: W, height: H)); c.restoreGState()
        still(.sleep, t / 3.67, .patch, ORANGE, x: 62, y: 101.8, size: 1.28)
        c.saveGState(); c.addEllipse(in: CGRect(x: 270.9, y: 99.8, width: 21.2, height: 22.4)); c.clip(); peek(.socks, ORANGE, x: 281 + 2 * sin(t * TAU / 11), y: 114.4, size: 1.26, left: true, shut: blink(t, 9), gaze: 0.7 * sin(t * TAU / 5.5)); c.restoreGState()
        still(.sleep, t / 3.67 + 0.4, .tabby, BLUE, x: 293, y: 28.8, size: 1.22, left: true); rr(272, 26.8, 43, 8.6, 4.3, 0.27)
        let bt = climber.shots[i % N], hitting = bt.act == .bat, sw = hitting ? -5.5 * sin(bt.u * TAU - 0.9) : 1.1 * sin(t * TAU / 2.75); bend(P(262, 65.6), P(262 + sw * 0.2, 73), P(262 + sw, 80), 0.7, line ? 0.4 : 0.34); c.setFillColor(th.tone(line ? 0.55 : 0.5)); c.fillEllipse(in: CGRect(x: 259.2 + sw, y: 79.4, width: 5.6, height: 5.6))
        var items: [(F, () -> Void)] = []
        items.append((149, { [self] in still(.belly, sin(t * TAU / 7.33) * 0.35, .saddle, ORANGE, x: 37, y: 147, size: 1.18) }))
        items.append((150, { [self] in let a = 8.4 * smooth(0.1, 0.45, 0.5 + 0.5 * sin(t * TAU / 5.5)), b = 8.4 * smooth(0.1, 0.45, 0.5 + 0.5 * sin(t * TAU / 7.33 + 1.6))
            c.saveGState(); c.clip(to: CGRect(x: 140, y: 74, width: 62, height: 38)); peek(.spots, BLUE, x: 162, y: 113.6 - a, size: 0.84, left: false, shut: blink(t, 11), gaze: 0.6, head: 1.05); peek(.tabby, BLUE, x: 179.5, y: 113.6 - b, size: 0.84, left: true, shut: blink(t, 13), gaze: 0.6, head: 1.05); c.restoreGState()
            sprite("basket", CGRect(x: 146, y: 106, width: 50, height: 48)) { $0.basket() } }))
        for (tr, coat, tint, o) in [(mother, Coat.tabby, ORANGE, F(0)), (kittens[0], .socks, ORANGE, 0.3), (kittens[1], .patch, ORANGE, 0), (kittens[2], .tabby, ORANGE, 0), (kittens[3], .spots, ORANGE, 0), (zoomer, .spots, ORANGE, 0.8)] { items.append((tr.shots[i % N].y + o, { [self] in tr.draw(c, i, coat, tint, th) })) }
        let cy = climber.shots[i % N]; items.append((cy.y > 140 ? cy.y : 100, { [self] in climber.draw(c, i, .socks, BLUE, th, shadow: cy.y > 150) }))
        items.append((186, { [self] in poly([P(262, 161), P(304, 161), P(302, 170), P(264, 170)], 0.07); let up = 7 * smooth(0.15, 0.6, 0.5 + 0.5 * sin(t * TAU / 7.33)); c.saveGState(); c.clip(to: CGRect(x: 250, y: 125, width: 66, height: 42)); peek(.saddle, BLUE, x: 283, y: 168.5 - up, size: 1.3, left: true, shut: blink(t, 15), gaze: 0.7 * sin(t * TAU / 4.4)); c.restoreGState()
            sprite("box", CGRect(x: 248, y: 163, width: 71, height: 26)) { $0.box() } }))
        // 털실: 우다다에 채여 굴러간다
        let roll = 14 * smooth(8.0, 9.2, t) * (1 - smooth(15.8, 17.2, t)), yx = 84 + roll; items.append((184, { [self] in bend(P(yx + 3, 183.4), P(yx + 14, 188), P(yx + 21, 183), 0.8, line ? 0.4 : 0.34); el(yx, 180, 4.6, 4.6, 0.36); c.saveGState(); c.translateBy(x: yx, y: 180); c.rotate(by: roll / 4.6); for d in [-1.8, 0.2, 2.2] as [F] { bend(P(-3.4, d), P(0, d * 1.5 - 1.6), P(3.4, d), 0.5, line ? 0.4 : 0.16) }; c.restoreGState() }))
        for it in items.enumerated().sorted(by: { $0.element.0 == $1.element.0 ? $0.offset < $1.offset : $0.element.0 < $1.element.0 }) { it.element.1() }
        for (x, y, k) in [(80, 82, 0), (277, 8, 1.4), (55, 130, 2.6)] as [(F, F, F)] { let q = ((t + k) / 3.67).truncatingRemainder(dividingBy: 1); text("z", x + q * 5, y - q * 8, 5.6 + q * 2.4, th.tone(0.75 * sin(q * .pi)), .heavy) }
        // 마우스를 올린 고양이만 이름표가 뜬다
        guard pointer else { return }
        let m = mother.shots[i % N], zz = zoomer.shots[i % N], stops: [(F, F, String, UInt32, F, F, F)] = [(1.2, 6.2, "프로젝트 A · 아깽이 4마리", ORANGE, m.x, m.y, 45), (7.6, 11.6, "프로젝트 B · 아깽이 2마리", BLUE, cy.x, cy.y, 42), (13.2, 15.2, "프로젝트 C", ORANGE, zz.x, zz.y, 41), (17.0, 20.6, "프로젝트 A · 아깽이 4마리", ORANGE, m.x, m.y, 45)]
        for (a, b, s, tint, x, y, h) in stops where t > a && t < b { c.saveGState(); c.setAlpha(min(smooth(a, a + 0.25, t), 1 - smooth(b - 0.25, b, t))); tag(s, tint, x, max(2, y - h)); let q = CGMutablePath(); q.addLines(between: [P(0, 0), P(0, 9.6), P(2.3, 7.5), P(3.9, 11), P(5.5, 10.2), P(3.9, 6.9), P(6.9, 6.7)]); q.closeSubpath(); c.translateBy(x: x + 3, y: y - 15); c.setLineJoin(.round); c.setStrokeColor(CGColor(gray: 1, alpha: 1)); c.setLineWidth(1.6); c.addPath(q); c.strokePath(); c.setFillColor(CGColor(gray: 0.05, alpha: 1)); c.addPath(q); c.fillPath(); c.restoreGState() }
    }
}
