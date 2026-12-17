import Foundation

/// The two profiles. The second profile's name is `PersonalConfig.partnerName` ("Partner" by default); it is
/// also that profile's saved key, so saved data from a build with the same name keeps decoding.
enum Owner: RawRepresentable, Codable, CaseIterable, Hashable {
    case james, partner

    init?(rawValue: String) {
        if rawValue == "James" { self = .james }
        else if rawValue == PersonalConfig.partnerName { self = .partner }
        else { return nil }
    }

    // A switch, not `self == .james`: for RawRepresentable, == compares rawValue and would recurse.
    var rawValue: String {
        switch self {
        case .james: return "James"
        case .partner: return PersonalConfig.partnerName
        }
    }

    /// Role name used in bundled data (podcast-feeds.json "owners"), independent of the configured name.
    var role: String {
        switch self {
        case .james: return "James"
        case .partner: return "Partner"
        }
    }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        guard let owner = Owner(rawValue: value) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown profile \(value)"))
        }
        self = owner
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

enum LoadUnit: String, Codable, CaseIterable {
    case lb, kg
    func pounds(_ value: Double) -> Double { self == .lb ? value : value * 2.20462262185 }
    func display(_ pounds: Double) -> Double { self == .lb ? pounds : pounds / 2.20462262185 }
}

struct LoggedSet: Identifiable, Codable, Equatable {
    var id = UUID()
    var pounds: Double?
    var count: Int
    var done = false
}

struct LoggedMove: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var measure: String
    var target: Int
    var minimumReps: Int?
    var plannedSets: Int
    var sets: [LoggedSet]
    var importedPounds: Double?
    var effort: String?
    var note: String?
    var completed: [LoggedSet] { sets.filter(\.done) }
    var best: LoggedSet? {
        completed.filter { ($0.pounds ?? 0) > 0 }.max {
            ($0.pounds ?? 0, $0.count) < ($1.pounds ?? 0, $1.count)
        }
    }
    var estimatedMax: Double? {
        guard measure == "reps" else { return nil }
        return completed.compactMap { set in
            set.pounds.flatMap { $0 > 0 ? $0 * (1 + Double(set.count) / 30) : nil }
        }.max()
    }
    func qualifyingLoad(minimumSets: Int, reps: Int) -> Double? {
        guard measure == "reps", sets.count >= minimumSets, let load = sets.first?.pounds, load > 0,
              sets.allSatisfy({ $0.done && $0.count >= reps && abs(($0.pounds ?? 0) - load) < 0.01 }) else { return nil }
        return load
    }
}

struct ExerciseSession: Identifiable, Codable, Equatable {
    var id = UUID()
    var date: Date?
    var workoutID: UUID?
    var name: String
    var light: Bool
    var minutes: Int
    var distanceMiles: Double?
    var warmup = false
    var backSymptoms: Bool?
    var moves: [LoggedMove]
    var prenatal: Bool?
    var minimumDay: Bool?
    var deload: Bool?
    var completedFullStrength: Bool {
        !light && minimumDay != true && deload != true && backSymptoms == false &&
            !moves.isEmpty && moves.allSatisfy { $0.completed.count >= max(1, $0.plannedSets) }
    }
    var imported: Bool { date == nil }
}

extension PlanState {
    var unit: LoadUnit { get { weightUnit ?? .lb } set { weightUnit = newValue } }
    var visibleHabits: [Habit] {
        let pregnancy: [Habit] = family?.due != nil ? [.ultrasound] : []
        return pregnancy + (owner == .partner ? [.exercise, .spanish, .fuel] + (ankiEnabled == false ? [] : [.anki]) + [.reading, .podcast]
            : Habit.allCases.filter { $0 != .reading && $0 != .ultrasound })
    }
    mutating func select(_ newOwner: Owner) {
        let current = owner ?? .james
        if current == newOwner { owner = newOwner; return }
        var saved = profileArchive ?? [:]
        let sharedFamily = family
        family = nil
        profileArchive = nil
        owner = current
        saved[current.rawValue] = self
        if let previous = saved.removeValue(forKey: newOwner.rawValue) { self = previous }
        else {
            self = PlanState()
            if newOwner == .partner {
                workouts = BeginnerProgram.workouts
                personal.reviewMinutes = 15
                personal.newCards = 5
            }
        }
        owner = newOwner
        family = sharedFamily
        reconcilePregnancyFuel(on: Date())
        profileArchive = saved
        migrateFuel(on: Date())
        migrateDailyProgram(on: Date())
        if newOwner == .james { migrate(on: Date()) }
        else {
            migratePodcastSchedule(on: Date())
            migrateCriticalCareReading(on: Date())
            migrateHabitRamp(on: Date())
        }
    }

    func history(_ name: String) -> [(ExerciseSession, LoggedMove)] {
        (exerciseHistory ?? []).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            .compactMap { session in session.moves.first { $0.name == name }.map { (session, $0) } }
    }

    func qualifying(_ name: String, gate: Bool, on date: Date) -> Double? {
        let needed = gate ? 3 : 2
        let earliest = Day.key(Day.add(-28, to: date))
        let today = Day.key(date)
        let recent = history(name).filter { session, _ in
            guard let day = session.date else { return false }
            if owner == .partner { return true }
            return (earliest...today).contains(Day.key(day)) && isDone(.exercise, on: day)
        }.prefix(needed)
        let loads = recent.compactMap { session, move -> Double? in
            if owner != .partner && (session.minimumDay == true || session.deload == true || session.backSymptoms != false || move.effort == "Hard") { return nil }
            guard !gate || session.backSymptoms == false else { return nil }
            if !gate && owner != .partner && move.target != 12 { return nil }
            return move.qualifyingLoad(minimumSets: gate ? max(3, move.plannedSets) : move.plannedSets, reps: gate ? 10 : move.target)
        }
        guard loads.count == needed, let first = loads.first, loads.allSatisfy({ abs($0 - first) < 0.01 }) else { return nil }
        return first
    }

