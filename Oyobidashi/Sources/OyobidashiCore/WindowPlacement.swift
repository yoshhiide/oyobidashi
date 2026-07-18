import CoreGraphics

public enum WindowPlacement {
    public static func centeredFrame(
        windowSize: CGSize,
        targetScreenFrame: CGRect
    ) -> CGRect {
        let width = min(max(windowSize.width, 1), max(targetScreenFrame.width, 1))
        let height = min(max(windowSize.height, 1), max(targetScreenFrame.height, 1))
        return CGRect(
            x: targetScreenFrame.midX - width / 2,
            y: targetScreenFrame.midY - height / 2,
            width: width,
            height: height
        )
    }

    public static func restoredFrame(
        savedFrame: CGRect,
        savedScreenFrame: CGRect?,
        targetScreenFrame: CGRect
    ) -> CGRect {
        guard targetScreenFrame.width > 0, targetScreenFrame.height > 0 else {
            return savedFrame
        }

        let width = min(max(savedFrame.width, 1), targetScreenFrame.width)
        let height = min(max(savedFrame.height, 1), targetScreenFrame.height)
        let targetTravelX = max(targetScreenFrame.width - width, 0)
        let targetTravelY = max(targetScreenFrame.height - height, 0)

        let x: CGFloat
        let y: CGFloat
        if let savedScreenFrame,
           savedScreenFrame.width > 0,
           savedScreenFrame.height > 0 {
            let savedTravelX = max(savedScreenFrame.width - savedFrame.width, 0)
            let savedTravelY = max(savedScreenFrame.height - savedFrame.height, 0)
            let relativeX = savedTravelX > 0
                ? clamp((savedFrame.minX - savedScreenFrame.minX) / savedTravelX)
                : 0
            let relativeY = savedTravelY > 0
                ? clamp((savedFrame.minY - savedScreenFrame.minY) / savedTravelY)
                : 0
            x = targetScreenFrame.minX + relativeX * targetTravelX
            y = targetScreenFrame.minY + relativeY * targetTravelY
        } else {
            x = min(max(savedFrame.minX, targetScreenFrame.minX), targetScreenFrame.minX + targetTravelX)
            y = min(max(savedFrame.minY, targetScreenFrame.minY), targetScreenFrame.minY + targetTravelY)
        }

        return CGRect(x: x, y: y, width: width, height: height)
    }

    private static func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, 0), 1)
    }
}
