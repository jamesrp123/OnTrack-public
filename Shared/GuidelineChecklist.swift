import Foundation

struct GuidelinePDFLocation: Decodable {
    let page: Int  // One-based PDF page, independent of the printed journal pagination.
    let heading: [CGFloat]  // Fractions of the crop box, measured from the top left.
    var startTop: CGFloat?  // Optional graphic start when the caption is below the visual.
}

struct GuidelineVisual: Decodable, Identifiable {
    let id: String
    let label: String
    let title: String
    let location: GuidelinePDFLocation
}

enum GuidelineVisualIndex {
    private struct VisualIndex: Decodable {
        let visuals: [String: GuidelineVisual]
        let sections: [String: [String]]
    }

    private static let visualIndex: [String: VisualIndex] = {
        let editions = ["guideline-visuals", "consensus-visuals", "udmi-visuals", "update-visuals"].compactMap {
            BundledJSON.resource($0, as: [String: VisualIndex].self)
        }
        return editions.reduce(into: [:]) { $0.merge($1) { _, added in added } }
    }()

    static func visuals(for reading: GuidelineSection) -> [GuidelineVisual] {
        let item = reading.pdfSection
        guard let index = visualIndex[item.guideline] else { return [] }
        let context = item.ancestors.filter { GuidelineSection.firstReadingByParent[$0.id] == item.id }
        var seen = Set<String>()
        return (context + [item]).flatMap { index.sections[$0.id] ?? [] }
            .filter { id in
                switch (item.guideline, id) {
                case ("2025 Acute Coronary Syndromes", "Table 4/p13"),
                     ("2022 Evaluation and Disposition of Acute Chest Pain in the Emergency Department", "Figure 7/p24"):
                    return false
                default:
                    return true
                }
            }
            .compactMap { id in seen.insert(id).inserted ? index.visuals[id] : nil }
            .sorted { lhs, rhs in
                if lhs.location.page != rhs.location.page { return lhs.location.page < rhs.location.page }
                return lhs.location.heading[1] < rhs.location.heading[1]
            }
    }

}

struct GuidelineStepDay: Codable, Equatable {
    struct Mark: Codable, Equatable {
        let done: Bool
        let time: Double
    }

    let sections: [String]
    var marks: [String: Mark] = [:]

    static func readingID(_ item: GuidelineSection) -> String { "read|" + item.id }
    static func visualID(_ item: GuidelineSection, _ visual: GuidelineVisual) -> String {
        "visual|" + item.pdfTitle + "|" + visual.id
    }

    static func steps(for items: [GuidelineSection]) -> [String] {
        var seen = Set<String>()
        return GuidelineSection.displayReadings(items).flatMap { item in
            [readingID(item)] + GuidelineVisualIndex.visuals(for: item).map { visualID(item, $0) }
        }.filter { seen.insert($0).inserted }
    }

    var complete: Bool {
        let steps = Self.steps(for: sections.compactMap { GuidelineSection.byID[$0] })
        return !steps.isEmpty && steps.allSatisfy { marks[$0]?.done == true }
    }

    static func mergeMarks(_ local: [String: Mark], _ peer: [String: Mark]) -> [String: Mark] {
        local.merging(peer) { current, incoming in
            current.time > incoming.time || (current.time == incoming.time && !current.done) ? current : incoming
        }
    }
}

enum GuidelineStudyLoad {
    static let defaultMinutes = 15
    static let minuteRange = 5...45

    private static let readingMinutes: [String: Int] = {
        func page(_ item: GuidelineSection) -> Int? {
            guard item.pages.hasPrefix("PDF p. ") else { return nil }
            return Int(item.pages.dropFirst("PDF p. ".count))
        }
        let documents = Dictionary(grouping: GuidelineSection.all, by: \.guideline)
        var minutes: [String: Int] = [:]
        for items in documents.values {
            for (index, item) in items.enumerated() {
                if item.number == "trial" {
                    minutes[item.id] = 10
                } else if let first = page(item), let next = items.dropFirst(index + 1).first.flatMap(page), next >= first {
                    // The first page can be a short column. Estimate two minutes for each intervening page.
                    minutes[item.id] = 3 + 2 * max(0, next - first - 1)
                }
            }
        }
        return minutes
    }()

    static func estimatedMinutes(for items: [GuidelineSection]) -> Int {
        let readings = GuidelineSection.displayReadings(items)
        let visualCount = GuidelineStepDay.steps(for: readings).count - readings.count
        return readings.reduce(0) { $0 + (readingMinutes[$1.id] ?? 5) } + 2 * visualCount
    }

    static func fitting(_ readings: [GuidelineSection], minutes: Int, limit: Int) -> [GuidelineSection] {
        var assigned: [GuidelineSection] = []
        for reading in readings.prefix(max(1, limit)) {
            let next = assigned + [reading]
            // Keep a reading and its visuals together, including a single longer section.
            guard assigned.isEmpty || estimatedMinutes(for: next) <= minutes else { break }
            assigned = next
        }
        return assigned
    }
}

