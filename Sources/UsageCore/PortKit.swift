import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The cat house for other platforms: every pose as pictures on a sheet, the
/// furniture and toys as pictures, and places, speeds and sizes as numbers.
/// Made from the code the app draws with, so a port copies pictures instead of
/// drawing code and stays the same animal. See docs/PORTING.md.
public enum PortKit {
    /// Pixels for one point of the 320 × 190 room.
    static let scale: CGFloat = 2
    static let columns = 24
    /// What a sheet's cell shows, in the units cats are drawn in.
    static let cell = CGRect(x: -3, y: -13, width: 47, height: 38)
    static let adult: CGFloat = 1.24, kitten: CGFloat = 0.72

    /// Acts in the order of the sheets. A leap uses the run's pictures.
    static let acts: [(name: String, act: CatAct, shut: Bool)] = CatAct.allCases.filter { $0 != .leap }.map { ($0.rawValue, $0, $0 == .sleep) }
        + [("sit.blink", .sit, true), ("loaf.blink", .loaf, true), ("walk.blink", .walk, true), ("knead.blink", .knead, true)]

    public static func write(to folder: URL, version: String, looks: [(name: String, dark: Bool, look: RunnerLook)] = [
        ("dark-line", true, .line), ("dark-silhouette", true, .silhouette), ("light-line", false, .line), ("light-silhouette", false, .silhouette)
    ]) throws {
        var sheets: [String: Any] = [:], pieces: [String: Any] = [:], next = 0
        for (name, act, _) in acts {
            let count = CatHouse.moments(act)
            var entry: [String: Any] = ["first": next, "count": count]
            switch act {
            case .walk: entry["roomPointsPerLoopPerSize"] = number(CatPose.walkStride)
            case .run: entry["roomPointsPerLoopPerSize"] = number(CatPose.runStride)
            default: entry["seconds"] = number(CatPose.period(act))
            }
            sheets[name] = entry; next += count
        }
        for (name, dark, look) in looks {
            let theme = HouseTheme(dark: dark, look: look), root = folder.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: root.appendingPathComponent("cats", isDirectory: true), withIntermediateDirectories: true)
            for kind in RunnerKind.allCases { for coat in CatCoat.allCases { for provider in Provider.allCases { for small in [false, true] {
                let file = "cats/\(kind.rawValue)-\(coatName(coat))-\(provider.rawValue)\(small ? "-kitten" : "").png"
                try save(sheet(kind, coat, provider, theme, small: small, count: next), to: root.appendingPathComponent(file))
            } } } }
            pieces[name] = try writePieces(theme, to: root)
            for n in 0..<3 { try writeScene(n, theme, look: name, to: root) }
        }
        try write([
            "version": version,
            "room": ["width": number(CatHouse.size.width), "height": number(CatHouse.size.height), "pixelsPerPoint": number(scale)],
            "sheet": ["columns": columns, "cellUnits": rect(cell), "foot": [19, number(Runners.ground)], "turnsAroundAboveFoot": 8,
                      "adult": ["size": number(adult), "cellPixels": cellPixels(adult)], "kitten": ["size": number(kitten), "cellPixels": cellPixels(kitten)]],
            "acts": sheets, "aliases": ["leap": "run"],
            "looks": looks.map(\.name), "kinds": RunnerKind.allCases.map(\.rawValue), "coats": CatCoat.allCases.map(coatName), "providers": Provider.allCases.map(\.rawValue),
            "tints": Dictionary(uniqueKeysWithValues: CatHouse.tints.map { ($0.key.rawValue, String(format: "#%06X", $0.value)) }),
            "backgrounds": Dictionary(uniqueKeysWithValues: looks.map { ($0.name, String(format: "#%06X", HouseTheme(dark: $0.dark, look: $0.look).background)) }),
            "pieces": pieces, "house": CatHouse.numbers
        ], to: folder.appendingPathComponent("kit.json"))
    }

    // MARK: Cats

    static func coatName(_ coat: CatCoat) -> String { String(describing: coat) }
    private static func cellPixels(_ size: CGFloat) -> [Int] { [Int((cell.width * scale * size).rounded(.up)), Int((cell.height * scale * size).rounded(.up))] }

    private static func sheet(_ kind: RunnerKind, _ coat: CatCoat, _ provider: Provider, _ theme: HouseTheme, small: Bool, count: Int) throws -> CGImage {
        let pixels = cellPixels(small ? kitten : adult), rows = (count + columns - 1) / columns
        guard let c = bitmap(pixels[0] * columns, pixels[1] * rows) else { throw CocoaError(.fileWriteUnknown) }
        var index = 0
        for (_, act, shut) in acts {
            let moments = CatHouse.moments(act)
            for moment in 0..<moments {
                let x = CGFloat(index % columns * pixels[0]), y = CGFloat((rows - 1 - index / columns) * pixels[1])
                c.saveGState()
                c.clip(to: CGRect(x: x, y: y, width: CGFloat(pixels[0]), height: CGFloat(pixels[1])))
                c.translateBy(x: x, y: y + CGFloat(pixels[1])); c.scaleBy(x: CGFloat(pixels[0]) / cell.width, y: -CGFloat(pixels[1]) / cell.height)
                c.translateBy(x: -cell.minX, y: -cell.minY)
                var art = CatArt(kind: kind, coat: coat, tint: CatHouse.tints[provider] ?? 0, theme: theme, headScale: small ? 1.2 : 1)
                art.eyesShut = shut
                art.draw(CatPose.at(act, CGFloat(moment) / CGFloat(moments)), in: c)
                c.restoreGState()
                index += 1
            }
        }
        guard let image = c.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return image
    }

    // MARK: Furniture, toys, lamps, marks

    /// A piece's name from its layer's: "x balloon" of any owner is a balloon.
    private static func pieceName(_ sprite: HouseSprite, provider: Provider?) -> String {
        let words = sprite.id.hasPrefix("x ") ? String(sprite.id.dropFirst(2)) : sprite.id, name = words.replacingOccurrences(of: " ", with: "-")
        return provider.map { name + "-" + $0.rawValue } ?? name
    }

    private static func writePieces(_ theme: HouseTheme, to root: URL) throws -> [String: Any] {
        var list: [String: Any] = [:]
        func add(_ name: String, _ image: CGImage, _ frame: CGRect, depth: CGFloat? = nil, placed: Bool) throws {
            guard list[name] == nil else { return }
            try save(image, to: root.appendingPathComponent(name + ".png"))
            // Fixed pieces lie in the room; the others around the point they are at.
            var entry: [String: Any] = ["frame": rect(frame), "around": placed ? "room" : "point"]
            if let depth { entry["depth"] = number(depth) }
            list[name] = entry
        }
        for night in [false, true] {
            guard let (image, frame) = HouseRoom.picture(.room, theme: theme, night: night, scale: scale) else { continue }
            try add(night && !theme.dark ? "room-night" : "room", image, frame, placed: true)
        }
        var house = CatHouse(seed: 1)
        house.cats = []
        if !theme.dark { house.tap(at: CGPoint(x: 17, y: 24)) }
        let fixed: Set<String> = ["basket", "box", "pompom", "lamp", "candle", "mushroom", "fairy lights 0", "fairy lights 1", "fairy lights 2"]
        for sprite in house.sprites(theme: theme, scale: scale) { try add(pieceName(sprite, provider: nil), sprite.image, sprite.frame, placed: fixed.contains(sprite.id)) }
        house.tap(at: CGPoint(x: 160, y: 170))
        for sprite in house.sprites(theme: theme, scale: scale) where sprite.id == "laser" { try add("laser", sprite.image, sprite.frame, placed: false) }

        for provider in Provider.allCases {
            for ride in CatHouse.Ride.allCases { for alone in [nil, 0.2] as [CGFloat?] {
                var house = CatHouse(seed: 1)
                house.props = [.init(ride: ride, owner: "x", provider: provider, size: 1, x: 160, y: 170, lift: 0, way: 1, alone: alone)]
                // Seven bits of confetti in three colors.
                for sprite in house.sprites(theme: theme, scale: scale) where sprite.id.hasPrefix("x ") && !["3", "4", "5", "6"].contains(where: { sprite.id.hasSuffix("confetti " + $0) }) {
                    let open = ride == .gift && alone != nil && sprite.id == "x gift"
                    try add(pieceName(sprite, provider: provider) + (open ? "-open" : ""), sprite.image, sprite.frame, placed: false)
                }
            } }
            for (state, act, emote) in [(AgentSession.State.waiting, CatAct.sit, CatHouse.Emote.heart), (.resting, .sleep, .star), (.working, .sit, .exclaim)] {
                var house = CatHouse(seed: 1)
                var cat = CatHouse.Cat(id: "x", provider: provider, name: "", detail: "", state: state, kind: .cat, coat: .tabby, size: 1, headScale: 1)
                cat.act = act; cat.emote = (emote, 0); cat.x = 160; cat.y = 170
                house.cats = [cat]
                // Snores breathe in and out; look when one is visible.
                for _ in 0..<40 {
                    for sprite in house.sprites(theme: theme, scale: scale) where sprite.id.hasPrefix("x ") {
                        let mark = sprite.id == "x emote" ? "emote-\(emote)" : pieceName(sprite, provider: sprite.id == "x asks" ? provider : nil)
                        try add(mark, sprite.image, sprite.frame, placed: false)
                    }
                    house.advance(by: 0.1); if let i = house.cats.firstIndex(where: { $0.id == "x" }) { house.cats[i].act = act }
                }
            }
        }
        return list
    }

    // MARK: Scenes to check a port against

    /// A moment of the house as a list of what lies where, and how it looks.
    private static func writeScene(_ n: Int, _ theme: HouseTheme, look: String, to root: URL) throws {
        var sessions: [AgentSession] = [
            .init(id: "a", provider: .claude, name: "a", project: "", state: .working, children: (0..<3).map { .init(id: "k\($0)", title: "") }),
            .init(id: "b", provider: .codex, name: "b", project: "", state: .working), .init(id: "c", provider: .codex, name: "c", project: "", state: .waiting)
        ]
        sessions += (0..<4).map { .init(id: "r\($0)", provider: $0 == 3 ? .codex : .claude, name: "r", project: "", state: .resting) }
        var house = CatHouse(seed: UInt64(n + 3))
        house.settle(sessions, kinds: [.claude: .cat, .codex: [.cat, .puppy, .fox][n]])
        // A moment without half-changed poses, faces in the box, or arrivals.
        for _ in 0..<4000 where !house.cats.allSatisfy({ $0.blend >= 1 && $0.scale == 1 && $0.nook == nil }) || house.cats.contains(where: { $0.emote != nil }) { house.advance(by: 0.05) }
        for i in house.cats.indices { house.cats[i].blink = 1; house.cats[i].gaze = 0; if house.cats[i].nook != nil { house.cats[i].act = .leap } }

        let day = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 10, minute: 10)) ?? Date()
        guard let c = bitmap(Int(CatHouse.size.width * scale), Int(CatHouse.size.height * scale)) else { return }
        c.translateBy(x: 0, y: CatHouse.size.height * scale); c.scaleBy(x: scale, y: -scale)
        guard let (room, frame) = HouseRoom.picture(.room, theme: theme, night: false, scale: scale) else { return }
        c.saveGState(); c.translateBy(x: 0, y: frame.height); c.scaleBy(x: 1, y: -1); c.draw(room, in: CGRect(origin: .zero, size: frame.size)); c.restoreGState()
        house.drawCats(in: c, theme: theme, scale: scale, date: day)
        if let image = c.makeImage() { try save(image, to: root.appendingPathComponent("scene-\(n).png")) }

        let items = house.sprites(theme: theme, scale: scale, date: day).map { sprite -> [String: Any] in
            let t = sprite.transform
            var item: [String: Any] = ["matrix": [t.a, t.b, t.c, t.d, t.tx, t.ty].map(number), "alpha": number(sprite.alpha)]
            if let cat = house.cats.first(where: { $0.id == sprite.id }) {
                let count = CatHouse.moments(cat.act), act = cat.act == .leap ? "run" : cat.act.rawValue
                let shut = cat.asleep || (cat.act == .knead && !cat.isKitten)
                item["cat"] = ["sheet": "cats/\(cat.kind.rawValue)-\(coatName(cat.coat))-\(cat.provider.rawValue)\(cat.isKitten ? "-kitten" : "").png",
                               "act": shut && cat.act == .knead ? "knead.blink" : act, "moment": Int(((cat.u - cat.u.rounded(.down)) * CGFloat(count)).rounded()) % count,
                               "x": number(cat.x), "y": number(cat.y), "lift": number(cat.lift), "right": cat.right, "rotation": number(cat.rotation), "depth": number(cat.depth)] as [String: Any]
            } else {
                let owner = house.cats.first { sprite.id.hasPrefix($0.id + " ") }
                let rest = owner.map { String(sprite.id.dropFirst($0.id.count + 1)) } ?? sprite.id
                item["piece"] = rest.replacingOccurrences(of: " ", with: "-") + (rest == "asks" ? "-" + (owner?.provider.rawValue ?? "") : "")
                item["frame"] = rect(sprite.frame)
            }
            return item
        }
        try write(["look": look, "items": items], to: root.appendingPathComponent("scene-\(n).json"))
    }

    // MARK: Files

    static func number(_ v: CGFloat) -> Double { (Double(v) * 10_000).rounded() / 10_000 }
    static func rect(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height].map(number) }

    private static func bitmap(_ width: Int, _ height: Int) -> CGContext? {
        CGColorSpace(name: CGColorSpace.sRGB).flatMap {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: $0, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
    }

    private static func save(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    private static func write(_ object: [String: Any], to url: URL) throws {
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: url)
    }
}