    func session(in index: Int, on date: Date) -> ExerciseSession {
        let workout = prenatalTraining ? prenatalWorkout(in: index, on: date) : workouts[index]
        let saved = (owner == .partner || isDone(.exercise, on: date)) ? (exerciseHistory ?? []) : []
        let stored = [prenatalTraining ? prenatalDraft : sessionDraft] + saved.map(Optional.some)
        if let record = stored.compactMap({ $0 }).first(where: {
            ($0.prenatal == true) == prenatalTraining && $0.workoutID == workout.id && $0.date.map(Day.key) == Day.key(date)
        }) { return record }
        let stage = trainingStage(date)
        let chooseEasyLoad = prenatalTraining || owner != .partner && (stage.phase == 1 || stage.reduced || choice(date).minimum)
        let moves = sessionExercises(in: index, on: date).map { ex in
            let dose = trainingDose(ex, in: index, on: date).lowercased()
            let parts = dose.split(maxSplits: 1, whereSeparator: { $0 == "×" || $0 == "x" })
            let explicitSets = parts.count == 2 ? Int(parts[0].trimmingCharacters(in: .whitespaces)) : nil
            let setCount = min(100, max(1, explicitSets ?? 1))
            let counts = (parts.last ?? "").split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            let startingCount = max(1, counts.first ?? 1)
            let measure: String
            if dose.contains("min") { measure = "min" }
            else if dose.range(of: #"\b(?:s|secs?|seconds?)\b"#, options: .regularExpression) != nil { measure = "sec" }
            else if dose.contains("step") { measure = "steps" }
            else { measure = "reps" }
            var move = LoggedMove(id: ex.id, name: ex.name, measure: measure,
                                  target: max(startingCount, counts.dropFirst().first ?? startingCount),
                                  minimumReps: startingCount, plannedSets: setCount, sets: [])
            if let suggested = liftSuggestion(for: move, on: date, stage: stage) {
                move.sets = suggested.sets
                return move
            }
            let lastMove = history(ex.name).first { $0.1.importedPounds != nil || ($0.1.measure == measure && !$0.1.completed.isEmpty) }?.1
            let previous = lastMove?.completed ?? []
            let canAddRep = lastMove?.effort != "Hard" && history(ex.name).first?.0.backSymptoms == false
            move.sets = (0..<setCount).map { n in
                let last = previous.isEmpty ? nil : previous[min(n, previous.count - 1)]
                let ranged = counts.count == 2 && measure == "reps"
                let increase = canAddRep ? 1 : 0
                let count = ranged ? min(counts[1], max(startingCount, (last?.count ?? startingCount - 1) + increase)) : startingCount
                return LoggedSet(pounds: chooseEasyLoad ? nil : last?.pounds ?? lastMove?.importedPounds, count: prenatalTraining ? startingCount : owner == .partner ? last?.count ?? startingCount : count)
            }
            return move
        }
        return ExerciseSession(date: date, workoutID: workout.id, name: workout.name, light: workout.name == "Gentle walk and mobility" || index >= workouts.count - 2,
                               minutes: sessionMinutes(date, index: index), moves: moves, prenatal: prenatalTraining, minimumDay: choice(date).minimum, deload: owner != .partner && stage.reduced)
    }

    mutating func finish(_ session: ExerciseSession, on date: Date) {
        guard session.date.map(Day.key) == Day.key(date), session.minutes > 0, session.backSymptoms != nil,
              (owner == .partner && session.light) || session.moves.contains(where: { !$0.completed.isEmpty }) else { return }
        var records = exerciseHistory ?? []
        records.removeAll { (owner != .partner || ($0.workoutID == session.workoutID && ($0.prenatal == true) == (session.prenatal == true))) && $0.date.map(Day.key) == Day.key(date) }
        records.append(session)
        exerciseHistory = records
        if session.prenatal == true { prenatalDraft = nil } else { sessionDraft = nil }
        if !isDone(.exercise, on: date) { toggle(.exercise, on: date) }
    }

    mutating func importLoads() {
        guard exerciseHistory == nil else { return }
        exerciseHistory = []
        let exercises = (workouts + (legacyWorkouts ?? [])).flatMap(\.exercises)
        for (key, raw) in loads.sorted(by: { $0.key < $1.key }) {
            guard let ex = exercises.first(where: { $0.id.uuidString == key }),
                  let match = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                    .wholeMatch(of: /([0-9]+(?:\.[0-9]+)?)\s*(lbs?|kgs?)?(?:\s*[x×]\s*([0-9]+)\s*(?:reps?)?)?/),
                  let weight = Double(match.1), weight > 0, weight.isFinite else { continue }
            let pounds = match.2?.hasPrefix("kg") == true ? LoadUnit.kg.pounds(weight) : weight
            let reps = match.3.flatMap { Int($0) }
            guard pounds.isFinite, match.3 == nil || (reps ?? 0) > 0 else { continue }
            let sets = reps.map { [LoggedSet(pounds: pounds, count: $0, done: true)] } ?? []
            let move = LoggedMove(id: ex.id, name: ex.name, measure: "reps", target: reps ?? 0, plannedSets: sets.count,
                                  sets: sets, importedPounds: pounds, note: raw)
            exerciseHistory?.append(ExerciseSession(name: "Imported last load", light: false, minutes: 0, moves: [move]))
        }
    }
}
