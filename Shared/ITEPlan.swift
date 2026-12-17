import Foundation

/// In-training exam remediation: one weekly block per weak content area,
/// original practice questions in the app, and a daily ACC SAP target in the same area.
struct ITEQuestion: Decodable, Identifiable {
    let id: String
    let block: Int
    let topic: String
    let stem: String
    let choices: [String]
    let answer: Int
    let explanation: String
    let source: String
    var letter: String { ITEPlan.letters[answer] }
}

struct ITEBlock: Decodable {
    let number: Int
    let title: String
    let area: String
    let focus: String
}

struct ITEAnswer: Codable, Equatable {
    var pick: String
    /// Day key the question was answered on; the day's set is rebuilt from these.
    var day: String
}

enum ITEPlan {
    private struct Bank: Decodable { let blocks: [ITEBlock]; let questions: [ITEQuestion] }
    static let letters = ["A", "B", "C", "D", "E"]
    /// First day the item is on the checklist.
    static let startKey = "2026-12-11"
    /// Week 1 runs from Monday 12/14; the days before it count as week 1.
    static let blockStart = Day.date(from: "2026-12-14")!
    private static let bank = BundledJSON.resource("ite-questions", as: Bank.self)
    static let blocks = bank?.blocks ?? []
    static let questions = bank?.questions ?? []
    static let byID = Dictionary(uniqueKeysWithValues: questions.map { ($0.id, $0) })

    /// The week's block, or nil after the last block (mixed review).
    static func block(on date: Date) -> ITEBlock? {
        let days = Day.cal.dateComponents([.day], from: blockStart, to: Day.add(0, to: date)).day ?? 0
        let index = max(0, days) / 7
        return index < blocks.count ? blocks[index] : nil
    }
    static func week(on date: Date) -> Int {
        let days = Day.cal.dateComponents([.day], from: blockStart, to: Day.add(0, to: date)).day ?? 0
        return max(0, days) / 7 + 1
    }
    static func isWeekend(_ date: Date) -> Bool { [1, 7].contains(Day.weekday(date)) }
}

extension PlanState {
    var iteAnswerLog: [String: ITEAnswer] { iteAnswers ?? [:] }

    /// On Track questions per day: 5 on weekdays, 10 on weekends.
    func iteTarget(on date: Date) -> Int { ITEPlan.isWeekend(date) ? 10 : 5 }
    /// ACC SAP questions per day (editable on the ITE screen).
    func iteSAPTarget(on date: Date) -> Int {
        ITEPlan.isWeekend(date) ? (iteSAPWeekend ?? 20) : (iteSAPWeekday ?? 10)
    }

    /// The day's questions: those answered that day, then the next unanswered ones from the week's block,
    /// then earlier blocks (catch-up), then later ones. Questions advance only when answered, so a missed
    /// day leaves no backlog. `now` is the real date unless a test pins it.
    func iteQuestions(on date: Date, asOf now: Date = Date()) -> [ITEQuestion] {
        let key = Day.key(date)
        let log = iteAnswerLog
        let answered = ITEPlan.questions.filter { log[$0.id]?.day == key }
        let need = max(0, iteQuestionCap(on: date, full: iteTarget(on: date)) - answered.count)
        // Past days keep what was answered on them; today and later show the next questions.
        guard need > 0, key >= Day.key(now) else { return answered }
        let current = ITEPlan.block(on: date)?.number ?? Int.max
        let open = ITEPlan.questions.filter { log[$0.id] == nil }
        let ordered = open.filter { $0.block == current }
            + open.filter { $0.block < current }
            + open.filter { $0.block > current }
        return answered + ordered.prefix(need)
    }

    func iteAnsweredCount(on date: Date) -> Int {
        let key = Day.key(date)
        return iteAnswerLog.values.filter { $0.day == key }.count
    }

    func iteDetail(on date: Date) -> String {
        let set = iteQuestions(on: date)
        let block = ITEPlan.block(on: date)
        let title = block.map { "Week \(ITEPlan.week(on: date)) · \($0.title)" } ?? "Mixed review"
        let area = block?.area ?? "your weakest areas"
        let own = set.isEmpty ? "On Track bank finished" : "\(iteAnsweredCount(on: date))/\(set.count) On Track questions"
        return "\(title)\n\(own) · then \(iteSAPToday(on: date)) ACC SAP questions: \(area)"
    }

    /// Accuracy so far, by block.
    func iteScore(block: Int? = nil) -> (right: Int, total: Int) {
        let log = iteAnswerLog
        let items = ITEPlan.questions.filter { block == nil || $0.block == block }
        let answered = items.filter { log[$0.id] != nil }
        return (answered.filter { log[$0.id]?.pick == $0.letter }.count, answered.count)
    }

    var iteMissed: [ITEQuestion] {
        let log = iteAnswerLog
        return ITEPlan.questions.filter { q in log[q.id].map { $0.pick != q.letter } ?? false }
    }

    /// Saves a pick once (answers are final). Finishing the day's set checks the item off.
    mutating func setITEPick(_ letter: String, question id: String, on date: Date, asOf now: Date = Date()) {
        guard iteAnswerLog[id] == nil else { return }
        let set = iteQuestions(on: date, asOf: now)
        if iteAnswers == nil { iteAnswers = [:] }
        iteAnswers?[id] = ITEAnswer(pick: letter, day: Day.key(date))
        let finished = set.allSatisfy { iteAnswerLog[$0.id] != nil }
        if finished, isScheduled(.ite, on: date), !isDone(.ite, on: date) { toggle(.ite, on: date) }
    }
}
