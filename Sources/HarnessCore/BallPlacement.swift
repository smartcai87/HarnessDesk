import CoreGraphics

/// The ball rests against the left or right edge of a display. Only the side and
/// the relative height are kept, so the spot survives a change of resolution.
public struct BallPlacement: Equatable, Sendable {
    public enum Edge: String, Sendable { case left, right }

    public static let disc: CGFloat = 44
    /// Transparent room around the disc for its badge.
    public static let inset: CGFloat = 6
    public static let ball = CGSize(width: disc + 2 * inset, height: disc + 2 * inset)
    public static let listWidth: CGFloat = 292
    public static let margin: CGFloat = 8
    public static let gap: CGFloat = 8

    public let edge: Edge
    /// 0 rests on the bottom of the visible area, 1 touches its top.
    public let lift: CGFloat

    public init(edge: Edge = .right, lift: CGFloat = 0.64) {
        self.edge = edge
        self.lift = min(max(lift, 0), 1)
    }

    /// Whichever side is nearer wins when the ball is dropped.
    public init(dropped frame: CGRect, in visible: CGRect) {
        let travel = visible.height - Self.disc - 2 * Self.margin
        self.init(edge: frame.midX < visible.midX ? .left : .right,
                  lift: travel > 0 ? (frame.minY + Self.inset - visible.minY - Self.margin) / travel : 0)
    }

    public func frame(in visible: CGRect) -> CGRect {
        let travel = max(visible.height - Self.disc - 2 * Self.margin, 0)
        let x = edge == .left ? visible.minX + Self.margin : visible.maxX - Self.margin - Self.disc
        let y = visible.minY + Self.margin + travel * lift
        return CGRect(x: (x - Self.inset).rounded(), y: (y - Self.inset).rounded(),
                      width: Self.ball.width, height: Self.ball.height)
    }

    /// The list opens toward the middle of the display, its top level with the disc,
    /// and is shortened rather than pushed off the display.
    public static func list(beside ball: CGRect, size: CGSize, in visible: CGRect) -> CGRect {
        let safe = visible.insetBy(dx: margin, dy: margin)
        let disc = ball.insetBy(dx: inset, dy: inset)
        let height = min(size.height, safe.height)
        let x = ball.midX < visible.midX ? disc.maxX + gap : disc.minX - gap - size.width
        return CGRect(x: min(max(safe.minX, x.rounded()), safe.maxX - size.width),
                      y: min(max(safe.minY, (disc.maxY - height).rounded()), safe.maxY - height),
                      width: size.width, height: height)
    }

    /// A short note sits where the list opens, level with the middle of the disc.
    public static func note(beside ball: CGRect, size: CGSize, in visible: CGRect) -> CGRect {
        var frame = list(beside: ball, size: size, in: visible)
        let safe = visible.insetBy(dx: margin, dy: margin)
        frame.origin.y = min(max(safe.minY, (ball.midY - frame.height / 2).rounded()), safe.maxY - frame.height)
        return frame
    }
}
