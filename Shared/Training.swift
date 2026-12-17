import Foundation

extension Workout {
    static let strength = [
        Workout(name: "Box squat & push", exercises: [
            Exercise(name: "Goblet box squat", prescription: "2 × 8", cue: "Sit back to the box, then stand through both feet."),
            Exercise(name: "Dumbbell bench press", prescription: "2 × 8", cue: "Plant feet and lower under control."),
            Exercise(name: "Dead bug", prescription: "2 × 5/side", cue: "Exhale and extend only as far as your back stays still.")]),
        Workout(name: "Hinge & pull", exercises: [
            Exercise(name: "Dumbbell Romanian deadlift", prescription: "2 × 8", cue: "Keep weights close and stop before your back rounds."),
            Exercise(name: "Seated cable row", prescription: "2 × 10", cue: "Pull elbows back without leaning."),
            Exercise(name: "Bird dog", prescription: "2 × 5/side", cue: "Reach long while keeping your hips level.")]),
        Workout(name: "Glutes & thighs", exercises: [
            Exercise(name: "Leg press", prescription: "2 × 10", cue: "Keep hips against the pad."),
            Exercise(name: "Glute bridge", prescription: "2 × 10", cue: "Lift from the hips without arching."),
            Exercise(name: "Side plank from knees", prescription: "2 × 15 s/side", cue: "Keep shoulder, hip and knee aligned.")])
    ]
    static let light = [
        Workout(name: "Brisk walk & core", exercises: [
            Exercise(name: "Brisk walk", prescription: "1 × 10 min", cue: "Keep a conversational pace."),
            Exercise(name: "Bird dog", prescription: "2 × 5/side", cue: "Pause without rotating.")]),
        Workout(name: "Easy cardio & mobility", exercises: [
            Exercise(name: "Easy walk or bike", prescription: "1 × 8 min", cue: "Maintain easy breathing."),
            Exercise(name: "Hip flexor stretch", prescription: "2 × 30 s/side", cue: "Tuck the pelvis gently."),
            Exercise(name: "Dead bug", prescription: "2 × 5/side", cue: "Exhale as the heel lowers.")])
    ]
    static var defaults: [Workout] { strength + light }
}

extension PlanState {
    func trainingIndex(_ slot: Int) -> Int {
        let strengths = workouts.count - 2 - (rotationStart == nil ? 0 : 3)
        guard strengths > 0 else { return 0 }
        switch slot % 7 {
        case 0: return (slot / 7 * 3) % strengths
        case 2: return (slot / 7 * 3 + 1) % strengths
        case 4: return (slot / 7 * 3 + 2) % strengths
        case 1,5: return workouts.count - 2
        default: return workouts.count - 1
        }
    }
    // Two Build variations and an accessory visit sit immediately before the light templates.
    var rotationStart: Int? {
        guard owner != .partner, dailyProgramVersion == 2, workouts.count >= 8 else { return nil }
        return workouts.count - 5
    }

    func accessoryEligible(on date: Date) -> Bool {
        let stage = trainingStage(date)
        guard rotationStart != nil, stage.phase == 3, !stage.reduced else { return false }
        let key = Day.key(date)
        let since = Day.key(Day.add(-14, to: date))
        let recent = (exerciseHistory ?? []).filter { session in
            guard !session.light, let day = session.date, isDone(.exercise, on: day),
                  session.workoutID != rotationStart.map({ workouts[$0 + 2].id }) else { return false }
            return (since..<key).contains(Day.key(day))
        }.sorted { $0.date! > $1.date! }.prefix(3)
        return recent.count == 3 && recent.allSatisfy { $0.completedFullStrength && !$0.moves.contains { $0.effort == "Hard" } }
    }

    func scheduledIndex(_ slot: Int, on date: Date) -> Int {
        let base = trainingIndex(slot)
        guard let start = rotationStart, trainingStage(date).phase >= 2 else { return base }
        if base == 1 { return start }
        if base == 2 { return start + 1 }
        if slot % 7 == 5, accessoryEligible(on: date), choice(date).accessoryReady == true,
           !choice(date).recover, !choice(date).minimum { return start + 2 }
        return base
    }

