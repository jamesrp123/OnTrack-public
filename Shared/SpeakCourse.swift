import Foundation

struct SpeakLesson: Codable, Identifiable, Equatable {
    let id: Int
    let unit: String
    let position: String
    let title: String
    let skill: String?
}

enum SpeakCourse {
    struct Unit {
        let name: String
        let count: Int
        let skills: [String]
        let opening: [(skill: String, activity: String)]
    }

    // Counts from Speak’s unit guides. Unit 1 has one skill with three visible activities.
    // Only openings verified in the course are named; Speak personalizes later activities.
    static let units = [
        Unit(name: "Getting Started With Speak", count: 3, skills: ["Greet others like a local"],
             opening: ["Tutor Lesson", "Speaking Drill", "Tutor Q&A"].map { ("Greet others like a local", "¡Buenas! · " + $0) }),
        Unit(name: "Starting a Conversation", count: 17,
             skills: ["Make small talk", "Introduce yourself", "Describe your language skills", "Check your progress", "Skill check", "Your skill check tune-up"],
             opening: ["Tutor Lesson", "Speaking Drill", "Personalized Lesson", "Tutor Q&A"].map { ("Make small talk", "¿Qué tal? · " + $0) }),
        Unit(name: "Talking About Yourself", count: 38, skills: ["Say where you’re from", "Describe where you live", "Talk about your job", "Check your progress", "Skill check"],
             opening: [("Say where you’re from", "Soy de Nueva York. · Video Lesson")]),
        Unit(name: "Ordering Food", count: 37,
             skills: ["Get lunch at a food truck", "Customize your food order", "Order food at a restaurant", "Check your progress", "Skill check"],
             opening: [("Get lunch at a food truck", "Dos tacos de asada, por favor. · Video Lesson")]),
        Unit(name: "Getting Around", count: 28,
             skills: ["Tell your taxi driver where to go", "Make plans to go out", "Check your progress", "Skill check"],
             opening: [("Tell your taxi driver where to go", "Al aeropuerto, por favor. · Video Lesson")])
    ]

    static let beginnerPartOneCount = units.reduce(0) { $0 + $1.count }

    static func lesson(_ id: Int) -> SpeakLesson {
        var offset = id
        for (index, unit) in units.enumerated() {
            if offset < unit.count {
                let opening = unit.opening.indices.contains(offset) ? unit.opening[offset] : nil
                return SpeakLesson(id: id, unit: "Unit " + String(index + 1) + " · " + unit.name,
                    position: "Lesson " + String(offset + 1) + " of " + String(unit.count),
                    title: opening?.activity ?? "Continue to lesson " + String(offset + 1),
                    skill: opening?.skill)
            }
            offset -= unit.count
        }
        return SpeakLesson(id: id, unit: "After Beginner Part 1", position: "Activity " + String(offset + 1) + " after Part 1",
            title: "Continue to the next activity", skill: nil)
    }
}

extension PlanState {
    func speakPractice(on date: Date) -> SpeakPractice {
        let key = Day.key(date)
        if let saved = personal.speakPracticeLog?[key] { return saved }
        let used = Set((personal.speakLessonChecks ?? [:]).values.flatMap { $0 })
        var next: [SpeakLesson] = []
        var id = 0
        let count = speakActivities(on: date)
        while next.count < count {
            if !used.contains(id) { next.append(SpeakCourse.lesson(id)) }
            id += 1
        }
        let known = next.compactMap(\.skill)
        let title = next.count > 1 && known.count == next.count && Set(known).count == 1 ? known[0] : next[0].title
        let directions = next.contains { $0.id >= SpeakCourse.beginnerPartOneCount }
            ? "Follow the activities in order on Speak Home. After the last skill check in Beginner Part 1, continue with Beginner Part 2."
            : "In Speak, open Home → Beginner Part 1. Tap the skill, select the activity, then tap Review for a completed lesson or Start for a new one."
        return SpeakPractice(title: title, directions: directions,
            minutes: count * personal.speakMinutes, phrases: personal.phrases, lessons: next)
    }

    mutating func setSpeakLesson(_ id: Int, finished: Bool, on date: Date) {
        let key = Day.key(date)
        guard owner == .james else { return }
        let practice = speakPractice(on: date)
        guard let lessons = practice.lessons, lessons.contains(where: { $0.id == id }) else { return }
        var checks = personal.speakLessonChecks ?? [:]
        guard !finished || !checks.contains(where: { $0.key != key && $0.value.contains(id) }) else { return }
        var completed = checks[key] ?? []
        if finished { completed.insert(id) } else { completed.remove(id) }
        checks[key] = completed.isEmpty ? nil : completed
        personal.speakLessonChecks = checks
        if personal.speakPracticeLog == nil { personal.speakPracticeLog = [:] }
        personal.speakPracticeLog?[key] = completed.isEmpty ? nil : practice
        let allDone = lessons.allSatisfy { completed.contains($0.id) }
        var day = done[key] ?? []
        day.removeAll { $0 == Habit.spanish.rawValue }
        if allDone { day.append(Habit.spanish.rawValue) }
        done[key] = day.isEmpty ? nil : day
    }
}
