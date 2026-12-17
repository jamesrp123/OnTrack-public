import SwiftUI
import WidgetKit

let appGroupID = "group.com.jamesplumb.ontrack"

enum Habit: String, CaseIterable, Codable, Identifiable {
    case podcast, guidelines, echoBoards, ite, anki, exercise, spanish, fuel, reading, ultrasound
    var id: String { rawValue }

    var title: String {
        switch self {
        case .echoBoards: return "Echo boards"
        case .ite: return "ITE questions"
        case .fuel: return "Fuel"
        case .podcast: return "Podcast"
        case .guidelines: return "Guidelines"
        case .anki: return "Anki"
        case .exercise: return "Exercise"
        case .spanish: return "Spanish (Speak)"
        case .reading: return "Reading"
        case .ultrasound: return "Ultrasound"
        }
    }
    var short: String { self == .spanish ? "Spanish" : title }
    var symbol: String {
        switch self {
        case .echoBoards: return "waveform.path.ecg"
        case .ite: return "list.bullet.clipboard"
        case .fuel: return "fork.knife.circle.fill"
        case .podcast: return "headphones"
        case .guidelines: return "book.closed.fill"
        case .anki: return "rectangle.stack.fill"
        case .exercise: return "dumbbell.fill"
        case .spanish: return "character.bubble.fill"
        case .reading: return "text.book.closed.fill"
        case .ultrasound: return "waveform.circle.fill"
        }
    }
    var tint: Color {
        switch self {
        case .echoBoards: return .indigo
        case .ite: return .red
        case .fuel: return .teal
        case .podcast: return .purple
        case .guidelines: return .blue
        case .anki: return .orange
        case .exercise: return .green
        case .spanish: return .pink
        case .reading: return .cyan
        case .ultrasound: return .mint
        }
    }
}

enum Day {
    static var cal: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }
    static func key(_ d: Date) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    static func date(from key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              Self.key(date) == key else { return nil }
        return date
    }
    /// 1 = Sunday ... 7 = Saturday
    static func weekday(_ d: Date) -> Int { cal.component(.weekday, from: d) }
    static func add(_ n: Int, to d: Date) -> Date {
        cal.date(byAdding: .day, value: n, to: cal.startOfDay(for: d)) ?? d
    }
    /// Monday of the week containing `d`
    static func startOfWeek(_ d: Date) -> Date { add(-((weekday(d) + 5) % 7), to: d) }
}

struct Exercise: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var prescription: String
    var cue: String?
    var customDose: Bool?
}

struct Workout: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var exercises: [Exercise]

    /// Starting proposal for the apartment gym (half rack and barbell, Smith machine, dumbbells,
    /// benches, cable stations, selectorized machines). Every line is editable in the app.
    static let legacyDefaults: [Workout] = [
        Workout(name: "A · Squat & push", exercises: [
            Exercise(name: "Squat (rack or Smith)", prescription: "3 x 8-10"),
            Exercise(name: "Dumbbell bench press", prescription: "3 x 8-12"),
            Exercise(name: "Seated cable row", prescription: "3 x 10-12"),
            Exercise(name: "Dumbbell Romanian deadlift", prescription: "2 x 10-12"),
            Exercise(name: "Dead bug", prescription: "3 x 8 per side"),
            Exercise(name: "Side plank", prescription: "3 x 20-30 s per side"),
        ]),
        Workout(name: "B · Hinge & pull", exercises: [
            Exercise(name: "Barbell Romanian deadlift", prescription: "3 x 8-10"),
            Exercise(name: "Lat pulldown", prescription: "3 x 10-12"),
            Exercise(name: "Dumbbell shoulder press", prescription: "3 x 8-12"),
            Exercise(name: "Split squat", prescription: "2 x 10 per side"),
            Exercise(name: "Cable anti-rotation press", prescription: "3 x 10 per side"),
            Exercise(name: "Bird dog", prescription: "3 x 8 per side"),
        ]),
        Workout(name: "C · Glutes & full body", exercises: [
            Exercise(name: "Leg press or goblet squat", prescription: "3 x 10-12"),
            Exercise(name: "Incline dumbbell press", prescription: "3 x 10-12"),
            Exercise(name: "Chest-supported row", prescription: "3 x 10-12"),
            Exercise(name: "Hip thrust (bench)", prescription: "3 x 10-12"),
            Exercise(name: "Cable face pull", prescription: "2 x 15"),
            Exercise(name: "Front plank", prescription: "3 x 30-45 s"),
            Exercise(name: "Suitcase carry", prescription: "3 x 30 steps per side"),
        ]),
    ]
}

