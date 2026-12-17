import Foundation

private func rows(_ name: String) -> [[String]] {
    guard let url = Bundle.main.url(forResource: name, withExtension: "tsv"),
          let contents = try? String(contentsOf: url, encoding: .utf8) else { return [] }
    return contents.split(separator: "\n").map { line in
        line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    }
}

struct GuidelineUpdate: Decodable {
    let previous: String
    let current: String
    let source: String
    let verified: String
    let relationship: String
}

struct GuidelineSection: Identifiable {
    var id: String { guideline + "/" + number }
    let topic, guideline, number, section, pages, source: String
    var module: String = ""
    var pdfSectionID: String?
    var pdfSection: Self { pdfSectionID.flatMap { Self.byID[$0] } ?? self }
    var deck: String? {
        // Mixed historical chapters may include superseded definitions in the old deck.
        // New cards for these readings are selected by their edition-specific assignment tag.
        guard currentMIReference == nil else { return nil }
        let title = number == "trial" ? guideline : String(guideline.dropFirst(5))
        return Self.decks.first { row in
            let name = row[1].components(separatedBy: "::").last ?? ""
            let parts = name.components(separatedBy: " — ")
            return row[0] == topic && (number == "trial" ? name == title :
                parts.first?.prefix(4) == guideline.prefix(4) && parts.last == title)
        }?[1]
    }
    private static func section(_ p: [String]) -> Self? {
        guard p.count == 6 || p.count == 7 else { return nil }
        let module = p.count == 7 ? p[6] : p[1]
        let currentModule = p[2] == "trial" ? (updates.first { $0.previous == module }?.current ?? module) : module
        return Self(topic: p[0], guideline: p[1], number: p[2], section: p[3], pages: p[4], source: p[5], module: currentModule)
    }
    static let fifthUDMITitle = "2026 Fifth Universal Definition of Myocardial Infarction"
    static let acsDefinitionID = "2025 Acute Coronary Syndromes/2.1"
    private static let chestPainPathway = "2022 Evaluation and Disposition of Acute Chest Pain in the Emergency Department/"
    private static let replacedAssignments = Set(["5.7.1", "5.7.2"].map { chestPainPathway + $0 } + [acsDefinitionID])
    private static let sectionUpdates = [
        "2021 ESC Cardiovascular Prevention/4.6": "2026 Dyslipidemia/2",
        "2021 ESC Cardiovascular Prevention/4.7": "2025 High Blood Pressure/2",
    ]
    private static let fifthUDMI = rows("udmi").compactMap(section)
    static let consensus = rows("consensus").compactMap(section) + fifthUDMI
    private static let consensusTitles = Set(consensus.map(\.guideline))
    var isConsensus: Bool { Self.consensusTitles.contains(guideline) }
    var isFifthUDMI: Bool { guideline == Self.fifthUDMITitle }

    static let updates = BundledJSON.resource("guideline-updates", as: [GuidelineUpdate].self) ?? []
    static let updatedDocuments = rows("updates").compactMap(section)
    static let all = rows("guidelines").compactMap(section) + consensus + updatedDocuments
    static let replacedDocuments = Set(updates.map(\.previous))
    var isUpdatedGuideline: Bool { Self.updates.contains { $0.current == guideline } }
    var updateContext: String? { Self.updates.first { $0.current == guideline }?.relationship }

    // Place newer editions at the original module's position. Retain landmark trials.
    static var schedule: [Self] {
        var emitted = Set<String>()
        return all.flatMap { item -> [Self] in
            if item.number != "trial", let update = updates.first(where: { $0.previous == item.guideline }) {
                guard emitted.insert(update.current).inserted else { return [] }
                return all.filter { $0.guideline == update.current && assignedIDs.contains($0.id) }
            }
            guard assignedIDs.contains(item.id), !emitted.contains(item.guideline) else { return [] }
            return [item]
        }
    }

    var currentMIReference: Self? {
        let original = pdfSection.id
        let section: String
        switch original {
        case Self.acsDefinitionID, "2021 Chest Pain/2.3.4",
             Self.chestPainPathway + "5.3.1", Self.chestPainPathway + "5.3.2",
             Self.chestPainPathway + "5.7", Self.chestPainPathway + "5.7.1",
             Self.chestPainPathway + "5.7.3":
            section = "5"
        case Self.chestPainPathway + "5.7.2":
            section = "7.2.2"
        case "2024 Perioperative CV Management for Noncardiac Surgery/9.1",
             "2024 Perioperative CV Management for Noncardiac Surgery/9.2":
            section = "16.5"
        default:
            return nil
        }
        return Self.byID[Self.fifthUDMITitle + "/" + section]
    }

