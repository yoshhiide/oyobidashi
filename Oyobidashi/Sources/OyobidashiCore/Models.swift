import CoreGraphics
import Foundation

public struct SavedWindow: Equatable, Codable {
    public let id: CGWindowID
    public let pid: pid_t
    public let appName: String
    public let frame: CGRect
    public let layer: Int
    public let screenID: CGDirectDisplayID
    public let bundleIdentifier: String?
    public let screenFrame: CGRect?
    public let displayUUID: String?
    public let windowIdentifier: String?
    public var windowTitle: String?
    public var spaceUUID: String?
    public var spaceUUIDs: [String]
    public var spaceAssignmentWasInferred: Bool

    public init(
        id: CGWindowID,
        pid: pid_t,
        appName: String,
        frame: CGRect,
        layer: Int,
        screenID: CGDirectDisplayID,
        bundleIdentifier: String?,
        screenFrame: CGRect?,
        windowIdentifier: String?,
        windowTitle: String?,
        spaceUUID: String?,
        displayUUID: String? = nil,
        spaceUUIDs: [String]? = nil,
        spaceAssignmentWasInferred: Bool = false
    ) {
        self.id = id
        self.pid = pid
        self.appName = appName
        self.frame = frame
        self.layer = layer
        self.screenID = screenID
        self.bundleIdentifier = bundleIdentifier
        self.screenFrame = screenFrame
        self.displayUUID = displayUUID
        self.windowIdentifier = windowIdentifier
        self.windowTitle = windowTitle
        self.spaceUUID = spaceUUID
        self.spaceUUIDs = spaceUUIDs ?? spaceUUID.map { [$0] } ?? []
        self.spaceAssignmentWasInferred = spaceAssignmentWasInferred
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case pid
        case appName
        case frame
        case layer
        case screenID
        case bundleIdentifier
        case screenFrame
        case displayUUID
        case windowIdentifier
        case windowTitle
        case spaceUUID
        case spaceUUIDs
        case spaceAssignmentWasInferred
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(CGWindowID.self, forKey: .id)
        pid = try container.decode(pid_t.self, forKey: .pid)
        appName = try container.decode(String.self, forKey: .appName)
        frame = try container.decode(CGRect.self, forKey: .frame)
        layer = try container.decode(Int.self, forKey: .layer)
        screenID = try container.decode(CGDirectDisplayID.self, forKey: .screenID)
        bundleIdentifier = try container.decodeIfPresent(String.self, forKey: .bundleIdentifier)
        screenFrame = try container.decodeIfPresent(CGRect.self, forKey: .screenFrame)
        displayUUID = try container.decodeIfPresent(String.self, forKey: .displayUUID)
        windowIdentifier = try container.decodeIfPresent(String.self, forKey: .windowIdentifier)
        windowTitle = try container.decodeIfPresent(String.self, forKey: .windowTitle)
        spaceUUID = try container.decodeIfPresent(String.self, forKey: .spaceUUID)
        spaceUUIDs = try container.decodeIfPresent([String].self, forKey: .spaceUUIDs)
            ?? spaceUUID.map { [$0] }
            ?? []
        spaceAssignmentWasInferred = try container.decodeIfPresent(
            Bool.self,
            forKey: .spaceAssignmentWasInferred
        ) ?? false
    }

    public static func == (lhs: SavedWindow, rhs: SavedWindow) -> Bool {
        lhs.id == rhs.id && lhs.frame == rhs.frame && lhs.screenID == rhs.screenID
    }
}

public struct HistoryItem: Codable {
    public let id: UUID
    public let timestamp: Date
    public var windows: [SavedWindow]
    public let spaceNumber: Int?
    public let spaceUUID: String
    public var isFavorite: Bool
    public var isGlobal: Bool

    public init(
        id: UUID,
        timestamp: Date,
        windows: [SavedWindow],
        spaceNumber: Int?,
        spaceUUID: String,
        isFavorite: Bool = false,
        isGlobal: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.windows = windows
        self.spaceNumber = spaceNumber
        self.spaceUUID = spaceUUID
        self.isFavorite = isFavorite
        self.isGlobal = isGlobal
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case timestamp
        case windows
        case spaceNumber
        case spaceUUID
        case isFavorite
        case isGlobal
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        timestamp = try container.decode(Date.self, forKey: .timestamp)
        spaceNumber = try container.decodeIfPresent(Int.self, forKey: .spaceNumber)
        spaceUUID = try container.decode(String.self, forKey: .spaceUUID)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        isGlobal = try container.decodeIfPresent(Bool.self, forKey: .isGlobal) ?? false

        var decodedWindows = try container.decode([SavedWindow].self, forKey: .windows)
        if !isGlobal, spaceUUID != "GLOBAL" {
            for index in decodedWindows.indices where decodedWindows[index].spaceUUIDs.isEmpty {
                decodedWindows[index].spaceUUID = spaceUUID
                decodedWindows[index].spaceUUIDs = [spaceUUID]
            }
        }
        windows = decodedWindows
    }

    public var title: String {
        let appNames = Set(windows.map(\.appName))
        let appsString = appNames.prefix(3).joined(separator: ", ")
        return appsString + (appNames.count > 3 ? "..." : "")
    }
}
