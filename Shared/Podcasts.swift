import Foundation

struct CatalogEpisode: Codable, Identifiable, Equatable {
    let show, guid, published, title: String
    let played: Bool
    let lastPlayed: String?
    var topics: [String]
    var isTrailer: Bool?
    var appleEpisodeID: String?
    var publisherLink: String?

    var durationSeconds: Int?
    var audioURL: String?
    var transcripts: [PodcastTranscriptLink]?

    var playableAudio: URL? {
        guard let audioURL, let url = URL(string: audioURL), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    func destination(in feed: ShowFeed, startingAt seconds: Int = 0) -> URL? {
        if let track = appleEpisodeID ?? PodcastCatalog.byID[id]?.appleEpisodeID {
            var query = [URLQueryItem(name: "i", value: track)]
            if seconds > 0 { query.append(URLQueryItem(name: "t", value: String(seconds))) }
            return feed.page.appending(queryItems: query)
        }
        guard let publisherLink, let url = URL(string: publisherLink),
              url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        return url
    }
    var id: String { show + "/" + guid }
}

struct ShowFeed: Codable {
    let name, storeID, feed, slug: String
    /// Profiles that listen to this show. Missing means James only.
    var owners: [String]?
    func serves(_ owner: Owner?) -> Bool { (owners ?? [Owner.james.role]).contains((owner ?? .james).role) }
    var page: URL { URL(string: "https://podcasts.apple.com/us/podcast/" + slug + "/id" + storeID)! }
}

enum BundledJSON {
    static func resource<T: Decodable>(_ name: String, as type: T.Type) -> T? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

enum PodcastCatalog {
    static let allFeeds = BundledJSON.resource("podcast-feeds", as: [ShowFeed].self) ?? []
    /// James's shows. Partner's critical care shows are listed with `feeds(for:)`.
    static let feeds = allFeeds.filter { $0.serves(.james) }
    static func feeds(for owner: Owner?) -> [ShowFeed] { allFeeds.filter { $0.serves(owner) } }
    static func feed(named name: String?) -> ShowFeed? { allFeeds.first { $0.name == name } }
    static let seed = (BundledJSON.resource("podcast-seed", as: [CatalogEpisode].self) ?? []).map { episode in
        var item = episode
        item.topics = resolvedTopics(item.topics, title: item.title, show: item.show)
        return item
    }
    static let byID = Dictionary(uniqueKeysWithValues: seed.map { ($0.id, $0) })
    static let groups = Dictionary(grouping: seed, by: \.show)
    static let rules = BundledJSON.resource("podcast-rules", as: [String:[String]].self) ?? [:]
    static func words(_ text: String) -> String {
        " " + text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
    }
    static let keywords = rules.mapValues { $0.map(words) }
    static let trials = (BundledJSON.resource("podcast-trials", as: [String:[String]].self) ?? [:]).mapValues { $0.map(words) }

    static func tags(_ title: String, show: String) -> [String] {
        let phrase = words(title)
        let useTrials = show == "Cardiology Trials" || phrase.contains(" trial ") || phrase.contains(" trials ")
        let topics = rules.keys.sorted().filter { topic in
            keywords[topic]?.contains(where: phrase.contains) == true ||
                (useTrials && trials[topic]?.contains(where: phrase.contains) == true)
        }
        return resolvedTopics(topics, title: title, show: show)
    }

    private static let criticalCareTerms = ["hypoxemia", "vents", "ventilation", "airway", "rsi trial",
        "right ij", "platelets and lines", "neurocritical care", "icu toxicology", "renal replacement"].map(words)