    // Only replace sections whose assigned subject is covered by the newer document.
    // Mixed management chapters retain their original reading plus the current reference.
    var updatedReading: Self {
        if let id = Self.sectionUpdates[pdfSection.id], let current = Self.byID[id] { return current }
        if Self.replacedAssignments.contains(pdfSection.id) { return currentMIReference ?? self }
        if let update = Self.updates.first(where: { $0.previous == pdfSection.guideline }),
           let first = Self.all.first(where: { $0.guideline == update.current && Self.assignedIDs.contains($0.id) }) {
            return first
        }
        return self
    }

    var earlierReadings: [Self] {
        var seen = Set<String>()
        let previous = Set(Self.updates.filter { $0.current == guideline }.map(\.previous))
        return Self.all.filter {
            guard $0.number != "trial", $0.id != id else { return false }
            if previous.contains($0.guideline) { return seen.insert($0.guideline).inserted }
            return $0.updatedReading.id == id
        }
    }

    static func currentReadings(_ items: [Self]) -> [Self] {
        var seen = Set<String>()
        return items.map(\.updatedReading).filter { seen.insert($0.id).inserted }
    }

    var ankiAssignmentID: String {
        currentMIReference == nil ? id : id + "/2026-udmi-context"
    }

    // Match headings rather than dropping chapter 1: several guidelines teach
    // clinical definitions or surgical risk within their introduction.
    private static let frontMatterHeadings: Set<String> = [
        "Introduction", "Methodology and Evidence Review", "Methodology", "Evidence Review",
        "Composition of the Writing Committee", "Organization of the Writing Committee",
        "Organization of the GWC", "Document Review and Approval", "Guideline Review and Approval",
        "Scope of the Guideline", "Class of Recommendation and Level of Evidence",
        "Class of Recommendations and Level of Evidence", "Relationships With Industry and Other Entities",
        "Peer Review Committee", "Abbreviations"
    ]
    var ancestors: [Self] {
        var parts = number.split(separator: ".")
        guard parts.allSatisfy({ Int($0) != nil }) else { return [] }
        var parents: [Self] = []
        while parts.count > 1 {
            parts.removeLast()
            if let parent = Self.byID[guideline + "/" + parts.joined(separator: ".")] {
                parents.append(parent)
            }
        }
        return parents.reversed()
    }

    static let parentIDs = Set(all.flatMap { $0.ancestors.map(\.id) })
    static let assignedSections = all.filter { item in
        guard item.number != "trial" else { return true }
        let heading = item.section.drop(while: { $0.isNumber || $0 == "." || $0.isWhitespace })
        return !parentIDs.contains(item.id) && !frontMatterHeadings.contains(String(heading))
            && !replacedAssignments.contains(item.id) && sectionUpdates[item.id] == nil
            && !replacedDocuments.contains(item.guideline)
    }
    static let assignedIDs = Set(assignedSections.map(\.id))
    static let firstReadingByParent = assignedSections.reduce(into: [String: String]()) { result, item in
        for parent in item.ancestors where result[parent.id] == nil { result[parent.id] = item.id }
    }

    static func displayReadings(_ items: [Self]) -> [Self] {
        let parents = Set(items.flatMap { $0.pdfSection.ancestors.map(\.id) })
        return items.filter { !parents.contains($0.pdfSection.id) }
    }
    static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static let topics = all.reduce(into: [String]()) { if !$0.contains($1.topic) { $0.append($1.topic) } }
    static let grouped = Dictionary(grouping: schedule, by: \.topic)
    static let decks = rows("decks").filter { $0.count == 2 }
    static let legacy = rows("legacy-readings").enumerated().map { index, row in
        let location = row.count > 3 && !row[3].isEmpty ? legacyTitles[row[0]].map { $0 + "/" + row[3] } : nil
        return Self(topic: "", guideline: row[0], number: String(index), section: row[1], pages: row[2], source: "",
                    pdfSectionID: location)
    }
    static let legacyTitles = ["ACS 2025":"2025 Acute Coronary Syndromes", "HF 2022":"2022 Heart Failure",
                               "AF 2023":"2023 Atrial Fibrillation", "Chest Pain 2021":"2021 Chest Pain"]
    var pdfTitle: String { Self.legacyTitles[guideline] ?? guideline }

