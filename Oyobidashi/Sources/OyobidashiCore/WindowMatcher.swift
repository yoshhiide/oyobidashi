import CoreGraphics
import Foundation

public struct CurrentWindowDescriptor: Equatable {
    public let id: CGWindowID?
    public let pid: pid_t
    public let title: String?
    public let identifier: String?
    public let frame: CGRect
    public let layer: Int
    public let canSetPosition: Bool
    public let canSetSize: Bool

    public init(
        id: CGWindowID?,
        pid: pid_t,
        title: String?,
        identifier: String?,
        frame: CGRect,
        layer: Int = 0,
        canSetPosition: Bool = true,
        canSetSize: Bool = true
    ) {
        self.id = id
        self.pid = pid
        self.title = title
        self.identifier = identifier
        self.frame = frame
        self.layer = layer
        self.canSetPosition = canSetPosition
        self.canSetSize = canSetSize
    }
}

public struct WindowMatch: Equatable {
    public let savedIndex: Int
    public let currentIndex: Int

    public init(savedIndex: Int, currentIndex: Int) {
        self.savedIndex = savedIndex
        self.currentIndex = currentIndex
    }
}

public enum WindowMatcher {
    public static func matches(
        saved: [SavedWindow],
        current: [CurrentWindowDescriptor]
    ) -> [WindowMatch] {
        guard !saved.isEmpty, !current.isEmpty else {
            return []
        }

        let geometryFallbacks = geometryFallbackMatrix(saved: saved, current: current)
        let scores = saved.indices.map { savedIndex in
            current.indices.map { currentIndex in
                score(
                    saved: saved[savedIndex],
                    current: current[currentIndex],
                    allowGeometryFallback: geometryFallbacks[savedIndex][currentIndex]
                )
            }
        }
        let assignment = maximumWeightAssignment(scores)

        return assignment.enumerated().compactMap { savedIndex, currentIndex in
            guard current.indices.contains(currentIndex),
                  scores[savedIndex][currentIndex] > 0
            else {
                return nil
            }
            return WindowMatch(savedIndex: savedIndex, currentIndex: currentIndex)
        }
    }

    private static func score(
        saved: SavedWindow,
        current: CurrentWindowDescriptor,
        allowGeometryFallback: Bool
    ) -> Int64 {
        guard saved.layer == 0, current.layer == saved.layer else {
            return 0
        }

        let geometry = geometryScore(saved.frame, current.frame)
        let savedIdentifier = normalized(saved.windowIdentifier)
        let currentIdentifier = normalized(current.identifier)
        let savedTitle = normalized(saved.windowTitle)
        let currentTitle = normalized(current.title)

        if let savedIdentifier,
           let currentIdentifier,
           savedIdentifier == currentIdentifier {
            return 4_000_000_000 + geometry
        }

        let identifierConflicts = savedIdentifier != nil
            && currentIdentifier != nil
            && savedIdentifier != currentIdentifier
        let titleConflicts = savedTitle != nil
            && currentTitle != nil
            && savedTitle != currentTitle
        if saved.pid == current.pid,
           let currentID = current.id,
           saved.id == currentID,
           !identifierConflicts {
            return (titleConflicts ? 1_500_000_000 : 3_000_000_000) + geometry
        }

        if let savedTitle,
           let currentTitle,
           savedTitle == currentTitle,
           !identifierConflicts {
            return 2_000_000_000 + geometry
        }

        guard allowGeometryFallback, !identifierConflicts else {
            return 0
        }

        return 1_000_000_000 + geometry
    }

    private static func normalized(_ value: String?) -> String? {
        guard let normalized = value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
            !normalized.isEmpty
        else {
            return nil
        }
        return normalized
    }

    private static let maximumGeometryFallbackDistance: CGFloat = 200
    private static let minimumGeometrySeparation: CGFloat = 20

