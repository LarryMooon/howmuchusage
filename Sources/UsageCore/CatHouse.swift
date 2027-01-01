import CoreGraphics
import Foundation

/// The house: every session is a cat, every running subagent a kitten.
///
/// Nothing is prerecorded. Each cat carries a short script of steps and picks
/// a new one when it runs out: working cats play and roam, resting cats sleep
/// and now and then get up. Time and chance come from outside, so it can be
/// tested without waiting.
public struct CatHouse {
    public static let size = CGSize(width: 320, height: 190)
    public static let maxAdults = 12
    /// More than this on their way out at once is a stampede.
    static let maxLeaving = 8
    public static let maxKittens = 6
    /// Kittens of all mothers together.
    static let maxLitter = 20

    // MARK: Places

    enum Place: CaseIterable { case sofa, tray, cushion, cube, sofaEnd, box, sill, perch, shelf, rugLeft, rugRight, corner }

    struct Stop { var at: CGPoint; var layer: CGFloat? }

    struct Spot {
        /// Where to stand on the floor before the first jump.
        var stand: CGPoint
        /// The jumps up; empty for places on the floor.
        var stops: [Stop]
        var right: Bool
    }

    private static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    static func spot(_ place: Place) -> Spot {
        let low = Stop(at: p(245, 84.4), layer: 90), high = Stop(at: p(281, 60.4), layer: 89)
        switch place {
        case .sofa: return Spot(stand: p(64, 134), stops: [Stop(at: p(65, 101.6), layer: 60)], right: true)
        case .sofaEnd: return Spot(stand: p(34, 134), stops: [Stop(at: p(31, 101.6), layer: 61)], right: false)
        case .tray: return Spot(stand: p(208, 154), stops: [low, high, Stop(at: p(293, 28.8), layer: 88)], right: false)
        case .perch: return Spot(stand: p(208, 154), stops: [low], right: true)
        case .shelf: return Spot(stand: p(208, 154), stops: [low, high], right: false)
        case .cube: return Spot(stand: p(268, 146), stops: [Stop(at: p(281, 122), layer: 40)], right: false)
        case .box: return Spot(stand: p(238, 184), stops: [Stop(at: p(283, 181), layer: 186)], right: false)
        case .sill: return Spot(stand: p(137, 124), stops: [Stop(at: p(135, 72.2), layer: 30)], right: true)
        case .cushion: return Spot(stand: p(38, 147.4), stops: [], right: true)
        case .rugLeft: return Spot(stand: p(126, 170), stops: [], right: true)
        case .rugRight: return Spot(stand: p(204, 171), stops: [], right: false)
        case .corner: return Spot(stand: p(92, 140), stops: [], right: false)
        }
    }

    /// Where resting cats sleep, best first.
    static let beds: [Place] = [.sofa, .tray, .cushion, .cube, .sofaEnd, .box, .rugLeft, .sill, .rugRight, .corner, .perch, .shelf]
    /// Seen only as a face looking out.
    static func isNook(_ place: Place?) -> Bool { place == .cube || place == .box }

    // MARK: Cats

    enum Play { case near, wiggle, pounce, swat, hug }

    indirect enum Step {
        case go(CGPoint, CGFloat)
        case hop(Stop, CGFloat)
        case act(CatAct, CGFloat, Bool?)
        case arrive(Place?)
        case spin(CGFloat)
        case meet(String)
        /// Playing with the ball: how many more times, and what now.
        case yarn(Int, Play)
        case mount
        case dismount
        /// Comes in with something, to this point.
        case ride(Ride, CGPoint)
        case vanish
    }

    public enum Emote: Sendable { case heart, star, exclaim }

    struct Cat {
        let id: String
        let provider: Provider
        var mother: String?
        var order = 0
        var name: String
        var detail: String
        var state: AgentSession.State
        var kind: RunnerKind
        var coat: CatCoat
        var size: CGFloat
        var headScale: CGFloat

        var x: CGFloat = 0, y: CGFloat = 160, lift: CGFloat = 0
        /// Set on furniture; on the floor cats are layered by `y`.
        var layer: CGFloat?
        var place: Place?
        var bed: Place?
        var speed: CGFloat = 0
        var right = true
        var face: CGFloat = 1
        var rotation: CGFloat = 0
        var scale: CGFloat = 1

        var act = CatAct.sit
        var u: CGFloat = 0
        var pose = CatPose.at(.sit, 0)
        var blendFrom: CatPose?
        /// The act it is changing from.
        var blendAct: CatAct?
        var blend: CGFloat = 1

        var script: [Step] = []
        var elapsed: CGFloat = 0
        var origin = CGPoint.zero
        var originLift: CGFloat = 0
        var originLayer: CGFloat?
        var spun: CGFloat = 0
        var hits = 0

        var riding = false
        /// Busy with something that outranks following the mother.
        var free = false
        var still: CGFloat = 0
        /// Where a kitten waits while its mother stays put.
        var seat: CGPoint?
        var leaving = false
        var trail: [CGPoint] = []
        var emote: (Emote, CGFloat)?
        var blink: CGFloat = 2
        var gaze: CGFloat = 0
        var rise: CGFloat = 1

        var isKitten: Bool { mother != nil }
        /// Its present step moves it through the air.
        var isAirborne: Bool {
            switch script.first {
            case .hop?, .ride?, .mount?, .dismount?, .yarn(_, .pounce)?: return true
            default: return false
            }
        }
        /// Still on the way in; nothing else may move it meanwhile.
        var isArriving: Bool { isOutside || !entrance.isEmpty }
        private var isOutside: Bool { x < -4 || x > CatHouse.size.width + 4 }
        /// What is left of the way in.
        var entrance: ArraySlice<Step> {
            if let last = script.lastIndex(where: { if case .ride = $0 { return true } else { return false } }) { return script[...last] }
            guard isOutside else { return [] }
            let end = script.firstIndex { switch $0 { case .go, .hop: return true; default: return false } }
            return end.map { script[...$0] } ?? script[...]
        }
        var asleep: Bool { act == .sleep }
        var depth: CGFloat { layer ?? y }
        /// Inside the cube or the box, where only the face shows.
        var nook: Place? { act == .leap ? nil : layer == 40 ? .cube : layer == 186 ? .box : nil }
    }

    var cats: [Cat] = []
    var props: [Prop] = []
    /// The sessions living here, as last heard.
    private var residents: [AgentSession] = []
    /// The next entrances; filled again from a shuffled deck.
    var deck: [Entrance] = []
    private(set) var time: CGFloat = 0
    private var rng: SplitMix
    /// The ball: where, how fast, how far turned, how high, and on which side
    /// its loose end lies (it trails behind).
    var yarn: (x: CGFloat, v: CGFloat, angle: CGFloat, lift: CGFloat, end: CGFloat) = (86, 0, 0, 0, 1)
    /// The ball stays on the open floor, in front of nothing.
    static let yarnRoom: ClosedRange<CGFloat> = 22...234
    var pom: (x: CGFloat, v: CGFloat) = (0, 0)
    var mouse: (x: CGFloat, v: CGFloat, lift: CGFloat, rise: CGFloat) = (246, 0, 0, 0)
    public private(set) var laser: (point: CGPoint, left: CGFloat)?
    /// Someone pulled the lamp's cord: on by day, off in the evening.
    public private(set) var lampPulled = false
    /// Adults that did not fit.
    public private(set) var hiddenAdults = 0

    public init(seed: UInt64 = .random(in: 1...UInt64.max)) { rng = SplitMix(state: seed) }

    struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private mutating func random(_ a: CGFloat, _ b: CGFloat) -> CGFloat { .random(in: a...max(a, b), using: &rng) }
    private mutating func pick<T>(_ list: [T]) -> T { list[Int.random(in: 0..<list.count, using: &rng)] }

    // MARK: - Residents

    /// Puts everyone where they would be by now. For opening the house.
    public mutating func settle(_ sessions: [AgentSession], kinds: [Provider: RunnerKind], greeting: Bool = false) {
        cats = []; props = []
        update(sessions, kinds: kinds, arriving: false)
        for _ in 0..<120 { advance(by: 0.05) }
        guard greeting else { return }
        // A few of the busy ones come in while you watch, one after another.
        let busy = cats.filter { !$0.isKitten && $0.state != .resting }.map(\.id), late = Set((busy.isEmpty ? cats.filter { !$0.isKitten }.map(\.id) : busy).prefix(3))
        cats.removeAll { late.contains($0.id) || late.contains($0.mother ?? "") }
        for (n, session) in residents.filter({ late.contains($0.id) }).enumerated() {
            let kind = kinds[session.provider] ?? .cat
            add(session, kind: kind, arriving: true, after: 0.3 + CGFloat(n) * 1.3)
            updateKittens(of: session, kind: kind, arriving: false)
        }
    }