extension CatHouse {
    /// The numbers the cats live by.
    static var numbers: [String: Any] {
        func point(_ p: CGPoint) -> [Double] { [PortKit.number(p.x), PortKit.number(p.y)] }
        var places: [String: Any] = [:]
        for place in Place.allCases {
            let spot = spot(place)
            places[String(describing: place)] = ["stand": point(spot.stand), "facesRight": spot.right, "faceOnly": isNook(place),
                                                 "jumps": spot.stops.map { ["at": point($0.at), "depth": PortKit.number($0.layer ?? $0.at.y)] as [String: Any] }] as [String: Any]
        }
        return ["places": places, "bedsBestFirst": beds.map { String(describing: $0) }, "maxAdults": maxAdults, "maxKittensPerMother": maxKittens, "maxKittens": maxLitter,
                "speeds": ["stroll": PortKit.number(stroll), "trot": PortKit.number(trot), "dash": PortKit.number(dash)], "floorTop": PortKit.number(floorTop),
                "ballRoom": [PortKit.number(yarnRoom.lowerBound), PortKit.number(yarnRoom.upperBound)],
                "entrances": entrances.map { entrance -> String in if case .ride(let ride) = entrance { return ride.rawValue } else { return String(describing: entrance) } },
                "lampSwitch": PortKit.rect(HouseLight.lamp), "clock": ["center": [204, 21], "hourHand": 3.2, "minuteHand": 4.8] as [String: Any]]
    }
}