    // ESSENCE names both a coronary trial and a liver trial. Old catalogs may have the coronary tag on both.
    static func resolvedTopics(_ topics: [String], title: String, show: String) -> [String] {
        if show == "Critical Care Time", !topics.contains("Critical care and hemodynamics"),
           criticalCareTerms.contains(where: words(title).contains) {
            return (topics + ["Critical care and hemodynamics"]).sorted()
        }
        let acs = "Acute coronary syndromes"
        guard topics.contains(acs), title.localizedCaseInsensitiveContains("ESSENCE") else { return topics }
        let phrase = words(title)
        guard [" mash ", " masld ", " nash ", " steatohepatitis "].contains(where: phrase.contains),
              keywords[acs]?.contains(where: phrase.contains) != true else { return topics }
        return topics.filter { $0 != acs }
    }
    private static let seedTitles = byID.mapValues { words($0.title) }
    static func normalizedTitle(_ item: CatalogEpisode) -> String {
        if byID[item.id]?.title == item.title, let title = seedTitles[item.id] { return title }
        return words(item.title)
    }

    private static let career = try! NSRegularExpression(pattern:
        #"(?i)\b(mentor(?:ship|ing|s)?|mentee|sponsorship|career(?:s)?|professional development|leadership|burnout|work.life balance|networking|job interview|contract negotiation|fellowship match|applying to fellowship|personal finance|physician wellness|life as a fellow)\b"#)
    static func isCareer(_ title: String) -> Bool {
        career.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) != nil
    }

    // Weekly roundups often have date-only titles. Use the publisher's opening topic list.
    static func feedTags(title: String, summary: String?, show: String) -> [String] {
        let titleTags = tags(title, show: show)
        guard show == weekly, let summary, !isCareer(title) else { return titleTags }
        let opening = String(summary.prefix(1800)).replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .components(separatedBy: "This podcast is intended").first ?? ""
        let phrase = words(String(opening.prefix(650)))
        return Set(titleTags).union(keywords.keys.filter { keywords[$0]?.contains(where: phrase.contains) == true }).sorted()
    }

    private static let introduction = try! NSRegularExpression(pattern:
        #"(?i)(?:^|:\s*)(?:episode\s*|ep\.?\s*|[#])?0+(?:\b|[.:])|(?:^|:\s*)(?:[#]?\d+[.:\s–-]+)?(?:introducing\b|introduction(?:\s+to\b|$)|welcome\s+to\b)|\btrailer\b"#)
    static func isIntroduction(_ title: String) -> Bool {
        introduction.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) != nil
    }

    static func guidelineQuestion(_ item: CatalogEpisode) -> (series: String, number: Int)? {
        let title = normalizedTitle(item).split(separator: " ").drop(while: { Int($0) != nil })
        guard let question = title.firstIndex(of: "question"), question > title.startIndex,
              title[title.index(before: question)] == "guidelines",
              let number = title.dropFirst(question - title.startIndex + 1).first.flatMap({ Int($0) }) else { return nil }
        return (item.show + "/" + title[..<question].joined(separator: " "), number)
    }

    static let weekly = "This Week in Cardiology"
    static let cardioNerds = "CardioNerds"
    static let im: Set<String> = ["The Curbsiders", "Core IM", "The Clinical Problem Solvers"]
}

extension PlanState {
    func episode(_ id: String) -> CatalogEpisode? {
        guard var updated = feedEpisodes?[id] else { return PodcastCatalog.byID[id] }
        if let original = PodcastCatalog.byID[id], original.title == updated.title {
            updated.topics = Set(updated.topics).union(original.topics).sorted()
        }
        updated.topics = PodcastCatalog.resolvedTopics(updated.topics, title: updated.title, show: updated.show)
        return updated
    }

