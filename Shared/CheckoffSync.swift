import Foundation

/// Only James's dated check-offs and the identifiers needed to advance study are exchanged.
struct CheckoffSync: Codable, Equatable {
    static let exportName = "ontrack-checkoffs-v1.json"
    static let importName = "ontrack-checkoffs-inbox-v1.json"
    private static let readingSettingsKey = "reading-settings"
    var version = 1
    var deviceID = UUID().uuidString
    var records: [String: Entry] = [:]
    var today: ChecklistDay?

    struct ChecklistDay: Codable, Equatable {
        var date: String
        var items: [Item]

        struct Item: Codable, Equatable {
            let id: String
            let title: String
            let done: Bool
        }

        init(_ plan: PlanState, on day: Date) {
            date = Day.key(day)
            items = plan.scheduled(on: day).map {
                Item(id: $0.rawValue, title: $0.short, done: plan.isDone($0, on: day))
            }
        }
    }

    struct Entry: Codable, Equatable {
        var timestamp: Double
        var origin: String
        var payload: Data
    }

    private struct ReadingSettings: Codable, Equatable {
        let focus: String?
        let skipped: [String]
        let perDay: Int
        let minutes: Int?

        init(_ plan: PlanState) {
            focus = plan.personal.readingFocus
            skipped = plan.personal.skipped.sorted()
            perDay = plan.guidelinesPerDay
            minutes = plan.guidelineStudyMinutes
        }
        var customized: Bool {
            focus != nil || !skipped.isEmpty || perDay != 2
                || (minutes ?? GuidelineStudyLoad.defaultMinutes) != GuidelineStudyLoad.defaultMinutes
        }

        func apply(to state: inout PlanState) {
            guard (1...6).contains(perDay) else { return }
            state.guidelinesPerDay = perDay
            if let minutes, GuidelineStudyLoad.minuteRange.contains(minutes) {
                state.guidelineStudyMinutes = minutes
            }
            state.personal.readingFocus = focus
            state.personal.skipped = Set(skipped)
        }
    }

    struct Checkoff: Codable {
        var complete: Bool
        var readings: [String]?
        var guidelineSteps: GuidelineStepDay?
        var echoIDs: [String]?
        var echoSteps: EchoStepDay?
        var speakIDs: [Int]?
        var speakPractice: SpeakPractice?
        var podcast: PodcastPart?
        var podcastPlayback: PodcastPlaybackProgress?
        var catalogID: String?
        var podcastTitle: String?
        var workoutSlot: Int?

        var hasProgress: Bool { complete || speakIDs?.isEmpty == false || guidelineSteps != nil || echoSteps != nil || podcastPlayback != nil }
    }