    mutating func migrateDailyProgram(on date: Date) {
        guard owner != .partner, (dailyProgramVersion ?? 0) < 2 else { return }
        if dailyProgramVersion == nil { migrateShowUp(on: date) }
        guard workouts.count >= 5 else { return }
        for (day, slot) in workoutLog where priorWorkoutDays?[day] == nil {
            let base = Day.date(from: day).map(effectiveIndex) ?? trainingIndex(slot)
            let recorded = exerciseHistory?.first { $0.date.map(Day.key) == day }?.workoutID
            let index = workouts.firstIndex { $0.id == recorded } ?? base
            if priorWorkoutDays == nil { priorWorkoutDays = [:] }
            priorWorkoutDays?[day] = workouts[index]
        }
        let incline = Exercise(name: "Incline dumbbell press", prescription: "2 × 8–12", cue: "Set a low incline and press above the upper chest.")
        let pull = Exercise(name: "Lat pulldown", prescription: "2 × 8–12", cue: "Anchor thighs and draw elbows toward your ribs.")
        func variation(_ base: Workout, name: String, inclinePress: Bool) -> Workout {
            var exercises = base.exercises
            for i in exercises.indices {
                if exercises[i].name == "Seated cable row" { exercises[i] = pull }
                if !inclinePress && exercises[i].name == "Glute bridge" {
                    exercises[i] = Exercise(name: "Long-lever heel bridge", prescription: "2 × 8–12", cue: "Set heels farther out, dig them down and lift from the hips.")
                }
                if inclinePress && exercises[i].name == "Dumbbell bench press" { exercises[i] = incline }
            }
            return Workout(name: name, exercises: exercises)
        }
        let variations = [
            variation(workouts[1], name: "Hinge, incline press & pulldown", inclinePress: true),
            variation(workouts[2], name: "Leg press, flat press & pulldown", inclinePress: false),
            Workout(name: "Shoulders & arms", exercises: [
                Exercise(name: "Dumbbell lateral raise", prescription: "2 × 8–12", cue: "Lift out and slightly forward with soft elbows."),
                Exercise(name: "Dumbbell curl", prescription: "2 × 8–12", cue: "Keep elbows beside your ribs as you curl."),
                Exercise(name: "Cable triceps pushdown", prescription: "2 × 8–12", cue: "Keep upper arms still and straighten your elbows."),
                Workout.strength[0].exercises[2]
            ])
        ]
        workouts.insert(contentsOf: variations, at: workouts.count - 2)
        dailyProgramVersion = 2
    }

    private mutating func migrateShowUp(on date: Date) {
        priorWorkoutDays = workoutLog.compactMapValues { slot in
            let i = trainingIndex(slot)
            return workouts.indices.contains(i) ? workouts[i] : nil
        }
        let bench = Workout.strength[0].exercises[1]
        let row = Workout.strength[1].exercises[1]
        let carry = Exercise(name: "Suitcase carry", prescription: "1 × 15 s/side", cue: "Walk tall with one light dumbbell. Keep shoulders level and switch hands.")
        let additions = [[Workout.strength[1].exercises[0], row], [Workout.strength[0].exercises[0], bench], [bench, row]]
        for i in additions.indices where workouts.indices.contains(i) && workouts[i].name == Workout.strength[i].name {
            let core = workouts[i].exercises.lastIndex { ["Bird dog","Dead bug","Side plank from knees"].contains($0.name) } ?? workouts[i].exercises.endIndex
            for var ex in additions[i].reversed() where !workouts[i].exercises.contains(where: { $0.name == ex.name }) {
                ex.id = UUID()
                workouts[i].exercises.insert(ex, at: core)
            }
        }
        if workouts.count >= 2 { workouts[workouts.count - 2].exercises.append(carry) }
        // Older curriculum migrations started a fresh queue. Credit the archived attendance once.
        if let archived = legacyWorkoutSlots, !archived.isEmpty {
            let creditedDays = archived.keys.filter { workoutLog[$0] == nil }.sorted()
            let credit = creditedDays.count
            workoutLog = workoutLog.mapValues { $0 + credit }
            returnedWorkouts = returnedWorkouts?.map { $0 + credit }
            workoutNext += credit
            for (slot, day) in creditedDays.enumerated() { workoutLog[day] = slot }
        }
        for weekday in 1...7 where !(schedule[Habit.exercise.rawValue] ?? []).contains(weekday) {
            changeSchedule(.exercise, weekday: weekday, on: date)
        }
        dailyProgramVersion = 1
    }