    func upcoming(shows: Set<String>, study: PodcastStudy, on date: Date) -> [CatalogEpisode] {
        let end = Day.key(date)
        let used = Set((catalogLog ?? [:]).values).union(skippedEpisodes ?? []).union((listeningDays ?? [:]).values.compactMap(\.catalogID))
        let updates = feedEpisodes ?? [:]
        let items = shows.flatMap { PodcastCatalog.groups[$0] ?? [] }.filter { updates[$0.id] == nil }
            + updates.values.filter { shows.contains($0.show) }.compactMap { episode($0.id) }
        // Partner's plan has no cardiology topics, and the catalog's played flags are James's history.
        let partner = owner == .partner
        let candidates = items.filter {
            (partner || (!$0.topics.isEmpty && !$0.played)) && !used.contains($0.id) && $0.published <= end &&
                $0.isTrailer != true && !PodcastCatalog.isIntroduction($0.title) && !PodcastCatalog.isCareer($0.title)
        }
        if partner {
            return candidates.sorted { $0.published != $1.published ? $0.published > $1.published : $0.id < $1.id }
        }
        let ranked = candidates.map { (item: $0, priority: study.match($0).priority, question: PodcastCatalog.guidelineQuestion($0)) }
        // Rank a numbered question series by its latest release, then teach its unplayed questions in order.
        var latest: [String: String] = [:]
        for row in ranked {
            if let series = row.question?.series { latest[series] = max(latest[series] ?? "", row.item.published) }
        }
        return ranked.sorted { a, b in
            if a.priority != b.priority { return a.priority > b.priority }
            // A dedicated teaching episode comes before a multi-topic weekly roundup.
            if (a.item.show == PodcastCatalog.weekly) != (b.item.show == PodcastCatalog.weekly) {
                return b.item.show == PodcastCatalog.weekly
            }
            let releaseA = a.question.flatMap { latest[$0.series] } ?? a.item.published
            let releaseB = b.question.flatMap { latest[$0.series] } ?? b.item.published
            if releaseA != releaseB { return releaseA > releaseB }
            if (a.item.show == study.preferredShow) != (b.item.show == study.preferredShow) {
                return a.item.show == study.preferredShow
            }
            let groupA = a.question?.series ?? a.item.id
            let groupB = b.question?.series ?? b.item.id
            if groupA != groupB { return groupA < groupB }
            if let first = a.question, let second = b.question, first.number != second.number {
                return first.number < second.number
            }
            return a.item.id < b.item.id
        }.map(\.item)
    }

    func matchQueuedTitle(_ title: String) -> CatalogEpisode? {
        let updates = feedEpisodes ?? [:]
        let matches = PodcastCatalog.seed.filter { updates[$0.id] == nil && $0.title == title }
            + updates.values.filter { $0.title == title }
        return matches.count == 1 ? matches[0] : nil
    }

    func podcastSelectionID(on day: Date) -> String? {
        if let part = podcastPart(on: day) { return "\(part.id)|\(part.start)|\(part.stop)" }
        if let logged = catalogLog?[Day.key(day)] { return logged }
        if isDone(.podcast, on: day) { return podcastLog[Day.key(day)] ?? personal.rotationLog[Day.key(day)] }
        return nil
    }

    func podcastRowTitle(on date: Date) -> String {
        let part = podcastPart(on: date)
        let title = part?.title ?? detail(.podcast, on: date)
        var short = title.components(separatedBy: " - Core IM |").first ?? title
        for prefix in ["ACCEL Lite: ", "From JACC: "] where short.hasPrefix(prefix) {
            short.removeFirst(prefix.count)
        }
        if let part { short = part.rangeText + " · " + short }
        if short.count <= 74 { return short }
        let words = short.prefix(73).split(separator: " ").dropLast()
        return (words.isEmpty ? String(short.prefix(73)) : words.joined(separator: " ")) + "…"
    }
    func catalogPick(on date: Date) -> CatalogEpisode? {
        if let id = catalogLog?[Day.key(date)] { return episode(id) }
        if owner == .partner { return criticalCarePick(on: date) }
        let study = podcastStudy(on: date)
        let ranked = upcoming(shows: Set(personal.shows.map(\.name)), study: study, on: date)
        return study.pick(from: ranked)
    }
    /// Partner: the newest unheard episode, rotating to the next critical care show after each finished episode.
    func criticalCarePick(on date: Date) -> CatalogEpisode? {
        let shows = PodcastCatalog.feeds(for: .partner).map(\.name)
        guard !shows.isEmpty else { return nil }
        let key = Day.key(date)
        let finished = Set((listeningDays ?? [:]).filter { $0.key < key && $0.value.finished }.map { $0.value.catalogID ?? $0.value.id }).count
        let ranked = upcoming(shows: Set(shows), study: podcastStudy(on: date), on: date)
        for offset in shows.indices {
            let show = shows[(finished + offset) % shows.count]
            if let item = ranked.first(where: { $0.show == show }) { return item }
        }
        return nil
    }

