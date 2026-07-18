public struct WindowRestoreReport: Equatable {
    public let requestedCount: Int
    public let matchedCount: Int
    public let frameRestoredCount: Int
    public let frameFailureCount: Int
    public let spaceFailureCount: Int

    public init(
        requestedCount: Int,
        matchedCount: Int,
        frameRestoredCount: Int,
        frameFailureCount: Int,
        spaceFailureCount: Int
    ) {
        self.requestedCount = max(requestedCount, 0)
        self.matchedCount = max(matchedCount, 0)
        self.frameRestoredCount = max(frameRestoredCount, 0)
        self.frameFailureCount = max(frameFailureCount, 0)
        self.spaceFailureCount = max(spaceFailureCount, 0)
    }

    public var unavailableCount: Int {
        max(requestedCount - matchedCount, 0)
    }

    public var isComplete: Bool {
        requestedCount > 0
            && frameRestoredCount == requestedCount
            && frameFailureCount == 0
            && spaceFailureCount == 0
    }

    public var hasAnyFrameSuccess: Bool {
        frameRestoredCount > 0
    }
}
