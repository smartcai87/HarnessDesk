import Foundation

/// The source stays in place in the model until the mouse is released.
public struct SidebarDrag: Equatable {
    public static let height: CGFloat = 57
    public static let spacing: CGFloat = 3
    private static let pitch = height + spacing
    public let source: Int
    public let destination: Int
    private let translation: CGFloat

    public init(source: Int, count: Int, distance: CGFloat) {
        self.source = source
        let last = max(0, count - 1)
        let slot = min(max(CGFloat(source) + distance / Self.pitch, 0), CGFloat(last))
        destination = Int(slot.rounded())
        translation = (slot - CGFloat(source)) * Self.pitch
    }

    public func offset(for row: Int) -> CGFloat {
        if row == source { return translation }
        if row > source && row <= destination { return -Self.pitch }
        if row < source && row >= destination { return Self.pitch }
        return 0
    }

    public func applying<Element>(to items: [Element]) -> [Element] {
        guard source != destination, items.indices.contains(source), items.indices.contains(destination) else { return items }
        var result = items
        let moving = result.remove(at: source)
        result.insert(moving, at: destination)
        return result
    }
}
