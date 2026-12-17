import Foundation

struct LiftSuggestion {
    var sets: [LoggedSet]
    var reason: String
    var lastSession: String?
}

extension LoadUnit {
    func label(_ pounds: Double) -> String {
        "\(display(pounds).formatted(.number.precision(.fractionLength(0...2)))) \(rawValue)"
    }
}

extension PlanState {
    func liftIncrement(_ name: String) -> Double {
        liftIncrements?[name] ?? unit.pounds(unit == .lb ? 2.5 : 1)
    }

    // History is profile-local. The same lift may occur in several workout templates.
    func liftSuggestion(for move: LoggedMove, on date: Date, stage: TrainingStage) -> LiftSuggestion? {
        guard owner != .partner, move.measure == "reps", move.target > 0, move.plannedSets > 0 else { return nil }
        let rows = history(move.name)
        let unweighted = ["Dead bug", "Bird dog", "Glute bridge", "Long-lever heel bridge"]
        let recordedLoad = rows.contains { $0.1.best != nil || $0.1.importedPounds != nil }
        if unweighted.contains(move.name) && !recordedLoad { return nil }

        let floor = min(move.target, max(1, move.minimumReps ?? move.target))
        let blank = Array(0..<move.plannedSets).map { _ in LoggedSet(count: floor) }
        let reserve = stage.phase == 1 ? 4 : stage.phase == 2 ? 3 : 2
        let key = Day.key(date)
        let prior = rows.filter { session, lift in
            guard let day = session.date else { return false }
            return Day.key(day) < key && isDone(.exercise, on: day) && session.prenatal != true && lift.measure == "reps"
        }
        var result = LiftSuggestion(sets: blank, reason: "Choose a weight that leaves about \(reserve) reps in reserve. Log your first working set here.")
        let observed = prior.first { !$0.1.completed.isEmpty }
        if let (session, previous) = observed, let day = session.date {
            let values = previous.completed.map { set in
                set.pounds.map { "\(unit.label($0)) × \(set.count)" } ?? "\(set.count) reps"
            }
            result.lastSession = "\(day.formatted(.dateTime.month(.abbreviated).day())) · " + values.joined(separator: ", ")
        } else if let imported = rows.first(where: { $0.0.imported && $0.1.importedPounds != nil })?.1.importedPounds {
            result.lastSession = "Imported load · \(unit.label(imported)) · date unknown"
        }
        guard !stage.reduced, !choice(date).minimum, !choice(date).recover else {
            result.reason = "Easy day. Choose a comfortable weight for today's shorter session."
            return result
        }
        guard let (session, previous) = observed, let day = session.date, previous.best != nil else { return result }
        if Day.key(day) < Day.key(Day.add(-28, to: date)) {
            result.reason = "More than four weeks since this lift. Choose an easy working weight and log a fresh baseline."
            return result
        }
        if session.backSymptoms != false {
            result.reason = "Back comfort was unconfirmed or symptoms were logged. Reassess with a comfortable load."
            return result
        }

        let step = liftIncrement(move.name)
        let regular = !session.light && session.minimumDay != true && session.deload != true
        let allDone = previous.completed.count >= previous.plannedSets && previous.sets.allSatisfy(\.done)
        let difficult = previous.effort == "Hard" || previous.completed.contains { $0.count < (previous.minimumReps ?? (previous.target == 12 ? 8 : previous.target)) }
        let addingSets = move.plannedSets > previous.plannedSets
        let buildReps = stage.phase > 1 && regular && allDone && !addingSets && !difficult && floor < move.target
        let sameLoad = previous.completed.allSatisfy { $0.pounds == previous.completed.first?.pounds }
        result.sets = blank.enumerated().map { index, set in
            let last = previous.sets.indices.contains(index) ? previous.sets[index] : (sameLoad ? previous.completed.last : nil)
            guard let last, last.done, let load = last.pounds, load > 0 else { return set }
            if difficult {
                let lighter = step < load ? load - step : nil
                return LoggedSet(pounds: lighter, count: floor)
            }
            let reps = addingSets ? floor : min(move.target, max(floor, last.count + (buildReps ? 1 : 0)))
            return LoggedSet(pounds: load, count: reps)
        }
        if difficult {
            result.reason = "The last lift felt hard or fell below its rep target. Try one equipment step lighter."
        } else if addingSets {
            result.reason = "Today's prescription adds a set. Keep your last comfortable weight and start at \(floor) reps per set."
        } else if buildReps {
            result.reason = "Repeat your last working weights and build toward \(move.target) reps on each set."
        } else {
            result.reason = "Repeat comfortable working weights. Aim for \(floor)\(floor == move.target ? "" : "–\(move.target)") reps."
        }

        guard buildReps, prior.count >= 2 else { return result }
        let loads = prior.prefix(2).compactMap { session, lift -> Double? in
            guard !session.light, session.minimumDay != true, session.deload != true, session.backSymptoms == false,
                  lift.effort != "Hard", lift.target == move.target,
                  session.date.map({ Day.key($0) >= Day.key(Day.add(-28, to: date)) }) == true else { return nil }
            return lift.qualifyingLoad(minimumSets: max(move.plannedSets, lift.plannedSets), reps: move.target)
        }
        guard loads.count == 2, abs(loads[0] - loads[1]) < 0.01 else { return result }
        let load = loads[0]
        if step <= load * 0.10 + 0.0001 {
            result.sets = blank.map { _ in LoggedSet(pounds: load + step, count: floor) }
            let comfortRecorded = prior.prefix(2).allSatisfy { _, lift in
                lift.effort == "Easy" || lift.effort == "Right" || lift.completed.allSatisfy { $0.count > move.target }
            }
            result.reason = comfortRecorded
                ? "Two comfortable visits at target. Add one equipment step and restart at \(floor) reps."
                : "You reached \(move.target) reps on every set twice. Try the increase if you had reps in reserve, or repeat your last weight."
        } else {
            result.reason = "Two visits at target. Your equipment step exceeds 10%, so repeat the load or choose a smaller increment."
        }
        return result
    }
}