    func podcastReason(_ item: CatalogEpisode, study: PodcastStudy) -> String {
        owner == .partner ? "Critical care · newest from " + item.show : study.match(item).reason
    }

    mutating func mergeFeed(_ items: [CatalogEpisode]) {
        var updates = feedEpisodes ?? [:]
        for item in items {
            let original = PodcastCatalog.byID[item.id]
            let existing = updates[item.id] ?? original
            let merged = CatalogEpisode(show: item.show, guid: item.guid, published: item.published,
                title: item.title, played: original?.played ?? existing?.played ?? false, lastPlayed: existing?.lastPlayed,
                topics: Set(item.topics).union(original?.title == item.title ? original?.topics ?? [] : []).sorted(), isTrailer: item.isTrailer,
                appleEpisodeID: original?.appleEpisodeID ?? existing?.appleEpisodeID,
                publisherLink: item.publisherLink ?? existing?.publisherLink,
                durationSeconds: item.durationSeconds ?? existing?.durationSeconds ?? original?.durationSeconds,
                audioURL: item.audioURL ?? existing?.audioURL,
                transcripts: item.transcripts ?? existing?.transcripts)
            if let original, original.title == merged.title, original.published == merged.published,
               original.isTrailer == merged.isTrailer, original.publisherLink == merged.publisherLink, original.durationSeconds == merged.durationSeconds, original.audioURL == merged.audioURL, original.transcripts == merged.transcripts, Set(original.topics) == Set(merged.topics) { updates.removeValue(forKey: item.id) }
            else { updates[item.id] = merged }
        }
        feedEpisodes = updates
    }
}

struct PodcastPart: Codable {
    let id: String
    let title: String
    let catalogID: String?
    var manual: Episode?
    var start: Int
    var stop: Int
    var duration: Int?
    var finished: Bool

    static func clock(_ seconds: Int) -> String {
        if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
    var identity: String { "\(id)|\(start)|\(stop)" }

    var rangeText: String {
        Self.clock(start) + "–" + (finished && duration == nil ? "end" : Self.clock(stop))
    }
}

extension PlanState {
    mutating func migratePodcastSchedule(on date: Date) {
        if owner == .partner {
            // Podcasts start today for Partner, and Anki comes back on once. Her later choices stand.
            guard partnerPodcastStart == nil else { return }
            for weekday in 1...7 where !(schedule[Habit.podcast.rawValue] ?? []).contains(weekday) {
                changeSchedule(.podcast, weekday: weekday, on: date)
            }
            ankiEnabled = nil
            partnerPodcastStart = Day.key(date)
            feedAttemptDay = nil
            return
        }
        guard (episodePlanVersion ?? 0) < 3 else { return }
        for weekday in 1...7 where !(schedule[Habit.podcast.rawValue] ?? []).contains(weekday) {
            changeSchedule(.podcast, weekday: weekday, on: date)
        }
        episodePlanVersion = 3
        feedAttemptDay = nil
    }

    func listeningMinutes(on date: Date) -> Int {
        let weekday = Day.weekday(date)
        let full = weekday == 1 || weekday == 7 ? weekendListeningMinutes ?? 25 : weekdayListeningMinutes ?? 15
        let normal = listeningCap(on: date, full: full)
        let short = choice(date).minimum || choice(date).poorSleep
        return min(90, max(5, listeningBudgets?[Day.key(date)] ?? (short ? min(10, normal) : normal)))
    }

