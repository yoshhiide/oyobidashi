import CoreGraphics

public enum WindowFrameRestoreEvaluator {
    public static func succeeded(
        canSetPosition: Bool,
        canSetSize: Bool,
        positionSucceeded: Bool?,
        sizeSucceeded: Bool?,
        expectedFrame: CGRect,
        actualFrame: CGRect?,
        tolerance: CGFloat = 2
    ) -> Bool {
        guard canSetPosition || canSetSize else {
            return false
        }
        if canSetPosition, positionSucceeded != true {
            return false
        }
        if canSetSize, sizeSucceeded != true {
            return false
        }
        guard let actualFrame else {
            return false
        }
        if canSetPosition,
           (!matches(expectedFrame.origin.x, actualFrame.origin.x, tolerance: tolerance)
               || !matches(expectedFrame.origin.y, actualFrame.origin.y, tolerance: tolerance)) {
            return false
        }
        if canSetSize,
           (!matches(expectedFrame.width, actualFrame.width, tolerance: tolerance)
               || !matches(expectedFrame.height, actualFrame.height, tolerance: tolerance)) {
            return false
        }
        return true
    }

    private static func matches(_ expected: CGFloat, _ actual: CGFloat, tolerance: CGFloat) -> Bool {
        abs(expected - actual) <= max(tolerance, 0)
    }
}
