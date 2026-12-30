import AppKit
import ImageIO
import UniformTypeIdentifiers

// 홍보 GIF의 장면. 앱과 같은 그림 코드(UsageCore)로 그린다.
//   swiftc -O -o promo Sources/UsageCore/*.swift docs/prototypes/promo/main.swift
//   ./promo <폴더> ko|en [still]     → f000.png … (한 장에 0.06초)
let out = CommandLine.arguments[1], ko = CommandLine.arguments[2] == "ko"
func t(_ a: String, _ b: String) -> String { ko ? a : b }

let W: CGFloat = 560, H: CGFloat = 462, k: CGFloat = 1.6, step = 0.06
let bar: CGFloat = 26
let orange = NSColor(srgbRed: 1, green: 0.58, blue: 0.25, alpha: 1), blue = NSColor(srgbRed: 0.31, green: 0.68, blue: 0.95, alpha: 1)

func ease(_ x: CGFloat) -> CGFloat { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }
func mix(_ a: CGFloat, _ b: CGFloat, _ u: CGFloat) -> CGFloat { a + (b - a) * u }
func rounded(_ r: CGRect, _ q: CGFloat) -> CGPath { CGPath(roundedRect: r, cornerWidth: min(q, r.width / 2), cornerHeight: min(q, r.height / 2), transform: nil) }
func write(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, align: CGFloat = 0) {
    let text = NSAttributedString(string: s, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight), .foregroundColor: color])
    let box = text.size(); text.draw(at: CGPoint(x: x - box.width * align, y: y - box.height / 2))
}
func symbol(_ name: String, _ center: CGPoint, _ size: CGFloat, _ color: NSColor) {
    guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .medium).applying(.init(paletteColors: [color]))) else { return }
    image.draw(in: CGRect(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2, width: image.size.width, height: image.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

// MARK: 식구

let kinds: [Provider: RunnerKind] = [.claude: .cat, .codex: .cat]
func session(_ id: String, _ p: Provider, _ name: String, _ state: AgentSession.State = .working, _ n: Int = 0) -> AgentSession {
    AgentSession(id: id, provider: p, name: name, project: "", state: state, children: (0..<n).map { .init(id: "k\($0)", title: "t") })
}
let sleepers = [session("s1", .claude, t("블로그", "Blog"), .resting), session("s2", .codex, "API", .resting), session("s3", .claude, "Docs", .resting), session("s4", .codex, "CI", .resting), session("s5", .claude, "Lab", .resting)]
var family = sleepers
var house = CatHouse(seed: 22)
house.settle(family, kinds: kinds)

// MARK: 장면

enum Shape { case popover, window, strip, pill, none }
var shape = Shape.none, opened: CGFloat = 0, dark: CGFloat = 0
var pane = CGPoint(x: 0, y: 0)
var cursor = CGPoint(x: 470, y: 330), clickAge: CGFloat = 9, grabbing = false, caption = "", captionAge: CGFloat = 9, tag: CatHouse.Label?
let item = CGPoint(x: W / 2 + 60, y: bar / 2)

func paneRect() -> CGRect {
    switch shape {
    case .popover: return CGRect(x: W / 2 + 60 - 180, y: bar + 9, width: 360, height: 118 + 214)
    case .window: return CGRect(origin: pane, size: CGSize(width: 300, height: 110 + 178))
    case .strip: return CGRect(origin: pane, size: CGSize(width: 300, height: 38 + 178))
    case .pill: return CGRect(origin: pane, size: CGSize(width: 176, height: 32))
    case .none: return .zero
    }
}
func inHouse(_ p: CGPoint) -> CGPoint { let r = paneRect(), z = r.width / 320; return CGPoint(x: (p.x - r.minX) / z, y: (p.y - (r.maxY - 190 * z)) / z) }
func fromHouse(_ p: CGPoint) -> CGPoint { let r = paneRect(), z = r.width / 320; return CGPoint(x: r.minX + p.x * z, y: r.maxY - 190 * z + p.y * z) }

func figures(at p: CGPoint, dark: Bool, clock: Int, in c: CGContext) {
    let n = house.cats.filter { $0.isKitten && !$0.leaving }.count, ink: NSColor = dark ? .white : .black
    var picture = RunnerPicture(look: .line)
    picture.figures = [.init(provider: .claude, kind: .cat, mood: PalMood(session: 72, weekly: 72), pose: RunnerPose(move: .run, step: clock % RunnerPose.steps(.run)), kittens: n),
                       .init(provider: .codex, kind: .cat, mood: PalMood(session: 58, weekly: 84), pose: RunnerPose(move: .walk, step: (clock / 2) % RunnerPose.steps(.walk)))]
    let x = p.x - picture.width / 2
    c.saveGState(); c.translateBy(x: x, y: p.y - 11); c.beginTransparencyLayer(auxiliaryInfo: nil); picture.draw(in: c, darkBar: dark); c.endTransparencyLayer(); c.restoreGState()
    write("72%", x - 3, p.y, 9.2, .bold, ink, align: 1)
    write("58%", x + picture.width + 3, p.y - 5.4, 7.4, .bold, ink); write("84%", x + picture.width + 3, p.y + 5.4, 7.4, .bold, ink)
}
func face(at p: CGPoint, _ color: NSColor, _ hole: NSColor) {
    let f = NSBezierPath(); f.lineJoinStyle = .round; f.lineWidth = 1.6; color.set()
    for s in [-1, 1] as [CGFloat] { f.move(to: CGPoint(x: p.x + 6.6 * s, y: p.y)); f.line(to: CGPoint(x: p.x + 6.2 * s, y: p.y - 6.4)); f.line(to: CGPoint(x: p.x + 1 * s, y: p.y - 3)); f.close() }
    f.fill(); f.stroke(); NSBezierPath(roundedRect: CGRect(x: p.x - 7.4, y: p.y - 4, width: 14.8, height: 11.2), xRadius: 6.4, yRadius: 5.6).fill()
    hole.set(); for x in [-4.1, 2.1] as [CGFloat] { NSBezierPath(ovalIn: CGRect(x: p.x + x, y: p.y + 0.4, width: 2, height: 2.7)).fill() }; NSBezierPath(ovalIn: CGRect(x: p.x - 0.9, y: p.y + 3.4, width: 1.8, height: 1.2)).fill()
}

func drawPane(_ dark: Bool, clock: Int, in c: CGContext) {
    guard shape != .none, opened > 0.01 else { return }
    let theme = HouseTheme(dark: dark, look: .line), r = paneRect(), ink = NSColor(cgColor: theme.tone(0.95))!, soft = NSColor(cgColor: theme.tone(0.55))!
    c.saveGState(); defer { c.restoreGState() }
    // 메뉴바에서 톡 열린다
    if opened < 1 { let s = 0.92 + 0.08 * ease(opened); c.setAlpha(ease(opened)); c.translateBy(x: r.midX, y: r.minY); c.scaleBy(x: s, y: s); c.translateBy(x: -r.midX, y: -r.minY) }
    let body = CGMutablePath(); body.addPath(rounded(r, shape == .pill ? 14 : 13))
    if shape == .popover { body.move(to: CGPoint(x: r.midX - 11, y: r.minY + 0.5)); body.addLine(to: CGPoint(x: r.midX, y: r.minY - 9)); body.addLine(to: CGPoint(x: r.midX + 11, y: r.minY + 0.5)); body.closeSubpath() }
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -5 * k), blur: 16 * k, color: CGColor(gray: 0, alpha: dark ? 0.5 : 0.24)); c.setFillColor(theme.tone(0)); c.addPath(body); c.fillPath(); c.restoreGState()
    c.setStrokeColor(theme.tone(dark ? 0.24 : 0.16)); c.setLineWidth(0.6); c.addPath(rounded(r, shape == .pill ? 14 : 13)); c.strokePath()
    if shape == .pill { figures(at: CGPoint(x: r.minX + 78, y: r.midY), dark: dark, clock: clock, in: c); symbol("arrow.up.left.and.arrow.down.right", CGPoint(x: r.maxX - 16, y: r.midY), 7.5, soft); return }

    let m: CGFloat = shape == .popover ? 18 : 14, top = r.minY + (shape == .popover ? 22 : 19)
    if shape == .strip { figures(at: CGPoint(x: r.minX + 80, y: top), dark: dark, clock: clock, in: c); symbol("chevron.down", CGPoint(x: r.minX + 165, y: top), 9, soft) }
    else { write(t("남은 사용량", "Usage left"), r.minX + m, top, 13.5, .bold, ink) }
    let icons = shape == .popover ? ["arrow.clockwise", "pip.exit", "gearshape"] : shape == .window ? ["chevron.up", "circle.lefthalf.filled", "house.fill", "gearshape", "minus", "menubar.arrow.up.rectangle"] : ["circle.lefthalf.filled", "house.fill", "minus", "menubar.arrow.up.rectangle"]
    for (i, name) in icons.reversed().enumerated() { symbol(name, CGPoint(x: r.maxX - m - 9 - CGFloat(i) * 25, y: top), 10.5, soft) }
    if shape != .strip {
        let rows: [(String, NSColor, CGFloat, String)] = [(t("Claude 주간", "Claude 1w"), orange, 72, t("목 19:00", "Thu 19:00")), (t("코덱스 5시간", "Codex 5h"), blue, 58, "17:20"), (t("코덱스 주간", "Codex 1w"), blue, 84, t("수 06:42", "Wed 06:42"))]
        for (i, row) in rows.enumerated() {
            let y = top + 25 + CGFloat(i) * 22, x0 = r.minX + m + 90, x1 = r.maxX - m - 112
            write(row.0, r.minX + m, y, 11.6, .medium, ink)
            c.setFillColor(theme.tone(0.14)); c.addPath(rounded(CGRect(x: x0, y: y - 2.7, width: x1 - x0, height: 5.4), 2.7)); c.fillPath()
            c.setFillColor(row.1.cgColor); c.addPath(rounded(CGRect(x: x0, y: y - 2.7, width: (x1 - x0) * row.2 / 100, height: 5.4), 2.7)); c.fillPath()
            write("\(Int(row.2))%", r.maxX - m - 68, y, 12.6, .bold, ink, align: 1); write(row.3, r.maxX - m, y, 10.2, .regular, soft, align: 1)
        }
    }
    let z = r.width / 320
    c.saveGState(); c.addPath(rounded(r, 13)); c.clip(); c.clip(to: CGRect(x: r.minX, y: r.maxY - 190 * z, width: r.width, height: 190 * z)); c.translateBy(x: r.minX, y: r.maxY - 190 * z); c.scaleBy(x: z, y: z)
    house.draw(in: c, theme: theme, scale: k * z, date: evening, calendar: utc)
    if let tag {
        let name = NSAttributedString(string: tag.name, attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .bold), .foregroundColor: ink])
        let more = NSAttributedString(string: tag.kittens > 0 ? t("아깽이 \(tag.kittens)마리와 일하는 중", "Working with \(tag.kittens) kittens") : t("일하는 중", "Working"), attributes: [.font: NSFont.systemFont(ofSize: 9, weight: .medium), .foregroundColor: soft])
        let w = max(name.size().width + 9, more.size().width) + 14, x = min(318 - w, max(2, tag.anchor.x - w / 2)), y = max(2, tag.anchor.y - 28)
        c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -1), blur: 7, color: CGColor(gray: 0, alpha: 0.3)); c.setFillColor(theme.tone(dark ? 0.16 : 0)); c.addPath(rounded(CGRect(x: x, y: y, width: w, height: 29), 7)); c.fillPath(); c.restoreGState()
        c.setFillColor((tag.provider == .claude ? orange : blue).cgColor); c.fillEllipse(in: CGRect(x: x + 7, y: y + 6, width: 5, height: 5))
        name.draw(at: CGPoint(x: x + 16, y: y + 2)); more.draw(at: CGPoint(x: x + 7, y: y + 15))
    }
    c.restoreGState()
}

