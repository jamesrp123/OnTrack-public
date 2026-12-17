import CoreGraphics
import Foundation

/// Orders a PDF section for listening: running text first (recommendation tables stay in place),
/// then each numbered figure or table, caption first. Pure so `bash Tests/run-read-aloud.sh` checks it.
enum ReadAloudLayout {
    /// One text line of the section, in reading order.
    struct Line {
        let text: String
        let size: CGFloat  // Dominant font size.
        var x: CGFloat = 0
        var width: CGFloat = 0
        var page = -1  // Zero-based page and line bounds, for highlighting while it is read.
        var rect: CGRect = .zero
    }

    private static let caption = try! NSRegularExpression(pattern: #"^\s*(FIGURE|TABLE|Figure|Table)\s+\d+[A-Za-z]?(\.|\s|$)"#)

    /// "TABLE 12", "Figure 3." at the start of a line; not "Figure 3-2" or a mid-sentence "(Table 2)".
    static func isCaption(_ s: String) -> Bool {
        caption.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// An ACC/AHA recommendation table, which belongs to the running text.
    static func startsRecommendations(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("Recommendations for") || t.hasPrefix("Recommendation for") || t.hasPrefix("COR LOE")
    }

    /// Body lines in order, and each figure or table block (caption first) in order.
    static func splitLines(_ lines: [Line]) -> (body: [Line], visuals: [[Line]]) {
        var weight: [CGFloat: Int] = [:]
        for line in lines { weight[line.size, default: 0] += line.text.count }
        let bodySize = weight.max { $0.value < $1.value }?.key ?? 0
        guard bodySize > 0 else { return (lines, []) }  // No font sizes (plain page text): keep the order.
        func isBody(_ line: Line) -> Bool { abs(line.size - bodySize) < 0.15 }
        var body: [Line] = [], visuals: [[Line]] = []
        var i = 0
        while i < lines.count {
            guard isCaption(lines[i].text) else { body.append(lines[i]); i += 1; continue }
            var block = [lines[i]], small = 0
            i += 1
            while i < lines.count {
                let line = lines[i]
                if isCaption(line.text) || (block.count > 2 && startsRecommendations(line.text)) { break }
                // Running text resumes with justified body-size lines.
                if isBody(line), small > 0 || block.count >= 3, isProse(lines, from: i) { break }
                if !isBody(line) { small += 1 }
                block.append(line)
                i += 1
            }
            visuals.append(block)
        }
        return (body, visuals)
    }

    static func split(_ lines: [Line]) -> (body: [String], visuals: [[String]]) {
        let (body, visuals) = splitLines(lines)
        return (body.map(\.text), visuals.map { $0.map(\.text) })
    }

    /// At least 4 of the next 6 lines share a left edge and fill the column measure at one font size.
    static func isProse(_ lines: [Line], from i: Int) -> Bool {
        let size = lines[i].size
        let window = lines[i..<min(lines.count, i + 6)]
        guard window.count >= 4 else { return window.allSatisfy { abs($0.size - size) < 0.15 } }
        let measure = window.map(\.width).max() ?? 0
        let full = window.filter { abs($0.size - size) < 0.15 && $0.width > measure * 0.9 && measure > 120 }
        guard full.count >= 4, let x = full.first?.x else { return false }
        return full.filter { abs($0.x - x) < 12 }.count >= 4
    }

    /// Body, then "Figures and tables.", then each block.
    static func ordered(_ lines: [Line]) -> String { orderedLines(lines).text }

    /// The spoken text and its source lines in spoken order (the divider has no line).
    static func orderedLines(_ lines: [Line]) -> (text: String, lines: [Line]) {
        let (body, visuals) = splitLines(lines)
        guard !visuals.isEmpty else { return (body.map(\.text).joined(separator: "\n"), body) }
        let text = (body.map(\.text) + ["", "Figures and tables.", ""] + visuals.map { $0.map(\.text).joined(separator: "\n") + "\n" })
            .joined(separator: "\n")
        return (text, body + visuals.flatMap { $0 })
    }

    /// Where `heading` begins in `text`, ignoring whitespace and line breaks inside it.
    static func find(_ heading: String, in text: String) -> String.Index? {
        let key = Array(heading.filter { !$0.isWhitespace }.prefix(24))
        guard key.count >= 3 else { return nil }
        var start = text.startIndex
        while let first = text[start...].firstIndex(of: key[0]) {
            var j = first, k = 0
            while j < text.endIndex, k < key.count {
                let c = text[j]
                if c.isWhitespace { j = text.index(after: j); continue }
                if c != key[k] { break }
                j = text.index(after: j); k += 1
            }
            if k == key.count { return first }
            start = text.index(after: first)
        }
        return nil
    }
}

/// What read aloud speaks, with the PDF lines it came from (empty for web pages and abstracts).
struct ReadAloudContent {
    let text: String
    var lines: [ReadAloudLayout.Line] = []
}

/// Finds which source lines each spoken sentence came from, so the reader can highlight it.
/// Compares letters only, so removed citation numbers, joined hyphens and spacing do not matter.
enum ReadAloudAlign {
    static func letters(_ s: String) -> [UInt8] {
        var out: [UInt8] = []
        for u in s.lowercased().unicodeScalars where u.value >= 97 && u.value <= 122 { out.append(UInt8(u.value)) }
        return out
    }

    /// For each sentence, the first and last source line, or nil when it is not in the lines
    /// (a spoken divider, or text the cleanup rewrote).
    static func spans(sentences: [String], lines: [String]) -> [ClosedRange<Int>?] {
        var source: [UInt8] = [], owner: [Int] = []
        for (index, line) in lines.enumerated() {
            let l = letters(line)
            source += l
            owner += Array(repeating: index, count: l.count)
        }
        var cursor = 0
        return sentences.map { sentence in
            let s = letters(sentence)
            guard s.count >= 4, !source.isEmpty else { return nil }
            let k = min(16, s.count)
            guard let first = search(Array(s.prefix(k)), in: source, from: cursor, limit: cursor + 4000 + s.count * 2) else { return nil }
            var end = min(source.count - 1, first + s.count - 1)
            if s.count > k, let last = search(Array(s.suffix(k)), in: source, from: first + max(1, s.count / 2),
                                               limit: first + s.count * 2 + 200) {
                end = last + k - 1
            }
            cursor = end + 1
            return owner[first]...owner[end]
        }
    }

    private static func search(_ needle: [UInt8], in hay: [UInt8], from: Int, limit: Int) -> Int? {
        let upper = min(hay.count - needle.count, limit)
        guard !needle.isEmpty, from <= upper else { return nil }
        var i = max(0, from)
        while i <= upper {
            if hay[i] == needle[0] {
                var j = 1
                while j < needle.count && hay[i + j] == needle[j] { j += 1 }
                if j == needle.count { return i }
            }
            i += 1
        }
        return nil
    }
}