struct Episode: Codable, Identifiable {
    let id: String
    let title: String
    var restoredOrder: Int?

    init(_ title: String, id: String = UUID().uuidString, restoredOrder: Int? = nil) {
        self.title = title
        self.id = id
        self.restoredOrder = restoredOrder
    }
}

struct Span: Codable { var start: Int; var count: Int }

struct PlanState: Codable {
    var family: FamilyPregnancy?
    var checkoffSync: CheckoffSync?
    var echoCompletionDays: [String: DateComponents]?
    var echoBoardCompleted: Set<String>?
    /// Echo book questions flagged for review ("c8-q12" -> when flagged).
    var echoFlags: [String: Date]?
    /// Last chapter/question opened from the echo library ("c8-q12").
    var echoLastOpened: String?
    /// Multiple-choice picks in the echo answer sheet, per pass ("p1-c8-q12" -> "C").
    var echoPicks: [String: String]?
    /// Self-marked right (true) or wrong when the book's answer letter was not found, same keys as echoPicks.
    var echoSelfGrades: [String: Bool]?
    /// ITE practice answers by question id (Shared/ITEPlan.swift).
    var iteAnswers: [String: ITEAnswer]?
    var iteSAPWeekday: Int?
    var iteSAPWeekend: Int?
    var prenatalDraft: ExerciseSession?
    /// day key -> completed habit ids
    var done: [String: [String]] = [:]
    /// habit id -> weekdays it is planned on (1 = Sunday)
    var schedule: [String: [Int]] = [
        Habit.podcast.rawValue: Array(1...7),
        Habit.guidelines.rawValue: [1, 2, 3, 4, 5, 6, 7],
        Habit.anki.rawValue: [1, 2, 3, 4, 5, 6, 7],
        Habit.exercise.rawValue: Array(1...7),
        Habit.spanish.rawValue: [1, 2, 3, 4, 5, 6, 7],
    ]
    var fuel: FuelPlan?
    var personalPlan: PersonalPlan? = PersonalPlan()
    var owner: Owner?
    var profileArchive: [String: PlanState]?
    var exerciseHistory: [ExerciseSession]?
    var sessionDraft: ExerciseSession?
    var weightUnit: LoadUnit?
    var liftIncrements: [String: Double]?  // Pounds per equipment step, by lift and profile.
    var ankiEnabled: Bool?
    var legacyWorkouts: [Workout]?
    var legacyWorkoutSlots: [String:Int]?
    var guidelineNext = 0
    var guidelinesPerDay = 2
    var guidelineMinutesPerDay: Int?
    var guidelineLog: [String: Span] = [:]
    var dailyProgramVersion: Int?
    var sessionChoices: [String: TrainingChoice]?
    var priorWorkoutDays: [String: Workout]?
    var workoutNext = 0
    var workoutLog: [String: Int] = [:]
    var workouts: [Workout] = Workout.defaults
    var loads: [String: String] = [:]
    var podcastQueue: [String] = []
    var podcastLog: [String: String] = [:]
    var remindersOn = false
    var reminderHour = 19
    var reminderMinute = 30