extension PlanState {
    var guidelineStudyMinutes: Int {
        get {
            let minutes = guidelineMinutesPerDay ?? GuidelineStudyLoad.defaultMinutes
            return min(GuidelineStudyLoad.minuteRange.upperBound, max(GuidelineStudyLoad.minuteRange.lowerBound, minutes))
        }
        set {
            guidelineMinutesPerDay = newValue == GuidelineStudyLoad.defaultMinutes ? nil : newValue
        }
    }

    var nextGuidelineSet: [GuidelineSection] { nextGuidelineSet(on: Date()) }

    func nextGuidelineSet(on day: Date) -> [GuidelineSection] {
        GuidelineStudyLoad.fitting(readingQueue, minutes: guidelineMinutes(on: day), limit: guidelineLimit(on: day))
    }

    func resizedGuidelineDay(on day: Date) -> GuidelineStepDay? {
        guard !isDone(.guidelines, on: day),
              let snapshot = personal.guidelineStepDays?[Day.key(day)] else { return nil }
        let saved = snapshot.sections.compactMap { GuidelineSection.byID[$0] }
        guard saved.count == snapshot.sections.count else { return nil }
        let fitting = GuidelineStudyLoad.fitting(GuidelineSection.currentReadings(saved), minutes: guidelineMinutes(on: day), limit: guidelineLimit(on: day))
        guard !fitting.isEmpty, fitting.map(\.id) != saved.map(\.id) else { return nil }
        // Keep marks from a deferred reading so they can be picked up on its assigned day.
        return GuidelineStepDay(sections: fitting.map(\.id), marks: snapshot.marks)
    }

    func pendingGuidelineSteps(before day: Date) -> GuidelineStepDay? {
        let key = Day.key(day)
        let history = personal.guidelineStepDays ?? [:]
        guard let latest = history.keys.filter({ $0 < key }).max(),
              let snapshot = history[latest], !snapshot.complete, snapshot.marks.values.contains(where: \.done),
              readIDs.isDisjoint(with: snapshot.sections), personal.skipped.isDisjoint(with: snapshot.sections)
        else { return nil }
        if personal.readingFocus != nil,
           let first = readingQueue.first, !snapshot.sections.contains(first.id) { return nil }
        return snapshot
    }

    func guidelineStepMarks(on day: Date) -> [String: GuidelineStepDay.Mark] {
        let key = Day.key(day)
        if let saved = personal.guidelineStepDays?[key] { return saved.marks }
        guard !isDone(.guidelines, on: day) else { return [:] }
        let items = guidelineSections(on: day)
        if let saved = pendingGuidelineSteps(before: day), saved.sections == items.map(\.id) { return saved.marks }
        let current = Set(GuidelineStepDay.steps(for: items))
        var carried: [String: GuidelineStepDay.Mark] = [:]
        for (date, prior) in personal.guidelineStepDays ?? [:] where date < key {
            let overlap = prior.marks.filter { current.contains($0.key) }
            guard !overlap.isEmpty else { continue }
            let assigned = Set(GuidelineStepDay.steps(for: prior.sections.compactMap { GuidelineSection.byID[$0] }))
            let deferred = overlap.filter { !assigned.contains($0.key) }
            carried = GuidelineStepDay.mergeMarks(carried, deferred)
        }
        return carried
    }

    func guidelineStepDone(_ step: String, on day: Date) -> Bool {
        if let value = guidelineStepMarks(on: day)[step] { return value.done }
        return isDone(.guidelines, on: day)
    }

    mutating func setGuidelineStep(_ step: String, done finished: Bool, on day: Date,
                                   expected: [String], now: Date = Date()) {
        let key = Day.key(day)
        let items = guidelineSections(on: day)
        let ids = items.map(\.id)
        guard ids == expected, isScheduled(.guidelines, on: day),
              items.allSatisfy({ GuidelineSection.byID[$0.id] != nil }) else { return }
        let steps = GuidelineStepDay.steps(for: items)
        guard steps.contains(step) else { return }
        var progress = GuidelineStepDay(sections: ids, marks: guidelineStepMarks(on: day))
        if personal.guidelineStepDays?[key] == nil && isDone(.guidelines, on: day) {
            for id in steps { progress.marks[id] = .init(done: true, time: 0) }
        }
        progress.marks[step] = .init(done: finished, time: now.timeIntervalSince1970)
        saveGuidelineSteps(progress, on: day)
    }

    mutating func saveGuidelineSteps(_ progress: GuidelineStepDay, on day: Date) {
        let key = Day.key(day)
        var days = personal.guidelineStepDays ?? [:]
        days[key] = progress
        personal.guidelineStepDays = days
        var habits = Set(done[key] ?? [])
        if progress.complete {
            habits.insert(Habit.guidelines.rawValue)
            personal.readingLog[key] = progress.sections
        } else {
            habits.remove(Habit.guidelines.rawValue)
            personal.readingLog[key] = nil
        }
        guidelineLog[key] = nil
        done[key] = habits.isEmpty ? nil : habits.sorted()
    }
}
