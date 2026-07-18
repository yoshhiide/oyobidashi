import Foundation

public struct HistoryStore {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() throws -> [HistoryItem] {
        try HistoryCodec.decode(Data(contentsOf: fileURL))
    }

    public func save(_ history: [HistoryItem]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try HistoryCodec.encode(history)
        try data.write(to: fileURL, options: .atomic)
    }

    @discardableResult
    public func preserveUnreadableFile() throws -> URL? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }

        let backupURL = fileURL.appendingPathExtension("unreadable")
        guard !FileManager.default.fileExists(atPath: backupURL.path) else {
            return backupURL
        }

        try FileManager.default.copyItem(at: fileURL, to: backupURL)
        return backupURL
    }
}
