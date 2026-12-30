import CoreGraphics

/// Where a point lies among the screens (y growing upward, as AppKit has it).
public enum FloatingPlace {
    /// Only the screen the point is on counts: with one display above another,
    /// the upper one lies beyond the lower one's menu bar.
    public static func isMenuBar(_ point: CGPoint, screens: [(frame: CGRect, visible: CGRect)]) -> Bool {
        guard let screen = screens.first(where: { point.x >= $0.frame.minX && point.x <= $0.frame.maxX && point.y > $0.frame.minY && point.y <= $0.frame.maxY }) else { return false }
        return point.y > screen.visible.maxY - 2
    }
}