    // Optional additions keep existing plan-state-v1 files decodable.
    var priorSchedules: [String: [String: [Int]]]?
    var returnedSections: [Int]?
    var returnedWorkouts: [Int]?
    var previousReadingDays: Set<String>?
    var feedEpisodes: [String:CatalogEpisode]?
    var catalogLog: [String:String]?
    var skippedEpisodes: Set<String>?
    var feedAttemptDay: String?
    var feedEpisodeLinksRequested: Bool?
    var feedAudioRequested: Bool?
    var episodePlanVersion: Int?
    /// Day Partner's critical care podcasts began. Earlier days never count the podcast as planned.
    var partnerPodcastStart: String?
    /// Partner's critical care reading (Shared/CriticalCareReading.swift).
    var partnerReadingStart: String?
    var criticalCareReadingLog: [String: [String]]?
    var criticalCareMarkedRead: Set<String>?
    var criticalCareFocus: String?
    var criticalCareReadingMinutes: Int?
    var listeningDays: [String: PodcastPart]?
    var listeningBudgets: [String: Int]?
    var weekdayListeningMinutes: Int?
    var weekendListeningMinutes: Int?
    var episodeSequence: Int?
    var listenedOrder: [String: Int]?
    /// First day of James's gradual build-up for podcast, study, Anki, Spanish and Fuel.
    var habitRampStart: String?
    private var queueEntries: [Episode]?
    var episodes: [Episode] {
        get {
            queueEntries ?? podcastQueue.enumerated().map {
                Episode($0.element, id: "legacy-\($0.offset)-\($0.element)")
            }
        }
        set {
            queueEntries = newValue
            podcastQueue = newValue.map(\.title)
        }
    }

    mutating func changeSchedule(_ habit: Habit, weekday: Int, on date: Date) {
        let key = Day.key(date)
        if priorSchedules?[key] == nil {
            if priorSchedules == nil { priorSchedules = [:] }
            priorSchedules?[key] = schedule
        }
        var days = schedule[habit.rawValue] ?? Self.defaultDays(habit)
        if days.contains(weekday) { days.removeAll { $0 == weekday } }
        else { days.append(weekday) }
        schedule[habit.rawValue] = days.sorted()
    }

    var nextWorkout: Int { returnedWorkouts?.first ?? workoutNext }

    static let checklistStart = Day.date(from: "2026-11-30")!
    private static let deferredDay = Day.key(Day.add(-1, to: checklistStart))

    // Only the original launch day was deferred. Earlier schedules and logged work retain their dates.
    func checklistStartsTomorrow(on date: Date) -> Bool {
        owner != .partner && Day.key(date) == Self.deferredDay
    }

    func isScheduled(_ h: Habit, on d: Date) -> Bool {
        let key = Day.key(d)
        if checklistStartsTomorrow(on: d) { return false }
        if h == .echoBoards { return echoSession(on: d) != nil }
        if h == .ultrasound { return family?.status(on: d).map { $0.remaining >= 0 } ?? false }
        if h == .ite && (owner == .partner || key < ITEPlan.startKey) { return false }
        if owner != .partner && Day.cal.isDate(d, inSameDayAs: Self.checklistStart) { return true }
        if h == .fuel, let fuel, key < fuel.start { return false }
        if h == .podcast, owner == .partner, key < (partnerPodcastStart ?? "9999-12-31") { return false }
        if h == .reading && (owner != .partner || key < (partnerReadingStart ?? "9999-12-31")) { return false }
        let change = priorSchedules?.keys.filter { $0 > key }.min()
        let plan = change.flatMap { priorSchedules?[$0] } ?? schedule
        return (plan[h.rawValue] ?? Self.defaultDays(h)).contains(Day.weekday(d))
    }
    /// Habits added after saved schedules existed are planned every day until edited.
    static func defaultDays(_ h: Habit) -> [Int] { h == .ite ? Array(1...7) : [] }
    func scheduled(on d: Date) -> [Habit] { visibleHabits.filter { $0 != .fuel && isScheduled($0, on: d) } }
    func isDone(_ h: Habit, on d: Date) -> Bool {
        if h == .echoBoards {
            return owner != .partner && echoDates.values.contains(Day.add(0, to: d))
        }
        return (done[Day.key(d)]?.contains(h.rawValue) ?? false) || (h == .fuel && fuelMet(on: d))
            || (h == .ultrasound && scanSaved(on: d))
    }
    /// Ultrasound of the day: done once any scan dated that day is saved.
    func scanSaved(on d: Date) -> Bool { family?.scans?.contains { $0.date == Day.key(d) } == true }
    func remaining(on d: Date) -> [Habit] { scheduled(on: d).filter { !isDone($0, on: d) } }
    func progress(on d: Date) -> (done: Int, total: Int) {
        let s = scheduled(on: d)
        return (s.filter { isDone($0, on: d) }.count, s.count)
    }

