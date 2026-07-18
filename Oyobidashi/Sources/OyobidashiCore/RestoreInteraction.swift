import CoreGraphics

public enum ConsecutiveMatchVerifier {
    public static func satisfiesEventually<Value>(
        requiredConsecutiveMatches: Int,
        maximumAttempts: Int,
        read: () -> Value,
        matches: (Value) -> Bool,
        wait: () -> Void
    ) -> Bool {
        let required = max(requiredConsecutiveMatches, 1)
        let attempts = max(maximumAttempts, 1)
        var consecutiveMatches = 0

        for attempt in 0..<attempts {
            if matches(read()) {
                consecutiveMatches += 1
                if consecutiveMatches >= required {
                    return true
                }
            } else {
                consecutiveMatches = 0
            }

            if attempt < attempts - 1 {
                wait()
            }
        }
        return false
    }
}

public enum BatchConsecutiveMatchVerifier {
    public static func successesEventually<Key: Hashable>(
        keys: [Key],
        requiredConsecutiveMatches: Int,
        maximumAttempts: Int,
        readMatches: (Key) -> Bool,
        wait: () -> Void
    ) -> Set<Key> {
        let required = max(requiredConsecutiveMatches, 1)
        let attempts = max(maximumAttempts, 1)
        var seen: Set<Key> = []
        let orderedKeys = keys.filter { seen.insert($0).inserted }
        var pending = Set(orderedKeys)
        var consecutiveMatches = Dictionary(
            uniqueKeysWithValues: orderedKeys.map { ($0, 0) }
        )
        var successes: Set<Key> = []

        for attempt in 0..<attempts {
            for key in orderedKeys where pending.contains(key) {
                if readMatches(key) {
                    let matches = consecutiveMatches[key, default: 0] + 1
                    consecutiveMatches[key] = matches
                    if matches >= required {
                        pending.remove(key)
                        successes.insert(key)
                    }
                } else {
                    consecutiveMatches[key] = 0
                }
            }

            if pending.isEmpty {
                break
            }
            if attempt < attempts - 1 {
                wait()
            }
        }
        return successes
    }
}

public enum WindowFrameBatchPolicy {
    public static let sampleInterval: Double = 0.1
    public static let requiredConsecutiveSamples = 10
    public static let maximumSamples = 25
    public static let maximumConcurrentApplicationGroups = 3
    public static let maximumFinalFrameRequestAttempts = 2

    public static var minimumStableDuration: Double {
        Double(requiredConsecutiveSamples - 1) * sampleInterval
    }
}

public enum WindowFrameSettlementVerifier {
    public static func framesMatch(
        accessibilityFrame: CGRect?,
        windowServerFrame: CGRect?,
        expectedFrame: CGRect,
        tolerance: CGFloat = 1
    ) -> Bool {
        let permittedDifference = max(tolerance, 0)
        guard let accessibilityFrame,
              let windowServerFrame
        else {
            return false
        }
        return frameMatches(
            accessibilityFrame,
            expectedFrame,
            tolerance: permittedDifference
        ) && frameMatches(
            windowServerFrame,
            expectedFrame,
            tolerance: permittedDifference
        )
    }

    private static func frameMatches(
        _ lhs: CGRect,
        _ rhs: CGRect,
        tolerance: CGFloat
    ) -> Bool {
        abs(lhs.minX - rhs.minX) <= tolerance
            && abs(lhs.minY - rhs.minY) <= tolerance
            && abs(lhs.width - rhs.width) <= tolerance
            && abs(lhs.height - rhs.height) <= tolerance
    }
}
