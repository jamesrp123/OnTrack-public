import Foundation

struct EchoBoardSession: Identifiable {
    let pass: Int
    let chapter: Int
    let firstQuestion: Int
    let topic: String
    let lastQuestion: Int
    var questionRange: String { "\(firstQuestion)–\(lastQuestion)" }
    var assignment: String {
        firstQuestion == 0 ? "Rebuild the equations from memory and check units against the appendix." :
            "Questions \(questionRange) and matching explanations"
    }
    var actionTitle: String {
        guard firstQuestion > 0 else { return "Rebuild the equations from memory" }
        return "\(pass == 1 ? "Answer" : "Redo") questions \(questionRange)"
    }
    var date: Date

    var id: String { "adult-2027-p\(pass)-c\(chapter)-q\(firstQuestion)" }
}

enum EchoBoardPlan {
    static let passNames = ["Learn and explain", "Closed-book recall", "Timed review"]
    // Question endpoints are from the recorded question/answer transitions.
    // Turns approximate the chapter-to-chapter interval at one Kindle turn per 0.5 s.
    static let chapters: [(name: String, questions: Int, turns: Int)] = [
        ("Ultrasound physics and instrumentation", 53, 22),
        ("Basic physics principles", 30, 22),
        ("Cardiac ultrasound artifacts", 32, 27),
        ("M-mode echocardiography", 33, 30),
        ("Chamber quantification", 49, 24),
        ("Three-dimensional echocardiography", 32, 29),
        ("TEE and intraoperative echo", 40, 25),
        ("Doppler and hemodynamics", 48, 63),
        ("Tissue Doppler and strain", 30, 17),
        ("Contrast-enhanced ultrasound", 30, 15),
        ("Systolic function", 32, 23),
        ("Diastology", 35, 29),
        ("Ischemic and nonischemic stress echo", 38, 20),
        ("Dyssynchrony and AV optimization", 39, 27),
        ("Aortic stenosis", 27, 25),
        ("Aortic regurgitation", 22, 14),
        ("Mitral regurgitation", 34, 20),
        ("Mitral stenosis", 27, 16),
        ("Pulmonic and tricuspid valve disease", 35, 19),
        ("Prosthetic valves", 33, 21),
        ("Endocarditis", 58, 25),
        ("Mitral, aortic and prosthetic valve interventions", 33, 19),
        ("Tricuspid, septal, LAA and HCM interventions", 34, 22),
        ("Cardiomyopathies", 40, 37),
        ("LV mechanical support and heart transplantation", 38, 20),
        ("Systemic disease", 42, 37),
        ("Pericardial diseases", 38, 22),
        ("Aortic diseases", 34, 23),
        ("Atrial fibrillation", 34, 16),
        ("RV disease and pulmonary hypertension", 49, 23),
        ("Tumors, masses and sources of emboli", 40, 21),
        ("Noncyanotic congenital heart disease", 44, 20),
        ("Cyanotic congenital heart disease", 42, 27),
        ("Cardiovascular point-of-care ultrasound", 41, 15),
        ("New ultrasound technologies", 26, 10),
    ]

    static let byID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })

    static let sessions: [EchoBoardSession] = {
        var blocks: [(chapter: Int, first: Int, topic: String, last: Int)] = []
        for (offset, chapter) in chapters.enumerated() {
            let byQuestions = Int((Double(chapter.questions) / 21).rounded())
            let byTurns = Int((Double(chapter.turns) / 16).rounded())
            let parts = max(1, byQuestions, byTurns)
            for part in 0..<parts {
                let first = part * chapter.questions / parts + 1
                let last = (part + 1) * chapter.questions / parts
                let topic = "Ch. \(offset + 1) · \(chapter.name)"
                blocks.append((offset + 1, first, topic, last))
            }
        }
        blocks.append((36, 0, "Appendix · Equations and formulas", 0))
        let start = PlanState.checklistStart
        // Three 74-day windows, ending July 9. Spread open days across each pass.
        return (1...3).flatMap { pass in
            blocks.enumerated().map { index, block in
                let offset = (pass - 1) * 74 + index * 73 / (blocks.count - 1)
                return EchoBoardSession(pass: pass, chapter: block.chapter, firstQuestion: block.first,
                                        topic: block.topic, lastQuestion: block.last, date: Day.add(offset, to: start))
            }
        }
    }()
}

