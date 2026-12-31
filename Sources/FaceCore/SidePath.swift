/// The last step of a scan: the phone sees each side of the head, for the ears and the hair behind them, and then moves over the top to the back.
public struct SidePath: Sendable {
    public enum Side: Sendable, CaseIterable { case left, right, top, back }

    /// The furthest angle at which each side of the head was measured, in degrees from the front. For the top and the back, in degrees along the way over the head.
    public private(set) var reached: [Side: Float] = [.left: 0, .right: 0, .top: 0, .back: 0]
    /// The side that the person must show now. Nil when all are done.
    public private(set) var current: Side? = .left
    private var isReturning = false

    /// A side is complete behind the ear. Someone who cannot turn that far can look back after the minimum.
    /// The top is complete when the phone is almost above the head. An arm hardly reaches further back than the goal of the back.
    static func goal(_ side: Side) -> Float { side == .top ? 75 : side == .back ? 140 : 120 }
    static func minimum(_ side: Side) -> Float { side == .top ? 50 : side == .back ? 100 : 80 }
    /// The way to the back starts where the top ends.
    private static func start(_ side: Side) -> Float { side == .back ? goal(.top) : 0 }
    static let front: Float = 25, level: Float = 35, steep: Float = 45, behind: Float = 150

    public init() {}

    /// Degrees along the way over the head: 0 at the face, 90 above, 180 behind. Nil when the phone looks at the face or a side.
    /// High above the head, left and right have no meaning.
    public static func over(yaw: Float, pitch: Float) -> Float? {
        guard pitch > steep || abs(yaw) > behind || pitch > front && abs(yaw) < front else { return nil }
        return abs(yaw) > 90 ? 180 - pitch : pitch
    }

    public var instruction: String {
        if isReturning { return "Good. Now look at the phone again" }
        return switch current {
        case .left: "Hold the phone out to your left. Turn your head slowly to the right"
        case .right: "Now hold the phone out to your right. Turn your head slowly to the left"
        case .top: "Keep your head still. Move the phone slowly up, above your hair, screen down"
        case .back: "Good. Move on slowly, down behind your head"
        case nil: "Scan complete"
        }
    }

    public func fraction(_ side: Side) -> Double { isDone(side) ? 1 : Double(min(max(reached[side, default: 0] - Self.start(side), 0) / (Self.goal(side) - Self.start(side)), 0.99)) }
    private func isDone(_ side: Side) -> Bool { reached[side, default: 0] >= Self.goal(side) || (hasMinimum(side) && current != side) }
    private func hasMinimum(_ side: Side) -> Bool { reached[side, default: 0] >= Self.minimum(side) }

    /// The angles of the phone seen from the head, in degrees. Positive is the person's own left, and up.
    /// Returns true when the instruction changed.
    public mutating func update(yaw: Float, pitch: Float = 0) -> Bool {
        guard let side = current else { return false }
        if let over = Self.over(yaw: yaw, pitch: pitch) {
            for part in [Side.top, .back] { reached[part] = max(reached[part, default: 0], over) }
        } else {
            reached[.left] = max(reached[.left, default: 0], yaw)
            reached[.right] = max(reached[.right, default: 0], -yaw)
        }
        let best = reached[side, default: 0]
        if !isReturning, best >= Self.goal(side) {
            if side == .top {
                current = .back
                return true
            }
            // After the last side there is nothing left to look at.
            if Side.allCases.allSatisfy(hasMinimum) { current = nil } else { isReturning = true }
            return true
        }
        guard abs(yaw) < Self.front, pitch < Self.level else { return false }
        // The person may have started with the other side.
        guard Side.allCases.contains(where: hasMinimum) else { return false }
        isReturning = false
        // Someone who cannot reach the back looks at the phone again and is done.
        let next = [Side.left, .right, .top].first { !hasMinimum($0) }
        defer { current = next }
        return next != side
    }
}