func drawCursor(in c: CGContext) {
    if clickAge < 0.45 { let u = clickAge / 0.45; c.setStrokeColor(CGColor(srgbRed: 0.2, green: 0.52, blue: 1, alpha: 0.9 * (1 - u))); c.setLineWidth(2.4 * (1 - u) + 0.4); let r = 5 + 15 * u; c.strokeEllipse(in: CGRect(x: cursor.x - r, y: cursor.y - r, width: r * 2, height: r * 2)) }
    let s: CGFloat = clickAge < 0.14 || grabbing ? 1.12 : 1.3, q = CGMutablePath()
    q.addLines(between: [(0, 0), (0, 15.4), (3.7, 12), (6.2, 17.8), (8.7, 16.7), (6.2, 11.1), (11, 11.1)].map { CGPoint(x: cursor.x + $0.0 * s, y: cursor.y + $0.1 * s) }); q.closeSubpath()
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -1.4 * k), blur: 3 * k, color: CGColor(gray: 0, alpha: 0.35)); c.setLineJoin(.round); c.setLineWidth(1.8); c.setStrokeColor(.white); c.setFillColor(.black); c.addPath(q); c.drawPath(using: .fillStroke); c.restoreGState(); c.setFillColor(.black); c.addPath(q); c.fillPath()
}

