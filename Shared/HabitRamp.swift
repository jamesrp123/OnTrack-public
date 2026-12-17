import Foundation

/// The exercise program's Show up → Build → Progress stages, shared so every daily habit
/// starts small and grows the same way. Exercise keeps its own extra gates (lifting days,
/// full-strength sessions) in `trainingStage`; the other habits use the day counts alone.
enum HabitRamp {
    /// Completed days before a habit moves from Show up to Build.
    static let buildAfter = 14
    /// Completed days before a habit moves from Build to Progress.
    static let progressAfter = 49
    /// A gap longer than this restarts the habit at Show up.
    static let breakDays = 28

    static let titles = ["Show up", "Build", "Progress"]

    /// Habits whose daily dose follows the ramp. Exercise has its own program and the
    /// echo board plan is dated, so neither is listed.
    static let habits: [Habit] = [.podcast, .guidelines, .ite, .reading, .anki, .spanish, .fuel]

    /// Counts completed day keys before `date`, restarting after a break, as `trainingStage` does.
    static func stage(completed: [String], before date: Date, since start: String?) -> HabitStage {
        let key = Day.key(date)
        var days = Set(completed).filter { $0 < key && $0 >= (start ?? key) }.sorted()
        var boundary = date
        for day in days.reversed() {
            if day < Day.key(Day.add(-breakDays, to: boundary)) {
                let restart = Day.key(boundary)
                days.removeAll { $0 < restart }
                break
            }
            if let previous = Day.date(from: day) { boundary = previous }
        }
        let count = days.count
        let phase = count < buildAfter ? 1 : count < progressAfter ? 2 : 3
        return HabitStage(phase: phase, completedDays: count)
    }
}

struct HabitStage: Equatable {
    let phase: Int
    let completedDays: Int
    var title: String { HabitRamp.titles[phase - 1] }
    /// Completed days still needed for the next stage, or nil at Progress.
    var daysToNext: Int? {
        switch phase {
        case 1: return HabitRamp.buildAfter - completedDays
        case 2: return HabitRamp.progressAfter - completedDays
        default: return nil
        }
    }
    /// Picks the stage's cap; the user's full target always wins when it is smaller.
    func cap<T: Comparable>(_ full: T, showUp: T, build: T) -> T {
        switch phase {
        case 1: return min(full, showUp)
        case 2: return min(full, build)
        default: return full
        }
    }
}

extension PlanState {
    /// Each profile's ramp applies from its own `habitRampStart` on, so older logs do not skip the
    /// starting stage. Partner's starts the day her profile first runs this version. Unmigrated state
    /// keeps the full targets.
    var habitRampActive: Bool { habitRampStart != nil }

    mutating func migrateHabitRamp(on date: Date) {
        guard habitRampStart == nil else { return }
        habitRampStart = Day.key(date)
    }

    func habitStage(_ habit: Habit, on date: Date) -> HabitStage {
        guard habitRampActive else { return HabitStage(phase: 3, completedDays: 0) }
        let completed: [String]
        if habit == .fuel {
            // Logging anything counts as showing up. Using the goal here would loop through the ramp.
            completed = (fuel?.days ?? [:]).filter { !$0.value.entries.isEmpty }.map(\.key)
        } else {
            completed = done.filter { $0.value.contains(habit.rawValue) }.map(\.key)
        }
        return HabitRamp.stage(completed: completed, before: date, since: habitRampStart)
    }

    // MARK: Daily doses

    /// Podcast: never below 15 minutes (James, 2026-12-15): 15 every day, then 15 on weekdays and 20 on
    /// weekends, then the full targets. Partner keeps 10, then 12 and 18.
    func listeningCap(on date: Date, full: Int) -> Int {
        let weekend = Day.weekday(date) == 1 || Day.weekday(date) == 7
        if owner == .partner { return habitStage(.podcast, on: date).cap(full, showUp: 10, build: weekend ? 18 : 12) }
        return habitStage(.podcast, on: date).cap(full, showUp: 15, build: weekend ? 20 : 15)
    }

    /// Guidelines: one section in 5 minutes, then one in 10, then the saved targets.
    func guidelineMinutes(on date: Date) -> Int {
        habitStage(.guidelines, on: date).cap(guidelineStudyMinutes, showUp: 5, build: 10)
    }
    func guidelineLimit(on date: Date) -> Int {
        habitStage(.guidelines, on: date).cap(guidelinesPerDay, showUp: 1, build: 1)
    }

