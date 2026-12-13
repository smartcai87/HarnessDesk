import CoreGraphics

/// Core Graphics reports window origins from the top of the primary screen.
/// AppKit uses the bottom of that screen, even for a display above or to its left.
public enum GuidePlacement {
    public static let size = CGSize(width: 344, height: 68)

    public static func appKitFrame(_ bounds: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: bounds.minX, y: primaryTop - bounds.maxY, width: bounds.width, height: bounds.height)
    }

    public static func frame(under settings: CGRect?, on visible: CGRect) -> CGRect {
        let safe = visible.insetBy(dx: 8, dy: 8)
        let center = settings?.midX ?? safe.midX
        var y = safe.minY + 8
        if let settings {
            let below = settings.minY - size.height - 8
            // When there is no room below, keep the bottom control strip accessible.
            y = below >= safe.minY ? below : max(settings.minY, visible.minY) + 48
        }
        return CGRect(x: min(max(safe.minX, (center - size.width / 2).rounded()), safe.maxX - size.width),
                      y: min(max(safe.minY, y.rounded()), safe.maxY - size.height),
                      width: size.width, height: size.height)
    }
}