    /// Consecutive days with every planned item done. Days with nothing planned are skipped,
    /// and an unfinished today does not break the run.
    func streak(asOf now: Date = Date(), dayStillOpen: Bool = true) -> Int {
        var n = 0
        let firstEcho = echoDates.values.min().map(Day.key)
        guard let earliest = (Array(done.keys) + Array((fuel?.days ?? [:]).keys) + [firstEcho].compactMap { $0 }).min() else { return 0 }
        var day = Day.add(0, to: now)
        var canFinish = dayStillOpen
        while Day.key(day) >= earliest {
            let p = progress(on: day)
            if p.total > 0 {
                if p.done == p.total { n += 1 }
                else if !canFinish { break }
            }
            canFinish = false
            day = Day.add(-1, to: day)
        }
        return n
    }

    func guidelineSections(on d: Date) -> [GuidelineSection] {
        let k = Day.key(d)
        if let span = guidelineLog[k] {
            let items = Array(GuidelineSection.legacy.dropFirst(span.start).prefix(span.count))
            return isDone(.guidelines, on: d) ? items : GuidelineSection.currentReadings(items)
        }
        if let ids = personal.readingLog[k] {
            return ids.compactMap { GuidelineSection.byID[$0] }
        }
        if let ids = personal.guidelineStepDays?[k]?.sections {
            let items = ids.compactMap { GuidelineSection.byID[$0] }
            return isDone(.guidelines, on: d) ? items : GuidelineSection.currentReadings(items)
        }
        if let pending = pendingGuidelineSteps(before: d) {
            let items = pending.sections.compactMap { GuidelineSection.byID[$0] }
            if items.count == pending.sections.count { return GuidelineSection.currentReadings(items) }
        }
        return nextGuidelineSet(on: d)
    }

    func workout(on d: Date) -> Workout? {
        if let slot = legacyWorkoutSlots?[Day.key(d)], let old = legacyWorkouts, !old.isEmpty {
            return old[slot % old.count]
        }
        guard !workouts.isEmpty else { return nil }
        return priorWorkoutDays?[Day.key(d)] ?? (prenatalTraining ? prenatalWorkout(in: effectiveIndex(d), on: d) : workouts[effectiveIndex(d)])
    }

    func detail(_ h: Habit, on d: Date) -> String {
        switch h {
        case .echoBoards:
            guard let session = echoSession(on: d) else { return "No assignment" }
            return "Pass \(session.pass) · \(session.topic) · \(session.assignment)"
        case .fuel:
            guard let fuel else { return "Fluids and macros" }
            let total = fuel.day(d)
            return fuel.fluid(total.ounces) + " · " + total.macroSummary()
        case .podcast:
            return listeningDays?[Day.key(d)]?.title ?? podcastPart(on: d)?.title ?? podcastLog[Day.key(d)] ?? personal.rotationLog[Day.key(d)] ?? catalogLog?[Day.key(d)].flatMap(episode)?.title ?? "No matching episode. Add one to your queue."
        case .guidelines:
            let s = GuidelineSection.displayReadings(guidelineSections(on: d))
            if s.isEmpty { return "Schedule finished" }
            return s.map { $0.number == "trial" ? $0.section : "\($0.guideline) · \($0.section)" }.joined(separator: "\n")
        case .anki: return personal.ankiLog[Day.key(d)] ?? ankiInstruction(d)
        case .exercise:
            if let logged = exerciseHistory?.last(where: { $0.date.map(Day.key) == Day.key(d) }), isDone(.exercise, on: d) {
                return "\(logged.name) · \(logged.minutes) min"
            }
            return (workout(on: d)?.name ?? "Workout") + (legacyWorkoutSlots?[Day.key(d)] == nil ? " · \(sessionMinutes(d)) min" : "")
        case .spanish:
            if owner != .partner { return speakPractice(on: d).summary }
            return "Speak: today's lesson (about \(personal.speakMinutes) min) + say \(speakPhrases(on: d)) phrases aloud"
        case .reading: return criticalCareDetail(on: d)
        case .ite: return iteDetail(on: d)
        case .ultrasound:
            let count = family?.scans?.filter { $0.date == Day.key(d) }.count ?? 0
            return count == 0 ? "Share today’s Butterfly scan to On Track" : "\(count) scan\(count == 1 ? "" : "s") saved today"
        }
    }

