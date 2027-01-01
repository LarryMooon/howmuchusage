import CoreGraphics
import Foundation

extension CatHouse {
    static let tints: [Provider: UInt32] = [.claude: 0xFF9440, .codex: 0x4FAEF2, .antigravity: 0xB08CFF]

    private static func isNight(_ date: Date, _ calendar: Calendar) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour < 7 || hour >= 19
    }

    /// Everything, with y growing downward. `scale` is pixels per point.
    public func draw(in c: CGContext, theme: HouseTheme, scale: CGFloat, date: Date = Date(), calendar: Calendar = .current) {
        drawRoom(in: c, theme: theme, scale: scale, date: date, calendar: calendar)
        drawCats(in: c, theme: theme, scale: scale, date: date, calendar: calendar)
    }

    /// The part that changes once a minute.
    public func drawRoom(in c: CGContext, theme: HouseTheme, scale: CGFloat, date: Date = Date(), calendar: Calendar = .current) {
        let now = calendar.dateComponents([.hour, .minute], from: date), hour = now.hour ?? 12, minute = now.minute ?? 0
        HouseRoom.place(.room, theme: theme, night: Self.isNight(date, calendar), scale: scale, in: c)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

        // The wall clock tells the time.
        let turn = 2 * CGFloat.pi, long = CGFloat(minute) / 60 * turn, short = (CGFloat(hour % 12) + CGFloat(minute) / 60) / 12 * turn
        c.setStrokeColor(theme.tone(theme.line ? 0.5 : 0.6)); c.setLineCap(.round)
        for (angle, length, width) in [(short, 3.2, 1), (long, 4.8, 0.7)] as [(CGFloat, CGFloat, CGFloat)] {
            c.setLineWidth(width); c.move(to: p(204, 21)); c.addLine(to: p(204 + sin(angle) * length, 21 - cos(angle) * length)); c.strokePath()
        }
    }

    /// The part that moves, drawn the plain way.
    public func drawCats(in c: CGContext, theme: HouseTheme, scale: CGFloat, date: Date = Date(), calendar: Calendar = .current) {
        for sprite in sprites(theme: theme, scale: scale, date: date, calendar: calendar) {
            c.saveGState()
            c.setAlpha(sprite.alpha); c.concatenate(sprite.transform)
            c.translateBy(x: sprite.frame.minX, y: sprite.frame.maxY); c.scaleBy(x: 1, y: -1)
            c.draw(sprite.image, in: CGRect(origin: .zero, size: sprite.frame.size))
            c.restoreGState()
        }
    }

    /// Lets go of the kept pictures; they are drawn again when needed.
    public static func forgetPictures() { HousePicture.forget() }

    /// Everybody sleeps and nothing rolls: half the frames will do.
    public var isQuiet: Bool {
        laser == nil && props.isEmpty && yarn.lift == 0 && abs(yarn.v) < 0.5 && abs(pom.v) < 0.5 && mouse.lift == 0
            && cats.allSatisfy { $0.asleep && $0.blend >= 1 && $0.emote == nil && $0.nook == nil }
    }

    /// The part that moves, one picture for each thing, back to front. The
    /// pictures repeat, so a screen only has to move them.
    public func sprites(theme: HouseTheme, scale: CGFloat, date: Date = Date(), calendar: Calendar = .current) -> [HouseSprite] {
        let night = Self.isNight(date, calendar), line = theme.line
        var items: [(depth: CGFloat, sprite: HouseSprite)] = []
        func put(_ depth: CGFloat, _ id: String, _ look: HousePicture.Look, _ frame: CGRect, at transform: CGAffineTransform = .identity, alpha: CGFloat = 1,
                 density: CGFloat = 1, draw: (CGContext) -> Void) {
            guard alpha > 0.01, let image = HousePicture.of(look, theme: theme, frame: frame, scale: scale * density, draw: draw) else { return }
            items.append((depth, HouseSprite(id: id, image: image, frame: frame, transform: transform, alpha: min(1, alpha))))
        }
        func move(_ x: CGFloat, _ y: CGFloat) -> CGAffineTransform { CGAffineTransform(translationX: x, y: y) }

        for (piece, id, depth) in [(HouseRoom.Piece.basket, "basket", 150), (.box, "box", 186.5)] as [(HouseRoom.Piece, String, CGFloat)] {
            guard let (image, frame) = HouseRoom.picture(piece, theme: theme, night: night, scale: scale) else { continue }
            items.append((depth, HouseSprite(id: id, image: image, frame: frame, transform: .identity, alpha: 1)))
        }

        // The lamps shine on the furniture, not over the cats.
        if theme.dark != lampPulled {
            put(-3, "lamp", .lamp, CGRect(x: -45, y: -36, width: 126, height: 150)) { c in
                let shade = CGMutablePath(); shade.addLines(between: [CGPoint(x: 10.8, y: 14.4), CGPoint(x: 23.8, y: 14.4), CGPoint(x: 28.8, y: 31.6), CGPoint(x: 5.8, y: 31.6)]); shade.closeSubpath()
                HouseLight.glow(c, at: CGPoint(x: 17.3, y: 30), radius: 62, theme.dark ? 0.34 : 0.3)
                // Down onto the sofa.
                let cone = CGMutablePath(); cone.addLines(between: [CGPoint(x: 6, y: 32), CGPoint(x: 28.6, y: 32), CGPoint(x: 66, y: 112), CGPoint(x: -30, y: 112)]); cone.closeSubpath()
                HouseLight.glow(c, at: CGPoint(x: 17.3, y: 32), radius: 78, 0.2, inside: cone)
                c.setFillColor(HouseLight.warm(theme.dark ? 0.62 : 0.75, 0xFFD389)); c.addPath(shade); c.fillPath()
            }
        }
        if theme.dark {
            // Pictures are kept, so the lights change in small steps.
            func breath(_ speed: CGFloat, _ phase: CGFloat) -> CGFloat { ((sin(time * speed + phase) + 1) * 10).rounded() / 20 }
            for group in 0..<3 {
                put(-2, "fairy lights \(group)", .fairy(group), CGRect(x: 62, y: -4, width: 172, height: 34), alpha: 0.45 + 0.55 * breath(1.1, CGFloat(group) * 2.1)) { c in
                    for (i, bulb) in HouseLight.bulbs.enumerated() where i % 3 == group {
                        HouseLight.glow(c, at: bulb, radius: 8, 0.5)
                        c.setFillColor(HouseLight.warm(1, 0xFFE2A8)); c.fillEllipse(in: CGRect(x: bulb.x - 1.15, y: bulb.y - 1.3, width: 2.3, height: 2.8))
                    }
                }
            }
            put(-2, "candle", .candle, CGRect(x: 84.6, y: 38, width: 48, height: 48), alpha: 0.78 + 0.22 * breath(7.3, sin(time * 2.7) * 2)) { c in
                HouseLight.glow(c, at: CGPoint(x: 108.6, y: 62), radius: 23, 0.42)
            }
            let flicker = 1 + 0.16 * (breath(8.1, 0) - 0.5)
            put(-1.9, "flame", .flame, CGRect(x: -2.4, y: -6, width: 4.8, height: 7), at: move(108.6, 66.8).scaledBy(x: 2 - flicker, y: flicker)) { c in
                let flame = CGMutablePath(); flame.move(to: CGPoint(x: 0, y: -5.4))
                flame.addQuadCurve(to: CGPoint(x: 0, y: 0.4), control: CGPoint(x: 3.4, y: -0.6)); flame.addQuadCurve(to: CGPoint(x: 0, y: -5.4), control: CGPoint(x: -3.4, y: -0.6))
                c.setFillColor(HouseLight.warm(1, 0xFFDC8F)); c.addPath(flame); c.fillPath()
            }
            put(149, "mushroom", .mushroom, CGRect(x: 180, y: 92, width: 60, height: 60), alpha: 0.8 + 0.2 * breath(0.7, 1)) { c in
                HouseLight.glow(c, at: CGPoint(x: 210, y: 124), radius: 29, 0.36, 0xFFA873)
                let cap = CGMutablePath(); cap.move(to: CGPoint(x: 199.6, y: 128)); cap.addCurve(to: CGPoint(x: 220.4, y: 128), control1: CGPoint(x: 200.6, y: 113), control2: CGPoint(x: 219.4, y: 113))
                cap.addQuadCurve(to: CGPoint(x: 199.6, y: 128), control: CGPoint(x: 210, y: 131.4)); cap.closeSubpath()
                c.setFillColor(HouseLight.warm(1, 0xFFBE8A)); c.addPath(cap); c.fillPath()
                for (x, y, r) in [(205.4, 123.4, 1.5), (211.4, 120, 1.7), (215.6, 125, 1.2)] as [(CGFloat, CGFloat, CGFloat)] { Props.dot(CGPoint(x: x, y: y), r, 0xFFF0DC, in: c) }
            }
        }

        // The pompom under the middle shelf.
        let swing = (pom.x * 4).rounded() / 4
        put(-1, "pompom", .pompom(swing), CGRect(x: 240, y: 64, width: 44, height: 23)) { c in
            c.setLineCap(.round); c.setLineWidth(0.7); c.setStrokeColor(theme.tone(line ? 0.4 : 0.34))
            c.move(to: CGPoint(x: 262, y: 65.6)); c.addQuadCurve(to: CGPoint(x: 262 + swing, y: 80), control: CGPoint(x: 262 + swing * 0.2, y: 73)); c.strokePath()
            c.setFillColor(theme.tone(line ? 0.55 : 0.5)); c.fillEllipse(in: CGRect(x: 259.2 + swing, y: 79.4, width: 5.6, height: 5.6))
        }
        // In the arms of a cat it lies on top of it.
        let held = cats.first { $0.act == .hug }.map { $0.depth + 0.01 }
        put(held ?? 181, "yarn end", .yarnEnd, CGRect(x: 0, y: 1, width: 24, height: 8), at: move(yarn.x, 180 - yarn.lift).scaledBy(x: abs(yarn.end) < 0.05 ? 0.05 : yarn.end, y: 1)) { c in
            c.setLineCap(.round); c.setLineWidth(0.8); c.setStrokeColor(theme.tone(line ? 0.4 : 0.36))
            c.move(to: CGPoint(x: 3, y: 3.4)); c.addQuadCurve(to: CGPoint(x: 21, y: 3), control: CGPoint(x: 14, y: 8)); c.strokePath()
        }
        put((held ?? 181) + 0.01, "yarn", .yarn, CGRect(x: -6, y: -6, width: 12, height: 12), at: move(yarn.x, 180 - yarn.lift).rotated(by: yarn.angle)) { c in
            let ball = CGRect(x: -4.6, y: -4.6, width: 9.2, height: 9.2)
            c.setFillColor(theme.tone(line ? 0 : 0.42)); c.fillEllipse(in: ball)
            c.setStrokeColor(theme.tone(line ? 0.4 : 0.2)); c.setLineCap(.round)
            if line { c.setLineWidth(0.9); c.strokeEllipse(in: ball) }
            c.setLineWidth(0.55)
            for d in [-1.8, 0.2, 2.2] as [CGFloat] { c.move(to: CGPoint(x: -3.4, y: d)); c.addQuadCurve(to: CGPoint(x: 3.4, y: d), control: CGPoint(x: 0, y: d * 1.5 - 1.6)) }
            c.strokePath()
        }
        put(184.5, "mouse", .mouse, CGRect(x: -8, y: -9, width: 22, height: 13), at: move(mouse.x, 185.4 - mouse.lift)) { c in
            c.setLineCap(.round); c.setLineWidth(0.9); c.setStrokeColor(theme.tone(line ? 0.45 : 0.4))
            c.move(to: CGPoint(x: 6, y: -0.2)); c.addQuadCurve(to: CGPoint(x: 12.6, y: -2.4), control: CGPoint(x: 11, y: 2.2)); c.strokePath()
            let body = CGMutablePath()
            body.move(to: CGPoint(x: -6, y: 0)); body.addQuadCurve(to: CGPoint(x: 6, y: 0), control: CGPoint(x: -3.4, y: -7.4)); body.closeSubpath()
            body.addEllipse(in: CGRect(x: -4.1, y: -6.1, width: 3, height: 3))
            c.setFillColor(theme.tone(line ? 0 : 0.42)); c.addPath(body); c.fillPath()
            if line { c.addPath(body); c.strokePath() }
            c.setFillColor(theme.tone(line ? 0.6 : 0.1)); c.fillEllipse(in: CGRect(x: -4.9, y: -2.5, width: 0.9, height: 0.9))
        }
        for prop in props {
            let tint = Runners.color(Self.tints[prop.provider] ?? 0xFF9440), id = prop.owner + " " + prop.ride.rawValue, s = prop.size
            let at = move(prop.x, prop.y - prop.lift).rotated(by: prop.tilt).scaledBy(x: s * (prop.way < 0 ? -1 : 1), y: s), depth = prop.y
            let edge = line ? theme.contour : theme.tone(theme.dark ? 0.12 : 0.05)
            func shape(_ c: CGContext, _ path: CGPath, _ color: CGColor, _ width: CGFloat = 1.3) {
                c.setLineJoin(.round); c.setLineWidth(width * (line ? 1 : 0.6)); c.setStrokeColor(edge)
                c.setFillColor(color); c.addPath(path); c.drawPath(using: .fillStroke)
            }
            func block(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
                CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
            }
            let body = line ? theme.fur : theme.tone(theme.dark ? 0.62 : 0.4), shade = theme.tone(theme.dark ? 0.44 : line ? 0.2 : 0.55)
            switch prop.ride {
            case .vacuum:
                put(depth - 0.02, id, .prop(prop.ride, prop.provider, 0), CGRect(x: -22, y: -10, width: 44, height: 13), at: at) { c in
                    shape(c, block(-19, -6.4, 38, 6.8, 3.2), shade); shape(c, CGPath(ellipseIn: CGRect(x: -19, y: -9, width: 38, height: 6.4), transform: nil), body)
                    c.setFillColor(tint); c.fillEllipse(in: CGRect(x: 10, y: -7, width: 4, height: 1.9)); c.fill(CGRect(x: 14, y: -3.6, width: 3, height: 1.2))
                }
            case .basket:
                put(depth - 0.02, id + " back", .prop(prop.ride, prop.provider, 0), CGRect(x: -23, y: -17, width: 46, height: 19), at: at) { c in
                    shape(c, CGPath(ellipseIn: CGRect(x: -19, y: -14.4, width: 38, height: 7), transform: nil), shade)
                }
                put(depth + 0.02, id, .prop(prop.ride, prop.provider, 1), CGRect(x: -23, y: -17, width: 46, height: 19), at: at) { c in
                    let front = CGMutablePath(); front.move(to: CGPoint(x: -19.4, y: -11)); front.addQuadCurve(to: CGPoint(x: 19.4, y: -11), control: CGPoint(x: 0, y: -5.4))
                    front.addLine(to: CGPoint(x: 15.6, y: -0.6)); front.addQuadCurve(to: CGPoint(x: -15.6, y: -0.6), control: CGPoint(x: 0, y: 2)); front.closeSubpath()
                    shape(c, front, body)
                    c.saveGState(); c.addPath(front); c.clip(); c.setStrokeColor(theme.tone(line ? 0.3 : theme.dark ? 0.4 : 0.6)); c.setLineWidth(0.7)
                    for k in -5...5 { let x = CGFloat(k) * 4.2; c.move(to: CGPoint(x: x, y: -10)); c.addLine(to: CGPoint(x: x * 0.86, y: 2)) }
                    for y in [-5.6, -2.4] as [CGFloat] { c.move(to: CGPoint(x: -19, y: y - 1.6)); c.addQuadCurve(to: CGPoint(x: 19, y: y - 1.6), control: CGPoint(x: 0, y: y + 2.4)) }
                    c.strokePath(); c.restoreGState()
                    // A cloth over the rim.
                    let cloth = CGMutablePath(); cloth.move(to: CGPoint(x: 3, y: -8.6)); cloth.addQuadCurve(to: CGPoint(x: 14.6, y: -10.2), control: CGPoint(x: 9, y: -8.8))
                    cloth.addLine(to: CGPoint(x: 12.4, y: -3.4)); cloth.addLine(to: CGPoint(x: 7.4, y: -1.6)); cloth.closeSubpath(); shape(c, cloth, tint, 1)
                }
            case .balloon:
                put(302, id, .prop(prop.ride, prop.provider, 0), CGRect(x: -14, y: -80, width: 28, height: 50), at: at, alpha: 1 - max(0, (prop.alone ?? 0) - 3) / 2) { c in
                    c.setStrokeColor(theme.tone(0.7)); c.setLineWidth(0.7); c.setLineCap(.round)
                    c.move(to: CGPoint(x: 5, y: -34)); c.addQuadCurve(to: CGPoint(x: 0, y: -55), control: CGPoint(x: -4, y: -44)); c.strokePath()
                    let skin = CGMutablePath(); skin.addEllipse(in: CGRect(x: -9.6, y: -77, width: 19.2, height: 21)); shape(c, skin, tint)
                    shape(c, { let q = CGMutablePath(); q.addLines(between: [CGPoint(x: 0, y: -56.4), CGPoint(x: -2.2, y: -53.2), CGPoint(x: 2.2, y: -53.2)]); q.closeSubpath(); return q }(), tint, 0.9)
                    c.setStrokeColor(Runners.color(0xFFFFFF, 0.75)); c.setLineWidth(1.5); c.addArc(center: CGPoint(x: 0, y: -66.5), radius: 6.2, startAngle: .pi * 1.05, endAngle: .pi * 1.42, clockwise: false); c.strokePath()
                }
            case .gift:
                let open = prop.alone != nil, fade = 1 - max(0, (prop.alone ?? 0) - 1.7) / 0.6
                put(depth + 0.02, id, .prop(prop.ride, prop.provider, open ? 1 : 0), CGRect(x: -20, y: -36, width: 40, height: 38), at: at, alpha: fade) { c in
                    if open { shape(c, CGPath(ellipseIn: CGRect(x: -13, y: -21.6, width: 26, height: 5), transform: nil), shade) }
                    shape(c, block(-14, -19, 28, 19, 2), body); c.setFillColor(tint); c.fill(CGRect(x: -2.4, y: -18.4, width: 4.8, height: 17.8))
                    guard !open else { return }
                    shape(c, block(-16, -23.6, 32, 6.4, 1.8), body); c.setFillColor(tint); c.fill(CGRect(x: -2.4, y: -23, width: 4.8, height: 5.2))
                    for side in [-1, 1] as [CGFloat] {
                        let loop = CGMutablePath(); loop.move(to: CGPoint(x: 0, y: -23.8)); loop.addCurve(to: CGPoint(x: 0, y: -23.8), control1: CGPoint(x: side * 13, y: -37), control2: CGPoint(x: side * 15, y: -22))
                        shape(c, loop, tint, 1)
                    }
                }
                if let alone = prop.alone, alone < 0.9 {
                    // The lid, on its way.
                    let u = alone / 0.9
                    put(302, id + " lid", .prop(prop.ride, prop.provider, 2), CGRect(x: -20, y: -8, width: 40, height: 12),
                        at: move(prop.x - prop.way * u * 34, prop.y - 21 * s - sin(u * 2.4) * 40).rotated(by: -prop.way * u * 5).scaledBy(x: s, y: s), alpha: (1 - u) * 2) { c in
                        shape(c, block(-16, -3.2, 32, 6.4, 1.8), body); c.setFillColor(tint); c.fill(CGRect(x: -2.4, y: -2.6, width: 4.8, height: 5.2))
                    }
                    for k in 0..<7 {
                        let a = CGFloat(k) * 0.9 - 0.4, r = 12 + u * 30
                        put(303, id + " confetti \(k)", .confetti(k % 3, prop.provider), CGRect(x: -2, y: -2, width: 4, height: 4),
                            at: move(prop.x + cos(a * 1.1 - 1.6) * r, prop.y - 20 * s - r * 0.9 * abs(sin(a)) + u * u * 34).rotated(by: u * 9 + a), alpha: (1 - u) * 2) { c in
                            c.setFillColor([tint, Runners.color(0xFFC83D), Runners.color(0xFF6F86)][k % 3]); c.fill(CGRect(x: -1.5, y: -0.9, width: 3, height: 1.8))
                        }
                    }
                }
            }
        }
        if let laser {
            // A laser shines on whatever is in the way.
            let pulse = 1 + 0.25 * sin(time * 18)
            put(400, "laser", .laser, CGRect(x: -7, y: -7, width: 14, height: 14), at: move(laser.point.x, laser.point.y).scaledBy(x: pulse, y: pulse), alpha: laser.left * 2) { c in
                Props.dot(.zero, 4.6, 0xFF3B4E, alpha: 0.22, in: c); Props.dot(.zero, 2, 0xFF3B4E, in: c)
            }
        }

        for cat in cats {
            var art = CatArt(kind: cat.kind, coat: cat.coat, tint: Self.tints[cat.provider] ?? 0xFF9440, theme: theme, headScale: cat.headScale)
            art.eyesShut = cat.asleep || cat.blink < 0 || (cat.act == .knead && !cat.isKitten)
            // Kept pictures need few different looks.
            let gaze = cat.act == .sit || cat.act == .loaf ? Int((cat.gaze * 1.5).rounded()) : 0
            art.gaze = CGFloat(gaze) / 1.5
            func look(_ act: CatAct, _ moment: Int, nook: Int = 0) -> HousePicture.Look {
                .cat(cat.kind, cat.coat, art.tint, head: cat.headScale, act, moment, shut: art.eyesShut, gaze: gaze, nook: nook)
            }
            if let nook = cat.nook {
                // Only the face, rising from below the rim.
                let cube = nook == .cube, sway = (sin(time * 0.6) * 6).rounded(), rise = (cat.rise * 14).rounded()
                let frame = cube ? CGRect(x: 270, y: 98, width: 23, height: 24) : CGRect(x: 260, y: 140, width: 46, height: 27)
                let seen = (Int(sway) + 8) * 100 + Int(rise) * 2 + (cat.right ? 1 : 0)
                put(cat.depth, cat.id, look(.sit, cube ? 0 : 1, nook: seen + 1), frame) { c in
                    let size = cat.size * 1.04, x = cube ? 281 : 283 as CGFloat, y = (cube ? 125 : 174) - 10.5 * rise / 14, pose = CatPose.at(.sit, 0)
                    if cube { c.addEllipse(in: CGRect(x: 270.9, y: 98.8, width: 21.2, height: 22.4)); c.clip() }
                    c.clip(to: CGRect(x: x - 7.4 * size, y: y - 12 * size, width: 14.8 * size, height: 18 * size))
                    c.translateBy(x: x + sway / 5, y: y); c.scaleBy(x: cat.right ? size : -size, y: size); c.translateBy(x: -pose.head.x, y: -pose.head.y)
                    art.draw(pose, in: c)
                }
            } else {
                if cat.layer == nil {
                    let r = 12.5 * cat.size * cat.scale * (1 - min(0.5, cat.lift / 60))
                    put(cat.depth, cat.id + " shadow", .shadow, CGRect(x: -14, y: 0, width: 28, height: 3), at: move(cat.x, cat.y - 1.2).scaledBy(x: r / 14, y: 1)) { c in
                        c.setFillColor(theme.tone(line ? 0.1 : theme.dark ? 0 : 0.14, alpha: line ? 1 : 0.5)); c.fillEllipse(in: CGRect(x: -14, y: 0, width: 28, height: 3))
                    }
                }
                let size = cat.size * max(0.01, cat.scale)
                var place = move(cat.x, cat.y - cat.lift).scaledBy(x: (cat.face < 0 ? -1 : 1) * max(0.28, abs(cat.face)) * size, y: size)
                if cat.rotation != 0 { place = place.translatedBy(x: 0, y: -8).rotated(by: cat.rotation).translatedBy(x: 0, y: 8) }
                place = place.translatedBy(x: -19, y: -Runners.ground)
                // Loops repeat, so each of their moments is drawn once. A change
                // from one act to the next passes through a few halfway poses,
                // which repeat too.
                let count = Self.moments(cat.act), moment = Int(((cat.u - cat.u.rounded(.down)) * CGFloat(count)).rounded()) % count
                let frame = CGRect(x: -3, y: -13, width: 47, height: 38)
                if cat.blend < 1, let old = cat.blendAct {
                    let step = min(2, Int(cat.blend * 3)), t = (CGFloat(step) + 0.5) / 3
                    put(cat.depth, cat.id, look(cat.act, step, nook: -1 - Self.order(old)), frame, at: place, density: cat.size) { c in
                        art.draw(.mix(CatPose.at(old, 0), CatPose.at(cat.act, 0), t * t * (3 - 2 * t)), in: c)
                    }
                } else {
                    put(cat.depth, cat.id, look(cat.act, moment), frame, at: place, density: cat.size) { c in art.draw(CatPose.at(cat.act, CGFloat(moment) / CGFloat(count)), in: c) }
                }
            }

            // Hearts, stars, snores: above everything, never mirrored.
            let top = CGPoint(x: cat.x + (cat.right ? 9 : -9) * cat.size, y: cat.y - cat.lift - (cat.nook != nil ? 26 : 20) * cat.size)
            let small = CGRect(x: -7, y: -7, width: 14, height: 14)
            if let (emote, age) = cat.emote {
                put(300, cat.id + " emote", .emote(emote), small, at: move(top.x, top.y - age * 8).scaledBy(x: cat.size, y: cat.size), alpha: emote == .star ? 1 : 1 - age / 1.4) { c in
                    switch emote {
                    case .heart: Props.heart(.zero, 2.6, alpha: 1, in: c)
                    case .star: Props.star(.zero, 3, in: c)
                    case .exclaim: Props.exclaim(.zero, theme.tone(0.95), in: c)
                    }
                }
            }
            if cat.asleep, !cat.isKitten {
                let u = (time / 3.4 + CGFloat(Self.hash(cat.id) % 100) / 100).truncatingRemainder(dividingBy: 1), s = (2 + u * 1.1) / 2.5
                put(300, cat.id + " snore", .snore, CGRect(x: -3, y: -3, width: 6, height: 6), at: move(top.x + u * 5, top.y + 6 - u * 9).scaledBy(x: s, y: s), alpha: 0.75 * sin(u * .pi)) { c in
                    Props.snore(.zero, 2.5, theme.tone(1), in: c)
                }
            }
            if cat.state == .waiting, !cat.isKitten {
                // Needs an answer from you.
                put(301, cat.id + " asks", .question(cat.provider), small, at: move(top.x, top.y - 3 + sin(time * 5) * 0.8)) { c in
                    c.setFillColor(Runners.color(Self.tints[cat.provider] ?? 0xFF9440))
                    c.addPath(CGPath(roundedRect: CGRect(x: -5, y: -6, width: 10, height: 11), cornerWidth: 5, cornerHeight: 5, transform: nil)); c.fillPath()
                    Props.question(CGPoint(x: -0.2, y: -3.6), 0xFFFFFF, in: c)
                }
            }
        }
        return items.enumerated().sorted { ($0.element.depth, $0.offset) < ($1.element.depth, $1.offset) }.map(\.element.sprite)
    }

    private static let acts = Dictionary(uniqueKeysWithValues: CatAct.allCases.enumerated().map { ($1, $0) })
    private static func order(_ act: CatAct) -> Int { acts[act] ?? 0 }

    /// How many pictures a loop is kept in.
    static func moments(_ act: CatAct) -> Int {
        switch act {
        case .walk: return 24
        case .run, .leap: return 20
        case .hug: return 30
        case .shake, .scratchEar, .crouch: return 10
        default: return 16
        }
    }
}

