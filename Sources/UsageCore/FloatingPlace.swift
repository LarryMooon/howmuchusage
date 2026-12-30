import CoreGraphics

/// Where a point lies among the screens (y growing upward, as AppKit has it).
public enum FloatingPlace {
    /// Only the screen the point is on counts: with one display above another,
    /// the upper one lies beyond the lower one's menu bar.
    public static func isMenuBar(_ point: CGPoint, screens: [(frame: CGRect, visible: CGRect)]) -> Bool {
        guard let screen = screens.first(where: { point.x >= $0.frame.minX && point.x <= $0.frame.maxX && point.y > $0.frame.minY && point.y <= $0.frame.maxY }) else { return false }
        return point.y > screen.visible.maxY - 2
    }

    /// Whether the pointer is on the menu bar item whose window is at `item`.
    /// Every display shows the item, but only one of them has the window: on
    /// the others anywhere in the menu bar will do.
    public static func isOnItem(_ point: CGPoint, item: CGRect, screens: [(frame: CGRect, visible: CGRect)]) -> Bool {
        guard let here = screens.first(where: { point.x >= $0.frame.minX && point.x <= $0.frame.maxX && point.y > $0.frame.minY && point.y <= $0.frame.maxY }) else { return false }
        // A menu bar that hides itself keeps the item just above the screen.
        var home = here.frame
        home.size.height += item.height
        guard home.contains(CGPoint(x: item.midX, y: item.midY)) else { return isMenuBar(point, screens: screens) }
        return point.x >= item.minX - 2 && point.x <= item.maxX + 2 && point.y > here.frame.maxY - item.height - 2
    }
}