    static func stableJSON<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(value)
    }

    var valid: Bool {
        version == 1 && UUID(uuidString: deviceID) != nil && records.count <= 20_000 &&
            records.allSatisfy { key, entry in
                (Self.parse(key) != nil || key == Self.readingSettingsKey) && entry.timestamp.isFinite && entry.timestamp >= 0 &&
                    UUID(uuidString: entry.origin) != nil && entry.payload.count <= 20_000 &&
                    (key == Self.readingSettingsKey
                     ? (try? JSONDecoder().decode(ReadingSettings.self, from: entry.payload)) != nil
                     : (try? JSONDecoder().decode(Checkoff.self, from: entry.payload)) != nil)
            }
    }

    private static func parse(_ key: String) -> (Date, Habit)? {
        let parts = key.split(separator: "|")
        guard parts.count == 2, let date = Day.date(from: String(parts[0])),
              let habit = Habit(rawValue: String(parts[1])) else { return nil }
        return (date, habit)
    }

    static func bootstrap(_ plan: PlanState) throws -> Self {
        var sync = Self()
        for (key, value) in plan.checkoffValues() where value.hasProgress {
            sync.records[key] = Entry(timestamp: 0, origin: sync.deviceID, payload: try stableJSON(value))
        }
        sync.records[readingSettingsKey] = Entry(timestamp: 0, origin: sync.deviceID, payload: try stableJSON(ReadingSettings(plan)))
        return sync
    }

    mutating func recordEdit(from before: PlanState, to after: PlanState, now: Date) throws {
        let settings = ReadingSettings(after)
        if settings != ReadingSettings(before) {
            put(try Self.stableJSON(settings), for: Self.readingSettingsKey, now: now)
        }
        let old = before.checkoffValues()
        let new = after.checkoffValues()
        for key in Set(old.keys).union(new.keys) {
            let previous = try Self.stableJSON(old[key] ?? Checkoff(complete: false))
            let updated = try Self.stableJSON(new[key] ?? Checkoff(complete: false))
            guard previous != updated else { continue }
            put(updated, for: key, now: now)
        }
    }

    private mutating func put(_ payload: Data, for key: String, now: Date) {
        let clock = max(now.timeIntervalSince1970, (records[key]?.timestamp ?? 0) + 0.001)
        records[key] = Entry(timestamp: clock, origin: deviceID, payload: payload)
    }

    mutating func merge(_ peer: Self, into state: inout PlanState) throws {
        guard peer.valid, peer.deviceID != deviceID else { return }
        for key in peer.records.keys.sorted() {
            guard let incoming = peer.records[key] else { continue }
            if key == Self.readingSettingsKey {
                try mergeSettings(incoming, into: &state)
                continue
            }
            guard let (date, habit) = Self.parse(key) else { continue }
            let local = records[key]
            var winner = incoming
            if let local {
                let localWins = (local.timestamp, local.origin) >= (incoming.timestamp, incoming.origin)
                if localWins { winner = local }
                if habit == .guidelines,
                   let first = try JSONDecoder().decode(Checkoff.self, from: local.payload).guidelineSteps,
                   let second = try JSONDecoder().decode(Checkoff.self, from: incoming.payload).guidelineSteps,
                   first.sections.starts(with: second.sections) || second.sections.starts(with: first.sections) {
                    let sections = localWins ? first.sections : second.sections
                    let merged = GuidelineStepDay(sections: sections,
                        marks: GuidelineStepDay.mergeMarks(first.marks, second.marks))
                    winner.payload = try Self.stableJSON(Checkoff(complete: merged.complete,
                        readings: merged.complete ? merged.sections : nil, guidelineSteps: merged))
                }
                if habit == .echoBoards,
                   let first = try JSONDecoder().decode(Checkoff.self, from: local.payload).echoSteps,
                   let second = try JSONDecoder().decode(Checkoff.self, from: incoming.payload).echoSteps,
                   first.session == second.session {
                    let merged = first.merging(second)
                    winner.payload = try Self.stableJSON(Checkoff(complete: merged.complete,
                        echoIDs: merged.complete ? [merged.session] : nil, echoSteps: merged))
                }
                if habit == .podcast {
                    let first = try JSONDecoder().decode(Checkoff.self, from: local.payload)
                    let second = try JSONDecoder().decode(Checkoff.self, from: incoming.payload)
                    if let a = first.podcastPlayback, let b = second.podcastPlayback, a.part.identity == b.part.identity {
                        winner.payload = try Self.stableJSON(Checkoff(complete: false,
                            podcastPlayback: a.cursor >= b.cursor ? a : b))
                    } else if let a = first.podcast, let b = second.podcastPlayback, a.id == b.part.id, a.start == b.part.start {
                        winner.payload = local.payload
                    } else if let a = first.podcastPlayback, let b = second.podcast, a.part.id == b.id, a.part.start == b.start {
                        winner.payload = incoming.payload
                    }
                }
                // Independently recorded reading history can differ on the same day.
                // Keep both verified sets during first sync, then honor explicit edits normally.
                if habit == .guidelines, local.timestamp == 0, incoming.timestamp == 0,
                   let first = try? JSONDecoder().decode(Checkoff.self, from: local.payload),
                   let second = try? JSONDecoder().decode(Checkoff.self, from: incoming.payload),
                   first.complete, second.complete {
                    let combined = Set((first.readings ?? []) + (second.readings ?? []))
                    let ordered = GuidelineSection.all.compactMap { combined.contains($0.id) ? $0.id : nil }
                    winner.payload = try Self.stableJSON(Checkoff(complete: true, readings: ordered))
                }
            }
            guard winner != local else { continue }
            let value = try JSONDecoder().decode(Checkoff.self, from: winner.payload)
            state.apply(value, for: habit, on: date)
            records[key] = winner
        }
    }
    private mutating func mergeSettings(_ incoming: Entry, into state: inout PlanState) throws {
        let settings = try JSONDecoder().decode(ReadingSettings.self, from: incoming.payload)
        if let local = records[Self.readingSettingsKey] {
            let saved = try JSONDecoder().decode(ReadingSettings.self, from: local.payload)
            if local.timestamp == 0, incoming.timestamp == 0, saved.customized != settings.customized {
                guard settings.customized else { return }
            } else {
                guard (incoming.timestamp, incoming.origin) > (local.timestamp, local.origin) else { return }
            }
        }
        settings.apply(to: &state)
        records[Self.readingSettingsKey] = incoming
    }

}