    static let legacyMatches: [Int:String] = {
        func normalize(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let index = Dictionary(grouping: all, by: { $0.guideline + normalize($0.section) })
        return legacy.enumerated().reduce(into: [:]) { result, pair in
            let key = (legacyTitles[pair.element.guideline] ?? "") + normalize(pair.element.section)
            if let hits = index[key], hits.count == 1 { result[pair.offset] = hits[0].id }
        }
    }()
}

struct PodcastShow: Codable, Identifiable {
    var id = UUID()
    var name: String
    var weekday: Int
    static let defaults = [
        Self(name: "CardioNerds", weekday: 2), Self(name: "Critical Care Time", weekday: 3),
        Self(name: "The Curbsiders", weekday: 4), Self(name: "Cardiology Trials", weekday: 5),
        Self(name: "This Week in Cardiology", weekday: 6), Self(name: "Core IM", weekday: 4), Self(name: "ACCEL Lite", weekday: 2),
        Self(name: "The Clinical Problem Solvers", weekday: 4)
    ]
}

struct PersonalPlan: Codable {
    var shows = PodcastShow.defaults
    var rotationLog: [String:String] = [:]
    var readingLog: [String:[String]] = [:]
    var guidelineStepDays: [String: GuidelineStepDay]?
    var echoStepDays: [String: EchoStepDay]?
    var ankiAutoDay: String?
    var podcastPlayback: [String: PodcastPlaybackProgress]?
    var skipped: Set<String> = []
    var readingFocus: String?
    var reviewMinutes = 20
    var newCards = 10
    var dueLimit = 50
    var rampStart = Date()
    var startMatchedCardsNow: Bool?
    var due: [String:Int] = [:]
    var minutes: [String:Int] = [:]
    var pinnedDeck: String?
    var finishedDecks: Set<String> = []
    var ankiLog: [String:String] = [:]
    var modules: [String:Int] = [:]
    var speakUnit: String?
    var speakPracticeLog: [String: SpeakPractice]?
    var speakLessonChecks: [String: Set<Int>]?
    var weeklyTarget = 3
    var speakMinutes = 10
    var phrases = 5

    mutating func relocateEchoDecks() {
        func currentPath(_ path: String) -> String {
            guard path.hasPrefix("ASE::") else { return path }
            return "Cardio Anki::04 ASE Echocardiography" + path.dropFirst(3)
        }
        pinnedDeck = pinnedDeck.map(currentPath)
        finishedDecks = Set(finishedDecks.map(currentPath))
    }
}

extension PlanState {
    var personal: PersonalPlan {
        get { personalPlan ?? PersonalPlan() }
        set { personalPlan = newValue }
    }
    func suggestedShow(_ date: Date) -> String {
        let picks = personal.shows.filter { $0.weekday == Day.weekday(date) }
        guard !picks.isEmpty else { return "Choose an episode" }
        let week = Day.cal.dateComponents([.day], from: Day.cal.date(from: DateComponents(year: 2001, month: 1, day: 1))!, to: Day.startOfWeek(date)).day ?? 0
        return picks[((week / 7) % picks.count + picks.count) % picks.count].name
    }
    var readIDs: Set<String> { Set(personal.readingLog.values.joined()) }
    var readingQueue: [GuidelineSection] {
        let all = GuidelineSection.schedule
        let focus = personal.readingFocus.flatMap { GuidelineSection.byID[$0]?.updatedReading }
        let target = focus.flatMap { item -> String? in
            if GuidelineSection.assignedIDs.contains(item.id) { return item.id }
            guard let index = GuidelineSection.all.firstIndex(where: { $0.id == item.id }) else { return nil }
            return GuidelineSection.all.dropFirst(index).first {
                $0.guideline == item.guideline && GuidelineSection.assignedIDs.contains($0.id)
            }?.id
        }
        let position = target.flatMap { id in all.firstIndex { $0.id == id } } ?? 0
        let eligible = GuidelineSection.assignedIDs.subtracting(readIDs).subtracting(personal.skipped)
        var queue = (all[position...] + all[..<position]).filter { eligible.contains($0.id) }
        if let first = queue.first, first.topic == "Acute coronary syndromes",
           personal.readingFocus != first.id || first.id == GuidelineSection.acsDefinitionID,
           let definitions = queue.firstIndex(where: { $0.isFifthUDMI && $0.number == "5" }) {
            let current = queue.remove(at: definitions)
            queue.insert(current, at: 0)
            return queue
        }
        if let first = queue.first, !first.isConsensus {
            let completed = GuidelineSection.grouped[first.topic, default: []].filter { readIDs.contains($0.id) }
            let guidelineCount = completed.filter { !$0.isConsensus && $0.number != "trial" }.count
            let consensusCount = completed.filter(\.isConsensus).count
            if guidelineCount / 4 > consensusCount,
               let slot = queue.firstIndex(where: { $0.topic == first.topic && $0.isConsensus }) {
                let document = queue.remove(at: slot)
                // A full regular section can fill the day by itself. Give overdue consensus
                // reading the lead slot unless the user explicitly picked the first reading.
                let insertion = first.id == personal.readingFocus ? min(1, queue.count) : 0
                queue.insert(document, at: insertion)
            }
        }
        return queue
    }
    func ankiReadings(on date: Date) -> [GuidelineSection] {
        guidelineSections(on: date).map { item in
            if item.topic.isEmpty, let index = Int(item.number),
               let id = GuidelineSection.legacyMatches[index], let current = GuidelineSection.byID[id] {
                return current
            }
            return item
        }.filter { item in
            item.topic.isEmpty ? item.pdfSectionID.map(GuidelineSection.assignedIDs.contains) ?? true :
                GuidelineSection.assignedIDs.contains(item.id)
        }
    }