    /// Follows the sessions: newcomers walk in, kittens come out of the
    /// basket, whoever is gone leaves.
    public mutating func update(_ sessions: [AgentSession], kinds: [Provider: RunnerKind], arriving: Bool = true) {
        var wanted = sessions
        // Both services live here even while nothing of theirs is running.
        for provider in kinds.keys.sorted(by: { $0.rawValue < $1.rawValue }) where !sessions.contains(where: { $0.provider == provider }) {
            wanted.append(AgentSession(id: "home-" + provider.rawValue, provider: provider, name: provider.displayName, project: "", state: .resting))
        }
        wanted.sort { ($0.state == .resting ? 1 : 0, $0.id) < ($1.state == .resting ? 1 : 0, $1.id) }
        hiddenAdults = max(0, wanted.count - Self.maxAdults)
        wanted = Array(wanted.prefix(Self.maxAdults))
        residents = wanted

        for session in wanted {
            let kind = kinds[session.provider] ?? .cat
            if let i = cats.firstIndex(where: { $0.id == session.id }) {
                let before = cats[i].state
                cats[i].name = session.name; cats[i].detail = session.project; cats[i].kind = kind; cats[i].state = session.state
                if cats[i].leaving { cats[i].leaving = false; cats[i].script = Array(cats[i].entrance) }
                if cats[i].isArriving { updateKittens(of: session, kind: kind, arriving: arriving); continue }
                if before == .resting, session.state != .resting { wake(i) }
                if before != .resting, session.state == .resting { cats[i].script = way(down: cats[i].place) + [.act(.yawn, 2.2, nil)] }
            } else {
                add(session, kind: kind, arriving: arriving)
            }
            updateKittens(of: session, kind: kind, arriving: arriving)
        }
        let ids = Set(wanted.map(\.id))
        for i in cats.indices where !cats[i].isKitten && !ids.contains(cats[i].id) && !cats[i].leaving {
            cats[i].leaving = true
            cats[i].script = (cats[i].isArriving ? Array(cats[i].entrance) : way(down: cats[i].place)) + [.go(CGPoint(x: -26, y: 166), 30), .vanish]
        }
        for i in cats.indices { if let mother = cats[i].mother, !ids.contains(mother) { sendHome(i) } }
        // Who left first is gone already.
        var tooMany = cats.filter(\.leaving).count - Self.maxLeaving
        cats.removeAll { cat in
            guard tooMany > 0, cat.leaving else { return false }
            tooMany -= 1
            return true
        }
    }

    private mutating func add(_ session: AgentSession, kind: RunnerKind, arriving: Bool, after delay: CGFloat = 0) {
        let used = Set(cats.filter { !$0.isKitten && $0.provider == session.provider }.map(\.coat))
        let first = Self.hash(session.id) % CatCoat.allCases.count
        let order = (0..<CatCoat.allCases.count).map { CatCoat.allCases[(first + $0) % CatCoat.allCases.count] }
        var cat = Cat(id: session.id, provider: session.provider, name: session.name, detail: session.project, state: session.state, kind: kind,
                      coat: order.first { !used.contains($0) } ?? order[0], size: 1.24, headScale: 1)
        cat.u = random(0, 1); cat.blink = random(0.5, 4)
        if arriving {
            enter(&cat, by: session.children.isEmpty ? nextEntrance() : .stroll, after: delay)
        } else if session.state == .resting {
            let bed = freeBed(for: cat)
            cat.bed = bed; cat.place = bed
            let spot = Self.spot(bed), at = spot.stops.last ?? Stop(at: spot.stand, layer: nil)
            cat.x = at.at.x; cat.y = at.at.y; cat.layer = at.layer; cat.right = spot.right; cat.face = spot.right ? 1 : -1
            cat.script = [.act(.sleep, random(12, 60), nil)]
        } else {
            cat.x = random(70, 250); cat.y = random(156, 178); cat.right = random(0, 1) < 0.5; cat.face = cat.right ? 1 : -1
        }
        cats.append(cat)
        if !arriving, session.state != .resting { let free = freeSpot(cats.count - 1, near: CGPoint(x: cat.x, y: cat.y), way: 999); cats[cats.count - 1].x = free.x; cats[cats.count - 1].y = free.y }
    }

    private mutating func nextEntrance() -> Entrance {
        if deck.isEmpty { deck = Self.entrances.shuffled(using: &rng) }
        let taken = isTaken(.box, for: "")
        // Nobody jumps out of a box somebody sleeps in.
        guard let i = deck.firstIndex(where: { !(taken && $0 == .box) }) else { deck = []; return .stroll }
        return deck.remove(at: i)
    }

    private mutating func enter(_ cat: inout Cat, by entrance: Entrance, after delay: CGFloat) {
        let left = random(0, 1) < 0.6, out: CGFloat = left ? -30 : Self.size.width + 30
        let target = CGPoint(x: left ? random(70, 190) : random(130, 250), y: random(160, 178))
        // Waiting out of sight.
        cat.x = out; cat.y = target.y; cat.right = left; cat.face = left ? 1 : -1
        let wait: [Step] = delay > 0 ? [.act(.sit, delay, nil)] : []
        switch entrance {
        case .stroll:
            cat.script = wait + [.go(target, 34), .act(.sit, 1.2, nil)]
        case .dash:
            cat.script = wait + [.go(target, Self.dash), .act(.crouch, 0.35, nil), .spin(0.8), .act(.shake, 0.5, nil)]
        case .leap:
            cat.script = wait + [.hop(Stop(at: CGPoint(x: left ? random(48, 90) : random(230, 270), y: target.y), layer: nil), 52), .act(.crouch, 0.3, nil), .act(.stretch, 1.4, nil)]
        case .box:
            // The face first, then all of it.
            cat.x = 283; cat.y = 181; cat.layer = 186; cat.place = .box; cat.rise = 0; cat.right = false; cat.face = -1
            cat.script = [.act(.sit, delay + 1.5, false), .arrive(nil), .hop(Stop(at: CGPoint(x: random(200, 232), y: 178), layer: nil), 22), .act(.shake, 0.6, nil)]
        case .ride(let ride):
            if ride == .balloon || ride == .gift { cat.x = target.x }
            if ride == .gift || delay > 0 { cat.scale = 0.01 }
            cat.script = wait + [.ride(ride, target), .hop(Stop(at: CGPoint(x: target.x + (left ? 24 : -24) * cat.size / 1.24, y: min(182, target.y + 4)), layer: nil), ride == .balloon ? 0.5 : 12),
                                 .act([.vacuum: .stretch, .basket: .shake, .balloon: .sit, .gift: .shake][ride] ?? .sit, 1, nil)]
        }
    }

