import Foundation

public struct WindowSpaceResolution: Equatable {
    public let spaceIDs: [UInt64]
    public let wasInferred: Bool
    public let isUnsupportedSystemSpace: Bool
    public let isUnresolved: Bool

    public init(
        spaceIDs: [UInt64],
        wasInferred: Bool,
        isUnsupportedSystemSpace: Bool,
        isUnresolved: Bool = false
    ) {
        self.spaceIDs = spaceIDs
        self.wasInferred = wasInferred
        self.isUnsupportedSystemSpace = isUnsupportedSystemSpace
        self.isUnresolved = isUnresolved
    }
}

public enum WindowSpaceResolver {
    public static func resolve(
        reportedSpaceIDs: [UInt64],
        displayUUID: String?,
        topology: ManagedSpaceTopology
    ) -> WindowSpaceResolution {
        let reportedRecords = reportedSpaceIDs.compactMap(topology.record(id:))
        let knownSpaceIDs = Set(reportedRecords.map(\.id))
        let unknownSpaceIDs = Set(reportedSpaceIDs).subtracting(knownSpaceIDs)
        if !unknownSpaceIDs.isEmpty {
            return WindowSpaceResolution(
                spaceIDs: [],
                wasInferred: false,
                isUnsupportedSystemSpace: false,
                isUnresolved: true
            )
        }

        let userSpaceIDs = reportedRecords
            .filter(\.isUserSpace)
            .sorted {
                ($0.desktopNumber ?? Int.max, $0.id)
                    < ($1.desktopNumber ?? Int.max, $1.id)
            }
            .map(\.id)
        if !userSpaceIDs.isEmpty {
            return WindowSpaceResolution(
                spaceIDs: userSpaceIDs,
                wasInferred: false,
                isUnsupportedSystemSpace: false
            )
        }

        if reportedRecords.contains(where: { !$0.isUserSpace }) {
            return WindowSpaceResolution(
                spaceIDs: [],
                wasInferred: false,
                isUnsupportedSystemSpace: true,
                isUnresolved: false
            )
        }

        let fallback = displayUUID.flatMap(topology.preferredUserSpace(on:))
            ?? topology.firstCurrentUserSpace
        return WindowSpaceResolution(
            spaceIDs: fallback.map { [$0.id] } ?? [],
            wasInferred: true,
            isUnsupportedSystemSpace: false
        )
    }
}