    /// ITE: On Track questions 2 on weekdays and 4 on weekends, then 3 and 6, then 5 and 10; ACC SAP
    /// 5 and 10, then 8 and 15, then the saved numbers.
    func iteQuestionCap(on date: Date, full: Int) -> Int {
        let weekend = ITEPlan.isWeekend(date)
        return habitStage(.ite, on: date).cap(full, showUp: weekend ? 4 : 2, build: weekend ? 6 : 3)
    }
    func iteSAPToday(on date: Date) -> Int {
        let weekend = ITEPlan.isWeekend(date)
        return habitStage(.ite, on: date).cap(iteSAPTarget(on: date), showUp: weekend ? 10 : 5, build: weekend ? 15 : 8)
    }

    /// Anki: 5 review minutes and 3 new cards, then 10 and 5, then the saved targets.
    func ankiReviewMinutes(on date: Date) -> Int {
        habitStage(.anki, on: date).cap(personal.reviewMinutes, showUp: owner == .partner ? 10 : 5, build: owner == .partner ? 15 : 10)
    }
    func ankiNewCards(on date: Date) -> Int {
        // Partner's saved target is 5 new cards, so her stages are 2 and then 3.
        let partner = owner == .partner
        return habitStage(.anki, on: date).cap(personal.newCards, showUp: partner ? 2 : 3, build: partner ? 3 : 5)
    }

    /// Partner's Spanish: the daily Speak lesson with 2 phrases aloud, then 3, then her saved number.
    func speakPhrases(on date: Date) -> Int {
        habitStage(.spanish, on: date).cap(personal.phrases, showUp: 2, build: 3)
    }

    /// Partner's reading: 5 minutes (always at least one reading), then 10, then her saved minutes.
    func criticalCareMinutes(on date: Date) -> Int {
        habitStage(.reading, on: date).cap(criticalCareMinutes, showUp: 5, build: 10)
    }

    /// Spanish: one Speak activity a day through Build, then two.
    func speakActivities(on date: Date) -> Int {
        guard owner != .partner else { return 2 }
        return habitStage(.spanish, on: date).cap(2, showUp: 1, build: 1)
    }

    /// Fuel: 75% of the fluid and protein targets, then 90%, then the full targets.
    func fuelGoal(on date: Date) -> FuelGoals? {
        guard var goals = fuel?.goal(on: date) else { return nil }
        let share = habitStage(.fuel, on: date).cap(1.0, showUp: 0.75, build: 0.9)
        guard share < 1 else { return goals }
        goals.waterOz = (goals.waterOz * share).rounded()
        goals.protein = (goals.protein * share).rounded()
        return goals
    }

    /// One line for the Plan tab, such as "Show up · 10 min · 11 days to Build".
    func rampSummary(_ habit: Habit, on date: Date) -> String {
        let stage = habitStage(habit, on: date)
        let dose: String
        switch habit {
        case .podcast: dose = "\(listeningMinutes(on: date)) min today"
        case .guidelines:
            let limit = guidelineLimit(on: date)
            dose = "up to \(limit) section\(limit == 1 ? "" : "s"), \(guidelineMinutes(on: date)) min"
        case .ite: dose = "\(iteQuestionCap(on: date, full: iteTarget(on: date))) questions + \(iteSAPToday(on: date)) SAP"
        case .anki: dose = "\(ankiReviewMinutes(on: date)) min reviews, up to \(ankiNewCards(on: date)) new"
        case .reading: dose = "\(criticalCareMinutes(on: date)) min"
        case .spanish where owner == .partner: dose = "lesson + \(speakPhrases(on: date)) phrases aloud"
        case .spanish:
            let count = speakActivities(on: date)
            dose = "\(count) Speak activit\(count == 1 ? "y" : "ies")"
        case .fuel:
            let share = stage.cap(100, showUp: 75, build: 90)
            dose = "\(share)% of targets"
        default: dose = ""
        }
        let next = stage.daysToNext.map { " · \($0) more day\($0 == 1 ? "" : "s") to \(HabitRamp.titles[stage.phase])" } ?? ""
        return stage.title + (dose.isEmpty ? "" : " · " + dose) + next
    }
}
