import Foundation

struct HistoryItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var raw: String
    var cleaned: String?
    var text: String { cleaned ?? raw }
}

/// Last 100 dictations, stored as JSON in Application Support (never leaves the Mac).
enum HistoryStore {
    static let limit = 100

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Murmur", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }

    static func load() -> [HistoryItem] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([HistoryItem].self, from: data)) ?? []
    }

    static func save(_ items: [HistoryItem]) {
        if let data = try? JSONEncoder().encode(Array(items.prefix(limit))) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
