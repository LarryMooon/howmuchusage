import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import UsageCore

/// Renders every pal skin in every state, at 1× and 2× (Retina) menu bar
/// size, onto dark and light strips, so skins can be checked without the app.
enum PalSheet {
    static let states: [(String, PalMood, PalMood)] = [
        ("normal", PalMood(session: 78, weekly: 42), PalMood(session: 64, weekly: 87)),
        ("low", PalMood(session: 8, weekly: 4), PalMood(session: 36, weekly: 9)),
        ("week used up", PalMood(session: 0, weekly: 0, sleeping: true), PalMood(session: 64, weekly: 87)),
        ("waiting", PalMood(session: 0, weekly: 0, waiting: true), PalMood(session: 64, weekly: 87)),
        ("busy", PalMood(session: 78, weekly: 42, activity: 2, frame: 1), PalMood(session: 64, weekly: 87, activity: 1, frame: 2)),
        ("no 5h limit", unlimited(weekly: 72), unlimited(weekly: 45, frame: 4)),
        ("no 5h limit, week low", unlimited(weekly: 8), unlimited(weekly: 100, frame: 2)),
    ]

    private static func unlimited(weekly: Int, frame: Int = 0) -> PalMood {
        var mood = PalMood(session: 100, weekly: weekly, frame: frame)
        mood.unlimited = true
        return mood
    }

    static func write(to url: URL) throws {
        let kinds = PalKind.allCases
        let pairs = kinds.map { ($0, $0) } + [(PalKind.fox, PalKind.cat), (.whale, .snail)]
        let pairWidth = PixelPals.pairWidth(count: 2)
        let cellWidth = pairWidth * 3 + 24        // 1× + 2× side by side
        let cellHeight = 24 * 2 * 2 + 8           // dark and light strips at 2× height
        let width = cellWidth * states.count + 8
        let height = cellHeight * pairs.count + 8
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        // Top-left origin, like the menu bar view.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        for (row, pair) in pairs.enumerated() {
            for (column, state) in states.enumerated() {
                let pals = [(kind: pair.0, mood: state.1), (kind: pair.1, mood: state.2)]
                let pixels = PixelPals.pixels(for: pals, scene: nil)
                let x0 = 4 + column * cellWidth, y0 = 4 + row * cellHeight
                for (strip, background) in [(0, 0x2B3438), (1, 0xE6E9E9)] as [(Int, UInt32)] {
                    let y = y0 + strip * 48
                    fill(context, background, CGRect(x: x0, y: y, width: cellWidth - 8, height: 46))
                    draw(context, pixels, waiting: [state.1.waiting, state.2.waiting], dark: strip == 0, at: CGPoint(x: x0 + 4, y: y + 2), scale: 1)
                    draw(context, pixels, waiting: [state.1.waiting, state.2.waiting], dark: strip == 0, at: CGPoint(x: x0 + 8 + pairWidth, y: y + 2), scale: 2)
                }
            }
        }

        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    private static func draw(_ context: CGContext, _ pixels: [PalPixel], waiting: [Bool], dark: Bool, at origin: CGPoint, scale: CGFloat) {
        let providers: [Provider] = [.claude, .codex]
        for pixel in pixels {
            let slot = max(0, pixel.slot)
            let rgb = PalPalette.rgb(pixel.ink, provider: providers[slot], waiting: pixel.slot >= 0 && waiting[slot], darkBar: dark)
            fill(context, rgb, CGRect(x: origin.x + CGFloat(pixel.x) * scale, y: origin.y + CGFloat(pixel.y) * scale,
                                      width: CGFloat(pixel.width) * scale, height: CGFloat(pixel.height) * scale))
        }
    }

    private static func fill(_ context: CGContext, _ rgb: UInt32, _ rect: CGRect) {
        context.setFillColor(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                             blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        context.fill(rect)
    }
}
