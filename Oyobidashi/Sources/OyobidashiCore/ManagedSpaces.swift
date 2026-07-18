import Foundation

public struct ManagedSpaceRecord: Equatable {
    public let id: UInt64
    public let uuid: String
    public let displayUUID: String
    public let desktopNumber: Int?
    public let isCurrent: Bool
    public let isUserSpace: Bool

    public init(
        id: UInt64,
        uuid: String,
        displayUUID: String,
        desktopNumber: Int?,
        isCurrent: Bool,
        isUserSpace: Bool
    ) {
        self.id = id
        self.uuid = uuid
        self.displayUUID = displayUUID
        self.desktopNumber = desktopNumber
        self.isCurrent = isCurrent
        self.isUserSpace = isUserSpace
    }
}

public struct ManagedSpaceTopology: Equatable {
    public let records: [ManagedSpaceRecord]

    public init(records: [ManagedSpaceRecord]) {
        self.records = records
    }

    public func record(uuid: String) -> ManagedSpaceRecord? {
        records.first { $0.uuid == uuid }
    }

    public func record(id: UInt64) -> ManagedSpaceRecord? {
        records.first { $0.id == id }
    }

    public func currentSpace(on displayUUID: String) -> ManagedSpaceRecord? {
        records.first { $0.displayUUID == displayUUID && $0.isCurrent }
    }

    public func preferredUserSpace(on displayUUID: String) -> ManagedSpaceRecord? {
        records.first {
            $0.displayUUID == displayUUID && $0.isCurrent && $0.isUserSpace
        } ?? records.first {
            $0.displayUUID == displayUUID && $0.isUserSpace
        }
    }

    public func userSpaceIDs(forUUIDs uuids: [String]) -> Set<UInt64> {
        let requestedUUIDs = Set(uuids)
        return Set(
            records.lazy
                .filter { $0.isUserSpace && requestedUUIDs.contains($0.uuid) }
                .map(\.id)
        )
    }

    public func exactUserSpaceIDs(forUUIDs uuids: [String]) -> Set<UInt64>? {
        let requestedUUIDs = Set(uuids)
        let matchedRecords = requestedUUIDs.compactMap(record(uuid:))
        guard matchedRecords.count == requestedUUIDs.count,
              matchedRecords.allSatisfy(\.isUserSpace)
        else {
            return nil
        }
        return Set(matchedRecords.map(\.id))
    }

    public var firstCurrentUserSpace: ManagedSpaceRecord? {
        records.first { $0.isCurrent && $0.isUserSpace }
    }

    public var userSpaceIDs: Set<UInt64> {
        Set(records.lazy.filter(\.isUserSpace).map(\.id))
    }
}

public struct SpaceMembershipPlan: Equatable {
    public let additions: [UInt64]
    public let removals: [UInt64]

    public init(additions: [UInt64], removals: [UInt64]) {
        self.additions = additions
        self.removals = removals
    }
}

public enum SpaceMembershipPlanner {
    public static func plan(
        current: Set<UInt64>,
        desired: Set<UInt64>,
        mutableSpaceIDs: Set<UInt64>
    ) -> SpaceMembershipPlan {
        let mutableDesired = desired.intersection(mutableSpaceIDs)
        return SpaceMembershipPlan(
            additions: mutableDesired.subtracting(current).sorted(),
            removals: current
                .intersection(mutableSpaceIDs)
                .subtracting(mutableDesired)
                .sorted()
        )
    }
}

public enum SpaceMembershipVerifier {
    public static func matchesEventually(
        desired: Set<UInt64>,
        maximumAttempts: Int,
        read: () -> Set<UInt64>,
        wait: () -> Void
    ) -> Bool {
        guard !desired.isEmpty else {
            return false
        }
        return satisfiesEventually(
            maximumAttempts: maximumAttempts,
            read: read,
            matches: { $0 == desired },
            wait: wait
        )
    }

    public static func satisfiesEventually(
        maximumAttempts: Int,
        read: () -> Set<UInt64>,
        matches: (Set<UInt64>) -> Bool,
        wait: () -> Void
    ) -> Bool {
        let attempts = max(maximumAttempts, 1)
        for attempt in 0..<attempts {
            if matches(read()) {
                return true
            }
            if attempt < attempts - 1 {
                wait()
            }
        }
        return false
    }
}