var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
var evening = utc.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 15, minute: 20))!

func scene(_ dark: Bool, clock: Int, in c: CGContext) {
    func rgb(_ v: UInt32) -> CGColor { Runners.color(v) }
    c.setFillColor(rgb(dark ? 0x3A4162 : 0xCFE0F5)); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
    // 언덕 두 겹: GIF에서도 깨끗한 단색
    for (y, a, v) in [(H - 128, 34, dark ? 0x333957 : 0xBFD5F0), (H - 78, -26, dark ? 0x2C314C : 0xB0CAEB)] as [(CGFloat, CGFloat, Int)] {
        let hill = CGMutablePath(); hill.move(to: CGPoint(x: 0, y: H)); hill.addLine(to: CGPoint(x: 0, y: y)); hill.addCurve(to: CGPoint(x: W, y: y + 14), control1: CGPoint(x: W * 0.3, y: y - a), control2: CGPoint(x: W * 0.62, y: y + a)); hill.addLine(to: CGPoint(x: W, y: H)); hill.closeSubpath()
        c.setFillColor(rgb(UInt32(v))); c.addPath(hill); c.fillPath()
    }
    c.setFillColor(rgb(dark ? 0x1B1D27 : 0xF4F7FC)); c.fill(CGRect(x: 0, y: 0, width: W, height: bar))
    let ink: NSColor = dark ? .white : .black
    symbol("apple.logo", CGPoint(x: 20, y: bar / 2), 11, ink); for (i, s) in [t("파일", "File"), t("편집", "Edit"), t("보기", "View")].enumerated() { write(s, 40 + CGFloat(i) * 38, bar / 2, 11, .medium, ink) }
    write(dark ? "21:10" : "15:20", W - 14, bar / 2, 11, .medium, ink, align: 1); symbol("wifi", CGPoint(x: W - 62, y: bar / 2), 10, ink)
    let out = shape == .window || shape == .strip || shape == .pill
    if out { face(at: item, ink, NSColor(cgColor: rgb(dark ? 0x1B1D27 : 0xF4F7FC))!) } else {
        if shape == .popover { c.setFillColor(CGColor(gray: dark ? 1 : 0, alpha: 0.12)); c.addPath(rounded(CGRect(x: item.x - 76, y: 2, width: 152, height: bar - 4), 6)); c.fillPath() }
        figures(at: item, dark: dark, clock: clock, in: c)
    }
    drawPane(dark, clock: clock, in: c)
}