extension PlanState {
    // Earlier versions saved the session ID against the original Nov 30 schedule.
    var echoDates: [String: Date] {
        var dates: [String: Date] = [:]
        for id in echoBoardCompleted ?? [] {
            guard let session = EchoBoardPlan.byID[id] else { continue }
            if let components = echoCompletionDays?[id], let date = Day.cal.date(from: components) {
                dates[id] = date
            } else {
                dates[id] = session.date
            }
        }
        return dates
    }

    func echoSchedule(asOf today: Date) -> [EchoBoardSession] {
        let dates = echoDates
        let occupied = Set(dates.values)
        let startedEarly = dates.values.contains { $0 < PlanState.checklistStart }
        var next = max(Day.add(0, to: today), PlanState.checklistStart)
        return EchoBoardPlan.sessions.map { original in
            var session = original
            if let completed = dates[session.id] {
                session.date = completed
            } else {
                next = max(next, startedEarly ? Day.add(-1, to: original.date) : original.date)
                while occupied.contains(next) { next = Day.add(1, to: next) }
                session.date = next
                next = Day.add(1, to: next)
            }
            return session
        }
    }

    func echoSession(on day: Date, asOf today: Date = Date()) -> EchoBoardSession? {
        let date = Day.add(0, to: day)
        guard owner != .partner else { return nil }
        let dates = echoDates
        if let entry = dates.first(where: { $0.value == date }) {
            var session = EchoBoardPlan.byID[entry.key]
            session?.date = date
            return session
        }
        guard date >= PlanState.checklistStart else { return nil }
        if date > Day.add(0, to: today) {
            return echoSchedule(asOf: today).first { $0.date == date }
        }
        let lastEligibleDate = dates.values.contains { $0 < PlanState.checklistStart } ? Day.add(1, to: date) : date
        var first = EchoBoardPlan.sessions.first { session in
            guard session.date <= lastEligibleDate else { return false }
            guard let finished = dates[session.id] else { return true }
            return finished > date && finished <= Day.add(0, to: today)
        }
        first?.date = date
        return first
    }
}

struct EchoStepDay: Codable, Equatable {
    let session: String
    var marks: [String: GuidelineStepDay.Mark] = [:]

    var complete: Bool {
        EchoBoardPlan.byID[session]?.steps.allSatisfy { marks[$0]?.done == true } ?? false
    }

    func merging(_ other: Self) -> Self {
        Self(session: session, marks: GuidelineStepDay.mergeMarks(marks, other.marks))
    }
}

extension EchoBoardSession {
    var steps: [String] { firstQuestion == 0 ? ["formulas"] : ["questions", "explanations"] }
}

extension PlanState {
    func echoStepDone(_ step: String, session: EchoBoardSession) -> Bool {
        echoProgress(for: session).marks[step]?.done ?? isDone(.echoBoards, on: session.date)
    }

    private func echoProgress(for session: EchoBoardSession) -> EchoStepDay {
        let key = Day.key(session.date)
        let prior = (personal.echoStepDays ?? [:]).filter { $0.key <= key && $0.value.session == session.id }
            .max { $0.key < $1.key }?.value
        return prior ?? .init(session: session.id)
    }

    mutating func setEchoStep(_ step: String, done finished: Bool, session: EchoBoardSession, now: Date = Date()) {
        guard echoSession(on: session.date)?.id == session.id, session.steps.contains(step) else { return }
        var progress = echoProgress(for: session)
        if progress.marks.isEmpty && isDone(.echoBoards, on: session.date) {
            for id in session.steps { progress.marks[id] = .init(done: true, time: 0) }
        }
        progress.marks[step] = .init(done: finished, time: now.timeIntervalSince1970)
        saveEchoSteps(progress, on: session.date)
    }

    mutating func saveEchoSteps(_ progress: EchoStepDay, on day: Date) {
        guard EchoBoardPlan.byID[progress.session] != nil else { return }
        if personal.echoStepDays == nil { personal.echoStepDays = [:] }
        personal.echoStepDays?[Day.key(day)] = progress
        var completed = echoBoardCompleted ?? []
        var dates = echoCompletionDays ?? [:]
        if progress.complete {
            completed.insert(progress.session)
            dates[progress.session] = Day.cal.dateComponents([.year, .month, .day], from: day)
        } else if echoDates[progress.session].map(Day.key) == Day.key(day) {
            completed.remove(progress.session)
            dates[progress.session] = nil
        }
        echoBoardCompleted = completed
        echoCompletionDays = dates
    }
}
