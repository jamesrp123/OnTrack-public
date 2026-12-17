import Foundation

struct PodcastTranscriptReview {
    var commercials: [PodcastCommercial] = []
    var source: URL?
    var lastCueEnd: Double?
    var message = "No usable timed transcript found."
}

enum PodcastTranscriptLoader {
    static func review(_ episode: CatalogEpisode) async -> PodcastTranscriptReview {
        var links = (episode.transcripts ?? []).filter {
            $0.language == nil || $0.language?.lowercased().hasPrefix("en") == true
        }
        // Some publishers expose the timed file only on the episode page. Require that page to
        // name this episode, and a unique explicit transcript download, rather than crawl a show index.
        if links.isEmpty, let raw = episode.publisherLink, let url = secureURL(raw),
           let data = await fetch(url), let html = String(data: data, encoding: .utf8) {
            links = discover(in: html, page: url, title: episode.title)
        }
        var review = PodcastTranscriptReview()
        for link in links.prefix(4) {
            guard !Task.isCancelled, let url = link.secureURL, let data = await fetch(url) else { continue }
            let cues = PodcastTranscript.parse(data)
            if cues.isEmpty {
                review.source = url
                review.message = "Transcript found without usable timestamps; automatic skipping is unavailable."
                continue
            }
            review.source = url
            review.lastCueEnd = cues.last?.end
            review.commercials = PodcastTranscript.commercials(in: cues)
            review.message = review.commercials.isEmpty
                ? "Transcript checked; no clear commercial segments identified."
                : "Transcript checked; \(review.commercials.count) promotional segments can be skipped."
            return review
        }
        return review
    }

    static func discover(in html: String, page: URL, title: String) -> [PodcastTranscriptLink] {
        let plain = html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let words = PodcastCatalog.words(title).trimmingCharacters(in: .whitespaces)
        guard words.count >= 12, PodcastCatalog.words(plain).contains(words),
              let pattern = try? NSRegularExpression(pattern: #"(?is)<a\b[^>]*href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>"#) else { return [] }
        let matches = pattern.matches(in: html, range: NSRange(html.startIndex..., in: html))
        var links: [PodcastTranscriptLink] = []
        for match in matches {
            guard let range = Range(match.range(at: 1), in: html),
                  let label = Range(match.range(at: 2), in: html),
                  let url = URL(string: String(html[range]).replacingOccurrences(of: "&amp;", with: "&"), relativeTo: page)?.absoluteURL,
                  secureURL(url.absoluteString) != nil,
                  ["vtt", "srt", "json"].contains(url.pathExtension.lowercased()),
                  (String(html[label]) + url.lastPathComponent).lowercased().contains("transcript") else { continue }
            let type = url.pathExtension == "json" ? "application/json" : "text/" + url.pathExtension
            if !links.contains(where: { $0.url == url.absoluteString }) {
                links.append(.init(url: url.absoluteString, type: type))
            }
        }
        return links.count == 1 ? links : []
    }

    private static func secureURL(_ raw: String) -> URL? {
        PodcastTranscriptLink(url: raw, type: "").secureURL
    }

    private static func fetch(_ url: URL) async -> Data? {
        guard !Task.isCancelled else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("OnTrack/1.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              response.url?.scheme == "https", data.count <= 5_000_000 else { return nil }
        return data
    }
}