// MARK: 콘티

struct Cue { let at: Double; let run: () -> Void }
var cues: [Cue] = [], path: [(Double, () -> CGPoint)] = [(0, { CGPoint(x: 470, y: 330) })]
func at(_ s: Double, _ run: @escaping () -> Void) { cues.append(Cue(at: s, run: run)) }
func go(_ s: Double, _ p: @escaping () -> CGPoint) { path.append((s, p)) }
func click() { clickAge = 0 }
func say(_ a: String, _ b: String) { caption = t(a, b); captionAge = 0 }
func catPoint(_ id: String) -> CGPoint { house.cats.first { $0.id == id }.map { fromHouse(CGPoint(x: $0.x + 2, y: $0.y - $0.lift - 11)) } ?? cursor }
func title() -> CGPoint { let r = paneRect(); return CGPoint(x: r.minX + 44, y: r.minY + 20) }
func icon(_ n: Int) -> CGPoint { let r = paneRect(); return CGPoint(x: r.maxX - 14 - 9 - CGFloat(n) * 25 + 1, y: r.minY + 20) }

at(0.1) { say("Claude와 Codex 사용량을 메뉴바에서", "Claude and Codex usage, in your menu bar") }
go(1.0) { CGPoint(x: item.x + 4, y: item.y + 2) }; go(1.25) { CGPoint(x: item.x + 4, y: item.y + 2) }
at(1.2) { click(); shape = .popover; opened = 0.02 }
go(2.0) { CGPoint(x: 508, y: 250) }
at(2.1) { say("세션을 열면 고양이가 찾아와요", "Every session is a cat, and each makes an entrance"); house.deck = [.ride(.vacuum)]; family.append(session("a", .claude, t("웹사이트", "Website"))); house.update(family, kinds: kinds) }
at(3.3) { house.deck = [.ride(.gift)]; family.append(session("b", .codex, t("앱 디자인", "App design"))); house.update(family, kinds: kinds) }
at(4.7) { house.deck = [.ride(.balloon)]; family.append(session("c", .claude, t("데이터", "Data"))); house.update(family, kinds: kinds) }
at(8.0) { say("서브에이전트는 아깽이로 태어나요", "Subagents are born as kittens") }
for n in 1...4 { at(8.0 + Double(n) * 0.35) { let i = family.firstIndex { $0.id == "a" }!; family[i] = session("a", .claude, t("웹사이트", "Website"), .working, n); house.update(family, kinds: kinds) } }
at(11.4) { say("올려 두면 이름표, 누르면 쓰다듬기", "Hover for a name tag, click to pet") }
go(11.2) { CGPoint(x: 508, y: 250) }; go(12.0) { catPoint("a") }; go(14.1) { catPoint("a") }
at(12.0) { hovering = true }; at(13.0) { click(); house.tap(at: inHouse(cursor)) }
at(14.2) { hovering = false; say("바닥을 누르면 레이저를 쫓아와요", "Click the floor for a laser to chase") }
go(14.8) { fromHouse(CGPoint(x: 206, y: 172)) }; go(16.2) { fromHouse(CGPoint(x: 206, y: 172)) }
at(14.9) { click(); house.tap(at: CGPoint(x: 206, y: 172)) }
go(16.9) { fromHouse(CGPoint(x: 96, y: 176)) }; at(17.0) { click(); house.tap(at: CGPoint(x: 96, y: 176)) }; go(17.6) { fromHouse(CGPoint(x: 96, y: 176)) }
at(18.6) { goingDark = true; evening = utc.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 21, minute: 10))!; say("다크 모드엔 커튼을 닫고 조명을 켜요", "Dark mode: curtains closed, lamps on") }
go(19.9) { fromHouse(CGPoint(x: 18, y: 26)) }; go(21.4) { fromHouse(CGPoint(x: 18, y: 26)) }
at(20.2) { click(); house.tap(at: CGPoint(x: 18, y: 24)) }; at(21.0) { click(); house.tap(at: CGPoint(x: 18, y: 24)) }
at(21.9) { say("끌어내면 항상 위에 뜨는 창", "Drag it out: a window that stays on top") }
go(22.3) { title() }; go(22.5) { title() }
at(22.5) { grabbing = true; pane = CGPoint(x: cursor.x - 44, y: cursor.y - 20); shape = .window }
go(23.9) { CGPoint(x: 62, y: 128) }; at(24.0) { grabbing = false }
go(24.5) { icon(5) }; go(24.9) { icon(5) }; at(24.7) { click(); shape = .strip; say("필요한 만큼만 보이게 접기", "Fold it to just what you need") }
go(26.0) { icon(1) }; go(26.5) { icon(1) }; at(26.2) { click(); pane.x = paneRect().minX; shape = .pill }
go(27.2) { let r = paneRect(); return CGPoint(x: r.minX + 60, y: r.midY + 3) }; go(27.4) { let r = paneRect(); return CGPoint(x: r.minX + 60, y: r.midY + 3) }
at(27.4) { grabbing = true; say("다시 메뉴바로 쏙", "And back into the menu bar") }
go(28.7) { CGPoint(x: item.x, y: item.y + 1) }; at(28.8) { grabbing = false; shape = .none; opened = 0 }
go(29.6) { CGPoint(x: 470, y: 330) }; at(29.2) { goingDark = false; evening = utc.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 15, minute: 20))! }
let length = 30.0

