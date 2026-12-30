import CoreGraphics
import Foundation

/// The furniture. It never moves, so it is drawn once into a picture; how
/// detailed it is costs nothing while the cats move.
struct HouseRoom {
    let c: CGContext
    let theme: HouseTheme
    let night: Bool

    var line: Bool { theme.line }
    private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    /// Furniture: faint shapes in the silhouette look, faint lines in the line look.
    func put(_ p: CGPath, _ t: CGFloat) { if line { c.setFillColor(theme.tone(0)); c.addPath(p); c.fillPath(); c.setStrokeColor(theme.tone(0.4)); c.setLineWidth(0.9); c.setLineJoin(.round); c.addPath(p); c.strokePath() } else { c.setFillColor(theme.tone(t)); c.addPath(p); c.fillPath() } }
    func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ t: CGFloat) { put(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: min(r, w / 2), cornerHeight: min(r, h / 2), transform: nil), t) }
    func el(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ t: CGFloat) { put(CGPath(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2), transform: nil), t) }
    func poly(_ p: [CGPoint], _ t: CGFloat) { let q = CGMutablePath(); q.addLines(between: p); q.closeSubpath(); put(q, t) }
    func ln(_ p: [CGPoint], _ w: CGFloat, _ t: CGFloat) { c.setStrokeColor(theme.tone(t)); c.setLineWidth(w); c.setLineCap(.round); c.setLineJoin(.round); c.addLines(between: p); c.strokePath() }
    func bend(_ a: CGPoint, _ b: CGPoint, _ d: CGPoint, _ w: CGFloat, _ t: CGFloat) { c.setStrokeColor(theme.tone(t)); c.setLineWidth(w); c.setLineCap(.round); c.move(to: a); c.addQuadCurve(to: d, control: b); c.strokePath() }
    /// Fine detail: a change of tone in one look, a hairline in the other.
    func d(_ p: [CGPoint], _ sil: CGFloat, _ w: CGFloat = 0.6, l: CGFloat = 0.27) { ln(p, line ? min(w, 0.6) : w, line ? l : sil) }
    func dc(_ a: CGPoint, _ b: CGPoint, _ e: CGPoint, _ sil: CGFloat, _ w: CGFloat = 0.6, l: CGFloat = 0.27) { bend(a, b, e, line ? min(w, 0.6) : w, line ? l : sil) }
    func spot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ sil: CGFloat, ry: CGFloat? = nil, l: CGFloat = 0.36) { c.setFillColor(theme.tone(line ? l : sil)); let v = ry ?? r; c.fillEllipse(in: CGRect(x: x - r, y: y - v, width: r * 2, height: v * 2)) }
    func paw(_ x: CGFloat, _ y: CGFloat, _ k: CGFloat, _ sil: CGFloat) { spot(x, y + 0.8 * k, 1.7 * k, sil, ry: 1.3 * k); for (a, b) in [(-1.9, -0.7), (-0.7, -1.7), (0.7, -1.7), (1.9, -0.7)] as [(CGFloat, CGFloat)] { spot(x + a * k, y + b * k, 0.62 * k, sil) } }
    func clip(_ p: CGPath, _ f: () -> Void) { c.saveGState(); c.addPath(p); c.clip(); f(); c.restoreGState() }
    func round(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath { CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: min(r, w / 2), cornerHeight: min(r, h / 2), transform: nil) }
    func path(_ f: (CGMutablePath) -> Void) -> CGPath { let q = CGMutablePath(); f(q); return q }

    func furniture() { let W: CGFloat = 320, H: CGFloat = 190
        c.setFillColor(theme.tone(0)); c.fill(CGRect(x: 0, y: 0, width: W, height: H)); if !line { c.setFillColor(theme.tone(0.045)); c.fill(CGRect(x: 0, y: 104, width: W, height: H - 104)) }
        // Wall and floorboards
        ln([pt(0, 104), pt(W, 104)], 0.9, line ? 0.4 : 0.15); d([pt(0, 99.6), pt(W, 99.6)], 0.08, 0.7, l: 0.18)
        for (k, y) in [113, 125, 140, 158, 179].enumerated() as EnumeratedSequence<[CGFloat]> { d([pt(0, y), pt(W, y)], 0.075, 0.5, l: 0.1); let hh: CGFloat = [12, 15, 18, 21, 11][k]; for j in 0..<5 { let x = CGFloat(j) * 74 + CGFloat((k * 31) % 60) + 6; d([pt(x, y), pt(x + (x - 160) * 0.025, y + hh)], 0.075, 0.5, l: 0.1) } }
        // Light from the window
        if !line, !theme.dark { c.setFillColor(CGColor(gray: 0, alpha: 0.028)); c.addLines(between: [pt(108, 104), pt(168, 104), pt(212, 190), pt(116, 190)]); c.closePath(); c.fillPath() }
        // Rug
        let rug = path { $0.addEllipse(in: CGRect(x: 94, y: 156, width: 140, height: 31)) }; for k in 0..<44 { let a = CGFloat(k) / 44 * (2 * CGFloat.pi), x = 164 + cos(a) * 70, y = 171.5 + sin(a) * 15.5; d([pt(x, y), pt(x + cos(a) * 3, y + sin(a) * 1.6)], 0.13, 0.7, l: 0.2) }
        put(rug, 0.095); for (k, v) in [(0.86, 0.15), (0.6, 0.13)] as [(CGFloat, CGFloat)] { c.setStrokeColor(theme.tone(line ? 0.2 : v)); c.setLineWidth(line ? 0.6 : 1); if k < 0.7 { c.setLineDash(phase: 0, lengths: [3, 2.4]) }; c.strokeEllipse(in: CGRect(x: 164 - 70 * k, y: 171.5 - 15.5 * k, width: 140 * k, height: 31 * k)); c.setLineDash(phase: 0, lengths: []) }
        if theme.dark { drawnCurtains() } else {
        // Outside the window
        let glass = round(108, 16, 60, 54, 1.5); rr(105.5, 13.5, 65, 59, 3, 0.2); put(glass, 0.07)
        clip(glass) { if night { for (x, y, r) in [(116, 24, 0.7), (127, 33, 0.5), (122, 45, 0.6), (146, 22, 0.5), (162, 40, 0.6), (133, 20, 0.5), (157, 49, 0.45)] as [(CGFloat, CGFloat, CGFloat)] { spot(x, y, r, 0.4, l: 0.4) } } else { for (x, y) in [(118, 27), (146, 37)] as [(CGFloat, CGFloat)] { for (a, b, r) in [(-4, 0, 2.6), (0, -1.6, 3.4), (4.4, 0, 2.6)] as [(CGFloat, CGFloat, CGFloat)] { spot(x + a, y + b, r, 0.2, l: 0.14) } } }
            for (x, h, w) in [(106, 13, 14), (119, 19, 11), (129, 11, 13), (141, 16, 10), (150, 22, 9), (158, 12, 13)] as [(CGFloat, CGFloat, CGFloat)] { put(path { $0.addRect(CGRect(x: x, y: 70 - h, width: w, height: h + 4)) }, 0.115); for yy in stride(from: 72 - h, to: 68, by: 4.4) { for xx in stride(from: x + 2.4, to: x + w - 2, by: 3.6) where (Int(xx * 7) + Int(yy * 3)) % 3 != 0 { c.setFillColor(theme.tone(night ? 0.3 : 0.16)); c.fill(CGRect(x: xx, y: yy, width: 1.3, height: 1.7)) } } } }
        el(154, 28, 6, 6, 0.44); if night { spot(152.2, 26.6, 1.3, 0.36, l: 0.24); spot(156, 30, 0.9, 0.36, l: 0.24); spot(155.4, 25.4, 0.6, 0.36, l: 0.24) } else { for k in 0..<8 { let a = CGFloat(k) / 8 * 2 * .pi; ln([pt(154 + cos(a) * 7.8, 28 + sin(a) * 7.8), pt(154 + cos(a) * 9.8, 28 + sin(a) * 9.8)], 0.8, line ? 0.34 : 0.36) } }
        rr(136.8, 15, 2.4, 56, 0, 0.2); rr(107, 41.4, 62, 2.2, 0, 0.2); rr(101, 72, 74, 4, 1.6, 0.27); d([pt(104, 77.2), pt(172, 77.2)], 0.1, 0.6)
        // Curtains
        ln([pt(91, 8), pt(185, 8)], 1.7, line ? 0.4 : 0.3); spot(90.6, 8, 1.9, 0.34, l: 0.4); spot(185.4, 8, 1.9, 0.34, l: 0.4)
        for (x, s) in [(98, 1), (178, -1)] as [(CGFloat, CGFloat)] { put(path { $0.move(to: pt(x, 10)); $0.addLine(to: pt(x + 18 * s, 10)); $0.addQuadCurve(to: pt(x + 6 * s, 56), control: pt(x + 17 * s, 40)); $0.addQuadCurve(to: pt(x + 11 * s, 91), control: pt(x + 8 * s, 72)); $0.addLine(to: pt(x - 3 * s, 91)); $0.closeSubpath() }, 0.165)
            for (a, b, e) in [(3.6, 1.4, 0.6), (8, 3, 3.6), (12.6, 4.6, 7.4)] as [(CGFloat, CGFloat, CGFloat)] { dc(pt(x + a * s, 11), pt(x + (a + 0.6) * s, 40), pt(x + b * s, 56), 0.09, 0.7); dc(pt(x + b * s, 58), pt(x + (b + e) / 2 * s, 74), pt(x + e * s, 90), 0.09, 0.7) }
            rr(min(x - 1.6 * s, x + 7 * s), 54.6, 8.6, 3.4, 1.7, 0.33); for k in 0..<4 { spot(x + (1.6 + CGFloat(k) * 5) * s, 9.4, 1, 0.34, l: 0.4) } }
        // Plants on the sill
        rr(116.4, 63.4, 9, 8.6, 2, 0.3); rr(115.4, 62.2, 11, 2.6, 1.2, 0.36); for (dx, dy) in [(-5.6, -7), (-2.6, -12), (1.6, -13), (5.4, -8.4)] as [(CGFloat, CGFloat)] { put(path { $0.move(to: pt(120.6, 62)); $0.addQuadCurve(to: pt(120.9 + dx, 62 + dy), control: pt(119 + dx * 0.9, 57 + dy * 0.35)); $0.addQuadCurve(to: pt(121.6, 62), control: pt(122.4 + dx * 0.5, 58 + dy * 0.3)); $0.closeSubpath() }, 0.29) }
        rr(147, 66, 7, 6, 1.6, 0.3); rr(148.4, 58.4, 4.2, 8, 2.1, 0.36); for (x, y) in [(149.4, 60.6), (151.2, 62.6), (149.8, 64.4)] as [(CGFloat, CGFloat)] { spot(x, y, 0.35, 0.2, l: 0.4) }
        }
        // Clock face and pictures; the hands are drawn live
        el(204, 21, 9, 9, 0.24); el(204, 21, 7.2, 7.2, 0.1); for k in 0..<12 { let a = CGFloat(k) / 12 * (2 * CGFloat.pi); spot(204 + sin(a) * 5.8, 21 - cos(a) * 5.8, k % 3 == 0 ? 0.62 : 0.36, 0.42, l: 0.4) };
        rr(228, 14, 20, 16, 1.6, 0.24); rr(230, 16, 16, 12, 0.8, 0.09); put(path { $0.addEllipse(in: CGRect(x: 232.4, y: 19.4, width: 8, height: 4.8)); $0.addLines(between: [pt(239.8, 21.8), pt(243.4, 19.4), pt(243.4, 24.2)]); $0.closeSubpath() }, 0.34); spot(234.6, 21.2, 0.45, 0.1, l: 0.4)
        rr(232, 34, 13, 15, 1.4, 0.24); rr(233.6, 35.6, 9.8, 11.8, 0.8, 0.09); paw(238.5, 41.4, 1.25, 0.34)
        // Shelf
        rr(186, 60, 40, 3.2, 1.2, 0.29); d([pt(192, 63.2), pt(192, 67), pt(196, 63.4)], 0.22, 0.9, l: 0.36); d([pt(220, 63.2), pt(220, 67), pt(216, 63.4)], 0.22, 0.9, l: 0.36)
        for (x, w, h, v) in [(189, 3.4, 14, 0.2), (192.8, 2.6, 12, 0.32), (195.8, 3.8, 15.5, 0.25), (200, 2.8, 11.4, 0.36)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] { rr(x, 60 - h, w, h, 0.7, v); d([pt(x + 0.9, 60 - h + 2.4), pt(x + w - 0.9, 60 - h + 2.4)], 0.1, 0.5) }
        c.saveGState(); c.translateBy(x: 205.4, y: 60); c.rotate(by: 0.24); rr(-1.4, -12.6, 3, 12.4, 0.7, 0.22); c.restoreGState(); rr(212, 53.4, 8.4, 6.6, 1.8, 0.33); for (dx, ln2) in [(-2.6, 13), (1.4, 19), (4.6, 10)] as [(CGFloat, CGFloat)] { dc(pt(216, 54), pt(216 + dx * 1.9, 52), pt(216 + dx * 1.7, 54 + ln2), 0.27, 0.8, l: 0.36); for k in stride(from: 3 as CGFloat, through: ln2, by: 3.2) { spot(216 + dx * 1.7 + (Int(k * 10) % 2 == 0 ? 1.1 : -1.1), 53.4 + k, 1.15, 0.3, ry: 0.8, l: 0.3) } }
        // Floor lamp
        rr(16.4, 32, 1.8, 40, 0.9, 0.27);
        poly([pt(10.4, 14), pt(24.2, 14), pt(29.4, 32), pt(5.2, 32)], 0.36); for x in [12.6, 17.3, 22] as [CGFloat] { d([pt(x, 15), pt(17.3 + (x - 17.3) * 1.72, 31)], 0.28, 0.6) }; ln([pt(24, 32), pt(24, 38)], 0.5, line ? 0.4 : 0.3); spot(24, 38.6, 0.9, 0.36, l: 0.4)
        // Sofa
        if !line { spot(52, 126.4, 50, 0.02, ry: 2.6) }; for x in [13, 86] as [CGFloat] { put(path { $0.addLines(between: [pt(x, 121), pt(x + 5, 121), pt(x + 4, 127.6), pt(x + 1.2, 127.6)]); $0.closeSubpath() }, 0.34) }
        rr(9, 63, 86, 56, 12, 0.135); rr(12.6, 66.4, 38.6, 36, 8, 0.165); rr(52.8, 66.4, 38.6, 36, 8, 0.165)
        for x in [25, 38.6, 65.4, 79] as [CGFloat] { spot(x, 78, 0.95, 0.09, l: 0.32); dc(pt(x - 4.4, 75.4), pt(x - 1.6, 77.8), pt(x - 1, 78), 0.11, 0.6, l: 0.2); dc(pt(x + 4.4, 75.4), pt(x + 1.6, 77.8), pt(x + 1, 78), 0.11, 0.6, l: 0.2) }
        rr(12.6, 97.6, 39, 14.6, 5, 0.215); rr(52.4, 97.6, 39, 14.6, 5, 0.215); d([pt(17, 108.6), pt(47.6, 108.6)], 0.15, 0.6, l: 0.2); d([pt(56.6, 108.6), pt(87, 108.6)], 0.15, 0.6, l: 0.2); rr(10, 110.6, 84, 13, 5, 0.17); c.setLineDash(phase: 0, lengths: [1.6, 1.6]); d([pt(20, 120.4), pt(84, 120.4)], 0.27, 0.5, l: 0.24); c.setLineDash(phase: 0, lengths: [])
        for x in [4, 86] as [CGFloat] { rr(x, 85, 14.4, 38.6, 7.2, 0.25); el(x + 7.2, 92.2, 5.2, 5.2, 0.22); dc(pt(x + 7.2, 92.2), pt(x + 10, 90.4), pt(x + 7.4, 89.4), 0.32, 0.6); d([pt(x + 3.2, 100), pt(x + 3.2, 119)], 0.19, 0.6, l: 0.2); d([pt(x + 11.2, 100), pt(x + 11.2, 119)], 0.19, 0.6, l: 0.2) }
        // Knitted throw and cushions
        let throwP = path { $0.move(to: pt(84.6, 87)); $0.addQuadCurve(to: pt(101.6, 87), control: pt(93, 81.4)); $0.addLine(to: pt(102.4, 109)); $0.addLine(to: pt(85.4, 110)); $0.closeSubpath() }; put(throwP, 0.36); clip(throwP) { for k in 0..<8 { let y = 86 + CGFloat(k) * 3.4; for j in 0..<6 { let x = 84 + CGFloat(j) * 3.4; d([pt(x, y), pt(x + 1.7, y + 1.7), pt(x + 3.4, y)], 0.27, 0.5, l: 0.22) } } }; for k in 0..<9 { d([pt(86 + CGFloat(k) * 2, 110 - CGFloat(k) * 0.1), pt(85.7 + CGFloat(k) * 2.05, 113.6)], 0.36, 0.7, l: 0.36) }
        c.saveGState(); c.translateBy(x: 27, y: 89.4); c.rotate(by: -0.18); rr(-8.8, -8.8, 17.6, 17.6, 4.6, 0.37); for k in [-4.4, 0, 4.4] as [CGFloat] { d([pt(-7.6, k), pt(7.6, k)], 0.28, 0.9, l: 0.2) }; c.restoreGState(); c.saveGState(); c.translateBy(x: 40, y: 92.4); c.rotate(by: 0.2); rr(-6.6, -6.6, 13.2, 13.2, 3.8, 0.29); paw(0, 0.2, 1.15, 0.42); c.restoreGState()
        // Cat tower
        if !line { spot(270, 137.4, 48, 0.02, ry: 2.6) }; rr(225, 130.6, 90, 6, 3, 0.29); d([pt(229, 134.2), pt(311, 134.2)], 0.22, 0.6, l: 0.2)
        func pole(_ x: CGFloat, _ a: CGFloat, _ b: CGFloat) { let q = round(x, a, 7.6, b - a, 1.4); put(q, 0.2); clip(q) { for y in stride(from: a - 1, to: b + 3, by: 2.1) { d([pt(x - 0.5, y + 1.2), pt(x + 8, y - 0.9)], 0.13, 0.6, l: 0.24) } }; rr(x - 0.8, a - 0.4, 9.2, 2.6, 1, 0.32); rr(x - 0.8, b - 2.2, 9.2, 2.6, 1, 0.32) }
        pole(239.8, 87, 131); pole(299.2, 34, 131)
        // Ladder
        for x in [228, 236] as [CGFloat] { ln([pt(x, 131), pt(x + 4, 89.6)], 1.2, line ? 0.4 : 0.26) }; for k in 0..<6 { let y = 125 - CGFloat(k) * 6.4, o = (131 - y) / 41.4 * 4; ln([pt(228.4 + o, y), pt(235.6 + o, y)], 1, line ? 0.34 : 0.32) }
        rr(265, 89.4, 33, 42, 6, 0.24); rr(267.4, 91.8, 28.2, 37.2, 4.4, 0.2); for (x, y) in [(269.4, 94), (293.6, 94), (269.4, 126.8), (293.6, 126.8)] as [(CGFloat, CGFloat)] { spot(x, y, 0.6, 0.34, l: 0.34) }; el(281.5, 110, 11.8, 12.4, 0.32); el(281.5, 110, 10, 10.8, 0.03)
        if theme.dark { HouseLight.glow(c, at: pt(281.5, 116), radius: 13, 0.5, inside: CGPath(ellipseIn: CGRect(x: 271.5, y: 99.2, width: 20, height: 21.6), transform: nil)) }
        func shelf(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat) { rr(x, y, w, 5, 2.5, 0.31); for k in stride(from: x + 1.6, to: x + w - 1, by: 1.9) { d([pt(k, y + 0.5), pt(k + (Int(k) % 2 == 0 ? 0.5 : -0.5), y - 1.5)], 0.38, 0.8, l: 0.34) }; d([pt(x + 3, y + 3.2), pt(x + w - 3, y + 3.2)], 0.22, 0.6, l: 0.2) }
        shelf(226.6, 84.6, 37); shelf(257.6, 60.6, 53)
        rr(271.4, 26.6, 44, 9.4, 4.7, 0.31); for k in stride(from: 274 as CGFloat, to: 311, by: 3.6) { dc(pt(k, 27.6), pt(k + 1.8, 30.4), pt(k + 3.6, 27.6), 0.4, 0.8, l: 0.3) }; d([pt(277, 33.4), pt(310, 33.4)], 0.22, 0.6, l: 0.2)
        // Bowls
        rr(110, 111.6, 34, 4.6, 2.3, 0.13); for (x, fish) in [(119, true), (135, false)] as [(CGFloat, Bool)] { if fish { for (a, b) in [(-3.4, 0.2), (-1.4, -1), (0.6, -0.4), (2.6, -1), (4, 0.2), (-0.4, -2)] as [(CGFloat, CGFloat)] { spot(x + a, 107.4 + b, 1.25, 0.42, l: 0.34) } } else { el(x, 107.6, 5.4, 1.3, 0.42) }; poly([pt(x - 6.8, 107.6), pt(x + 6.8, 107.6), pt(x + 5.4, 113.6), pt(x - 5.4, 113.6)], 0.3); if fish { paw(x, 110.6, 0.72, 0.16) } else { dc(pt(x - 1.6, 110), pt(x, 113), pt(x + 1.6, 110), 0.18, 0.7, l: 0.32) } }
        // Floor cushion
        for k in 0..<4 { let x: CGFloat = k < 2 ? 14.6 : 61.4, y: CGFloat = k % 2 == 0 ? 145 : 149; d([pt(x, y), pt(x + (k < 2 ? -3 : 3), y + 1.6)], 0.3, 1.1, l: 0.34) }; el(38, 147.4, 24, 6.6, 0.17); el(38, 145.8, 22.4, 5.4, 0.24); el(38, 145.4, 16, 3.4, 0.2)
        // Cardboard scratcher
        let wave = path { $0.move(to: pt(17, 182)); $0.addCurve(to: pt(46, 176.5), control1: pt(24, 167), control2: pt(34, 178)); $0.addCurve(to: pt(75, 174), control1: pt(56, 175), control2: pt(66, 165)); $0.addLine(to: pt(77, 182)); $0.closeSubpath() }; put(wave, 0.24); clip(wave) { for x in stride(from: 16 as CGFloat, to: 80, by: 2.2) { d([pt(x, 164), pt(x + 1.1, 173), pt(x, 183)], 0.17, 0.5, l: 0.2) } }; c.setStrokeColor(theme.tone(line ? 0.4 : 0.34)); c.setLineWidth(1.1); c.move(to: pt(17, 181.6)); c.addCurve(to: pt(46, 176.5), control1: pt(24, 167), control2: pt(34, 178)); c.addCurve(to: pt(75, 174), control1: pt(56, 175), control2: pt(66, 165)); c.strokePath()
        // Feather wand
                ln([pt(305, 158), pt(317, 143)], 1.1, line ? 0.4 : 0.3); dc(pt(317, 143), pt(311, 139), pt(309.6, 147), 0.24, 0.5, l: 0.34); for (a, b) in [(-2.4, 6), (0, 7), (2.2, 5.6)] as [(CGFloat, CGFloat)] { dc(pt(309.6, 147), pt(309.6 + a, 149), pt(309.6 + a, 147 + b), 0.38, 1.1, l: 0.36) }
    }
    /// Evening: the curtains are closed, down to the sill.
    private func drawnCurtains() {
        for (x, s) in [(95, 1), (181, -1)] as [(CGFloat, CGFloat)] {
            let panel = path { q in
                q.move(to: pt(x, 10)); q.addLine(to: pt(x + 44.4 * s, 10)); q.addQuadCurve(to: pt(x + 44 * s, 72), control: pt(x + 42.4 * s, 42))
                // A soft hem.
                for k in 0..<5 { let from = x + (44 - CGFloat(k) * 9.2) * s; q.addQuadCurve(to: pt(from - 9.2 * s, 72), control: pt(from - 4.6 * s, 74.8)) }
                q.closeSubpath()
            }
            put(panel, 0.15)
            clip(panel) {
                for k in 0..<9 {
                    let a = x + (3.4 + CGFloat(k) * 4.8) * s, lean = (k % 2 == 0 ? 1.2 : -1) * s
                    dc(pt(a, 11), pt(a + lean, 42), pt(a - lean * 0.4, 74), k % 3 == 0 ? 0.08 : 0.21, k % 3 == 0 ? 1.4 : 0.8, l: k % 3 == 0 ? 0.24 : 0.14)
                }
            }
            for k in 0..<9 { spot(x + (2 + CGFloat(k) * 5) * s, 9.4, 1, 0.34, l: 0.4) }
        }
        ln([pt(91, 8), pt(185, 8)], 1.7, line ? 0.4 : 0.3); spot(90.6, 8, 1.9, 0.34, l: 0.4); spot(185.4, 8, 1.9, 0.34, l: 0.4)
        rr(99, 72, 78, 4, 1.6, 0.27); d([pt(104, 77.2), pt(172, 77.2)], 0.1, 0.6)
        // A cactus, and a candle in a jar
        rr(163.4, 65, 7.4, 7, 1.6, 0.3); rr(165, 57.4, 4.2, 8, 2.1, 0.36); for (x, y) in [(166, 59.6), (167.8, 61.6), (166.4, 63.4)] as [(CGFloat, CGFloat)] { spot(x, y, 0.35, 0.2, l: 0.4) }
        rr(104.4, 63, 8.4, 9, 2, 0.24); c.setFillColor(HouseLight.warm(0.34)); c.addPath(round(105.6, 66.6, 6, 4.4, 1)); c.fillPath()
        d([pt(105.8, 65), pt(105.8, 69)], 0.4, 0.6, l: 0.3)
        // The wire of the fairy lights
        for k in 0..<HouseLight.swags.count - 1 {
            let a = HouseLight.swags[k], b = HouseLight.swags[k + 1]
            bend(a, HouseLight.dip(a, b), b, 0.5, line ? 0.34 : 0.32)
        }
        // A mushroom lamp beside the basket
        rr(207, 128, 6, 9, 2.6, 0.34); put(path { $0.addEllipse(in: CGRect(x: 204.6, y: 134.6, width: 10.8, height: 3.6)) }, 0.26)
    }

    func basket() { let body = path { $0.addLines(between: [pt(152, 116), pt(190, 116), pt(187.6, 151), pt(154.4, 151)]); $0.closeSubpath() }; put(body, 0.24)
        clip(body) { for r in 0..<9 { for q in 0..<9 { let x = 151 + CGFloat(q) * 4.6 + (r % 2 == 0 ? 0 : 2.3), y = 119 + CGFloat(r) * 3.7; dc(pt(x, y + 1), pt(x + 1.6, y - 1.1), pt(x + 3.4, y + 1), 0.33, 1, l: 0.22) } } }
        put(path { $0.move(to: pt(160, 151)); $0.addLine(to: pt(160, 134)); $0.addArc(center: pt(171, 134), radius: 11, startAngle: .pi, endAngle: 0, clockwise: false); $0.addLine(to: pt(182, 151)); $0.closeSubpath() }, 0.36); put(path { $0.move(to: pt(162, 151)); $0.addLine(to: pt(162, 134)); $0.addArc(center: pt(171, 134), radius: 9, startAngle: .pi, endAngle: 0, clockwise: false); $0.addLine(to: pt(180, 151)); $0.closeSubpath() }, 0.03); put(path { $0.addEllipse(in: CGRect(x: 162.4, y: 146, width: 17.2, height: 5.6)) }, 0.3)
        rr(148.4, 109, 45.2, 9, 4.5, 0.33); for k in 0..<12 { d([pt(150.6 + CGFloat(k) * 3.6, 116.6), pt(153.4 + CGFloat(k) * 3.6, 110.4)], 0.24, 0.9, l: 0.24) }; d([pt(151, 150.6), pt(191, 150.6)], 0.33, 1.4, l: 0.4) }
    func box() { poly([pt(262, 166), pt(304, 166), pt(302.6, 187), pt(263.4, 187)], 0.27); poly([pt(262, 166), pt(250, 171.4), pt(252.4, 175), pt(263, 170.4)], 0.35); poly([pt(304, 166), pt(316, 171.4), pt(313.6, 175), pt(303, 170.4)], 0.35); d([pt(253.4, 172), pt(262, 168.2)], 0.28, 0.6); d([pt(312.6, 172), pt(304, 168.2)], 0.28, 0.6)
        put(path { $0.addLines(between: [pt(278.6, 166), pt(287.4, 166), pt(287.2, 175.6), pt(285.4, 174.4), pt(283, 175.8), pt(280.6, 174.4), pt(278.8, 175.6)]); $0.closeSubpath() }, 0.38)
        for x in [268.4, 273] as [CGFloat] { d([pt(x, 183.4), pt(x, 178.4)], 0.46, 0.8, l: 0.4); d([pt(x - 1.4, 179.8), pt(x, 178), pt(x + 1.4, 179.8)], 0.46, 0.8, l: 0.4) }; rr(290, 177, 10, 7, 0.8, 0.4); for y in [179, 180.8, 182.4] as [CGFloat] { d([pt(291.4, y), pt(291.4 + (y > 182 ? 4 : 7), y)], 0.24, 0.5, l: 0.3) } }

    // MARK: Pictures

    enum Piece: Hashable { case room, basket, box
        var frame: CGRect {
            switch self {
            case .room: return CGRect(origin: .zero, size: CatHouse.size)
            case .basket: return CGRect(x: 146, y: 106, width: 50, height: 48)
            case .box: return CGRect(x: 248, y: 163, width: 71, height: 26)
            }
        }
    }

    private struct Key: Hashable { let piece: Piece, theme: HouseTheme, night: Bool, scale: CGFloat }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var kept: [Key: CGImage] = [:]

    static func forget() { lock.lock(); kept.removeAll(); lock.unlock() }

    static func picture(_ piece: Piece, theme: HouseTheme, night: Bool, scale: CGFloat) -> (CGImage, CGRect)? {
        let key = Key(piece: piece, theme: theme, night: night, scale: scale), frame = piece.frame
        lock.lock(); defer { lock.unlock() }
        if kept[key] == nil {
            guard let picture = HouseBitmap.make(width: Int(frame.width * scale), height: Int(frame.height * scale)) else { return nil }
            picture.translateBy(x: 0, y: frame.height * scale); picture.scaleBy(x: scale, y: -scale); picture.translateBy(x: -frame.minX, y: -frame.minY)
            let room = HouseRoom(c: picture, theme: theme, night: night)
            switch piece {
            case .room: room.furniture()
            case .basket: room.basket()
            case .box: room.box()
            }
            if kept.count > 12 { kept.removeAll() }
            kept[key] = picture.makeImage()
        }
        return kept[key].map { ($0, frame) }
    }

    static func place(_ piece: Piece, theme: HouseTheme, night: Bool, scale: CGFloat, in c: CGContext) {
        guard let (image, frame) = picture(piece, theme: theme, night: night, scale: scale) else { return }
        c.saveGState(); c.translateBy(x: frame.minX, y: frame.maxY); c.scaleBy(x: 1, y: -1)
        c.draw(image, in: CGRect(origin: .zero, size: frame.size)); c.restoreGState()
    }
}

