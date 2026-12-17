import Foundation

// Only study settings are exported to the paired Mac. The family planner stays in its app group.
struct AnkiQueuePlan: Codable, Equatable {
    let schemaVersion: Int?
    let profile: String
    let date: String
    struct Reading: Codable, Equatable {
        let deck: String?
        let section: String
        let number: String
        let assignmentTag: String?
        let sourceURL: String?
        let completed: Bool?
    }
    let readings: [Reading]
    let dailyLimit: Int
    let dueLimit: Int
    let reviewsOnly: Bool

    init(state: PlanState, today: Date) {
        schemaVersion = 2
        profile = "Zanki"
        date = Day.key(today)
        var assigned: [Reading] = []
        if state.isScheduled(.guidelines, on: today) {
            assigned += state.ankiReadings(on: today).map { item in
                let kind = item.number == "trial" ? "trial" : "guideline"
                let url = URL(string: item.source)
                return Reading(deck: item.deck, section: item.section, number: item.number,
                               assignmentTag: AssignmentCardTag.make(kind, item.ankiAssignmentID),
                               sourceURL: url?.scheme == "https" ? url?.absoluteString : nil,
                               completed: state.isDone(.guidelines, on: today))
            }
        }
        if state.isScheduled(.podcast, on: today), let part = state.podcastPart(on: today) {
            let episode = part.catalogID.flatMap(state.episode)
            let feed = PodcastCatalog.feed(named: episode?.show)
            let url = episode.flatMap { item in feed.flatMap { item.destination(in: $0, startingAt: part.start) } }
            assigned.append(Reading(deck: nil, section: "\(part.title) · \(part.rangeText)", number: "podcast",
                                    assignmentTag: AssignmentCardTag.make("podcast", "\(part.id)|\(part.start)|\(part.stop)"),
                                    sourceURL: url?.absoluteString, completed: state.isDone(.podcast, on: today)))
        }
        if state.isScheduled(.echoBoards, on: today), let echo = state.echoSession(on: today) {
            assigned.append(Reading(deck: nil, section: echo.topic + " · " + echo.assignment, number: "echo",
                                    assignmentTag: AssignmentCardTag.make("echo", "\(echo.chapter)|\(echo.questionRange)"),
                                    sourceURL: nil, completed: state.isDone(.echoBoards, on: today)))
        }
        readings = assigned
        dailyLimit = state.ankiNewCards(on: today)
        dueLimit = state.personal.dueLimit
        reviewsOnly = !state.isScheduled(.anki, on: today) || state.ankiRampActive(today)
    }

    var cardSearchURL: URL? {
        var link = URLComponents(string: "anki://x-callback-url/search")
        link?.queryItems = [URLQueryItem(name: "query", value: "\"deck:Cardio Anki\" -is:suspended")]
        return link?.url
    }

    var cardPrompt: String {
        let items = readings.compactMap { item -> String? in
            guard let tag = item.assignmentTag else { return nil }
            let link = item.sourceURL.map { " · " + $0 } ?? ""
            let status = item.completed == true ? "checked off" : "assigned"
            return "• \(item.section) · \(status)\(link) · tag \(tag)"
        }.joined(separator: "\n")
        return """
        Make 3–8 concise, source-grounded Anki Basic cards from the assigned work I actually reviewed:
        \(items)

        Use one clinical decision per card. Give a short stem as needed, an answer-first explanation, and the source section, page, or podcast timestamp. Keep thresholds and doses only if verified. Use synthetic cases and no patient identifiers. Give every card the exact assignment tag shown above for its source. Output UTF-8 TSV with Front, Back, and Tags for import into Cardio Anki::On Track Assignments. Put unsupported details in a separate REVIEW list. Do not import or sync automatically.

        Use the edition and source assigned for each reading. Prefer its current recommendations. Earlier guidance is optional comparison and must be explicitly labeled with its year and society. Never treat differences between ACC/AHA and ESC recommendations as formal supersession unless the source states that. Match existing cards to the assigned edition before unsuspending them; create updated cards when none match.

        For MI diagnostic criteria and classification, use the 2026 Fifth Universal Definition (https://doi.org/10.1093/eurheartj/ehag101). Use primary, secondary, and procedure-related MI. Keep older numeric categories only when the card explicitly asks about historical terminology or the eligibility criteria of an older study.

        My de-identified takeaways, source excerpts or timestamps:
        """
    }

    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    static func publish(_ state: PlanState, today: Date) throws {
        let url = documents.appendingPathComponent("anki-queue-plan.json")
        let james = state.owner == .partner ? state.profileArchive?[Owner.james.rawValue] : state
        guard let james, !GuidelineSection.all.isEmpty, !GuidelineSection.decks.isEmpty else {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        let assignmentDay = james.checklistStartsTomorrow(on: today) ? PlanState.checklistStart : today
        let plan = Self(state: james, today: assignmentDay)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(plan)
        if (try? Data(contentsOf: url)) != data { try data.write(to: url, options: .atomic) }
    }
}

struct AnkiQueueReceipt: Decodable {
    let plan: AnkiQueuePlan
    let newCount: Int
    let reviewCount: Int
    let checkedAt: Date
    let progress: Progress?

    struct Progress: Decodable, Equatable {
        let required: Int
        let answered: Int
        var complete: Bool { required > 0 && answered == required }
    }

    static func read(for plan: AnkiQueuePlan) -> Self? {
        let url = AnkiQueuePlan.documents.appendingPathComponent("anki-queue-receipt.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let data = try? Data(contentsOf: url), let receipt = try? decoder.decode(Self.self, from: data),
              receipt.plan == plan else { return nil }
        return receipt
    }
}
