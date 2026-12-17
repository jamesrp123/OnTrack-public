import Foundation

struct PodcastTranscriptLink: Codable, Equatable {
    let url: String
    let type: String
    var language: String?

    var secureURL: URL? {
        guard let value = URL(string: url), value.scheme == "https", value.host != nil else { return nil }
        return value
    }
}

struct PodcastTranscriptCue: Equatable {
    let start: Double
    let end: Double
    let text: String
}

struct PodcastCommercial: Equatable {
    let start: Double
    let end: Double
    let evidence: String
}

enum PodcastTranscript {
    // Only timed, non-overlapping captions can drive a seek. Plain text never supplies guessed times.
    static func parse(_ data: Data) -> [PodcastTranscriptCue] {
        struct Document: Decodable {
            struct Segment: Decodable {
                let startTime: Double
                let endTime: Double?
                let body: String
            }
            let segments: [Segment]
        }
        let cues: [PodcastTranscriptCue]
        if let json = try? JSONDecoder().decode(Document.self, from: data) {
            cues = json.segments.compactMap { row in
                guard let end = row.endTime else { return nil }
                return .init(start: row.startTime, end: end, text: clean(row.body))
            }
        } else {
            let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
            cues = text.components(separatedBy: "\n\n").compactMap { block in
                let lines = block.components(separatedBy: "\n")
                guard let i = lines.firstIndex(where: { $0.contains(" --> ") }) else { return nil }
                let times = lines[i].components(separatedBy: " --> ")
                guard times.count == 2, let start = timestamp(times[0]),
                      let rawEnd = times[1].split(separator: " ").first,
                      let end = timestamp(String(rawEnd)) else { return nil }
                return .init(start: start, end: end, text: clean(lines.dropFirst(i + 1).joined(separator: " ")))
            }
        }
        let sorted = cues.sorted { $0.start < $1.start }
        guard !sorted.isEmpty, sorted.allSatisfy({ $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.end > $0.start && $0.end <= 86400 && !$0.text.isEmpty }) else { return [] }
        for pair in zip(sorted, sorted.dropFirst()) where pair.0.end > pair.1.start + 0.05 { return [] }
        return sorted
    }

    private static func timestamp(_ value: String) -> Double? {
        let parts = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var time = 0.0
        for (index, part) in parts.enumerated() {
            guard let number = Double(part), number.isFinite, number >= 0,
                  index == 0 || number < 60 else { return nil }
            time = time * 60 + number
        }
        return time
    }

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func commercials(in cues: [PodcastTranscriptCue]) -> [PodcastCommercial] {
        // Caption boundaries often cut sentences (or even individual words). Reassemble sentences,
        // with a short bound, without extending an ad to the next arbitrary chapter or time interval.
        var sentences: [PodcastTranscriptCue] = []
        var pending: PodcastTranscriptCue?
        for cue in cues {
            if let previous = pending, cue.start - previous.end <= 1.5, cue.end - previous.start <= 30 {
                pending = .init(start: previous.start, end: cue.end, text: previous.text + " " + cue.text)
            } else {
                if let pending { sentences.append(pending) }
                pending = cue
            }
            if cue.text.range(of: #"[.!?][\"')\]]?$"#, options: .regularExpression) != nil {
                if let pending { sentences.append(pending) }
                pending = nil
            }
        }
        if let pending { sentences.append(pending) }

        var result: [PodcastCommercial] = []
        var coveredThrough = -1.0
        for (index, sentence) in sentences.enumerated() {
            if sentence.start < coveredThrough { continue }
            let text = sentence.text.lowercased()
            // Research sponsorship, medication discussion, introductions and teaching are not ads.
            let promotion = text.range(of: #"\b(?:this (?:episode|podcast|show|segment) (?:is |was )?(?:brought to you|sponsored) by|(?:use|enter|with) (?:the |our )?(?:promo|coupon|discount) code|(?:visit|go to|head to) .{1,100}(?:percent off|% off|free trial)|(?:a word|a message) from our sponsors?)\b"#, options: .regularExpression) != nil
            let explicit = text.range(of: #"^\[?(?:advertisement|paid advertisement|commercial break|ad break)\]?[.!:]?$"#, options: .regularExpression) != nil
            guard promotion || explicit else { continue }
            // A caption containing a return to teaching is not safe to skip as a whole.
            guard !["back to the", "back to our", "return to the", "let's discuss", "let's talk", "our patient"].contains(where: text.contains) else { continue }
            // Expand only to an explicit return marker, never by assuming all the next N seconds
            // are an ad. A clinical sentence or a caption gap stops this expansion.
            var end = sentence.end
            for next in sentences.dropFirst(index + 1) {
                let words = next.text.lowercased()
                if next.start - sentence.start > 180 || next.start - end > 1.5 { break }
                let returns = words.range(of: #"^(?:\[end (?:advertisement|ad break)\]|(?:now[, ]+)?(?:let's |let us )?(?:get )?(?:back|return) to (?:the|our) (?:show|episode|discussion|podcast))"#, options: .regularExpression) != nil
                if returns { break }
                // Only an explicitly delimited block may include otherwise unclassified ad copy.
                if words.range(of: #"\b(?:our patient|randomized|hazard ratio|confidence interval|guideline recommends|trial showed|trial found)\b"#, options: .regularExpression) != nil { break }
                end = next.end
            }
            // Require the marker immediately after the proposed span before accepting expansion.
            if end > sentence.end {
                let next = sentences.first { $0.start >= end && $0.start > sentence.start }
                let words = next?.text.lowercased() ?? ""
                let marker = words.range(of: #"^(?:\[end (?:advertisement|ad break)\]|(?:now[, ]+)?(?:let's |let us )?(?:get )?(?:back|return) to (?:the|our) (?:show|episode|discussion|podcast))"#, options: .regularExpression) != nil
                if !marker || (next?.start ?? .infinity) - sentence.start > 180 || (next?.start ?? .infinity) - end > 1.5 { end = sentence.end }
            }
            coveredThrough = end
            if let last = result.last, sentence.start - last.end <= 0.25 {
                result[result.count - 1] = .init(start: last.start, end: end, evidence: last.evidence + " " + sentence.text)
            } else {
                result.append(.init(start: sentence.start, end: end, evidence: sentence.text))
            }
        }
        return result
    }
}

extension PodcastPlaybackProgress {
    // Called only after the player confirms the transcript-directed seek succeeded.
    // Arbitrary manual seeks continue to earn no progress via observe().
    mutating func skipCommercial(_ commercial: PodcastCommercial, landedAt time: Double) -> Bool {
        let target = min(commercial.end, Double(part.stop))
        guard commercial.start.isFinite, commercial.end.isFinite, time.isFinite,
              commercial.start <= cursor + 0.05, cursor < commercial.end,
              commercial.end > commercial.start, abs(time - target) <= 0.25 else { return false }
        skippedCommercialSeconds = (skippedCommercialSeconds ?? 0) + max(0, target - cursor)
        cursor = target
        return true
    }
}
