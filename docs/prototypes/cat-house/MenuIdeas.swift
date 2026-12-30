
import AppKit
/// 메뉴바 한 칸은 지금처럼 40 × 22. 그 안에서만 새끼가 늘어난다.
func silhouette(_ a: Art, _ kind: RunnerKind, _ who: Provider, _ m: RunnerPose, x: CGFloat, y: CGFloat, size: CGFloat, left: Bool = false, blink: Bool = false) {
    let c = a.c; c.saveGState(); c.translateBy(x: x, y: y); c.scaleBy(x: left ? -size : size, y: size); c.translateBy(x: -19, y: -20)
    var mood = PalMood(session: 100, weekly: 95); mood.blinking = blink; Runners.draw(.init(kind: kind, look: .silhouette, provider: who, darkBar: true), mood: mood, pose: m, in: c); c.restoreGState() }
func headOnly(_ a: Art, x: CGFloat, y: CGFloat, size: CGFloat, left: Bool, blink: Bool, clip: CGFloat = 99) {
    let c = a.c; c.saveGState(); c.clip(to: CGRect(x: x - 9, y: y - 30, width: 18, height: 30 + clip)); let h = Runners.skeleton(RunnerPose(move: .sit, step: 0)).head
    c.clip(to: CGRect(x: x - 9 * size, y: y - 12 * size, width: 18 * size, height: 12 * size + 4.6 * size)); c.translateBy(x: x, y: y); c.scaleBy(x: left ? -size : size, y: size); c.translateBy(x: -h.x, y: -h.y)
    var mood = PalMood(session: 100, weekly: 95); mood.blinking = blink; Runners.draw(.init(kind: .cat, look: .silhouette, provider: .claude, darkBar: true), mood: mood, pose: RunnerPose(move: .sit, step: 0), in: c); c.restoreGState() }
func badge(_ a: Art, _ s: String, _ x: CGFloat, _ y: CGFloat) { let w = a.width(s, 5.6, .heavy) + 4; a.rr(x - w / 2, y, w, 7, 3.5, ORANGE); a.text(s, x, y - 0.1, 5.6, 0xFFFFFF, .heavy, align: 1) }
func rp(_ m: RunnerPose.Move, _ f: Int) -> RunnerPose { RunnerPose(move: m, step: ((f % 240) + 240) % RunnerPose.steps(m)) }
/// 0 업기, 1 바구니, 2 꼬마 행렬
func menuIdea(_ a: Art, _ idea: Int, kids n: Int, _ f: Int) {
    let c = a.c
    func floor() { a.rr(1, 20.7, 38, 1.3, 0.65, 0xFFFFFF, 0.24); a.rr(1 + 38 * 0.05, 20.7, 38 * 0.95, 1.3, 0.65, ORANGE) }
    switch idea {
    case 0:
        let busy = (f / 40) % 2 == 1; let g = Runners.skeleton(busy ? rp(.run, f) : rp(.walk, f / 2)), bob: CGFloat = busy ? 12.4 - (g.hip.y + g.chest.y) / 2 + g.arch * 0.6 : (f % 4 < 2 ? 0 : 0.5); let shown = min(n, 3)
        for i in 0..<shown { let x = [15.6, 9.4, 12.6][i] as CGFloat, y = [10.2, 10.6, 5.2][i] as CGFloat; silhouette(a, .cat, .claude, rp(.loaf, f / 4 + i * 3), x: x + 1, y: y - bob + (i == 2 ? 0 : 0), size: 0.44, blink: (f + i * 11) % 31 < 2) }
        silhouette(a, .cat, .claude, busy ? rp(.run, f) : rp(.walk, f / 2), x: 20, y: 20, size: 1, blink: f % 37 < 2); floor(); if n > 3 { badge(a, "+\(n - 3)", 5, 0.5) }
    case 1:
        silhouette(a, .cat, .claude, rp(.sit, f / 4), x: 28.5, y: 20, size: 0.96, blink: f % 37 < 2)
        if n > 0 { let shown = min(n, 5), xs: [[CGFloat]] = [[8.6], [5.6, 11.8], [4.4, 12.8, 8.6], [4.4, 12.8, 6.2, 11.0], [4.0, 13.2, 8.6, 5.8, 11.4]], ys: [CGFloat] = shown < 3 ? [11.6, 11.6] : shown == 3 ? [12, 12, 8.4] : shown == 4 ? [12, 12, 7.6, 7.6] : [12.4, 12.4, 12.2, 7.6, 7.6]
            for i in (0..<shown).reversed() { let up = 0.9 * abs(sin(CGFloat(f) * .pi / 16 + CGFloat(i) * 1.7)); headOnly(a, x: xs[shown - 1][i], y: ys[i] - up, size: 0.5, left: i % 2 == 1, blink: (f + i * 13) % 29 < 2) }
            a.poly([P(1.2, 14.4), P(16, 14.4), P(14.6, 20.4), P(2.6, 20.4)], 0xAEB9CE); a.rr(0.4, 13.2, 16.4, 2.4, 1.2, 0xD3DAE7); for y in [16.6, 18.4] as [CGFloat] { a.line([P(2.4, y), P(14.8, y)], 0.45, 0x8794AE) } }
        floor(); if n > 5 { badge(a, "+\(n - 5)", 18.6, 1) }
    default:
        let k: CGFloat = n == 0 ? 1 : n == 1 ? 0.82 : 0.7, shown = min(n, 3), kid: CGFloat = 0.36, mx = 40 - 20.5 * k
        for i in 0..<shown { let g = f + i * 3; silhouette(a, .cat, .claude, rp(.run, g), x: mx - 13 * k - 4.6 - CGFloat(i) * 7.4, y: 20 - ((g / 8) % 3 == i ? abs(sin(CGFloat(g % 8) / 8 * .pi)) * 2 : 0), size: kid) }
        silhouette(a, .cat, .claude, rp(.run, f), x: mx, y: 20, size: k); floor(); if n > 3 { badge(a, "+\(n - 3)", 5, 1) }
    }
    _ = c
}