    func choice(_ date: Date) -> TrainingChoice { sessionChoices?[Day.key(date)] ?? TrainingChoice() }

    func previousDayStrength(_ date: Date) -> Bool {
        let yesterday = Day.key(Day.add(-1, to: date))
        guard workoutLog[yesterday] != nil else { return false }
        let record = exerciseHistory?.first { $0.date.map(Day.key) == yesterday }
        return completedStrength(on: yesterday, record: record)
    }

    private func completedStrength(on day: String, record: ExerciseSession?) -> Bool {
        if let record { return !record.light }
        if let saved = priorWorkoutDays?[day], let index = workouts.firstIndex(where: { $0.id == saved.id }) {
            return index < workouts.count - 2
        }
        guard sessionChoices?[day]?.recover != true, let slot = workoutLog[day] else { return false }
        return trainingIndex(slot) < workouts.count - 2
    }

    private func recentTrainingHistory(_ name: String, before date: Date) -> [(ExerciseSession, LoggedMove)] {
        let window = Day.key(Day.add(-28, to: date))..<Day.key(date)
        return history(name).filter { session, _ in
            guard let day = session.date else { return false }
            return window.contains(Day.key(day)) && isDone(.exercise, on: day)
        }
    }

    func walkingDistanceGoal(_ date: Date) -> Double? {
        guard owner != .partner, !choice(date).minimum, !choice(date).recover,
              trainingStage(date).phase > 1, !trainingStage(date).reduced else { return nil }
        let walks = recentTrainingHistory("Brisk walk", before: date).prefix(2)
        let distances = walks.compactMap { session, move -> Double? in
            guard session.backSymptoms == false, move.effort != "Hard", session.minimumDay != true,
                  !move.completed.isEmpty, let miles = session.distanceMiles, miles > 0 else { return nil }
            return miles
        }
        guard distances.count == 2, let shorter = distances.min() else { return nil }
        return shorter * 1.05
    }

    func effectiveIndex(_ date: Date) -> Int {
        let slot = workoutLog[Day.key(date)] ?? nextWorkout
        if let saved = priorWorkoutDays?[Day.key(date)], let index = workouts.firstIndex(where: { $0.id == saved.id }) { return index }
        if let draft = prenatalTraining ? prenatalDraft : sessionDraft, draft.date.map(Day.key) == Day.key(date),
           let index = workouts.firstIndex(where: { $0.id == draft.workoutID }) { return index }
        let planned = scheduledIndex(slot, on: date)
        if let start = rotationStart, planned == start + 2 { return planned }
        if owner != .partner, planned < workouts.count - 2, (choice(date).recover || previousDayStrength(date)) {
            return workouts.count - 1
        }
        return planned
    }