    /// Reading and workouts advance when they are checked off, never because a date passed,
    /// so a missed day leaves no backlog.
    mutating func toggle(_ h: Habit, on d: Date, finishEpisode: Bool = false) {
        let k = Day.key(d)
        guard visibleHabits.contains(h), !checklistStartsTomorrow(on: d) || isDone(h, on: d) else { return }
        if h == .echoBoards {
            guard let session = echoSession(on: d) else { return }
            let finished = !isDone(.echoBoards, on: d)
            let mark = GuidelineStepDay.Mark(done: finished, time: Date().timeIntervalSince1970)
            saveEchoSteps(EchoStepDay(session: session.id,
                marks: Dictionary(uniqueKeysWithValues: session.steps.map { ($0, mark) })), on: d)
            return
        }
        if h == .spanish, owner == .james, let lessons = speakPractice(on: d).lessons,
           !isDone(h, on: d) || personal.speakLessonChecks?[k]?.isEmpty == false {
            let finish = !isDone(h, on: d)
            for lesson in lessons { setSpeakLesson(lesson.id, finished: finish, on: d) }
            return
        }
        if h == .guidelines {
            let items = guidelineSections(on: d)
            let steps = GuidelineStepDay.steps(for: items)
            if !steps.isEmpty && items.allSatisfy({ GuidelineSection.byID[$0.id] != nil }) {
                let mark = GuidelineStepDay.Mark(done: !isDone(.guidelines, on: d), time: Date().timeIntervalSince1970)
                let progress = GuidelineStepDay(sections: items.map(\.id),
                    marks: Dictionary(uniqueKeysWithValues: steps.map { ($0, mark) }))
                saveGuidelineSteps(progress, on: d)
                return
            }
        }
        if h == .fuel && fuelMet(on: d) { return }
        var list = done[k] ?? []
        if let i = list.firstIndex(of: h.rawValue) {
            list.remove(at: i)
            switch h {
            case .guidelines:
                guidelineLog.removeValue(forKey: k)
                personal.readingLog.removeValue(forKey: k)
            case .spanish:
                personal.speakPracticeLog?.removeValue(forKey: k)
            case .reading:
                undoCriticalCareReading(on: d)
            case .anki:
                personal.ankiLog.removeValue(forKey: k)
            case .exercise:
                priorWorkoutDays?.removeValue(forKey: k)
                legacyWorkoutSlots?.removeValue(forKey: k)
                if let slot = workoutLog.removeValue(forKey: k) {
                    returnedWorkouts = ((returnedWorkouts ?? []) + [slot]).sorted()
                }
            case .podcast:
                personal.podcastPlayback?[k] = nil
                if undoPodcastPart(on: d) { break }
                catalogLog?.removeValue(forKey: k)
                personal.rotationLog.removeValue(forKey: k)
                if let title = podcastLog.removeValue(forKey: k) {
                    let order = listenedOrder?.removeValue(forKey: k) ?? Int.min
                    let index = episodes.firstIndex { ($0.restoredOrder ?? Int.max) > order }
                    episodes.insert(Episode(title, restoredOrder: order), at: index ?? episodes.endIndex)
                }
            default: break
            }
        } else {
            list.append(h.rawValue)
            switch h {
            case .guidelines:
                personal.readingLog[k] = guidelineSections(on: d).map(\.id)
            case .spanish:
                if owner != .partner {
                    let practice = speakPractice(on: d)
                    if personal.speakPracticeLog == nil { personal.speakPracticeLog = [:] }
                    personal.speakPracticeLog?[k] = practice
                }
            case .anki:
                personal.ankiLog[k] = ankiInstruction(d)
            case .reading:
                recordCriticalCareReading(on: d)
            case .exercise:
                if owner != .partner, dailyProgramVersion == 2, let assigned = workout(on: d) {
                    if priorWorkoutDays == nil { priorWorkoutDays = [:] }
                    priorWorkoutDays?[k] = assigned
                }
                workoutLog[k] = nextWorkout
                if returnedWorkouts?.isEmpty == false { returnedWorkouts?.removeFirst() }
                else { workoutNext += 1 }
            case .podcast:
                guard recordPodcastPart(on: d, finishEpisode: finishEpisode) else { return }
                personal.podcastPlayback?[k] = nil
            default: break
            }
        }
        done[k] = list.isEmpty ? nil : list
    }
}