    func podcastPart(on date: Date) -> PodcastPart? {
        let key = Day.key(date)
        if let saved = listeningDays?[key] { return saved }
        guard !isDone(.podcast, on: date), owner != .partner || partnerPodcastStart != nil else { return nil }
        if let active = personal.podcastPlayback?[key] { return active.part }
        let budget = listeningMinutes(on: date) * 60
        let entries = (listeningDays ?? [:]).sorted { $0.key < $1.key }.map(\.value)
        // Undoing an earlier day reopens just its missing interval, even if the ending is already logged.
        let groups = Dictionary(grouping: entries, by: \.id)
        var examined: Set<String> = []
        for var part in entries where examined.insert(part.id).inserted {
            guard !PodcastCatalog.isCareer(part.title), !(skippedEpisodes ?? []).contains(part.id),
                  part.catalogID.map({ !(skippedEpisodes ?? []).contains($0) }) ?? true,
                  let heard = groups[part.id] else { continue }
            let episode = part.catalogID.flatMap(self.episode)
            if let episode, episode.published > key { continue }
            let duration = part.duration ?? episode?.durationSeconds
            let end = heard.filter(\.finished).map(\.stop).min() ?? duration
            var cursor = 0
            var nextStart: Int?
            for interval in heard.sorted(by: { $0.start < $1.start }) {
                if interval.start > cursor { nextStart = interval.start; break }
                cursor = max(cursor, interval.stop)
            }
            if let end, cursor >= end { continue }
            let stop = Self.evenStop(from: cursor, to: [nextStart, end].compactMap { $0 }.min(), budget: budget)
            part.start = cursor
            part.stop = stop
            part.duration = duration
            part.finished = stop == end
            return part
        }

        let manual = episodes.first { !PodcastCatalog.isCareer($0.title) }
        let pick = manual.map { matchQueuedTitle($0.title) } ?? catalogPick(on: date)
        guard let title = manual?.title ?? pick?.title, let id = manual?.id ?? pick?.id else { return nil }
        let duration = pick?.durationSeconds ?? pick.flatMap { PodcastCatalog.byID[$0.id]?.durationSeconds }
        let stop = Self.evenStop(from: 0, to: duration, budget: budget)
        return PodcastPart(id: id, title: title, catalogID: pick?.id, manual: manual,
                           start: 0, stop: stop, duration: duration, finished: stop == duration)
    }

    /// Where today's part stops. The rest of an episode (or of an undone gap) is cut into the number of
    /// even sessions closest to the day's budget, so parts end at whole minutes near the target instead of
    /// leaving an odd remainder: a 30-minute episode on a 15-minute day is 15 + 15, and the last 20 minutes
    /// after hearing 10 is one 20-minute part. No session is shorter than the budget or 15 minutes,
    /// whichever is less. Without a known end the part is just the budget.
    static func evenStop(from start: Int, to end: Int?, budget: Int) -> Int {
        guard let end else { return start + budget }
        let remaining = end - start
        guard remaining > 0, budget > 0 else { return max(start, end) }
        let shortest = min(budget, 15 * 60)
        var sessions = max(1, Int((Double(remaining) / Double(budget)).rounded()))
        while sessions > 1, remaining / sessions < shortest { sessions -= 1 }
        guard sessions > 1 else { return end }
        let minutes = max(1, Int((Double(remaining) / Double(sessions) / 60).rounded()))
        return min(end, start + minutes * 60)
    }