var hovering = false, goingDark = false
cues.sort { $0.at < $1.at }; path.sort { $0.0 < $1.0 }
var next = 0
let only = CommandLine.arguments.dropFirst(3).compactMap { Double($0) }
for frame in 0..<Int(length / step) {
    let now = Double(frame) * step
    while next < cues.count, cues[next].at <= now { cues[next].run(); next += 1 }
    house.advance(by: step)
    if shape != .none { opened = min(1, opened + CGFloat(step) / 0.22) }
    dark = min(1, max(0, dark + (goingDark ? 1 : -1) * CGFloat(step) / 0.5)); clickAge += CGFloat(step); captionAge += CGFloat(step)
    let i = path.lastIndex { $0.0 <= now } ?? 0
    if i + 1 < path.count { let (t0, a) = path[i], (t1, b) = path[i + 1], u = ease(CGFloat((now - t0) / max(0.001, t1 - t0))), from = a(), to = b(); if !grabbing || true { cursor = CGPoint(x: mix(from.x, to.x, u), y: mix(from.y, to.y, u)) } }
    if grabbing { pane = shape == .pill ? CGPoint(x: cursor.x - 60, y: cursor.y - 19) : CGPoint(x: cursor.x - 44, y: cursor.y - 20) }
    tag = hovering ? house.cats.firstIndex { $0.id == "a" }.flatMap { house.label(at: CGPoint(x: house.cats[$0].x, y: house.cats[$0].y - 11)) } : nil
    if !only.isEmpty, !only.contains(where: { abs($0 - now) < step / 2 }) { continue }

    let c = CGContext(data: nil, width: Int(W * k), height: Int(H * k), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: H * k); c.scaleBy(x: k, y: -k)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    let clock = Int(now / 0.1)
    if dark < 1 { scene(false, clock: clock, in: c) }
    if dark > 0 { c.saveGState(); c.setAlpha(ease(dark)); c.beginTransparencyLayer(auxiliaryInfo: nil); scene(true, clock: clock, in: c); c.endTransparencyLayer(); c.restoreGState() }
    // 설명 한 줄
    let words = NSAttributedString(string: caption, attributes: [.font: NSFont.systemFont(ofSize: 17, weight: .bold), .foregroundColor: NSColor.white]), box = words.size(), rise = ease(captionAge / 0.25)
    if captionAge < 5 { let r = CGRect(x: W / 2 - box.width / 2 - 16, y: H - 47 + (1 - rise) * 6, width: box.width + 32, height: 34); c.saveGState(); c.setAlpha(rise); c.setFillColor(CGColor(srgbRed: 0.09, green: 0.1, blue: 0.14, alpha: 0.88)); c.addPath(rounded(r, 17)); c.fillPath(); words.draw(at: CGPoint(x: r.minX + 16, y: r.midY - box.height / 2)); c.restoreGState() }
    drawCursor(in: c)
    let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out + String(format: "/f%03d.png", frame)) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
}