    func trainingStage(_ date: Date) -> TrainingStage {
        let key = Day.key(date)
        var days = Set(workoutLog.keys).union(legacyWorkoutSlots?.keys.map { $0 } ?? []).filter { $0 < key }.sorted()
        var records = (exerciseHistory ?? []).filter { record in
            record.date.map { Day.key($0) < key && isDone(.exercise, on: $0) } == true
        }.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        let byDay = Dictionary(grouping: records, by: { Day.key($0.date!) })
        var liftingDays = days.filter { day in
            let record = byDay[day]?.last
            return (record?.minimumDay ?? sessionChoices?[day]?.minimum) != true && completedStrength(on: day, record: record)
        }
        var returning = false
        if owner != .partner, !liftingDays.isEmpty {
            // Walks still count toward the habit. Rebuild lifting volume after a break in regular lifting.
            var boundary = date
            for day in liftingDays.reversed() {
                if day < Day.key(Day.add(-HabitRamp.breakDays, to: boundary)) {
                    let start = Day.key(boundary)
                    days.removeAll { $0 < start }
                    records.removeAll { Day.key($0.date!) < start }
                    liftingDays.removeAll { $0 < start }
                    returning = true
                    break
                }
                if let previous = Day.date(from: day) { boundary = previous }
            }
        }
        let fullStrength = records.filter(\.completedFullStrength)
        let readyToBuild = days.count >= HabitRamp.buildAfter && (owner == .partner || liftingDays.count >= 4)
        let phase = !readyToBuild ? 1 : (days.count < HabitRamp.progressAfter || fullStrength.count < 12 ? 2 : 3)
        let buildIntro: Bool
        if owner != .partner, phase == 2 {
            let buildStart = max(days[HabitRamp.buildAfter - 1], liftingDays[3])
            buildIntro = days.suffix(7).contains(buildStart)
        } else {
            buildIntro = false
        }
        var progressWeek = 0
        if phase == 3, let twelfth = fullStrength[11].date {
            let start = max(days[HabitRamp.progressAfter - 1], Day.key(twelfth))
            progressWeek = days.filter { $0 > start }.count / 7
        }
        var reason: String?
        // Keep an early deload for seven attended sessions, then start comparing fresh performances.
        var recent: [ExerciseSession] = []
        var recoveryStart: Int?
        let positions = Dictionary(uniqueKeysWithValues: days.enumerated().map { ($0.element, $0.offset) })
        for record in records {
            guard let day = record.date, let position = positions[Day.key(day)] else { continue }
            if let start = recoveryStart, position - start <= 7 { continue }
            if recoveryStart != nil { recoveryStart = nil; recent = []; reason = nil }
            recent.append(record)
            if recent.suffix(2).count == 2 && recent.suffix(2).allSatisfy({ $0.backSymptoms == true }) {
                reason = "Back symptoms on two visits"
            } else if !record.light && TrainingStage.twoDeclines(recent) {
                reason = "Two consecutive declines at a matched load"
            }
            if reason != nil { recoveryStart = position }
        }
        if let start = recoveryStart, days.count - start > 7 { reason = nil }
        if phase == 3 && progressWeek % 5 == 4 { reason = reason ?? "Scheduled fifth-week deload" }
        return TrainingStage(phase: phase, week: days.count / 7 + 1, reason: reason, buildIntro: buildIntro, returning: returning && phase == 1)
    }

    func sessionExercises(in index: Int, on date: Date) -> [Exercise] {
        if prenatalTraining { return prenatalWorkout(in: index, on: date).exercises }
        let all = workouts[index].exercises
        guard owner != .partner, choice(date).minimum else { return all }
        let core = all.first { ["Bird dog","Dead bug","Side plank from knees","Suitcase carry"].contains($0.name) }
        return [all.first, core].compactMap { $0 }.reduce(into: []) { result, ex in
            if !result.contains(where: { $0.id == ex.id }) { result.append(ex) }
        }
    }

