import Foundation

final class EpisodeFeedParser: NSObject, XMLParserDelegate {
    private let show: String
    private var path: [String] = []
    private var transcripts: [PodcastTranscriptLink] = []
    private var fields: [String:String] = [:]
    private(set) var episodes: [CatalogEpisode] = []
    private let formatters: [DateFormatter] = ["EEE, dd MMM yyyy HH:mm:ss Z", "dd MMM yyyy HH:mm:ss Z"].map {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = $0
        return formatter
    }
    init(show: String) { self.show = show }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String:String]) {
        path.append(elementName)
        if elementName == "item" { fields = [:]; transcripts = [] }
        if path.dropLast().last == "item", elementName.hasSuffix(":transcript"),
           let url = attributeDict["url"], let type = attributeDict["type"] {
            transcripts.append(.init(url: url, type: type, language: attributeDict["language"]))
        }
        if path.dropLast().last == "item", elementName == "enclosure",
           let url = attributeDict["url"], attributeDict["type"]?.hasPrefix("video/") != true {
            fields["audioURL"] = url
        }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard path.dropLast().last == "item", let field = path.last,
              ["link", "guid", "title", "pubDate", "itunes:episodeType", "itunes:episode", "itunes:duration", "description", "itunes:summary"].contains(field) else { return }
        if field == "description" || field == "itunes:summary" {
            let space = max(0, 1800 - (fields[field]?.count ?? 0))
            fields[field, default: ""] += string.prefix(space)
        } else { fields[field, default: ""] += string }
    }
    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        defer { path.removeLast() }
        guard elementName == "item" else { return }
        let values = fields.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let guid = values["guid"], !guid.isEmpty, let title = values["title"], !title.isEmpty,
              let stamp = values["pubDate"], let date = formatters.lazy.compactMap({ $0.date(from: stamp) }).first
              ?? ISO8601DateFormatter().date(from: stamp) else { return }
        let trailer = values["itunes:episodeType"]?.lowercased() == "trailer" || values["itunes:episode"] == "0"
        episodes.append(CatalogEpisode(show: show, guid: guid, published: Day.key(date), title: title,
                                       played: false, lastPlayed: nil, topics: PodcastCatalog.feedTags(title: title, summary: values["itunes:summary"] ?? values["description"], show: show),
                                       isTrailer: trailer ? true : nil, publisherLink: values["link"], durationSeconds: Self.duration(values["itunes:duration"]), audioURL: values["audioURL"], transcripts: transcripts))
    }

    static func duration(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        let fields = raw.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(fields.count) else { return nil }
        var seconds = 0
        for (index, field) in fields.enumerated() {
            guard field.allSatisfy(\.isNumber), let value = Int(field), value < 86400,
                  index == 0 || value < 60 else { return nil }
            seconds = seconds * 60 + value
        }
        return (1..<86400).contains(seconds) ? seconds : nil
    }

    static func read(_ feed: ShowFeed) async -> [CatalogEpisode] {
        guard let url = URL(string: feed.feed),
              let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 12)),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return [] }
        let reader = EpisodeFeedParser(show: feed.name)
        let parser = XMLParser(data: data)
        parser.delegate = reader
        return parser.parse() ? reader.episodes : []
    }
}

extension Store {
    @MainActor func refreshFeeds() async {
        let key = Day.key(Date())
        let owner = state.owner ?? .james
        guard state.feedAttemptDay != key || state.feedAudioRequested != true else { return }
        var claimed = false
        edit {
            if ($0.owner ?? .james) == owner, $0.feedAttemptDay != key || $0.feedAudioRequested != true {
                $0.feedAttemptDay = key
                $0.feedEpisodeLinksRequested = true
                $0.feedAudioRequested = true
                claimed = true
            }
        }
        guard claimed, state.feedAttemptDay == key else { return }
        let items = await withTaskGroup(of: [CatalogEpisode].self) { group in
            for feed in PodcastCatalog.feeds(for: owner) { group.addTask { await EpisodeFeedParser.read(feed) } }
            var collected: [CatalogEpisode] = []
            for await rows in group { collected += rows }
            return collected
        }
        if !items.isEmpty { edit { if ($0.owner ?? .james) == owner { $0.mergeFeed(items) } } }
    }
}
