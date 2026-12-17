import Foundation

struct MacChecklist: Codable, Equatable {
    static let group = "33U62D4LL2.ontrack.mac"
    static let filename = "checklist.json"

    let date: String
    let items: [Item]

    struct Item: Codable, Equatable, Identifiable {
        let id: String
        let title: String
        let done: Bool
    }

    var completed: Int { items.filter(\.done).count }

    static func read() -> Self? {
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group),
              let bytes = try? Data(contentsOf: dir.appendingPathComponent(filename)),
              let snapshot = try? JSONDecoder().decode(Self.self, from: bytes) else { return nil }
        return snapshot
    }

    var isToday: Bool {
        let day = Calendar.autoupdatingCurrent.dateComponents([.year, .month, .day], from: Date())
        return date == String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }
}
