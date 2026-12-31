import SwiftUI

enum LayoutMetrics {
    static let splitBarHeight: CGFloat = 32
    /// Below this height, usually because of the iPhone keyboard, typing gets all the room.
    static let fullLayoutMinimumHeight: CGFloat = 600

    /// - Parameter fraction: The share the user picked, or a negative number for the automatic size.
    ///   Output that shows nothing yet leaves the room to the editor.
    static func outputPaneHeight(totalHeight: CGFloat, hasGraphics: Bool, isEmpty: Bool = false, fraction: Double = -1) -> CGFloat {
        let available = max(0, totalHeight)
        if fraction >= 0 { return available * min(fraction, 1) }
        if isEmpty { return min(available * 0.5, 80) }
        let automatic: CGFloat = hasGraphics ? 0.5 : 0.32
        return min(available * 0.5, max(80, available * automatic))
    }

    static func isCompact(_ sizeClass: UserInterfaceSizeClass?) -> Bool {
        sizeClass == .compact
    }

    static func lineNumberGutterWidth(compact: Bool) -> CGFloat {
        compact ? 36 : 48
    }

    static func welcomeMaxWidth(compact: Bool) -> CGFloat {
        compact ? 340 : 520
    }

    /// Next to a picture the text keeps a few lines and the picture gets the rest.
    static func outputTextMaxHeight(totalHeight: CGFloat, hasGraphics: Bool) -> CGFloat {
        hasGraphics ? min(72, totalHeight * 0.3) : .infinity
    }

    static let menuItemHeight: CGFloat = 36
    private static let bottomBarsHeight: CGFloat = 88

    /// Longer menus than this scroll, so they never cover the bars at the bottom.
    static func dropdownAvailableHeight(screenHeight: CGFloat, menuHeaderHeight: CGFloat) -> CGFloat {
        max(0, screenHeight - menuHeaderHeight - bottomBarsHeight)
    }
}
