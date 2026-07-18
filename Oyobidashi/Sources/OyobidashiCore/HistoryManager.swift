import CoreGraphics
import Foundation

public struct HistoryMergeResult {
    public let history: [HistoryItem]
    public let insertedItems: [HistoryItem]
    public let duplicateItems: [HistoryItem]

    public init(
        history: [HistoryItem],
        insertedItems: [HistoryItem],
        duplicateItems: [HistoryItem]
    ) {
        self.history = history
        self.insertedItems = insertedItems
        self.duplicateItems = duplicateItems
    }
}

public enum HistoryManager {
    public static let defaultMaximumNonFavoriteItems = 15

    public static func merge(
        newItems: [HistoryItem],
        into existing: [HistoryItem],
        maximumNonFavoriteItems: Int = defaultMaximumNonFavoriteItems
    ) -> HistoryMergeResult {
        var latestBySpace: [String: HistoryItem] = [:]
        for item in existing where latestBySpace[item.spaceUUID] == nil {
            latestBySpace[item.spaceUUID] = item
        }

        var inserted: [HistoryItem] = []
        var duplicates: [HistoryItem] = []
        for item in newItems {
            if let latest = latestBySpace[item.spaceUUID],
               latest.hasEquivalentLayout(to: item) {
                duplicates.append(item)
                continue
            }
            inserted.append(item)
            latestBySpace[item.spaceUUID] = item
        }

        var retainedNonFavorites = 0
        let retained = (inserted + existing).filter { item in
            if item.isFavorite {
                return true
            }
            guard retainedNonFavorites < max(maximumNonFavoriteItems, 0) else {
                return false
            }
            retainedNonFavorites += 1
            return true
        }

        return HistoryMergeResult(
            history: retained,
            insertedItems: inserted,
            duplicateItems: duplicates
        )
    }
}

public extension HistoryItem {
    func hasEquivalentLayout(to other: HistoryItem) -> Bool {
        guard spaceUUID == other.spaceUUID else {
            return false
        }
        return layoutSignatures(windows) == layoutSignatures(other.windows)
    }
}

private struct WindowLayoutSignature: Hashable {
    let application: String
    let identity: String
    let x: Int
    let y: Int
    let width: Int
    let height: Int
    let display: String
    let screenX: Int?
    let screenY: Int?
    let screenWidth: Int?
    let screenHeight: Int?
    let spaceUUIDs: [String]
}

private func layoutSignatures(_ windows: [SavedWindow]) -> [WindowLayoutSignature: Int] {
    windows.reduce(into: [:]) { result, window in
        let signature = WindowLayoutSignature(
            application: normalized(window.bundleIdentifier) ?? normalized(window.appName) ?? "",
            identity: normalized(window.windowIdentifier)
                ?? normalized(window.windowTitle)
                ?? "",
            x: quantized(window.frame.minX),
            y: quantized(window.frame.minY),
            width: quantized(window.frame.width),
            height: quantized(window.frame.height),
            display: window.displayUUID ?? "screen:\(window.screenID)",
            screenX: window.screenFrame.map { quantized($0.minX) },
            screenY: window.screenFrame.map { quantized($0.minY) },
            screenWidth: window.screenFrame.map { quantized($0.width) },
            screenHeight: window.screenFrame.map { quantized($0.height) },
            spaceUUIDs: window.spaceUUIDs.sorted()
        )
        result[signature, default: 0] += 1
    }
}

private func normalized(_ value: String?) -> String? {
    guard let normalized = value?
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased(),
        !normalized.isEmpty
    else {
        return nil
    }
    return normalized
}

private func quantized(_ value: CGFloat) -> Int {
    Int(value.rounded())
}