/// One thing in the house: a picture and where it goes.
public struct HouseSprite {
    public let id: String
    public let image: CGImage
    /// Where the picture lies in its own space, y growing downward.
    public let frame: CGRect
    /// From there into the house.
    public let transform: CGAffineTransform
    public let alpha: CGFloat
}

/// The pictures drawn so far.
enum HousePicture {
    enum Look: Hashable {
        case pompom(CGFloat), yarn, yarnEnd, mouse, laser, shadow, snore
        case lamp, fairy(Int), candle, flame, mushroom
        case prop(CatHouse.Ride, Provider, Int), confetti(Int, Provider)
        case emote(CatHouse.Emote), question(Provider)
        case cat(RunnerKind, CatCoat, UInt32, head: CGFloat, CatAct, Int, shut: Bool, gaze: Int, nook: Int)
    }

    private struct Key: Hashable { let look: Look, theme: HouseTheme, scale: CGFloat }
    private static let lock = NSLock()
    /// Two shelves: when the first is full it becomes the second, and what
    /// is still used moves up again. At most about 45 MB.
    nonisolated(unsafe) private static var pictures: [Key: CGImage] = [:]
    nonisolated(unsafe) private static var older: [Key: CGImage] = [:]
    private static let shelf = 420

    static func forget() { lock.lock(); pictures.removeAll(); older.removeAll(); lock.unlock() }

    static func of(_ look: Look, theme: HouseTheme, frame: CGRect, scale: CGFloat, draw: (CGContext) -> Void) -> CGImage? {
        let key = Key(look: look, theme: theme, scale: scale)
        lock.lock(); defer { lock.unlock() }
        func keep(_ image: CGImage) {
            if pictures.count >= shelf { older = pictures; pictures.removeAll(keepingCapacity: true) }
            pictures[key] = image
        }
        if let image = pictures[key] { return image }
        if let image = older[key] { keep(image); return image }
        guard let c = HouseBitmap.make(width: Int((frame.width * scale).rounded(.up)), height: Int((frame.height * scale).rounded(.up))) else { return nil }
        c.scaleBy(x: CGFloat(c.width) / frame.width, y: CGFloat(c.height) / frame.height)
        c.translateBy(x: 0, y: frame.height); c.scaleBy(x: 1, y: -1); c.translateBy(x: -frame.minX, y: -frame.minY)
        draw(c)
        guard let image = c.makeImage() else { return nil }
        keep(image)
        return image
    }
}
