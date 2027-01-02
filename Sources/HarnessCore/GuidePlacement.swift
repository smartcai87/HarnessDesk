import CoreGraphics
import Foundation

/// Core Graphics reports window origins from the top of the primary screen.
/// AppKit uses the bottom of that screen, even for a display above or to its left.
public enum GuidePlacement {
    public static func appKitFrame(_ bounds: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: bounds.minX, y: primaryTop - bounds.maxY, width: bounds.width, height: bounds.height)
    }

    /// Where a guide of that size goes: below that window of System Settings. Without room there it lies across
    /// the lower end, or stands `beside` the window.
    public static func frame(_ size: CGSize, under settings: CGRect?, beside: Bool = false, on visible: CGRect) -> CGRect {
        let safe = visible.insetBy(dx: 8, dy: 8)
        var x = (settings?.midX ?? safe.midX) - size.width / 2
        var y = safe.minY + 8
        if let settings {
            let below = settings.minY - size.height - 8
            if below >= safe.minY {
                y = below
            } else if beside {
                // A small display has no room there either. Then it lies over the right side, above the buttons at the lower edge.
                let left = settings.minX - size.width - 8
                x = left >= safe.minX ? left : settings.maxX + 8
                y = settings.minY + 72
            } else {
                // Keep the bottom control strip accessible.
                y = max(settings.minY, visible.minY) + 48
            }
        }
        return CGRect(x: min(max(safe.minX, x.rounded()), safe.maxX - size.width),
                      y: min(max(safe.minY, y.rounded()), safe.maxY - size.height),
                      width: size.width, height: size.height)
    }
}

/// When the guide for Accessibility access is on screen, and with which window.
public struct GuideCourse {
    /// How an app gets that access.
    public enum Way {
        /// It is dropped into the list and switched on.
        case drop
        /// Since macOS 27.3 it is chosen in the list, and after it, in windows of their own, the apps it may control.
        case choose
    }
    public enum Settings {
        case gone, behind, front
    }
    public enum Step: Equatable {
        /// Out of sight, for now.
        case away
        /// With this window. Nil when System Settings is in front and has none to be found.
        case at(CGRect?)
        case over
    }

    public let way: Way
    private var seen = false

    public init(_ way: Way) { self.way = way }

    /// `windows` are those of System Settings, from the front to the back.
    public mutating func next(after elapsed: TimeInterval, settings: Settings, windows: [CGRect], trusted: Bool) -> Step {
        guard elapsed < 600, !(way == .drop && trusted) else { return .over }
        // It takes a moment to come up. Once it was there, it is only gone when it quit: its window can be minimized, another
        // app can be in front for a while, and there may be more to do after that.
        guard settings == .front else { return (seen ? settings == .gone : elapsed > 10) ? .over : .away }
        guard let front = windows.first else { return seen || elapsed < 1.2 ? .away : .at(nil) }
        // The first app that is allowed counts already, while the others are still to be chosen.
        if trusted, windows.count == 1 { return .over }
        seen = true
        // macOS asks in windows of their own. Until that is answered, those behind cannot be used and may be covered.
        return .at(front)
    }
}
