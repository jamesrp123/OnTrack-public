import Foundation

/// Turns PDF, web and abstract text into short, speakable passages for read aloud.
/// Pure Foundation so it can be checked with `bash Tests/run-read-aloud.sh`.
enum ReadAloudText {
    /// Joins PDF lines, drops running heads and page furniture, and stops at a References heading.
    static func cleanPDF(_ raw: String) -> String {
        var text = ""
        for line in raw.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }; continue }
            let lower = t.lowercased()
            if lower == "references" || lower == "reference list" { break }
            if isPageFurniture(t) { continue }
            if text.isEmpty || text.hasSuffix("\n") {
                text += t
            } else if text.hasSuffix("-"), text.dropLast().last?.isLowercase == true, t.first?.isLowercase == true {
                text.removeLast()  // Rejoin a word hyphenated across a line break.
                text += t
            } else {
                text += " " + t
            }
        }
        return speakable(text)
    }

    static func isPageFurniture(_ line: String) -> Bool {
        let lower = line.lowercased()
        if line.range(of: #"^[eE]?\d{1,4}$"#, options: .regularExpression) != nil { return true }
        if lower.contains("downloaded from") || lower.hasPrefix("http") || lower.contains("doi.org/") || lower.hasPrefix("doi:") { return true }
        if lower.contains("©") || lower.hasPrefix("copyright") { return true }
        if line.count < 140, line.range(of: #"^(Circulation|J Am Coll Cardiol|JACC|Eur Heart J|European Heart Journal|Journal of the American)\b.*(19|20)\d\d"#,
                                        options: .regularExpression) != nil { return true }
        return false
    }

    /// Removes reference markers and expands a few symbols that speech engines read poorly.
    static func speakable(_ text: String) -> String {
        var s = text
        let replacements: [(String, String)] = [
            // Data-supplement references: (S5.4.1-1—S5.4.1-7), (S3.1-12, S3.1-13), bare S6.8-1.
            (#"\s?\(\s?S\d+(?:\.\d+)*-\d+(?:\s?[,–\-—;]\s?(?:S\d+(?:\.\d+)*-)?\d+)*\s?\)"#, ""),
            (#"(?<![\w.])S\d+(?:\.\d+)*-\d+(?:\s?[,–\-—]\s?(?:S\d+(?:\.\d+)*-)?\d+)*"#, ""),
            (#"\s?\[\d{1,3}(?:\s?[,–\-—]\s?\d{1,3})*\]"#, ""),                  // [12], [3,4], [5–9]
            // IBCC cites bare PubMed IDs: (11979336), (21996380, 21144988), (PMID 23509136).
            (#"\s?\((?:PMID:?\s?)?\d{6,9}(?:\s?[,;]\s?(?:PMID:?\s?)?\d{6,9})*\)"#, ""),
            (#"\s?\(\d{1,3}(?:\s?[,–\-—]\s?\d{1,3})*\)"#, ""),                  // (227,228), (1-4), (39)
            (#"(?<=[A-Za-z\)\]][\.,;:\)])\d{1,3}(?:[,–\-]\d{1,3})*(?=\s|$)"#, ""), // trials.12,13 and (Table 6).1-6
            (#"(?<=[a-z])\d{1,3}(?:[,–\-]\d{1,3})+(?=[\s\.,;:]|$)"#, ""),       // trials12,13
            (#"(?<=[a-z]{4})\d{1,3}(?=[\s\.,;:]|$)"#, ""),                       // smoking9 (lowercase words only)
            (#"\be\.g\.,?"#, "for example,"),
            (#"\bi\.e\.,?"#, "that is,"),
            (#"\bvs\.?(?=\s)"#, "versus"),
            ("≥", " greater than or equal to "),
            ("≤", " less than or equal to "),
            ("±", " plus or minus "),
            (#"[ \t]+"#, " "),
            (#" (?=[\.,;:])"#, ""),
            (#"(?<!\.)\.\.(?!\.)"#, "."),                                         // "patients.(123456)." -> "patients."
        ]
        for (pattern, value) in replacements {
            s = s.replacingOccurrences(of: pattern, with: value, options: .regularExpression)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Plain text from a web page, from an anchor (the URL fragment) to the next reading's anchor.
    static func fromHTML(_ html: String, fragment: String?, stopFragment: String?) -> String {
        let page = html as NSString
        var start = 0
        if let fragment, let at = anchor(fragment, in: page, after: 0) {
            start = at
        } else {
            for marker in ["class=\"entry-content", "<article", "<main", "<body"] {
                let r = page.range(of: marker)
                if r.location != NSNotFound { start = tagStart(before: r.location, in: page); break }
            }
        }
        var end = page.length
        if let stopFragment, let at = anchor(stopFragment, in: page, after: start + 1) {
            end = at
        } else {
            for marker in ["id=\"comments\"", "</article>", "class=\"sharedaddy", "<footer"] {
                let r = page.range(of: marker, range: NSRange(location: start, length: page.length - start))
                if r.location != NSNotFound { end = min(end, r.location) }
            }
        }
        // IBCC chapters close with Questions & discussion, the emoji legend and the reference list.
        for anchorName in ["Questions_&amp;_discussion", "Questions_&_discussion", "Guide_to_emoji_hyperlinks"] {
            if let at = anchor(anchorName, in: page, after: start + 1, caseInsensitive: true) { end = min(end, at) }
        }
        for marker in ["id=\"abt-bibliography\"", "class=\"abt-bibliography"] {
            let r = page.range(of: marker, range: NSRange(location: start, length: max(0, end - start)))
            if r.location != NSNotFound { end = min(end, tagStart(before: r.location, in: page)) }
        }
        guard end > start else { return "" }
        var s = page.substring(with: NSRange(location: start, length: end - start))
        let steps: [(String, String)] = [
            (#"<!--[\s\S]*?-->"#, ""),
            (#"<(script|style|noscript|svg|figure|sup|button|nav)\b[\s\S]*?</\1>"#, ""),
            (#"<a\b[^>]*>\s*\(back to contents\)\s*</a>"#, ""),
            (#"<(br|hr)\b[^>]*>"#, "\n"),
            (#"<li\b[^>]*>"#, "\n"),
            (#"</(p|div|li|h[1-6]|tr|td|th|ul|ol|blockquote|section|dt|dd|caption)>"#, "\n"),
            (#"<[^>]+>"#, ""),
        ]
        for (pattern, value) in steps {
            s = s.replacingOccurrences(of: pattern, with: value, options: [.regularExpression, .caseInsensitive])
        }
        s = spokenSymbols(decodeEntities(s))
        let lines = s.components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.contains { $0.isLetter || $0.isNumber } }
            .map { line in line.last.map { ".!?:;".contains($0) } == true ? line : line + "." }
        return speakable(lines.joined(separator: "\n"))
    }

    /// The start of the tag that carries `id="fragment"` (or `name=`), searching from `after`.
    /// Tolerates `id ="…"` spacing and `&` written as `&amp;` (IBCC writes both).
    static func anchor(_ fragment: String, in page: NSString, after: Int, caseInsensitive: Bool = false) -> Int? {
        guard after < page.length else { return nil }
        let decoded = fragment.removingPercentEncoding ?? fragment
        var names = [fragment, decoded, decoded.replacingOccurrences(of: "&", with: "&amp;")]
        names = names.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        for name in names {
            let pattern = #"\b(?:id|name)\s*=\s*["']"# + NSRegularExpression.escapedPattern(for: name) + #"["']"#
            guard let regex = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else { continue }
            if let match = regex.firstMatch(in: page as String, range: NSRange(location: after, length: page.length - after)) {
                return tagStart(before: match.range.location, in: page)
            }
        }
        return nil
    }

    /// IBCC marks bullets with ⚠️, 💡 and 🔑 and links with other emoji; speak the first three, drop the rest.
    static func spokenSymbols(_ text: String) -> String {
        var s = text
        for (symbol, words) in [("⚠", "Warning: "), ("💡", "Tip: "), ("🔑", "Key point: ")] {
            s = s.replacingOccurrences(of: symbol + "\u{FE0F}", with: words).replacingOccurrences(of: symbol, with: words)
        }
        var out = String.UnicodeScalarView()
        for scalar in s.unicodeScalars {
            let v = scalar.value
            let pictograph = (0x1F000...0x1FAFF).contains(v) || (0x2600...0x27BF).contains(v) || (0x2B00...0x2BFF).contains(v)
                || v == 0xFE0F || v == 0x200D || (0x1F3FB...0x1F3FF).contains(v)
            if !pictograph { out.append(scalar) }
        }
        return String(out)
    }

    private static func tagStart(before index: Int, in page: NSString) -> Int {
        let r = page.range(of: "<", options: .backwards, range: NSRange(location: 0, length: index))
        return r.location == NSNotFound ? index : r.location
    }

    static func decodeEntities(_ text: String) -> String {
        let named: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—",
            "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "hellip": "…", "ge": "≥", "le": "≤",
            "plusmn": "±", "deg": "°", "times": "×", "micro": "µ", "rarr": "→", "uarr": "↑", "darr": "↓",
        ]
        guard let regex = try? NSRegularExpression(pattern: #"&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);"#) else { return text }
        let ns = text as NSString
        var out = ""
        var cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let body = ns.substring(with: match.range(at: 1))
            var value: String?
            if body.hasPrefix("#x") || body.hasPrefix("#X") {
                value = UInt32(body.dropFirst(2), radix: 16).flatMap { Unicode.Scalar($0) }.map { String(Character($0)) }
            } else if body.hasPrefix("#") {
                value = UInt32(body.dropFirst()).flatMap { Unicode.Scalar($0) }.map { String(Character($0)) }
            } else {
                value = named[body.lowercased()]
            }
            out += value ?? ns.substring(with: match.range)
            cursor = match.range.location + match.range.length
        }
        out += ns.substring(from: cursor)
        return out
    }

    /// Auto check-off needs about 85% of the passages heard through (skipped ones do not count).
    static func heardEnough(heard: Int, of total: Int) -> Bool {
        total > 0 && Double(heard) >= (Double(total) * 0.85).rounded(.up) - 0.0001
    }

    /// Sentence ranges of a passage, as the speech engine and the highlight both see them.
    static func sentences(_ passage: String) -> [NSRange] {
        let ns = passage as NSString
        var out: [NSRange] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .bySentences) { _, range, _, _ in
            out.append(range)
        }
        return out.isEmpty && ns.length > 0 ? [NSRange(location: 0, length: ns.length)] : out
    }

    /// The word of `display` at the same relative place as `offset` within `spoken`, used to show the
    /// spoken word in the original text when respellings change its length.
    static func word(in display: String, matching offset: Int, of spokenLength: Int) -> NSRange? {
        let ns = display as NSString
        guard ns.length > 0, spokenLength > 0 else { return nil }
        let target = min(ns.length - 1, Int(Double(offset) / Double(spokenLength) * Double(ns.length)))
        var found: NSRange?
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byWords) { _, range, _, stop in
            if NSMaxRange(range) > target { found = range; stop.pointee = true }
        }
        return found
    }

    /// Passages of a few sentences, so skip back and forward move by about 15 seconds.
    static func chunks(_ text: String, target: Int = 320) -> [String] {
        var result: [String] = []
        for paragraph in text.components(separatedBy: "\n") {
            let p = paragraph.trimmingCharacters(in: .whitespaces)
            guard !p.isEmpty else { continue }
            var current = ""
            (p as NSString).enumerateSubstrings(in: NSRange(location: 0, length: (p as NSString).length),
                                                options: .bySentences) { sentence, _, _, _ in
                guard let sentence = sentence?.trimmingCharacters(in: .whitespaces), !sentence.isEmpty else { return }
                current += current.isEmpty ? sentence : " " + sentence
                if current.count >= target { result.append(current); current = "" }
            }
            if !current.isEmpty {
                // Fold a short heading or list line into the passage before it.
                if current.count < 80, let last = result.last, last.count < target {
                    result[result.count - 1] = last + " " + current
                } else {
                    result.append(current)
                }
            }
        }
        return result
    }

    /// Title and abstract from a PubMed efetch XML record.
    static func pubMedAbstract(_ data: Data) -> String? {
        let parser = XMLParser(data: data)
        let reader = PubMedAbstractReader()
        parser.delegate = reader
        guard parser.parse(), !reader.sections.isEmpty else { return nil }
        var parts = [reader.title.trimmingCharacters(in: .whitespacesAndNewlines)]
        for section in reader.sections {
            let body = section.text.trimmingCharacters(in: .whitespacesAndNewlines)
            parts.append(section.label.map { "\($0.capitalized). \(body)" } ?? body)
        }
        return speakable(parts.filter { !$0.isEmpty }.joined(separator: "\n"))
    }
}

private final class PubMedAbstractReader: NSObject, XMLParserDelegate {
    var title = ""
    var sections: [(label: String?, text: String)] = []
    private var element: String?
    private var label: String?
    private var buffer = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        guard element == nil else { return }
        if (name == "ArticleTitle" && title.isEmpty) || name == "AbstractText" {
            element = name
            label = attributes["Label"]
            buffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if element != nil { buffer += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard name == element else { return }
        if name == "ArticleTitle" { title = buffer } else { sections.append((label, buffer)) }
        element = nil
    }
}
