import Foundation

/// Partner's reading plan: the Internet Book of Critical Care (IBCC, emcrit.org/ibcc), section by section,
/// with the critical care guidelines and landmark trials from her Anki decks placed after their chapters.
/// It starts with a core block (supportive care, shock, sepsis, fluids, ARDS, respiratory support,
/// liberation, delirium, pain, AKI, pneumonia, GI bleeding), then follows the IBCC contents by system.
struct CriticalCareReading: Identifiable, Equatable {
    let topic, source, number, title: String
    let minutes: Int
    let link: String
    var id: String { source + "/" + number + (number == "trial" || number == "guideline" ? "" : "/" + title) }
    var url: URL? { URL(string: link) }
    var isTrial: Bool { number == "trial" }
    var isGuideline: Bool { number == "guideline" }
    /// A short label for a row or widget, such as "ARDS § 3" or "Trial: ARMA".
    var label: String { isTrial || isGuideline ? source : source + " § " + number }

    static let all: [CriticalCareReading] = {
        guard let url = Bundle.main.url(forResource: "critical-care-reading", withExtension: "tsv"),
              let contents = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return contents.split(separator: "\n").compactMap { line in
            let p = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard p.count == 6, let minutes = Int(p[4]) else { return nil }
            return CriticalCareReading(topic: p[0], source: p[1], number: p[2], title: p[3], minutes: minutes, link: p[5])
        }
    }()
    static let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    static let topics: [String] = all.reduce(into: []) { if !$0.contains($1.topic) { $0.append($1.topic) } }

    static let defaultMinutes = 15
    static let minuteRange = 5...60

    /// The next unread readings that fit in the day's minutes. A longer reading is assigned on its own.
    static func fitting(_ queue: [CriticalCareReading], minutes: Int) -> [CriticalCareReading] {
        var picked: [CriticalCareReading] = []
        var used = 0
        for item in queue {
            if picked.isEmpty { picked.append(item); used = item.minutes; continue }
            guard used + item.minutes <= minutes, item.source == picked[0].source || used < minutes / 2 else { break }
            picked.append(item)
            used += item.minutes
        }
        return picked
    }
}

extension PlanState {
    var criticalCareMinutes: Int { criticalCareReadingMinutes ?? CriticalCareReading.defaultMinutes }

    /// Readings finished on a checked-off day or marked read in the list.
    var criticalCareReadIDs: Set<String> {
        Set((criticalCareReadingLog ?? [:]).values.joined()).union(criticalCareMarkedRead ?? [])
    }

    func criticalCareReadings(on date: Date) -> [CriticalCareReading] {
        if let logged = criticalCareReadingLog?[Day.key(date)] { return logged.compactMap { CriticalCareReading.byID[$0] } }
        let read = criticalCareReadIDs
        let queue = CriticalCareReading.all.filter { !read.contains($0.id) }
        if let focus = criticalCareFocus, let start = queue.firstIndex(where: { $0.id == focus }) {
            return CriticalCareReading.fitting(Array(queue[start...]), minutes: criticalCareMinutes(on: date))
        }
        return CriticalCareReading.fitting(queue, minutes: criticalCareMinutes(on: date))
    }

    func criticalCareDetail(on date: Date) -> String {
        let items = criticalCareReadings(on: date)
        guard let first = items.first else { return "Reading list finished" }
        let total = items.reduce(0) { $0 + $1.minutes }
        if first.isTrial || first.isGuideline { return first.title + " · about \(total) min" }
        let sections = items.map(\.title).joined(separator: " · ")
        return "IBCC · " + first.source + ": " + sections + " · about \(total) min"
    }

    mutating func recordCriticalCareReading(on date: Date) {
        let ids = criticalCareReadings(on: date).map(\.id)
        guard !ids.isEmpty else { return }
        if criticalCareReadingLog == nil { criticalCareReadingLog = [:] }
        criticalCareReadingLog?[Day.key(date)] = ids
        if let focus = criticalCareFocus, ids.contains(focus) { criticalCareFocus = nil }
    }

    mutating func undoCriticalCareReading(on date: Date) {
        criticalCareReadingLog?.removeValue(forKey: Day.key(date))
    }

    mutating func setCriticalCareRead(_ id: String, read: Bool) {
        var marked = criticalCareMarkedRead ?? []
        if read { marked.insert(id) } else {
            marked.remove(id)
            for (key, ids) in criticalCareReadingLog ?? [:] where ids.contains(id) {
                criticalCareReadingLog?[key] = ids.filter { $0 != id }
            }
        }
        criticalCareMarkedRead = marked
    }

    /// Partner's reading starts on the day this update first runs, so earlier days are not counted as missed.
    mutating func migrateCriticalCareReading(on date: Date) {
        guard owner == .partner, partnerReadingStart == nil else { return }
        for weekday in 1...7 where !(schedule[Habit.reading.rawValue] ?? []).contains(weekday) {
            changeSchedule(.reading, weekday: weekday, on: date)
        }
        partnerReadingStart = Day.key(date)
    }
}