/// Warm light for the evening. The lamps are the only color in the room
/// besides the cats, so they stay faint.
enum HouseLight {
    static func warm(_ alpha: CGFloat, _ rgb: UInt32 = 0xFFC46B) -> CGColor { Runners.color(rgb, alpha) }

    /// Fades out toward the edge.
    static func glow(_ c: CGContext, at center: CGPoint, radius: CGFloat, _ alpha: CGFloat, _ rgb: UInt32 = 0xFFB75A, inside: CGPath? = nil) {
        guard let fade = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [warm(alpha, rgb), warm(alpha * 0.42, rgb), warm(alpha * 0.1, rgb), warm(0, rgb)] as CFArray,
                                    locations: [0, 0.34, 0.7, 1]) else { return }
        c.saveGState(); defer { c.restoreGState() }
        if let inside { c.addPath(inside); c.clip() }
        c.drawRadialGradient(fade, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    /// Where the fairy lights are pinned up.
    static let swags = [CGPoint(x: 72, y: 5), CGPoint(x: 108, y: 9), CGPoint(x: 138, y: 9), CGPoint(x: 168, y: 9), CGPoint(x: 222, y: 5)]
    static func dip(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: max(a.y, b.y) + 9) }

    /// The bulbs, in the order they hang.
    static let bulbs: [CGPoint] = {
        var all: [CGPoint] = []
        for k in 0..<(swags.count - 1) {
            let a: CGPoint = swags[k], b: CGPoint = swags[k + 1], m: CGPoint = dip(a, b), count: Int = k == 3 ? 5 : 4
            for i in 0..<count {
                // Written out in steps: older compilers give up on one long line.
                let t: CGFloat = (CGFloat(i) + 0.5) / CGFloat(count), s: CGFloat = 1 - t
                let first: CGFloat = s * s, middle: CGFloat = 2 * s * t, last: CGFloat = t * t
                let x: CGFloat = first * a.x + middle * m.x + last * b.x
                let y: CGFloat = first * a.y + middle * m.y + last * b.y
                all.append(CGPoint(x: x, y: y + 1.4))
            }
        }
        return all
    }()

    /// The floor lamp's shade and switch, for a click.
    static let lamp = CGRect(x: 2, y: 10, width: 31, height: 34)
}

/// Bitmaps the way the screen wants them: BGRA, in the screen's own color
/// space. With anything else Core Animation draws the whole picture again for
/// every frame it shows, which cost a third of the animation.
public enum HouseBitmap {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var current = CGColorSpace(name: CGColorSpace.sRGB)!

    /// The screen the house is on. Kept pictures are made again when it changes.
    public static var space: CGColorSpace {
        get { lock.lock(); defer { lock.unlock() }; return current }
        set {
            lock.lock()
            let same = CFEqual(current, newValue)
            current = newValue
            lock.unlock()
            if !same { HouseRoom.forget(); HousePicture.forget() }
        }
    }

    public static func make(width: Int, height: Int) -> CGContext? {
        let space = space
        guard width > 0, height > 0, space.model == .rgb else { return nil }
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        // The kept pictures already have the right size.
        context?.interpolationQuality = .low
        return context
    }
}
