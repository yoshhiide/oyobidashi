public enum OneShotSpaceGatheringPolicy {
    public static let maximumFastCommandsPerWindow = 1
    public static let membershipSampleInterval: Double = 0.05
    public static let membershipRequiredConsecutiveSamples = 3
    public static let commandMembershipMaximumSamples = 12
    public static let hiddenPreparationRequiredConsecutiveSamples = 2
    public static let hiddenPreparationMaximumSamples = 12
    public static let passiveConfirmationSampleInterval: Double = 0.1
    public static let passiveConfirmationRequiredConsecutiveSamples = 7
    public static let passiveConfirmationMaximumSamples = 21

    public static func isExactTargetMembership(
        _ userSpaceIDs: Set<UInt64>,
        targetSpaceID: UInt64
    ) -> Bool {
        userSpaceIDs == [targetSpaceID]
    }

    public static func isPermittedIntermediateMembership(
        _ userSpaceIDs: Set<UInt64>,
        originalSpaceIDs: Set<UInt64>,
        targetSpaceID: UInt64
    ) -> Bool {
        !userSpaceIDs.isEmpty
            && userSpaceIDs.isSubset(of: originalSpaceIDs.union([targetSpaceID]))
    }
}

public enum OneShotSpaceRelocationUnavailableReason: Equatable {
    case unknownMembership
    case ambiguousMembership
    case invalidSpace
    case displayUnavailable
}

public enum OneShotSpaceRelocationPlan: Equatable {
    case alreadyAtTarget
    case moveFromVisibleSpace(sourceSpaceID: UInt64)
    case revealHiddenSpace(sourceSpaceID: UInt64)
    case unavailable(OneShotSpaceRelocationUnavailableReason)
}

public enum OneShotSpaceRelocationPlanner {
    public static func plan(
        sourceSpaceIDs: Set<UInt64>,
        targetSpaceID: UInt64,
        visibleSpaceIDs: Set<UInt64>,
        topology: ManagedSpaceTopology,
        availableDisplayUUIDs: Set<String>
    ) -> OneShotSpaceRelocationPlan {
        if sourceSpaceIDs.contains(targetSpaceID) {
            return .alreadyAtTarget
        }
        guard !sourceSpaceIDs.isEmpty else {
            return .unavailable(.unknownMembership)
        }
        guard sourceSpaceIDs.count == 1,
              let sourceSpaceID = sourceSpaceIDs.first
        else {
            return .unavailable(.ambiguousMembership)
        }
        guard let sourceSpace = topology.record(id: sourceSpaceID),
              sourceSpace.isUserSpace
        else {
            return .unavailable(.invalidSpace)
        }
        guard availableDisplayUUIDs.contains(sourceSpace.displayUUID) else {
            return .unavailable(.displayUnavailable)
        }
        if visibleSpaceIDs.contains(sourceSpaceID) {
            return .moveFromVisibleSpace(sourceSpaceID: sourceSpaceID)
        }
        return .revealHiddenSpace(sourceSpaceID: sourceSpaceID)
    }
}

public enum OneShotSpaceRelocationPhase: Equatable {
    case pending
    case commandIssued
    case alreadyAtTarget
    case invalidIdentity
}

public struct OneShotSpaceRelocationTracker: Equatable {
    public let originalSpaceIDs: Set<UInt64>
    public let targetSpaceID: UInt64
    public let requiredTargetSamples: Int

    public private(set) var phase: OneShotSpaceRelocationPhase = .pending
    public private(set) var targetEverObserved = false
    public private(set) var targetConfirmed = false
    public private(set) var identityInvalid = false
    public private(set) var lastUserSpaceIDs: Set<UInt64> = []
    public private(set) var consecutiveTargetSamples = 0

    public init(
        originalSpaceIDs: Set<UInt64>,
        targetSpaceID: UInt64,
        requiredTargetSamples: Int = OneShotSpaceGatheringPolicy
            .membershipRequiredConsecutiveSamples
    ) {
        self.originalSpaceIDs = originalSpaceIDs
        self.targetSpaceID = targetSpaceID
        self.requiredTargetSamples = max(requiredTargetSamples, 1)
    }

    public var canIssueFastCommand: Bool {
        phase == .pending && !identityInvalid
    }

    public var relocationConfirmed: Bool {
        phase == .alreadyAtTarget || targetConfirmed
    }

    public mutating func claimFastCommand() -> Bool {
        guard canIssueFastCommand else { return false }
        phase = .commandIssued
        return true
    }

    public mutating func recordAlreadyAtTarget() {
        phase = .alreadyAtTarget
        targetEverObserved = true
        targetConfirmed = true
        consecutiveTargetSamples = requiredTargetSamples
        lastUserSpaceIDs = [targetSpaceID]
    }

    public mutating func observe(
        userSpaceIDs: Set<UInt64>,
        identityMatches: Bool
    ) {
        if phase == .alreadyAtTarget || targetConfirmed {
            return
        }

        lastUserSpaceIDs = userSpaceIDs
        guard identityMatches else {
            identityInvalid = true
            if phase == .pending {
                phase = .invalidIdentity
            }
            consecutiveTargetSamples = 0
            return
        }

        if userSpaceIDs.contains(targetSpaceID) {
            targetEverObserved = true
        }

        if userSpaceIDs == [targetSpaceID] {
            consecutiveTargetSamples += 1
            if consecutiveTargetSamples >= requiredTargetSamples {
                targetConfirmed = true
            }
        } else {
            consecutiveTargetSamples = 0
        }
    }

    public mutating func recordTargetObserved() {
        guard !targetConfirmed else { return }
        targetEverObserved = true
    }

    public mutating func recordTargetConfirmed() {
        targetEverObserved = true
        targetConfirmed = true
        consecutiveTargetSamples = requiredTargetSamples
        lastUserSpaceIDs = [targetSpaceID]
    }
}