enum Persistence {
    static func read(_ url: URL) throws -> PlanState {
        do { return try JSONDecoder().decode(PlanState.self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return PlanState() }
    }

    static func fileURL() throws -> URL {
        guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
        else { throw CocoaError(.fileNoSuchFile) }
        return dir.appendingPathComponent("plan-state-v1.json")
    }

    static func load() -> PlanState { (try? initialState()) ?? PlanState() }

    // Lock a stable sibling: atomic replacement changes the JSON file's inode.
    static func lock(_ url: URL) throws -> Int32 {
        let fd = open(url.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard flock(fd, LOCK_EX) == 0 else {
            let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            close(fd)
            throw error
        }
        return fd
    }

    static func initialState() throws -> PlanState {
        let url = try fileURL()
        let fd = try lock(url.appendingPathExtension("lock"))
        defer { close(fd) }
        var state = try read(url)
        let needsMigration = state.fuel == nil || state.personalPlan == nil || (state.owner != .partner && (state.episodePlanVersion ?? 0) < 3) || state.exerciseHistory == nil || (state.owner != .partner && (state.dailyProgramVersion ?? 0) < 2) || state.habitRampStart == nil || (state.owner == .partner && (state.partnerPodcastStart == nil || state.partnerReadingStart == nil))
        state.migrate(on: Date())
        var seeded = state.seedFamilyDueDate(on: Date())
        if state.seedPanorama() { seeded = true }
        if state.seedHeartbeats() { seeded = true }
        // Persist the default exercise IDs before the app displays editable load fields.
        if needsMigration || seeded || !FileManager.default.fileExists(atPath: url.path) {
            try JSONEncoder().encode(state).write(to: url, options: .atomic)
        }
        return state
    }

    static func update(at url: URL, recordCheckoffs: Bool = true, _ edit: (inout PlanState) throws -> Void) throws -> PlanState {
        let fd = try lock(url.appendingPathExtension("lock"))
        defer { close(fd) }
        var state = try read(url)
        state.migrate(on: Date())
        let previous = state
        try edit(&state)
        if recordCheckoffs, state.owner == .james {
            if previous.owner == .james {
                var sync = try previous.checkoffSync ?? CheckoffSync.bootstrap(previous)
                try sync.recordEdit(from: previous, to: state, now: Date())
                state.checkoffSync = sync
            } else if state.checkoffSync == nil {
                state.checkoffSync = try CheckoffSync.bootstrap(state)
            }
        }
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
        return state
    }
}

struct ProgressRing: View {
    var done: Int
    var total: Int
    var lineWidth: CGFloat = 8

    var body: some View {
        let f = total == 0 ? 0 : Double(done) / Double(total)
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.2), lineWidth: lineWidth)
            Circle().trim(from: 0, to: f)
                .stroke(f >= 1 ? Color.green : Color.teal, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if total == 0 {
                Image(systemName: "moon.zzz.fill").foregroundStyle(.secondary)
            } else {
                Text("\(done)/\(total)").font(.system(.headline, design: .rounded)).monospacedDigit()
            }
        }
    }
}