    private static func geometryFallbackMatrix(
        saved: [SavedWindow],
        current: [CurrentWindowDescriptor]
    ) -> [[Bool]] {
        var result = Array(
            repeating: Array(repeating: false, count: current.count),
            count: saved.count
        )
        guard saved.count == current.count else {
            return result
        }

        let distances = saved.map { savedWindow in
            current.map { currentWindow -> CGFloat? in
                guard savedWindow.layer == 0,
                      currentWindow.layer == savedWindow.layer
                else {
                    return nil
                }
                return geometryDistance(savedWindow.frame, currentWindow.frame)
            }
        }

        for savedIndex in saved.indices {
            for currentIndex in current.indices {
                guard let distance = distances[savedIndex][currentIndex],
                      distance <= maximumGeometryFallbackDistance
                else {
                    continue
                }
                let rowDistances = distances[savedIndex].compactMap { $0 }
                let columnDistances = saved.indices.compactMap {
                    distances[$0][currentIndex]
                }
                guard isUniquelyClosest(distance, among: rowDistances),
                      isUniquelyClosest(distance, among: columnDistances)
                else {
                    continue
                }
                result[savedIndex][currentIndex] = true
            }
        }
        return result
    }

    private static func isUniquelyClosest(
        _ distance: CGFloat,
        among distances: [CGFloat]
    ) -> Bool {
        let sorted = distances.sorted()
        guard let closest = sorted.first,
              abs(distance - closest) < 0.001
        else {
            return false
        }
        guard sorted.count > 1 else {
            return true
        }
        return sorted[1] - closest >= minimumGeometrySeparation
    }

    private static func geometryDistance(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        abs(lhs.origin.x - rhs.origin.x)
            + abs(lhs.origin.y - rhs.origin.y)
            + abs(lhs.width - rhs.width)
            + abs(lhs.height - rhs.height)
    }

    private static func geometryScore(_ lhs: CGRect, _ rhs: CGRect) -> Int64 {
        let distance = geometryDistance(lhs, rhs)
        let scaledDistance = Int64(min(distance * 100, 999_999).rounded())
        return 1_000_000 - scaledDistance
    }

    private static func maximumWeightAssignment(_ scores: [[Int64]]) -> [Int] {
        let rowCount = scores.count
        let columnCount = scores.first?.count ?? 0
        let size = max(rowCount, columnCount)
        guard size > 0 else {
            return []
        }

        let maximumScore = scores.flatMap { $0 }.max() ?? 0
        var costs = Array(
            repeating: Array(repeating: maximumScore, count: size),
            count: size
        )
        for row in scores.indices {
            for column in scores[row].indices {
                costs[row][column] = maximumScore - scores[row][column]
            }
        }

        var rowPotential = Array(repeating: Int64(0), count: size + 1)
        var columnPotential = Array(repeating: Int64(0), count: size + 1)
        var columnMatching = Array(repeating: 0, count: size + 1)
        var previousColumn = Array(repeating: 0, count: size + 1)

        for row in 1...size {
            columnMatching[0] = row
            var currentColumn = 0
            var minimumValue = Array(repeating: Int64.max, count: size + 1)
            var used = Array(repeating: false, count: size + 1)

            repeat {
                used[currentColumn] = true
                let currentRow = columnMatching[currentColumn]
                var delta = Int64.max
                var nextColumn = 0

                for column in 1...size where !used[column] {
                    let reducedCost = costs[currentRow - 1][column - 1]
                        - rowPotential[currentRow]
                        - columnPotential[column]
                    if reducedCost < minimumValue[column] {
                        minimumValue[column] = reducedCost
                        previousColumn[column] = currentColumn
                    }
                    if minimumValue[column] < delta {
                        delta = minimumValue[column]
                        nextColumn = column
                    }
                }

                for column in 0...size {
                    if used[column] {
                        rowPotential[columnMatching[column]] += delta
                        columnPotential[column] -= delta
                    } else {
                        minimumValue[column] -= delta
                    }
                }
                currentColumn = nextColumn
            } while columnMatching[currentColumn] != 0

            repeat {
                let nextColumn = previousColumn[currentColumn]
                columnMatching[currentColumn] = columnMatching[nextColumn]
                currentColumn = nextColumn
            } while currentColumn != 0
        }

        var assignment = Array(repeating: -1, count: rowCount)
        for column in 1...size {
            let row = columnMatching[column]
            if row > 0, row <= rowCount {
                assignment[row - 1] = column - 1
            }
        }
        return assignment
    }
}