    mutating func recordPodcastPart(on day: Date, finishEpisode: Bool) -> Bool {
        guard var part = podcastPart(on: day) else { return false }
        if let item = part.manual, episodes.contains(where: { $0.id == item.id }) {
            episodeSequence = (episodeSequence ?? 0) + 1
            part.manual?.restoredOrder = item.restoredOrder ?? episodeSequence
            episodes.removeAll { $0.id == item.id }
        }
        let hasLaterPart = listeningDays?.values.contains { $0.id == part.id && $0.start >= part.stop } == true
        if finishEpisode && !hasLaterPart {
            if let duration = part.duration { part.stop = duration }
            part.finished = true
        }
        if listeningDays == nil { listeningDays = [:] }
        listeningDays?[Day.key(day)] = part
        return true
    }

    mutating func undoPodcastPart(on day: Date) -> Bool {
        guard let removed = listeningDays?.removeValue(forKey: Day.key(day)) else { return false }
        if let item = removed.manual, listeningDays?.values.contains(where: { $0.id == item.id }) != true,
           !(skippedEpisodes ?? []).contains(item.id), !episodes.contains(where: { $0.id == item.id }) {
            let order = item.restoredOrder ?? Int.min
            let next = episodes.firstIndex { ($0.restoredOrder ?? Int.max) > order } ?? episodes.endIndex
            episodes.insert(item, at: next)
        }
        return true
    }

    mutating func skipPodcastPart(_ part: PodcastPart) {
        personal.podcastPlayback = personal.podcastPlayback?.filter { $0.value.part.id != part.id }
        skippedEpisodes = (skippedEpisodes ?? []).union([part.id] + [part.catalogID].compactMap { $0 })
        if let item = part.manual { episodes.removeAll { $0.id == item.id } }
    }
}

struct PodcastPlaybackProgress: Codable {
    let part: PodcastPart
    var cursor: Double
    var skippedCommercialSeconds: Double?

    // Count only continuous forward playback. Position jumps from seeking or a player reset earn no credit.
    mutating func observe(from last: Double, to position: Double, elapsed: Double) {
        guard last.isFinite, position.isFinite, elapsed.isFinite,
              last <= cursor + 0.25, position > last, position - last <= elapsed * 1.25 + 0.25 else { return }
        cursor = min(Double(part.stop), max(cursor, position))
    }

    var finished: Bool { cursor >= Double(part.stop) - 0.25 }

    func reachedEpisodeEnd(_ duration: Double) -> Bool {
        duration.isFinite && duration > Double(part.start) && cursor + 0.5 >= duration
    }
}

extension PlanState {
    func playbackProgress(for part: PodcastPart, on day: Date) -> PodcastPlaybackProgress {
        let key = Day.key(day)
        let saved = (personal.podcastPlayback ?? [:]).filter { $0.key <= key && $0.value.part.identity == part.identity }
            .max { $0.value.cursor < $1.value.cursor }?.value
        return saved ?? PodcastPlaybackProgress(part: part, cursor: Double(part.start))
    }

    mutating func savePodcastPlayback(_ progress: PodcastPlaybackProgress, on day: Date, end: Double? = nil) {
        let key = Day.key(day)
        guard isScheduled(.podcast, on: day), !isDone(.podcast, on: day),
              podcastPart(on: day)?.identity == progress.part.identity else { return }
        let saved = playbackProgress(for: progress.part, on: day)
        guard progress.cursor >= saved.cursor else { return }
        var updated = progress
        var episodeEnded = false
        if let end, progress.reachedEpisodeEnd(end) {
            var part = progress.part
            part.duration = Int(end.rounded(.up))
            part.stop = min(part.stop, part.duration ?? part.stop)
            part.finished = true
            updated = PodcastPlaybackProgress(part: part, cursor: progress.cursor, skippedCommercialSeconds: progress.skippedCommercialSeconds)
            episodeEnded = true
        }
        if personal.podcastPlayback == nil { personal.podcastPlayback = [:] }
        personal.podcastPlayback?[key] = updated
        if progress.finished || episodeEnded { toggle(.podcast, on: day) }
    }
}
