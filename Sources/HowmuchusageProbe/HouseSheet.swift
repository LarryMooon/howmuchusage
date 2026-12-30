import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import UsageCore

/// Lets the cat house run with made-up sessions and writes frames, so its
/// motion can be checked without the app. Also prints what a frame costs.
enum HouseSheet {
    static func write(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func child(_ n: Int) -> AgentSession.Child { .init(id: "k\(n)", title: "Task \(n)") }
        var sessions: [AgentSession] = [
            .init(id: "a", provider: .claude, name: "Project A", project: "A", state: .working, children: [child(1), child(2), child(3)]),
            .init(id: "b", provider: .claude, name: "Project B", project: "B", state: .working),
            .init(id: "c", provider: .codex, name: "Project C", project: "C", state: .working),
            .init(id: "d", provider: .codex, name: "Project D", project: "D", state: .working)
        ]
        sessions += (0..<5).map { .init(id: "r\($0)", provider: $0 % 2 == 0 ? .claude : .codex, name: "Rest \($0)", project: "R", state: .resting) }
        let kinds: [Provider: RunnerKind] = [.claude: .cat, .codex: .cat]
        for (name, look, dark, seed) in [("silhouette", RunnerLook.silhouette, true, UInt64(7)), ("line", .line, false, 21)] {
            var house = CatHouse(seed: seed)
            house.settle(sessions, kinds: kinds)
            let theme = HouseTheme(dark: dark, look: look)
            var spent = 0.0
            for frame in 0..<480 {
                var now = sessions
                if frame >= 120 { now[0].children.append(child(4)) }
                if frame >= 300 { now[0].children.removeFirst() }
                if frame % 40 == 0 { house.update(now, kinds: kinds) }
                if frame == 380 { house.tap(at: CGPoint(x: 230, y: 172)) }
                house.advance(by: 0.05)
                let start = Date()
                let image = try picture(house, theme)
                spent += Date().timeIntervalSince(start)
                if frame % 2 == 0 { try save(image, to: folder.appendingPathComponent(String(format: "\(name)-%03d.png", frame / 2))) }
            }
            print(String(format: "\(name): %.1f ms a frame, %.0f%% CPU at 20 a second", spent / 480 * 1000, spent / 480 * 2000))
        }
    }

    private static func picture(_ house: CatHouse, _ theme: HouseTheme) throws -> CGImage {
        let size = CatHouse.size, k: CGFloat = 2
        guard let c = HouseBitmap.make(width: Int(size.width * k), height: Int(size.height * k)) else { throw CocoaError(.fileWriteUnknown) }
        c.translateBy(x: 0, y: size.height * k); c.scaleBy(x: k, y: -k)
        house.draw(in: c, theme: theme, scale: k)
        guard let image = c.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return image
    }

    private static func save(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
