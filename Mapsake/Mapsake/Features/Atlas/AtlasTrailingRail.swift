import SwiftUI

/// The closed iPhone Duo shows its status items and tab rail in a trailing column, which leaves
/// empty space between them. Atlas moves Reset, Saved views and Filters into that space so the
/// map gains the row those controls used to take. Every other layout keeps them under the picker.
nonisolated enum AtlasTrailingRail {
    static let buttonSize: CGFloat = 44
    static let spacing: CGFloat = 10
    /// Filters, Saved views and Reset. Reset appears only after the map moves, so the column
    /// reserves its slot to keep the other two buttons still.
    static let columnHeight = buttonSize * 3 + spacing * 2
    /// In window points, centered 48 from the trailing edge. The status items grow with what the
    /// system shows: on a closed iPhone Duo with the location arrow, battery percentage and page
    /// dots they end about 202 down (the iOS 27.1 Simulator shows fewer and ends near 151). The
    /// tab rail's glass starts about 392 down (0.578 of the 678-point window) on both. They are
    /// fixed to the window, so banners that shift the app's safe area must not move the column.
    static let statusClearance: CGFloat = 202
    static let railStartFraction: CGFloat = 0.578
    static let systemRailCenterFromEdge: CGFloat = 48

    /// Whether the system rail is on the trailing edge, from the canvas's safe-area measurement.
    static func isAvailable(size: CGSize, insets: EdgeInsets) -> Bool {
        // Portrait with a wide trailing inset the leading edge does not share is a trailing system
        // rail. Landscape iPhones have matching side insets and iPads keep their sidebar leading.
        guard size.width > 0, size.height > size.width,
              insets.trailing >= 56, insets.trailing - insets.leading >= 40 else { return false }
        // Fall back to the header row when the free gap is too short for the whole column.
        return (size.height + insets.top + insets.bottom) * railStartFraction - statusClearance >= columnHeight
    }

    /// Column center in window coordinates for a window of this size: midway between the fullest
    /// status items and the tab rail, which leaves about 19 points on each side.
    static func center(inWindow window: CGSize) -> CGPoint {
        CGPoint(x: window.width - systemRailCenterFromEdge,
                y: (statusClearance + window.height * railStartFraction) / 2)
    }

    /// The same center in the coordinates of a view whose window-space origin is `origin`.
    static func localCenter(origin: CGPoint, window: CGSize) -> CGPoint {
        let center = center(inWindow: window)
        return CGPoint(x: center.x - origin.x, y: center.y - origin.y)
    }
}

/// What the Atlas canvas measures to place the closed Duo rail column.
nonisolated struct AtlasRailMeasurement: Equatable, Sendable {
    var available: Bool
    var origin: CGPoint
}
