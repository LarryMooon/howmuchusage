import AppKit
final class Art { let c: CGContext; init(_ c: CGContext) { self.c = c }
    func col(_ v: UInt32, _ a: CGFloat = 1) -> CGColor { Runners.color(v, a) }
    func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ v: UInt32, _ a: CGFloat = 1) { c.setFillColor(col(v, a)); c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: min(r, w / 2), cornerHeight: min(r, h / 2), transform: nil)); c.fillPath() }
    func poly(_ p: [CGPoint], _ v: UInt32, _ a: CGFloat = 1) { c.setFillColor(col(v, a)); c.addLines(between: p); c.closePath(); c.fillPath() }
    func line(_ p: [CGPoint], _ w: CGFloat, _ v: UInt32, _ a: CGFloat = 1) { c.setStrokeColor(col(v, a)); c.setLineWidth(w); c.setLineCap(.round); c.addLines(between: p); c.strokePath() }
    func width(_ s: String, _ size: CGFloat, _ w: NSFont.Weight) -> CGFloat { NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: w)]).size().width }
    func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ v: UInt32, _ w: NSFont.Weight = .semibold, align: Int = 0) { let t = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: w), .foregroundColor: NSColor(cgColor: col(v))!]), n = t.size().width; t.draw(at: NSPoint(x: align == 1 ? x - n / 2 : align == 2 ? x - n : x, y: y)) } }