private extension PlanState {
    func checkoffValues() -> [String: CheckoffSync.Checkoff] {
        let echoByDay = Dictionary(grouping: echoDates.map { ($0.key, Day.key($0.value)) }, by: { $0.1 })
        let keys = Set(done.keys)
            .union(personal.readingLog.keys)
            .union(guidelineLog.keys)
            .union((personal.guidelineStepDays ?? [:]).keys)
            .union((personal.echoStepDays ?? [:]).keys)
            .union((personal.speakLessonChecks ?? [:]).keys)
            .union((listeningDays ?? [:]).keys)
            .union((personal.podcastPlayback ?? [:]).keys)
            .union((fuel?.days ?? [:]).keys)
            .union(echoByDay.keys)
        var result: [String: CheckoffSync.Checkoff] = [:]
        for key in keys {
            guard let day = Day.date(from: key) else { continue }
            for habit in Habit.allCases where habit != .reading && habit != .ultrasound {
                let complete = isDone(habit, on: day)
                var value = CheckoffSync.Checkoff(complete: complete)
                switch habit {
                case .guidelines:
                    value.guidelineSteps = personal.guidelineStepDays?[key]
                    if complete {
                        value.readings = personal.readingLog[key] ?? guidelineSections(on: day).compactMap { item in
                            item.topic.isEmpty ? Int(item.number).flatMap { GuidelineSection.legacyMatches[$0] } : item.id
                        }
                    }
                case .echoBoards:
                    value.echoSteps = personal.echoStepDays?[key]
                    value.echoIDs = echoByDay[key]?.map { $0.0 }.sorted()
                    if value.echoIDs?.isEmpty == true { value.echoIDs = nil }
                case .spanish:
                    value.speakIDs = personal.speakLessonChecks?[key]?.sorted()
                    value.speakPractice = personal.speakPracticeLog?[key]
                case .podcast:
                    value.podcast = listeningDays?[key]
                    value.podcastPlayback = personal.podcastPlayback?[key]
                    value.catalogID = catalogLog?[key]
                    value.podcastTitle = podcastLog[key] ?? personal.rotationLog[key]
                case .exercise:
                    value.workoutSlot = workoutLog[key]
                case .anki, .fuel, .reading, .ultrasound, .ite:
                    break
                }
                if value.hasProgress { result[key + "|" + habit.rawValue] = value }
            }
        }
        return result
    }

    mutating func apply(_ value: CheckoffSync.Checkoff, for habit: Habit, on day: Date) {
        let key = Day.key(day)
        var set = Set(done[key] ?? [])
        if value.complete && habit != .echoBoards { set.insert(habit.rawValue) }
        else { set.remove(habit.rawValue) }
        done[key] = set.isEmpty ? nil : set.sorted()

        switch habit {
        case .guidelines:
            if let progress = value.guidelineSteps {
                saveGuidelineSteps(progress, on: day)
                return
            }
            personal.guidelineStepDays?[key] = nil
            if let ids = value.readings, !ids.isEmpty {
                personal.readingLog[key] = ids
                guidelineLog[key] = nil
            } else if !value.complete {
                personal.readingLog[key] = nil
                guidelineLog[key] = nil
            }
        case .echoBoards:
            personal.echoStepDays?[key] = nil
            var completion = echoBoardCompleted ?? []
            var dates = echoCompletionDays ?? [:]
            for id in echoDates.filter({ Day.key($0.value) == key }).keys {
                completion.remove(id)
                dates[id] = nil
            }
            for id in value.echoIDs ?? [] where EchoBoardPlan.byID[id] != nil {
                completion.insert(id)
                dates[id] = Day.cal.dateComponents([.year, .month, .day], from: day)
            }
            echoBoardCompleted = completion
            echoCompletionDays = dates
            if let progress = value.echoSteps { saveEchoSteps(progress, on: day) }
        case .spanish:
            var checks = personal.speakLessonChecks ?? [:]
            checks[key] = value.speakIDs.map(Set.init)
            personal.speakLessonChecks = checks
            var practice = personal.speakPracticeLog ?? [:]
            practice[key] = value.speakPractice
            personal.speakPracticeLog = practice
        case .podcast:
            if personal.podcastPlayback == nil { personal.podcastPlayback = [:] }
            personal.podcastPlayback?[key] = value.podcastPlayback
            if let part = value.podcast {
                var parts = listeningDays ?? [:]
                parts[key] = part
                listeningDays = parts
                if let manual = part.manual { episodes.removeAll { $0.id == manual.id } }
            } else if !value.complete {
                _ = undoPodcastPart(on: day)
            }
            var catalog = catalogLog ?? [:]
            catalog[key] = value.catalogID
            catalogLog = catalog
            podcastLog[key] = value.podcastTitle
            personal.rotationLog[key] = value.podcastTitle
        case .exercise:
            if let slot = value.workoutSlot, slot >= 0, slot < Int.max {
                workoutLog[key] = slot
                returnedWorkouts?.removeAll { $0 == slot }
                workoutNext = max(workoutNext, slot + 1)
            } else if !value.complete {
                priorWorkoutDays?[key] = nil
                if let slot = workoutLog.removeValue(forKey: key), !workoutLog.values.contains(slot) {
                    returnedWorkouts = Array(Set((returnedWorkouts ?? []) + [slot])).sorted()
                }
            }
        case .anki:
            if !value.complete { personal.ankiLog[key] = nil }
        case .fuel, .reading, .ultrasound, .ite:
            break
        }
    }
}