    static func hash(_ text: String) -> Int {
        Int(text.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 } >> 33)
    }

    private mutating func freeBed(for cat: Cat) -> Place {
        let free = Self.beds.filter { !isTaken($0, for: cat.id) }
        return free.isEmpty ? .corner : free[min(free.count - 1, Int(random(0, 2.99)))]
    }

    private mutating func updateKittens(of session: AgentSession, kind: RunnerKind, arriving: Bool) {
        // A big swarm would be a carpet of kittens; the menu bar has the number.
        let others = cats.filter { $0.isKitten && $0.mother != session.id }.count
        let children = Array(session.children.prefix(max(0, min(Self.maxKittens, Self.maxLitter - others)))), ids = Set(children.map { session.id + "/" + $0.id })
        for i in cats.indices where cats[i].mother == session.id && !ids.contains(cats[i].id) { sendHome(i) }
        guard let mother = cats.first(where: { $0.id == session.id }) else { return }
        for child in children {
            let id = session.id + "/" + child.id
            if let i = cats.firstIndex(where: { $0.id == id }) {
                cats[i].detail = child.title; cats[i].kind = kind
                // Missed by one look at the files, and here again.
                if cats[i].leaving { cats[i].leaving = false; cats[i].free = false; cats[i].script = []; cats[i].elapsed = 0; if (cats[i].layer ?? 0) == 150.5 { cats[i].layer = nil; cats[i].y = 156 } }
                continue
            }
            let coat = Self.hash(child.id) % 3 == 0 ? CatCoat.allCases[Self.hash(child.id) / 3 % CatCoat.allCases.count] : mother.coat
            var kitten = Cat(id: id, provider: session.provider, mother: session.id, name: session.name, detail: child.title, state: .working, kind: kind,
                             coat: coat, size: 0.72, headScale: 1.2)
            kitten.blink = random(0.5, 4)
            if arriving, !mother.isArriving, Int(random(0, 2.99)) == 0 {
                // Down on a balloon of its own.
                kitten.y = 172; kitten.free = true
                kitten.x = min(290, max(30, mother.x + random(-50, 50)))
                kitten.script = [.ride(.balloon, CGPoint(x: kitten.x, y: min(182, max(156, mother.y + random(-4, 8)))))]
            } else if arriving, !mother.isArriving {
                // Out of the basket house, star first.
                kitten.x = 171; kitten.y = 151; kitten.layer = 150.5; kitten.scale = 0.05; kitten.emote = (.star, 0); kitten.free = true
                kitten.script = [.hop(Stop(at: CGPoint(x: 171, y: 160), layer: nil), 9), .act(.shake, 0.45, nil)]
            } else {
                // Behind a mother who is still outside.
                let line = CGFloat(cats.filter { $0.mother == session.id }.count + 1) * 16
                kitten.x = mother.isArriving ? mother.x + (mother.right ? -line : line) : min(300, max(20, mother.x + random(-34, 34))); kitten.y = min(182, mother.y + random(0, 5))
            }
            cats.append(kitten)
        }
        for (order, i) in cats.indices.filter({ cats[$0].mother == session.id && !cats[$0].leaving }).enumerated() { cats[i].order = order }
        // A mother high up would lose her kittens.
        if !children.isEmpty, let i = cats.firstIndex(where: { $0.id == session.id }), cats[i].place.map({ !Self.spot($0).stops.isEmpty }) ?? false, cats[i].state != .resting {
            cats[i].script = way(down: cats[i].place)
        }
    }

    private mutating func sendHome(_ i: Int) {
        guard !cats[i].leaving else { return }
        cats[i].leaving = true; cats[i].free = true; cats[i].emote = (.heart, 0)
        cats[i].script = (cats[i].riding ? [.dismount] : []) + [.go(CGPoint(x: 171, y: 156), 58), .hop(Stop(at: CGPoint(x: 171, y: 151), layer: 150.5), 6), .vanish]
    }

    // MARK: - Room for everyone

    /// Closer than this (for cats of size 1) they would sit inside one
    /// another. Depth counts double: a cat in front hides the one behind.
    static let room: CGFloat = 22
    private static let boxAt = CGPoint(x: 283, y: 181)

    /// Somebody else is on a piece of furniture, sleeps there or is on the way.
    private func isTaken(_ place: Place, for id: String) -> Bool {
        cats.contains { cat in
            cat.id != id && (cat.bed == place || cat.place == place || cat.script.contains { if case .arrive(place) = $0 { return true } else { return false } })
        }
    }

    /// Seconds a script keeps its cat on the spot, from step `first` on.
    private static func pause(_ script: [Step], from first: Int) -> CGFloat {
        var sum: CGFloat = 0
        for step in script.dropFirst(first) {
            switch step {
            case .act(_, let seconds, _): sum += seconds
            case .spin(let seconds): sum += seconds
            case .arrive: continue
            case .meet, .yarn: return sum + 9
            case .go, .hop, .mount, .dismount, .ride, .vanish: return sum
            }
        }
        return sum
    }

    /// Where on the floor a cat is, or will next be, for more than a moment,
    /// and how far it still has to go. Nil if that is not on the floor.
    private func stop(of cat: Cat) -> (at: CGPoint, way: CGFloat)? {
        guard !cat.leaving, !cat.riding else { return nil }
        var at = CGPoint(x: cat.x, y: cat.y), layer = cat.layer, way: CGFloat = 0, still = -cat.elapsed
        if cat.isKitten, cat.script.isEmpty {
            guard layer == nil else { return nil }
            return cat.speed == 0 ? (at, 0) : cat.seat.map { ($0, hypot($0.x - at.x, $0.y - at.y)) }
        }
        func move(to target: CGPoint, _ new: CGFloat?) { way += hypot(target.x - at.x, target.y - at.y); at = target; layer = new; still = 0 }
        for step in cat.script {
            switch step {
            case .go(let target, _): move(to: target, nil)
            case .hop(let stop, _): move(to: stop.at, stop.layer)
            case .ride(_, let target): move(to: target, nil)
            case .act(_, let seconds, _): still += seconds
            case .spin(let seconds): still += seconds
            case .arrive: continue
            case .meet, .yarn: still = 9
            case .mount, .dismount, .vanish: return nil
            }
            if still > 0.8 { break }
        }
        return layer == nil ? (at, way) : nil
    }

    /// The point itself if nobody is or will sooner be there, or else the
    /// nearest one beside them.
    private func freeSpot(_ i: Int, near target: CGPoint, way: CGFloat, ignoring partner: Int? = nil) -> CGPoint {
        let me = cats[i]
        // The box stands on the floor, whoever is in it.
        var others: [(at: CGPoint, need: CGFloat)] = [(Self.boxAt, Self.room * (me.size + 1.24) / 2)]
        for j in cats.indices where j != i && j != partner && cats[j].mother != me.id {
            let need = Self.room * (me.size + cats[j].size) / 2
            if let stop = stop(of: cats[j]), stop.way <= way { others.append((stop.at, need)) }
            // A bed on the floor stays its owner's.
            if let bed = cats[j].bed, cats[j].place != bed, Self.spot(bed).stops.isEmpty { others.append((Self.spot(bed).stand, need)) }
        }
        func space(_ point: CGPoint) -> CGFloat {
            others.reduce(9) { min($0, hypot(point.x - $1.at.x, (point.y - $1.at.y) * 2) / $1.need) }
        }
        var best = target, most = space(target)
        guard most < 1 else { return target }
        let side: CGFloat = me.x < target.x ? -1 : 1, unit = Self.room * me.size * 0.55
        for ring in 1...9 {
            for (dx, dy) in [(1, 0), (-1, 0), (0.8, 0.3), (0.8, -0.3), (-0.8, 0.3), (-0.8, -0.3)] as [(CGFloat, CGFloat)] {
                let point = CGPoint(x: target.x + side * dx * unit * CGFloat(ring), y: min(184, max(150, target.y + dy * unit * CGFloat(min(ring, 3)))))
                guard point.x >= 20, point.x <= 300 else { continue }
                let free = space(point)
                if free >= 1 { return point }
                if free > most { best = point; most = free }
            }
        }
        return best
    }

    /// Somebody is where this step would end: end it beside them.
    private mutating func stepAside(_ i: Int, from target: CGPoint) -> CGPoint {
        // Only passing, or two who mean to meet.
        guard Self.pause(cats[i].script, from: 1) > 0.8 else { return target }
        if cats[i].script.count > 1, case .meet = cats[i].script[1] { return target }
        let free = freeSpot(i, near: target, way: hypot(target.x - cats[i].x, target.y - cats[i].y))
        guard free != target else { return target }
        let dx = free.x - target.x, dy = free.y - target.y
        func moved(_ point: CGPoint) -> CGPoint { CGPoint(x: min(300, max(20, point.x + dx)), y: min(185, max(150, point.y + dy))) }
        for k in cats[i].script.indices {
            switch cats[i].script[k] {
            case .go(_, let speed) where k == 0: cats[i].script[0] = .go(free, speed)
            case .ride(let ride, _) where k == 0: cats[i].script[0] = .ride(ride, free)
            case .hop(let stop, let height) where stop.layer == nil: cats[i].script[k] = .hop(Stop(at: k == 0 ? free : moved(stop.at), layer: nil), height)
            // Not at the bowl or the window after all.
            case .act(.eat, let seconds, _), .act(.reach, let seconds, _): cats[i].script[k] = .act(.sit, seconds, nil)
            case .go, .hop, .vanish: return free
            default: continue
            }
        }
        return free
    }

    /// Whoever is inside somebody else all the same gets up and moves over.
    private mutating func makeRoom() {
        func rank(_ cat: Cat) -> Int {
            switch cat.script.first {
            case .act?, .spin?: return cat.asleep ? 3 : cat.isKitten ? 1 : 2
            case nil: return cat.isKitten ? 1 : 4
            default: return 4
            }
        }
        let here = cats.map { cat -> CGPoint? in
            guard !cat.isArriving, let stop = stop(of: cat), stop.way == 0 else { return nil }
            return stop.at
        }
        for i in cats.indices {
            guard let at = here[i], rank(cats[i]) < 4 else { continue }
            func inside(_ other: CGPoint, _ size: CGFloat) -> Bool { hypot(at.x - other.x, (at.y - other.y) * 2) < Self.room * 0.7 * (cats[i].size + size) / 2 }
            let crowded = inside(Self.boxAt, 1.24) || cats.indices.contains { j in
                guard j != i, let other = here[j], (rank(cats[i]), i) < (rank(cats[j]), j) else { return false }
                return inside(other, cats[j].size)
            }
            guard crowded else { continue }
            let free = freeSpot(i, near: at, way: 0)
            guard hypot(free.x - at.x, free.y - at.y) > 4 else { continue }
            if cats[i].script.isEmpty { cats[i].seat = free; continue }
            cats[i].script.insert(.go(free, cats[i].isKitten ? 40 : Self.stroll), at: 0); cats[i].elapsed = 0
        }
    }

    // MARK: - Scripts

    static let stroll: CGFloat = 24, trot: CGFloat = 40, dash: CGFloat = 128

    private func jumps(_ stops: [Stop]) -> [Step] { stops.flatMap { [.act(.crouch, 0.55, nil), .hop($0, 14), .act(.crouch, 0.14, nil)] as [Step] } }

    /// Walk to a place and climb up.
    private func way(to place: Place) -> [Step] {
        let spot = Self.spot(place)
        return [.go(spot.stand, Self.stroll)] + jumps(spot.stops) + [.arrive(place)]
    }

    /// Back to the floor by the same jumps.
    private func way(down place: Place?) -> [Step] {
        guard let place else { return [] }
        let spot = Self.spot(place)
        guard !spot.stops.isEmpty else { return [.arrive(nil)] }
        return [.arrive(nil)] + jumps(spot.stops.dropLast().reversed() + [Stop(at: spot.stand, layer: nil)])
    }

    private mutating func wake(_ i: Int) {
        cats[i].bed = nil; cats[i].emote = (.exclaim, 0)
        cats[i].script = [.act(.stretch, 1.6, nil)] + way(down: cats[i].place)
    }

    private mutating func plan(_ i: Int) -> [Step] {
        let cat = cats[i]
        if cat.leaving { return [.vanish] }
        if cat.isKitten { return [] }
        switch cat.state {
        case .resting: return restingPlan(i)
        case .waiting: return way(down: cat.place) + [.go(CGPoint(x: min(270, max(50, cat.x)), y: 178), Self.stroll), .act(.sit, 6, nil)]
        case .working: return workingPlan(i)
        }
    }

    private mutating func restingPlan(_ i: Int) -> [Step] {
        let cat = cats[i]
        let nap: Step = .act(.sleep, random(16, 48), nil)
        guard let bed = cat.bed else {
            let bed = freeBed(for: cat)
            cats[i].bed = bed
            return way(down: cat.place) + way(to: bed) + [.act(.knead, 2.4, nil), nap]
        }
        guard cat.place == bed else { return way(down: cat.place) + way(to: bed) + [nap] }
        if Self.isNook(bed) { return [.act(.sit, random(5, 9), nil), nap] }
        switch Int(random(0, 7.99)) {
        case 0: return [.act(.stretch, 2.2, nil), .act(.groom, random(2, 4), nil), nap]
        case 1: return [.act(.belly, random(4, 9), nil), nap]
        case 2: return [.act(.yawn, 2.2, nil), .act(.loaf, 5, nil), nap]
        case 3: return [.act(.scratchEar, 1.5, nil), .act(.shake, 0.5, nil), nap]
        case 4: return [.act(.stretch, 2, nil)] + way(down: bed) + drink() + way(to: bed) + [.act(.knead, 2, nil), nap]
        case 5: return [.act(.loaf, 8, nil), .act(.yawn, 2.2, nil), nap]
        default: return [.act(.groom, 2.6, nil), nap]
        }
    }

    private mutating func drink() -> [Step] {
        [.go(CGPoint(x: 101, y: 121), Self.stroll), .act(.eat, random(3, 5), true), .act(.groom, 1.8, nil)]
    }

    /// A free stretch of floor: the roomiest of a few tries.
    private mutating func open(_ i: Int, _ xs: ClosedRange<CGFloat>, _ ys: ClosedRange<CGFloat>) -> CGPoint {
        let others = cats.indices.filter { $0 != i && !cats[$0].isKitten }.compactMap { stop(of: cats[$0])?.at }
        var best = CGPoint(x: xs.lowerBound, y: ys.lowerBound), room: CGFloat = -1
        for _ in 0..<6 {
            let spot = CGPoint(x: random(xs.lowerBound, xs.upperBound), y: random(ys.lowerBound, ys.upperBound))
            var nearest: CGFloat = 999
            for other in others { nearest = min(nearest, hypot(other.x - spot.x, (other.y - spot.y) * 2)) }
            if nearest > room { room = nearest; best = spot }
        }
        return best
    }

    private mutating func workingPlan(_ i: Int) -> [Step] {
        let cat = cats[i], kittens = cats.filter { $0.mother == cat.id && !$0.leaving }.count
        let down = way(down: cat.place)
        func floor(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        if kittens > 0 {
            // On the floor, with long rests so the kittens can play.
            let walk: [Step] = down + [.go(open(i, cat.x < 160 ? 180...240 : 66...140, 158...180), Self.stroll)]
            switch Int(random(0, 6.99)) {
            case 0, 1: return walk + [.act(.loaf, random(6, 10), nil)]
            case 2: return walk + [.act(.sit, 1.6, nil), .act(.groom, random(3, 5), nil)]
            case 3: return down + [.go(open(i, 110...215, 164...178), Self.stroll), .act(.belly, random(5, 8), nil), .act(.shake, 0.5, nil)]
            case 4: return walk + [.act(.sploot, random(5, 8), nil), .act(.stretch, 2, nil)]
            case 5: return down + [.go(floor(46, 176.6), Self.stroll), .act(.knead, random(4, 7), true)]
            default: return down + drink()
            }
        }
        if let partner = partner(for: i), let play = playTogether(i, partner) { return play }
        func up(_ place: Place, _ then: [Step]) -> [Step] {
            guard isTaken(place, for: cat.id) else { return down + way(to: place) + then }
            return down + [.go(open(i, 80...230, 160...178), Self.stroll), .act(.loaf, random(3, 6), nil)]
        }
        switch Int(random(0, 15.99)) {
        case 0: return down + [.go(floor(46, 176.6), Self.trot), .act(.knead, random(3, 6), true), .act(.stretch, 1.8, nil)]
        case 1: return down + [.go(floor(138, 151), Self.stroll), .act(.reach, random(2, 3.6), true), .act(.sit, 0.8, nil)]
        case 2, 3:
            // Up the tower for the pompom.
            return up(.shelf, [.act(.bat, random(3, 5.5), false), .act(.sit, 1.4, false)])
        case 4: return up(.sill, [.act(.sit, random(4, 7), nil), .act(.yawn, 2.2, nil)])
        case 5, 6:
            // Zoomies, end to end and back.
            let lane = random(158, 164), first: CGFloat = cat.x < 160 ? 296 : 24
            return down + [.act(.crouch, 0.8, first > 160), .go(floor(first, lane), Self.dash), .go(floor(320 - first, lane + 3), Self.dash),
                           .go(open(i, 80...230, 160...178), Self.dash), .act(.sploot, random(2.4, 4), nil)]
        case 7, 8:
            // One ball, one player.
            if cats.contains(where: { $0.script.contains { if case .yarn = $0 { return true } else { return false } } }) { return down + [.go(open(i, 80...230, 160...178), Self.stroll), .act(.loaf, random(3, 6), nil)] }
            return down + [.yarn(Int(random(2, 4.99)), .near), .act(.shake, 0.5, nil)]
        case 9:
            let from = mouse.x > 160 ? mouse.x - 44 : mouse.x + 44
            return down + [.go(floor(from, 183), Self.trot), .act(.crouch, 1.1, mouse.x > from), .hop(Stop(at: floor(mouse.x - (mouse.x > from ? 13 : -13), 184), layer: nil), 11), .act(.bat, 1.8, mouse.x > from)]
        case 10: return down + [.go(floor(294, 160), Self.stroll), .act(.reach, random(2, 3.4), true)]
        case 11: return up(.box, [.act(.sit, random(4, 8), nil)])
        case 12: return down + [.spin(random(1.6, 2.8)), .act(.sit, 0.7, nil), .act(.shake, 0.5, nil)]
        case 13: return down + [.go(open(i, 80...235, 160...180), Self.stroll), .act(.belly, random(2.6, 4.4), nil), .act(.groom, 2, nil)]
        case 14: return down + drink()
        default: return up(.sofa, [.act(.knead, 2.6, nil), .act(.loaf, 3.6, nil)])
        }
    }

    private mutating func partner(for i: Int) -> Int? {
        guard random(0, 1) < 0.3 else { return nil }
        let ready = cats.indices.filter { j in
            j != i && !cats[j].isKitten && cats[j].state == .working && !cats[j].leaving && cats[j].place.map { Self.spot($0).stops.isEmpty } ?? true
                && !cats.contains { $0.mother == cats[j].id } && !cats[j].script.contains { if case .meet = $0 { return true } else { return false } }
        }
        // Claude and Codex cats like each other's company best.
        return ready.first { cats[$0].provider != cats[i].provider } ?? ready.first
    }

    private mutating func playTogether(_ i: Int, _ j: Int) -> [Step]? {
        let middle = random(100, 215), y = random(162, 178), left = cats[i].x <= cats[j].x ? i : j, right = left == i ? j : i
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        guard freeSpot(left, near: at(middle - 17, y), way: 999, ignoring: right) == at(middle - 17, y),
              freeSpot(right, near: at(middle + 17, y), way: 999, ignoring: left) == at(middle + 17, y) else { return nil }
        var a: [Step], b: [Step]
        let away: CGFloat = middle > 160 ? 26 : 294
        if random(0, 1) < 0.5 {
            // A play fight, then the roles change.
            a = [.act(.crouch, 0.8, true), .act(.bat, 1.3, true), .act(.belly, 2.2, true), .act(.tumble, 1.8, true), .act(.shake, 0.5, nil), .act(.groom, 1.8, nil)]
            b = [.act(.bat, 1.2, false), .act(.crouch, 0.8, false), .act(.tumble, 2.2, false), .act(.belly, 2, false), .act(.sit, 1.2, false)]
        } else {
            // Tag: one runs, the other follows, then the other way round.
            a = [.act(.bat, 0.9, true), .act(.sit, 0.35, nil), .go(at(away + (away > 160 ? -34 : 34), y - 3), Self.dash), .go(at(320 - away, y - 6), Self.dash), .act(.crouch, 0.8, nil), .act(.sploot, 2.4, nil)]
            b = [.act(.crouch, 0.9, false), .go(at(away, y), Self.dash), .go(at(320 - away + (away > 160 ? 30 : -30), y), Self.dash), .act(.bat, 1.2, nil), .act(.sit, 1.6, nil)]
        }
        cats[right].script = way(down: cats[right].place) + [.go(at(middle + 17, y), Self.trot), .meet(cats[left].id)] + b
        cats[left].script = way(down: cats[left].place) + [.go(at(middle - 17, y), Self.trot), .meet(cats[right].id)] + a
        cats[right].elapsed = 0; cats[left].elapsed = 0
        return cats[i].script
    }

    private mutating func kittenPlay(_ i: Int, _ m: Int) -> [Step] {
        let mother = cats[m], back: CGFloat = mother.right ? -1 : 1
        func at(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: min(306, max(14, mother.x + dx)), y: min(185, max(150, mother.y + dy))) }
        // One at a time on her back.
        let climbable = [.loaf, .sploot, .sleep].contains(mother.act) && !cats.contains { kitten in
            kitten.mother == mother.id && (kitten.riding || kitten.script.contains { if case .mount = $0 { return true } else { return false } })
        }
        if climbable, random(0, 1) < 0.35 {
            return [.go(at(back * 25, 1), 46), .act(.crouch, 0.7, back < 0), .mount, .act(.knead, 1.6, nil), .act(.loaf, random(3, 6), nil), .dismount]
        }
        switch Int(random(0, 9.99)) {
        case 0, 3: return [.go(at(back * 27, 1.5), 42), .act(.crouch, 0.5, back < 0), .act(.bat, random(1.4, 3), back < 0)]
        case 1, 4: return [.go(at(random(-46, 46), random(2, 6)), 38), .act(.belly, random(1.6, 3.4), nil), .act(.shake, 0.45, nil)]
        case 2, 5: return [.spin(random(1.2, 2.2)), .act(.sit, 0.6, nil)]
        case 6:
            // A lap around the mother.
            return [.go(at(50, -3), 88), .go(at(-50, 5), 88), .go(at(30, 5), 70), .act(.crouch, 0.4, nil), .hop(Stop(at: at(14, 5), layer: nil), 8), .act(.bat, 0.9, nil)]
        case 7:
            if let sibling = cats.indices.first(where: { $0 != i && cats[$0].mother == mother.id && !cats[$0].riding && !cats[$0].leaving }) {
                let s = cats[sibling], from: CGFloat = cats[i].x < s.x ? -1 : 1
                return [.go(CGPoint(x: s.x + from * 24, y: s.y), 46), .act(.crouch, 0.7, from < 0), .hop(Stop(at: CGPoint(x: s.x + from * 10, y: s.y + 0.6), layer: nil), 8), .act(.tumble, 1.6, from < 0)]
            }
            return [.act(.scratchEar, 1.2, nil)]
        case 8: return [.act(.groom, 2, nil), .act(.yawn, 2, nil), .act(.sleep, random(2, 5), nil)]
        default: return [.act(.scratchEar, 1.1, nil), .act(.shake, 0.4, nil), .act(.sit, 0.8, nil)]
        }
    }

    // MARK: - Touch

    /// The cat under a point, in room coordinates.
    func index(at point: CGPoint) -> Int? {
        var best: Int?, nearest: CGFloat = 1
        for i in cats.indices where cats[i].scale > 0.5 {
            let cat = cats[i]
            let y: CGFloat = cat.nook != nil ? cat.y - 11 : cat.y - cat.lift - 9 * cat.size
            let distance: CGFloat = hypot(point.x - cat.x, point.y - y) / (cat.size * 14)
            // Kittens win over the mother they sit on.
            let score: CGFloat = cat.isKitten ? distance - 0.25 : distance
            if score < nearest { nearest = score; best = i }
        }
        return best
    }

    public struct Label: Equatable, Sendable {
        public var provider: Provider
        public var isKitten: Bool
        public var kind: RunnerKind
        public var name: String
        public var detail: String
        public var state: AgentSession.State
        public var kittens: Int
        /// Middle of the bottom edge of a name tag.
        public var anchor: CGPoint
    }

    /// What a newcomer can arrive with.
    enum Ride: String, CaseIterable, Sendable { case vacuum, basket, balloon, gift }

    /// The ways to make an entrance. Dealt like cards, so the same one does
    /// not come twice in a row.
    enum Entrance: Hashable { case stroll, dash, leap, box, ride(Ride) }
    /// Nobody stands on the floor above this line.
    static let floorTop: CGFloat = 112
    static let entrances: [Entrance] = [.stroll, .dash, .leap, .box] + Ride.allCases.map { .ride($0) }

    /// Something a cat came with. It leaves by itself afterwards.
    struct Prop {
        let ride: Ride
        let owner: String
        let provider: Provider
        let size: CGFloat
        var x: CGFloat, y: CGFloat, lift: CGFloat
        var way: CGFloat
        var tilt: CGFloat = 0
        var age: CGFloat = 0
        /// Seconds since the cat got off; nil while it is still on.
        var alone: CGFloat?
    }

    public func label(at point: CGPoint) -> Label? {
        index(at: point).map { i in
            let cat = cats[i]
            return Label(provider: cat.provider, isKitten: cat.isKitten, kind: cat.kind, name: cat.name, detail: cat.detail, state: cat.state,
                         kittens: cats.filter { $0.mother == cat.id && !$0.leaving }.count,
                         anchor: CGPoint(x: cat.x, y: cat.y - cat.lift - (cat.nook != nil ? 24 : cat.act == .reach ? 40 : 27) * cat.size))
        }
    }

    /// A click: a cat gets petted, the floor gets a laser dot to chase.
    public mutating func tap(at point: CGPoint) {
        if let i = index(at: point) {
            cats[i].emote = (.heart, 0)
            guard !cats[i].isArriving else { return }
            guard !cats[i].asleep, !Self.isNook(cats[i].place), !cats[i].riding, !cats[i].leaving else { return }
            cats[i].free = cats[i].isKitten; cats[i].elapsed = 0
            cats[i].script = cats[i].place.map { Self.spot($0).stops.isEmpty } ?? true ? [.act(pick([.belly, .knead, .sploot]), 2.2, nil)] : [.act(.sit, 1.6, nil)] + cats[i].script
            return
        }
        if HouseLight.lamp.contains(point) { lampPulled.toggle(); return }
        guard point.y > 112 else { return }
        let target = CGPoint(x: min(300, max(20, point.x)), y: min(184, max(156, point.y)))
        laser = (target, 6)
        let awake = cats.indices.filter { !cats[$0].leaving && !cats[$0].isArriving && cats[$0].layer == nil && !cats[$0].asleep && !cats[$0].riding && (cats[$0].isKitten || cats[$0].state != .resting) }
            .sorted { abs(cats[$0].x - target.x) < abs(cats[$1].x - target.x) }
        for (n, i) in awake.prefix(8).enumerated() {
            let from: CGFloat = cats[i].x < target.x ? -1 : 1, gap = cats[i].isKitten ? 10 : 16 as CGFloat
            let near = CGPoint(x: target.x + from * (gap + 14 + CGFloat(n / 2) * 11), y: min(185, target.y + CGFloat(n % 3) * 2.4 - 1))
            cats[i].free = true; cats[i].elapsed = 0; cats[i].speed = 0
            cats[i].script = [.act(.crouch, 0.25 + CGFloat(n) * 0.1, from < 0), .go(near, cats[i].isKitten ? 96 : 120), .act(.crouch, 0.6, from < 0),
                              .hop(Stop(at: CGPoint(x: near.x - from * 13, y: near.y), layer: nil), 8), .act(.bat, random(1.4, 2.4), from < 0), .act(.sit, 0.7, nil)]
        }
    }

    // MARK: - Time

    public mutating func advance(by seconds: Double) {
        let dt = CGFloat(min(0.1, max(0, seconds)))
        guard dt > 0 else { return }
        time += dt
        if let current = laser { laser = current.left > dt ? (current.point, current.left - dt) : nil }
        moveToys(dt)
        moveProps(dt)
        matchPairs()
        for i in cats.indices { bringDown(i) }
        if Int(time * 4) != Int((time - dt) * 4) { makeRoom() }
        // Mothers first, so kittens follow where she is now.
        for i in cats.indices where !cats[i].isKitten { step(i, dt) }
        for i in cats.indices where cats[i].isKitten { kittenStep(i, dt) }
        for i in cats.indices { finish(i, dt) }
        cats.removeAll { $0.scale <= 0 }
    }

    private mutating func moveToys(_ dt: CGFloat) {
        yarn.x += yarn.v * dt; yarn.angle += yarn.v * dt / 4.6
        // Wool rolls out and stops; it does not creep on.
        yarn.v *= exp(-dt * 1.7); yarn.v = abs(yarn.v) < dt * 22 ? 0 : yarn.v - (yarn.v > 0 ? dt : -dt) * 22
        if !Self.yarnRoom.contains(yarn.x) { yarn.x = min(Self.yarnRoom.upperBound, max(Self.yarnRoom.lowerBound, yarn.x)); yarn.v *= -0.6 }
        if abs(yarn.v) > 8 { yarn.end += min(dt * 7, max(-dt * 7, (yarn.v > 0 ? -1 : 1) - yarn.end)) }
        if yarn.lift > 0, !cats.contains(where: { $0.act == .hug }) { yarn.lift = max(0, yarn.lift - dt * 70) }
        // A runner sends it rolling.
        for cat in cats where cat.speed > 60 && cat.layer == nil && yarn.lift == 0 && abs(cat.y - 178) < 14 && abs(cat.x - yarn.x) < 9 && abs(yarn.v) < 40 { yarn.v = (cat.right ? 1 : -1) * 90 }
        mouse.x += mouse.v * dt; mouse.v *= exp(-dt * 3); mouse.x = min(300, max(20, mouse.x))
        // Knocked into the air it comes down once and hops a little.
        mouse.rise -= dt * 150; mouse.lift += mouse.rise * dt
        if mouse.lift <= 0 { mouse.lift = 0; mouse.rise = mouse.rise < -16 ? -mouse.rise * 0.4 : 0 }
        pom.v += (-pom.x * 46 - pom.v * 1.6) * dt; pom.x += pom.v * dt
        for cat in cats where cat.act == .bat {
            let hit = sin(cat.u * 2 * .pi) > 0.96, way: CGFloat = cat.right ? 1 : -1
            guard hit else { continue }
            if cat.layer == 89 { pom.v = way * 52 }
            if cat.layer == nil, abs(cat.x + way * 13 - mouse.x) < 10, cat.y > 176, mouse.lift == 0 { mouse.v = way * 90; mouse.rise = 34 }
        }
    }

    /// Two cats waiting for each other start together.
    private mutating func matchPairs() {
        for i in cats.indices {
            guard case .meet(let other)? = cats[i].script.first, let j = cats.firstIndex(where: { $0.id == other }),
                  case .meet(let back)? = cats[j].script.first, back == cats[i].id else { continue }
            for k in [i, j] { cats[k].script.removeFirst(); cats[k].elapsed = 0 }
        }
    }

    private mutating func set(_ i: Int, _ act: CatAct) {
        guard cats[i].act != act else { return }
        cats[i].blendFrom = cats[i].pose; cats[i].blendAct = cats[i].act; cats[i].blend = 0
        cats[i].act = act
        if act != .walk && act != .run { cats[i].u = 0 }
    }

    private mutating func next(_ i: Int) { if !cats[i].script.isEmpty { cats[i].script.removeFirst() }; cats[i].elapsed = 0 }

    /// Walks or runs one tick; true on arrival.
    private mutating func travel(_ i: Int, to target: CGPoint, _ top: CGFloat, _ dt: CGFloat) -> Bool {
        let dx = target.x - cats[i].x, dy = target.y - cats[i].y, distance = hypot(dx, dy)
        if distance < 0.8 { cats[i].speed = 0; return true }
        let push = top * 2.6
        // Side by side on the same way: the one behind lets the other go ahead.
        let me = cats[i]
        let behind = cats.indices.contains { j in
            let other = cats[j], ahead = (other.x - me.x) * dx + (other.y - me.y) * dy
            guard j != i, other.speed > 2, other.layer == nil, other.mother != me.id, other.id != me.mother, other.right == (dx > 0), ahead > 0 || (ahead == 0 && j < i) else { return false }
            return hypot(other.x - me.x, (other.y - me.y) * 2) < Self.room * 0.8 * (me.size + other.size) / 2
        }
        // Slower, but in the same gait.
        let gallop: CGFloat = me.isKitten ? 52 : 64, slow = top > gallop ? min(top, max(gallop * 1.25, top * 0.6)) : top * 0.45
        cats[i].speed = min(behind ? max(slow, cats[i].speed - push * dt) : top, cats[i].speed + push * dt, (2 * push * distance).squareRoot() + 3)
        let move = min(distance, cats[i].speed * dt)
        cats[i].x += dx / distance * move; cats[i].y += dy / distance * move
        if abs(dx) > 1.5 { cats[i].right = dx > 0 }
        let runs = cats[i].speed > (cats[i].act == .run ? gallop * 0.85 : gallop)
        set(i, runs ? .run : .walk)
        cats[i].u += move / ((runs ? CatPose.runStride : CatPose.walkStride) * cats[i].size)
        return distance <= move + 0.01
    }

    private mutating func step(_ i: Int, _ dt: CGFloat) {
        if cats[i].script.isEmpty { cats[i].script = plan(i); cats[i].elapsed = 0; cats[i].free = false }
        guard let step = cats[i].script.first else { return }
        cats[i].elapsed += dt
        let elapsed = cats[i].elapsed
        switch step {
        case .go(var target, let top):
            cats[i].layer = nil
            if elapsed <= dt || hypot(target.x - cats[i].x, target.y - cats[i].y) < 40 { target = stepAside(i, from: target) }
            if travel(i, to: target, top, dt) { next(i) }
        case .hop(var stop, let height):
            if elapsed <= dt {
                if stop.layer == nil { stop.at = stepAside(i, from: stop.at) } else if skipStop(i, stop) { return }
            }
            if elapsed <= dt { cats[i].origin = CGPoint(x: cats[i].x, y: cats[i].y); cats[i].originLayer = cats[i].layer; cats[i].speed = 0 }
            let a = cats[i].origin, b = stop.at, length = hypot(b.x - a.x, b.y - a.y), k = min(1, elapsed / (0.3 + length / 420))
            cats[i].x = a.x + (b.x - a.x) * k; cats[i].y = a.y + (b.y - a.y) * k; cats[i].lift = 4 * height * k * (1 - k)
            cats[i].layer = k < 0.5 ? cats[i].originLayer : stop.layer
            if abs(b.x - a.x) > 2 { cats[i].right = b.x > a.x }
            set(i, .leap); cats[i].u = 0.88 + k * 0.6
            cats[i].rotation = atan2((b.y - a.y) - 4 * height * (1 - 2 * k), abs(b.x - a.x) + 26) * 0.85
            if k >= 1 { cats[i].lift = 0; cats[i].rotation = 0; cats[i].layer = stop.layer; next(i) }
        case .act(let act, let seconds, let right):
            cats[i].speed = 0
            set(i, act)
            if let right { cats[i].right = right }
            cats[i].u += dt / CatPose.period(act)
            if elapsed >= seconds { next(i) }
        case .arrive(let place):
            cats[i].place = place
            if let place { cats[i].right = Self.spot(place).right; cats[i].rise = 0 }
            next(i)
        case .spin(let seconds):
            // After its own tail: the body turns, the feet keep walking.
            set(i, .walk); cats[i].u += dt * 3
            if elapsed - cats[i].spun > 0.24 { cats[i].right.toggle(); cats[i].spun = elapsed }
            if elapsed >= seconds { cats[i].spun = 0; next(i) }
        case .meet:
            cats[i].speed = 0; set(i, .sit); cats[i].u += dt / CatPose.period(.sit)
            if elapsed > 7 { cats[i].script = [] }
        case .yarn(let rounds, let play): self.play(i, rounds, play, dt)
        case .mount, .dismount: next(i)
        case .ride(let ride, var target):
            if elapsed <= dt {
                let free = stepAside(i, from: target)
                // These two come from above.
                if ride == .balloon || ride == .gift { cats[i].x += free.x - target.x }
                target = free
            }
            self.ride(i, ride, to: target, dt)
        case .vanish:
            cats[i].scale -= dt * 4
            if cats[i].x < -20 { cats[i].scale = 0 }
        }
    }

    /// Somebody sleeps halfway up the tower: over them in one jump.
    private mutating func skipStop(_ i: Int, _ stop: Stop) -> Bool {
        guard cats.indices.contains(where: { j in
            j != i && cats[j].layer == stop.layer && abs(cats[j].x - stop.at.x) < 14 && !cats[j].isAirborne && Self.pause(cats[j].script, from: 0) - cats[j].elapsed > 0.8
        }) else { return false }
        for k in 1..<max(1, cats[i].script.count) {
            switch cats[i].script[k] {
            case .act(.crouch, _, _): continue
            case .hop: cats[i].script.removeFirst(k); cats[i].elapsed = 0; return true
            default: return false
            }
        }
        return false
    }

    /// Called away in the middle of a climb, a cat would stand on the wall:
    /// down to the floor first, then whatever is next.
    private mutating func bringDown(_ i: Int) {
        let cat = cats[i]
        guard cat.layer == nil, cat.y < Self.floorTop, !cat.isAirborne, !cat.riding, !cat.isArriving else { return }
        cats[i].script.insert(.hop(Stop(at: CGPoint(x: min(300, max(20, cat.x)), y: 150), layer: nil), 10), at: 0)
        cats[i].elapsed = 0; cats[i].free = cat.isKitten
    }

    // MARK: - The ball

    /// Creep up, wiggle, pounce, hit it, run after it; in the end hug it and
    /// kick. Every part lasts a while, so slow rolling cannot make it dither.
    private mutating func play(_ i: Int, _ rounds: Int, _ now: Play, _ dt: CGFloat) {
        let way: CGFloat = yarn.x >= cats[i].x ? 1 : -1, gap = abs(yarn.x - cats[i].x), elapsed = cats[i].elapsed, size = cats[i].size / 1.24
        func change(_ rounds: Int, _ play: Play) { cats[i].script[0] = .yarn(rounds, play); cats[i].elapsed = 0 }
        // Paws and ball on the same line of the floor.
        let floor: CGFloat = 184, arm = 20 * size
        switch now {
        case .near:
            let rolling = abs(yarn.v) > 45
            if !rolling, gap < arm + 24, abs(cats[i].y - floor) < 1.5 {
                cats[i].speed = 0
                // It came to rest at somebody's feet: enough played.
                let here = CGPoint(x: cats[i].x, y: cats[i].y)
                return freeSpot(i, near: here, way: 0) == here ? change(rounds, .wiggle) : next(i)
            }
            // Close enough already: only onto the same line of the floor.
            let x = !rolling && gap < arm + 24 ? cats[i].x : min(300, max(20, yarn.x - way * (arm + 16)))
            _ = travel(i, to: CGPoint(x: x, y: floor), rolling || gap > 80 ? 92 : 40, dt)
        case .wiggle:
            cats[i].speed = 0; cats[i].right = way > 0
            set(i, .crouch); cats[i].u += dt / CatPose.period(.crouch)
            if gap > arm + 44 { change(rounds, .near) } else if elapsed > 0.55, abs(yarn.v) < 12 { change(rounds, .pounce) }
        case .pounce:
            if elapsed <= dt { cats[i].origin = CGPoint(x: cats[i].x, y: cats[i].y); yarn.v = 0 }
            let k = min(1, elapsed / 0.26), end = yarn.x - (cats[i].right ? 1 : -1) * arm
            cats[i].x = cats[i].origin.x + (end - cats[i].origin.x) * k; cats[i].lift = 26 * k * (1 - k)
            set(i, .leap); cats[i].u = 0.9 + k * 0.55
            if k >= 1 { cats[i].lift = 0; if rounds > 1 { change(rounds, .swat) } else { change(rounds, .hug) } }
        case .swat:
            if elapsed <= dt { cats[i].hits = 0 }
            set(i, .swat); if elapsed <= dt { cats[i].u = 0.62 }
            cats[i].u += dt / CatPose.period(.swat)
            // The paw is down at 0.25.
            if cats[i].hits == 0, cats[i].u >= 1.24 {
                cats[i].hits = 1
                let forward: CGFloat = cats[i].right ? 1 : -1, room = forward > 0 ? Self.yarnRoom.upperBound - yarn.x : yarn.x - Self.yarnRoom.lowerBound
                // At the wall it is hooked and sent back past the cat.
                yarn.v = (room < 46 ? -forward : forward) * random(105, 160)
            }
            if cats[i].u >= 1.62 { change(rounds - 1, .near) }
        case .hug:
            let seconds: CGFloat = 4.4, turn = cats[i].u * 2 * .pi, side: CGFloat = cats[i].right ? 1 : -1
            if elapsed <= dt { cats[i].origin = CGPoint(x: cats[i].x, y: cats[i].y) }
            // Rolls over onto its back, right where the ball is.
            let k = min(1, elapsed / 0.24)
            cats[i].x = cats[i].origin.x + side * arm * k
            set(i, .hug); cats[i].u += dt / CatPose.period(.hug)
            let u = cats[i].u - cats[i].u.rounded(.down), burst = u < 0.62 ? sin(u / 0.62 * .pi) : 0
            yarn.v = 0; yarn.lift += (10.6 * size * k - yarn.lift) * min(1, dt * 14)
            if k >= 1 { yarn.x += (cats[i].x - side * 0.8 * size + sin(turn * 5) * burst * 0.7 - yarn.x) * min(1, dt * 14) }
            yarn.angle += sin(turn * 5) * burst * dt * 9
            if elapsed > seconds { yarn.v = side * 46; next(i) }
        }
    }

    // MARK: - Entrances

    /// The cat and what it came with move together until it gets off.
    private mutating func ride(_ i: Int, _ ride: Ride, to target: CGPoint, _ dt: CGFloat) {
        let id = cats[i].id, elapsed = cats[i].elapsed, size = cats[i].size / 1.24, way: CGFloat = cats[i].x < target.x ? 1 : -1
        if elapsed <= dt {
            cats[i].origin = CGPoint(x: cats[i].x, y: target.y); cats[i].layer = nil; cats[i].speed = 0; cats[i].y = target.y
            cats[i].scale = ride == .gift ? 0.01 : 1
            if ride == .vacuum || ride == .basket { cats[i].right = way > 0; cats[i].face = way }
            props.removeAll { $0.owner == id }
            props.append(Prop(ride: ride, owner: id, provider: cats[i].provider, size: size, x: cats[i].x, y: target.y, lift: 0, way: way))
        }
        guard let p = props.firstIndex(where: { $0.owner == id && $0.alone == nil }) else { cats[i].lift = 0; cats[i].rotation = 0; cats[i].scale = 1; return next(i) }
        var done = false
        switch ride {
        case .vacuum:
            // At its own unhurried pace.
            cats[i].x += props[p].way * min(dt * 46, abs(target.x - cats[i].x)); cats[i].lift = 6 * size
            set(i, .sit); cats[i].u += dt / CatPose.period(.sit)
            done = abs(target.x - cats[i].x) < 0.5
        case .basket:
            let k = min(1, elapsed / 1.7), glide = 1 - pow(1 - k, 3)
            cats[i].x = cats[i].origin.x + (target.x - cats[i].origin.x) * glide; cats[i].lift = 3 * size
            cats[i].rotation = -0.1 * props[p].way * (1 - k) * (props[p].way > 0 ? 1 : -1); props[p].tilt = 0
            set(i, .sit); cats[i].u += dt / CatPose.period(.sit)
            done = elapsed > 2
        case .balloon:
            let k = min(1, elapsed / 3.4), left = 1 - k
            cats[i].lift = 178 * left * (0.35 + 0.65 * left); cats[i].x = target.x + sin(elapsed * 1.9) * 10 * left
            cats[i].rotation = sin(elapsed * 1.9 + 0.8) * 0.12 * min(1, left * 3)
            set(i, .reach); cats[i].u += dt / CatPose.period(.reach)
            props[p].tilt = sin(elapsed * 1.9) * 0.14
            done = k >= 1
        case .gift:
            // Falls, bounces, rattles, and then the lid flies off.
            let fall = min(1, elapsed / 0.42), bounce = (elapsed - 0.42) / 0.3
            props[p].lift = fall < 1 ? 190 * (1 - fall * fall) : bounce < 1 ? sin(bounce * .pi) * 9 : 0
            props[p].tilt = elapsed > 1 && elapsed < 1.7 ? sin(elapsed * 38) * 0.1 : 0
            if elapsed >= 1.8 { cats[i].scale = 1; cats[i].emote = (.star, 0); done = true }
        }
        if ride != .gift { props[p].x = cats[i].x; props[p].y = cats[i].y; props[p].lift = ride == .balloon ? cats[i].lift : 0 }
        if done {
            props[p].alone = 0; props[p].tilt = 0
            cats[i].lift = 0; cats[i].rotation = 0
            next(i)
        }
    }

    /// Left alone, they go: driving on, sliding back, floating off, fading.
    private mutating func moveProps(_ dt: CGFloat) {
        for p in props.indices {
            props[p].age += dt
            guard let alone = props[p].alone else { continue }
            props[p].alone = alone + dt
            switch props[p].ride {
            case .vacuum: props[p].x += props[p].way * dt * 46
            case .basket: if alone > 0.5 { props[p].x -= props[p].way * dt * min(170, (alone - 0.5) * 240) }
            case .balloon: props[p].lift += dt * min(60, alone * 60); props[p].x += sin(alone * 2) * dt * 8; props[p].tilt = sin(alone * 2) * 0.12
            case .gift: break
            }
        }
        // Whoever left in between takes it along.
        let here = Set(cats.map(\.id))
        props.removeAll { ($0.alone ?? 0) > ($0.ride == .gift ? 2.4 : 9) || ($0.alone == nil && !here.contains($0.owner)) || $0.x < -60 || $0.x > Self.size.width + 60 || $0.lift > 260 }
    }

    private mutating func kittenStep(_ i: Int, _ dt: CGFloat) {
        guard let m = cats.firstIndex(where: { $0.id == cats[i].mother }) else {
            if !cats[i].leaving { sendHome(i) }
            step(i, dt); return
        }
        if !cats[i].leaving, cats[i].scale < 1 { cats[i].scale = min(1, cats[i].scale + dt * 3) }
        let mother = cats[m], moving = mother.speed > 2 || mother.layer != nil, seat = cats[i].seat
        cats[i].seat = nil
        cats[i].still = moving ? 0 : cats[i].still + dt

        // On her back, or on the way up or down.
        switch cats[i].script.first {
        case .mount?, .dismount?:
            let up: Bool
            if case .mount? = cats[i].script.first { up = true } else { up = false }
            if cats[i].elapsed == 0 { cats[i].origin = CGPoint(x: cats[i].x, y: cats[i].y); cats[i].originLift = cats[i].lift }
            cats[i].elapsed += dt
            let k = min(1, cats[i].elapsed / 0.4), side: CGFloat = mother.right ? -1 : 1
            let end = up ? CGPoint(x: mother.x + side * 2, y: mother.y) : CGPoint(x: mother.x + side * 27, y: max(150, mother.y + 2)), height: CGFloat = up ? 15.4 : 0
            cats[i].x = cats[i].origin.x + (end.x - cats[i].origin.x) * k; cats[i].y = cats[i].origin.y + (end.y - cats[i].origin.y) * k
            cats[i].lift = cats[i].originLift + (height - cats[i].originLift) * k + sin(k * .pi) * 6
            cats[i].layer = up || k < 0.6 ? mother.depth + 0.4 : nil
            cats[i].right = up ? end.x > cats[i].origin.x : side > 0
            set(i, .leap); cats[i].u = 0.9 + k * 0.5
            if k >= 1 { cats[i].riding = up; if !up { cats[i].lift = 0 }; next(i) }
            return
        default: break
        }
        if cats[i].riding {
            cats[i].x = mother.x + (mother.right ? -2 : 2); cats[i].y = mother.y; cats[i].layer = mother.depth + 0.4
            // She gets up: hold on for a moment, then off.
            if ![.loaf, .sploot, .sleep, .sit, .groom].contains(mother.act) || cats[i].script.isEmpty { cats[i].script = [.dismount]; cats[i].elapsed = 0; return }
            step(i, dt); cats[i].layer = mother.depth + 0.4
            return
        }
        if cats[i].free || cats[i].leaving {
            if cats[i].script.isEmpty { cats[i].free = false } else { step(i, dt); return }
        }
        if !moving, cats[i].still > 0.8 + CGFloat(cats[i].order) * 0.35 {
            if cats[i].script.isEmpty { cats[i].script = kittenPlay(i, m); cats[i].elapsed = 0 }
            step(i, dt)
            return
        }
        // Single file behind her, like ducklings.
        cats[i].script = []; cats[i].elapsed = 0
        var target = behind(mother, CGFloat(cats[i].order + 1) * 17 + 6)
        if mother.speed <= 2 {
            // Chosen once and kept: no shuffling about.
            target = seat ?? freeSpot(i, near: target, way: hypot(target.x - cats[i].x, target.y - cats[i].y))
            cats[i].seat = target
        }
        let gap = hypot(target.x - cats[i].x, target.y - cats[i].y)
        if gap > (cats[i].speed > 0 ? 2 : 8) {
            _ = travel(i, to: target, max(16, min(92, gap * 2.6)), dt)
        } else {
            cats[i].speed = 0; set(i, .sit); cats[i].u += dt / CatPose.period(.sit)
        }
    }

    /// The point a given way back along her path.
    private func behind(_ mother: Cat, _ distance: CGFloat) -> CGPoint {
        var left = distance, last = CGPoint(x: mother.x, y: mother.y)
        for point in mother.trail.reversed() {
            let length = hypot(point.x - last.x, point.y - last.y)
            if length >= left, length > 0 { return CGPoint(x: last.x + (point.x - last.x) * left / length, y: last.y + (point.y - last.y) * left / length + 1.5) }
            left -= length; last = point
        }
        return CGPoint(x: min(306, max(14, last.x + (mother.right ? -left : left))), y: last.y + 1.5)
    }

    private mutating func finish(_ i: Int, _ dt: CGFloat) {
        // Back before it was gone, or never quite unpacked.
        if cats[i].scale < 1, !cats[i].leaving, !cats[i].isArriving { cats[i].scale = min(1, cats[i].scale + dt * 4) }
        // Something else came up during a jump: land all the same.
        if (cats[i].lift != 0 || cats[i].rotation != 0), !cats[i].riding, !cats[i].isAirborne {
            cats[i].lift = max(0, cats[i].lift - dt * 160)
            cats[i].rotation = abs(cats[i].rotation) < dt * 6 ? 0 : cats[i].rotation - (cats[i].rotation > 0 ? dt : -dt) * 6
        }
        if !cats[i].isKitten, cats[i].layer == nil {
            let here = CGPoint(x: cats[i].x, y: cats[i].y)
            if let last = cats[i].trail.last { if hypot(here.x - last.x, here.y - last.y) > 3 { cats[i].trail.append(here) } } else { cats[i].trail = [here] }
            if cats[i].trail.count > 60 { cats[i].trail.removeFirst(20) }
        }
        let goal = CatPose.at(cats[i].act, cats[i].u)
        // Too small to see on a kitten, and they change their minds all the time.
        cats[i].blend = cats[i].isKitten ? 1 : min(1, cats[i].blend + dt / 0.2)
        if let from = cats[i].blendFrom, cats[i].blend < 1 {
            let t = cats[i].blend
            cats[i].pose = .mix(from, goal, t * t * (3 - 2 * t))
        } else { cats[i].pose = goal; cats[i].blendFrom = nil; cats[i].blendAct = nil }
        cats[i].face += min(dt * 9, max(-dt * 9, (cats[i].right ? 1 : -1) - cats[i].face))
        cats[i].blink -= dt
        if cats[i].blink < -0.13 { cats[i].blink = random(1.6, 5.5) }
        cats[i].rise += min(dt * 1.6, max(-dt * 1.6, (cats[i].asleep ? 0.5 : 0.8 + 0.2 * sin(time * 0.9 + CGFloat(i))) - cats[i].rise))
        cats[i].gaze = sin(time * 0.7 + CGFloat(i) * 2.1) * (cats[i].act == .sit ? 1 : 0.2)
        if let (emote, age) = cats[i].emote { cats[i].emote = age + dt < 1.4 ? (emote, age + dt) : nil }
    }
}
