import Foundation
import Synchronization

/// Where new ids, nonces and timestamps come from. Tests use `counting`.
public struct BoardIDs: Sendable {
    public var makeID: @Sendable () -> String
    public var makeNonce: @Sendable () -> Int
    public var nowMilliseconds: @Sendable () -> Double

    public init(makeID: @escaping @Sendable () -> String, makeNonce: @escaping @Sendable () -> Int,
                nowMilliseconds: @escaping @Sendable () -> Double) {
        self.makeID = makeID; self.makeNonce = makeNonce; self.nowMilliseconds = nowMilliseconds
    }

    public static let live = BoardIDs(
        makeID: { UUID().uuidString.lowercased() },
        makeNonce: { Int.random(in: 1...Int(Int32.max)) },
        nowMilliseconds: { (Date().timeIntervalSince1970 * 1000).rounded() }
    )

    private final class Counter: Sendable {
        let ids = Mutex(0)
        let nonces = Mutex(0)
    }

    /// "id-1", "id-2", …; nonces 1, 2, …; a fixed clock.
    public static func counting(now: Double) -> BoardIDs {
        let counter = Counter()
        return BoardIDs(
            makeID: { "id-\(counter.ids.withLock { $0 += 1; return $0 })" },
            makeNonce: { counter.nonces.withLock { $0 += 1; return $0 } },
            nowMilliseconds: { now }
        )
    }
}