    func activeDeck(_ date: Date) -> String? {
        if owner == .partner {
            return personal.pinnedDeck ?? BeginnerProgram.decks.first { !personal.finishedDecks.contains($0) }
        }
        return ankiReadings(on: date).compactMap(\.deck).first
    }
    func ankiRampActive(_ date: Date) -> Bool {
        personal.startMatchedCardsNow == false && date < Day.add(14, to: personal.rampStart)
    }

    func ankiInstruction(_ date: Date) -> String {
        let base = "Reviews \(ankiReviewMinutes(on: date)) min"
        let newCards = ankiNewCards(on: date)
        guard owner == .partner || !ankiRampActive(date) else { return base + " · re-entry, no new cards" }
        guard newCards > 0 else { return base }
        if owner != .partner {
            return ankiReadings(on: date).isEmpty ? base :
                base + ", then up to \(newCards) new from today’s matched readings"
        }
        guard let path = activeDeck(date) else { return base }
        return base + ", then up to \(newCards) new: " + path.replacingOccurrences(of: "::", with: " › ")
    }

    mutating func migrate(on date: Date) {
        personalPlan?.relocateEchoDecks()
        profileArchive?[Owner.partner.rawValue]?.personalPlan?.relocateEchoDecks()
        defer {
            migrateFuel(on: date)
            importLoads()
            migrateDailyProgram(on: date)
            if episodePlanVersion == nil {
                if !personal.shows.contains(where: { $0.name == "ACCEL Lite" }) {
                    personal.shows.append(PodcastShow(name: "ACCEL Lite", weekday: 2))
                }
            }
            if (episodePlanVersion ?? 0) < 2 {
                feedEpisodes = feedEpisodes?.mapValues { old in
                    var refreshed = old
                    refreshed.topics = PodcastCatalog.tags(old.title, show: old.show)
                    return refreshed
                }
                episodePlanVersion = 2
            }
            migratePodcastSchedule(on: date)
            migrateCriticalCareReading(on: date)
            migrateHabitRamp(on: date)
        }
        guard personalPlan == nil else { return }
        personalPlan = PersonalPlan(rampStart: date)
        if schedule[Habit.exercise.rawValue]?.sorted() == [2,4,6] {
            for day in [1,3,5,7] { changeSchedule(.exercise, weekday: day, on: date) }
        }
        for (key, span) in guidelineLog {
            personal.readingLog[key] = (span.start..<(span.start + span.count)).compactMap { GuidelineSection.legacyMatches[$0] }
        }
        personal.readingFocus = GuidelineSection.legacyMatches[returnedSections?.first ?? guidelineNext]
        legacyWorkouts = workouts
        legacyWorkoutSlots = workoutLog
        // Keep user-edited strength routines. Stock routines gain the return-to-training program.
        let stock = Workout.legacyDefaults
        workouts = workouts.enumerated().map { i, old in
            guard stock.indices.contains(i), old.name == stock[i].name,
                  old.exercises.map(\.name) == stock[i].exercises.map(\.name),
                  old.exercises.map(\.prescription) == stock[i].exercises.map(\.prescription)
            else { return old }
            var updated = Workout.strength[i]
            updated.id = old.id
            for j in updated.exercises.indices {
                if let match = old.exercises.first(where: { $0.name == updated.exercises[j].name }) {
                    updated.exercises[j].id = match.id
                }
            }
            return updated
        }
        workouts += Workout.light
        workoutNext = 0
        workoutLog = [:]
        returnedWorkouts = nil
    }
}

struct SpeakPractice: Codable, Equatable {
    let title: String
    let directions: String
    let minutes: Int
    let phrases: Int

    var lessons: [SpeakLesson]?

    var summary: String {
        if let lessons { return "\(lessons.count) lessons · ~\(minutes) min · " + title }
        return "\(title) · \(minutes) min · \(phrases) phrases aloud"
    }
}
