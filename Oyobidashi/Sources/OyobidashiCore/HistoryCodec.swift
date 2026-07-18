import Foundation

public enum HistoryCodec {
    public static func decode(_ data: Data) throws -> [HistoryItem] {
        try JSONDecoder().decode([HistoryItem].self, from: data)
    }

    public static func encode(_ history: [HistoryItem]) throws -> Data {
        try JSONEncoder().encode(history)
    }
}