    func trainingDose(_ exercise: Exercise, in index: Int, on date: Date) -> String {
        guard owner != .partner else { return exercise.prescription }
        let stage = trainingStage(date)
        let easy = stage.reduced || choice(date).minimum
        if exercise.customDose == true && !easy { return exercise.prescription }
        let name = exercise.name
        let comfortable = recentTrainingHistory(name, before: date).prefix(2)
        func next(_ base: Int, by step: Int, cap: Int) -> Int {
            guard !easy, stage.phase > 1, comfortable.count == 2 else { return base }
            let achieved = comfortable.compactMap { session, move -> Int? in
                guard session.backSymptoms == false, move.effort != "Hard", !move.completed.isEmpty else { return nil }
                return move.completed.map(\.count).min()
            }
            guard achieved.count == 2, let lowest = achieved.min() else { return base }
            return min(cap, max(base, lowest + step))
        }
        if name == "Brisk walk" || name == "Easy walk or bike" {
            return "1 × \(choice(date).minimum ? 6 : next(6, by: 2, cap: stage.phase == 3 ? 25 : 18)) min"
        }
        if name == "Hip flexor stretch" { return "1 × 20 s/side" }
        if name == "Suitcase carry" || name == "Side plank from knees" { return "1 × \(next(10, by: 5, cap: 35)) s/side" }
        if name == "Dead bug" || name == "Bird dog" { return "1 × \(next(4, by: 1, cap: 10))/side" }
        if stage.phase == 1 || easy { return "1 × 6" }
        if stage.phase == 2 {
            let firstPair = workouts[index].exercises.prefix(2)
            return stage.buildIntro && !firstPair.contains(where: { $0.id == exercise.id }) ? "1 × 8–12" : "2 × 8–12"
        }
        if let start = rotationStart {
            if index == start + 2 { return "2 × 8–12" }
            if index == 0 && ["Goblet box squat", "Barbell back squat", "Seated cable row"].contains(name)
                || index == start && ["Dumbbell Romanian deadlift", "Barbell Romanian deadlift", "Incline dumbbell press"].contains(name) {
                return "4 × 8–12"
            }
        }
        return "3 × 8–12"
    }

    func sessionMinutes(_ date: Date, index: Int? = nil) -> Int {
        let slot = workoutLog[Day.key(date)] ?? nextWorkout
        let light = (index ?? effectiveIndex(date)) >= workouts.count - 2
        if prenatalTraining { return prenatalWorkout(in: index ?? effectiveIndex(date), on: date).name == "Gentle walk and mobility" ? 6 : 15 }
        if owner == .partner { return light ? 15 : 15 + 5 * min(3, slot / 14) }
        if choice(date).minimum { return 10 }
        let stage = trainingStage(date)
        if stage.reduced { return light ? 12 : 20 }
        if light {
            let cardio = workouts[index ?? effectiveIndex(date)].exercises.first
            let minutes = cardio.flatMap { trainingDose($0, in: index ?? effectiveIndex(date), on: date).split(separator: " ").dropFirst(2).first.flatMap { Int($0) } } ?? 6
            return minutes + 6
        }
        if let start = rotationStart, (index ?? effectiveIndex(date)) == start + 2 { return 25 }
        return stage.buildIntro ? 25 : [18, 32, 45][stage.phase - 1]
    }
}

struct TrainingChoice: Codable {
    var prenatalGentle: Bool?
    var accessoryReady: Bool?
    var minimum = false
    var poorSleep = false
    var sore = false
    var back = false
    var recover: Bool { poorSleep || sore || back }
}

struct TrainingStage {
    let phase: Int
    let week: Int
    let reason: String?
    let buildIntro: Bool
    let returning: Bool
    var reduced: Bool { reason != nil }
    var title: String { ["Show up", "Build", "Progress"][phase - 1] }

    static func twoDeclines(_ records: [ExerciseSession]) -> Bool {
        let lifts = records.filter { !$0.light && $0.minimumDay != true && $0.deload != true }
        func declined(_ index: Int) -> Bool {
            guard index > 0 else { return false }
            for move in lifts[index].moves where move.measure == "reps" {
                guard move.completed.count >= move.plannedSets, let best = move.best,
                      let priorMove = lifts[..<index].reversed().lazy.compactMap({ $0.moves.first { $0.name == move.name } }).first,
                      priorMove.target == move.target, priorMove.plannedSets == move.plannedSets,
                      priorMove.completed.count >= priorMove.plannedSets, let prior = priorMove.best,
                      best.pounds == prior.pounds else { continue }
                if best.count < prior.count { return true }
            }
            return false
        }
        return lifts.count >= 3 && declined(lifts.count - 1) && declined(lifts.count - 2)
    }
}
