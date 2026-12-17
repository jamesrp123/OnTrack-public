import Foundation

/// Topic organization, search and flagged-question review for the echo board book.
/// Chapter numbers and question counts come from `EchoBoardPlan.chapters`.
enum EchoLibrary {
    struct Group: Identifiable {
        let title: String
        let symbol: String
        let chapters: [Int]
        var id: String { title }
    }

    static let groups: [Group] = [
        .init(title: "Physics, artifacts and instrumentation", symbol: "waveform", chapters: [1, 2, 3, 4, 10, 35]),
        .init(title: "Imaging modalities", symbol: "cube.transparent", chapters: [6, 7, 9, 34]),
        .init(title: "Ventricular function and hemodynamics", symbol: "heart.text.square", chapters: [5, 8, 11, 12, 13, 14]),
        .init(title: "Valve disease and interventions", symbol: "circle.grid.cross", chapters: [15, 16, 17, 18, 19, 20, 21, 22, 23]),
        .init(title: "Myocardial, pericardial and systemic disease", symbol: "lungs", chapters: [24, 25, 26, 27, 29, 30]),
        .init(title: "Aorta, masses and congenital", symbol: "arrow.triangle.branch", chapters: [28, 31, 32, 33]),
        .init(title: "Appendix", symbol: "function", chapters: [36]),
    ]

    static func name(_ chapter: Int) -> String {
        chapter == 36 ? "Equations and formulas" :
            EchoBoardPlan.chapters.indices.contains(chapter - 1) ? EchoBoardPlan.chapters[chapter - 1].name : "Chapter \(chapter)"
    }

    static func questionCount(_ chapter: Int) -> Int {
        EchoBoardPlan.chapters.indices.contains(chapter - 1) ? EchoBoardPlan.chapters[chapter - 1].questions : 0
    }

    static func label(_ chapter: Int) -> String {
        chapter == 36 ? "Appendix" : "Ch. \(chapter)"
    }

    /// Search terms beyond the chapter title. Lowercase.
    static let keywords: [Int: [String]] = [
        1: ["transducer", "frequency", "wavelength", "resolution", "attenuation", "piezoelectric", "focus", "frame rate"],
        2: ["acoustic impedance", "reflection", "refraction", "propagation", "decibel", "intensity"],
        3: ["artifact", "reverberation", "mirror", "side lobe", "grating lobe", "shadowing", "aliasing", "range ambiguity"],
        4: ["m-mode", "mmode", "tapse", "epss", "systolic anterior motion", "sam"],
        5: ["lv mass", "volumes", "biplane", "simpson", "la volume", "rv size", "dimensions", "quantification"],
        6: ["3d", "3-d", "volume rendering", "full volume"],
        7: ["tee", "transesophageal", "intraoperative", "intraop", "probe"],
        8: ["doppler", "bernoulli", "continuity", "pisa", "stroke volume", "lvot", "vti", "qp/qs", "shunt", "pressure", "gradient", "nyquist", "cw", "pw"],
        9: ["strain", "gls", "speckle", "tdi", "tissue doppler", "e'"],
        10: ["contrast", "microbubble", "uea", "agitated saline", "bubble"],
        11: ["ejection fraction", "lvef", "systolic", "wall motion", "dp/dt", "heart failure"],
        12: ["diastolic", "filling pressure", "e/a", "e/e'", "lars", "pulmonary vein", "constriction vs restriction"],
        13: ["stress", "dobutamine", "ischemia", "viability", "exercise", "wall motion score"],
        14: ["dyssynchrony", "crt", "av optimization", "pacing", "biventricular"],
        15: ["aortic stenosis", "as", "ava", "low-flow low-gradient", "lflg", "dimensionless index", "bicuspid"],
        16: ["aortic regurgitation", "ar", "ai", "vena contracta", "pressure half-time", "holodiastolic reversal"],
        17: ["mitral regurgitation", "mr", "pisa", "eroa", "regurgitant volume", "prolapse", "flail", "carpentier"],
        18: ["mitral stenosis", "ms", "rheumatic", "wilkins", "mva", "planimetry"],
        19: ["tricuspid", "pulmonic", "tr", "pr", "ebstein", "carcinoid"],
        20: ["prosthetic", "mechanical valve", "bioprosthetic", "patient-prosthesis mismatch", "ppm", "paravalvular", "dvi"],
        21: ["endocarditis", "vegetation", "abscess", "duke", "perforation"],
        22: ["tavr", "tavi", "teer", "mitraclip", "balloon valvuloplasty", "valve-in-valve", "paravalvular leak"],
        23: ["laa", "watchman", "occluder", "pfo closure", "asd closure", "alcohol septal ablation", "tricuspid teer"],
        24: ["hcm", "hypertrophic", "dcm", "dilated", "amyloid", "noncompaction", "arvc", "takotsubo", "restrictive"],
        25: ["lvad", "impella", "ecmo", "transplant", "mcs"],
        26: ["systemic", "sarcoid", "lupus", "hypereosinophilic", "chagas", "fabry", "pregnancy", "chemotherapy", "cardio-oncology"],
        27: ["pericardial", "effusion", "tamponade", "constriction", "pericarditis"],
        28: ["aorta", "aortic dissection", "aneurysm", "coarctation", "intramural hematoma", "sinus of valsalva"],
        29: ["atrial fibrillation", "af", "afib", "la appendage", "thrombus", "cardioversion", "smoke"],
        30: ["rv", "right ventricle", "pulmonary hypertension", "pa pressure", "rvsp", "pulmonary embolism", "pe", "tapse", "mcconnell"],
        31: ["tumor", "mass", "myxoma", "fibroelastoma", "thrombus", "embolic", "pfo", "metastasis"],
        32: ["asd", "vsd", "pda", "noncyanotic", "coarctation", "sinus venosus", "bicuspid"],
        33: ["tetralogy", "tof", "transposition", "tga", "fontan", "cyanotic", "eisenmenger", "single ventricle"],
        34: ["pocus", "point of care", "focused", "lung ultrasound", "ivc", "b-lines"],
        35: ["new technologies", "ai", "artificial intelligence", "handheld", "fusion"],
        36: ["equation", "formula", "appendix", "units", "calculation"],
    ]

    struct Jump: Equatable {
        let chapter: Int
        let question: Int?
    }

    /// Reads "8.12", "8:12", "8 12", "ch 8 q 12", "c8q12", "chapter 8", "ch8". Nil when the text is not a location.
    static func jump(_ text: String) -> Jump? {
        let lowered = text.lowercased()
        let trimmed = lowered.replacingOccurrences(of: "chapter", with: " ")
            .replacingOccurrences(of: "question", with: " ")
            .replacingOccurrences(of: "ch", with: " ")
            .replacingOccurrences(of: "q", with: " ")
            .replacingOccurrences(of: "c", with: " ")
        guard trimmed.allSatisfy({ $0.isNumber || " .:#-/".contains($0) }) else { return nil }
        let numbers = trimmed.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard let chapter = numbers.first, (1...36).contains(chapter), numbers.count <= 2 else { return nil }
        // A bare number reads as a chapter.
        guard numbers.count == 2 else { return Jump(chapter: chapter, question: nil) }
        let count = questionCount(chapter)
        guard count > 0, (1...count).contains(numbers[1]) else { return Jump(chapter: chapter, question: nil) }
        return Jump(chapter: chapter, question: numbers[1])
    }

    /// Chapters matching every word of the query against title and keywords, best match first.
    static func search(_ query: String) -> [Int] {
        let text = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let words = text.split(separator: " ").map(String.init)
        // Short words ("as", "mr", "pe") must match a whole word so "as" does not match "ultrasound".
        func has(_ haystack: String, _ needle: String) -> Bool {
            guard needle.count <= 3 else { return haystack.contains(needle) }
            return haystack.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "/" }).contains { $0 == needle }
        }
        func score(_ chapter: Int) -> Int {
            let title = name(chapter).lowercased()
            let terms = (keywords[chapter] ?? []).map { $0.lowercased() }
            if has(title, text) { return 3 }
            if terms.contains(text) { return 2 }
            let all = words.allSatisfy { word in has(title, word) || terms.contains { has($0, word) } }
            return all ? 1 : 0
        }
        return (1...36).map { ($0, score($0)) }.filter { $0.1 > 0 }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map(\.0)
    }

    static func key(chapter: Int, question: Int) -> String { "c\(chapter)-q\(question)" }

    static func parse(_ key: String) -> (chapter: Int, question: Int)? {
        let parts = key.dropFirst().split(separator: "-")
        guard key.hasPrefix("c"), parts.count == 2, let chapter = Int(parts[0]),
              parts[1].hasPrefix("q"), let question = Int(parts[1].dropFirst()) else { return nil }
        return (chapter, question)
    }
}

extension PlanState {
    func echoFlagged(chapter: Int, question: Int) -> Bool {
        echoFlags?[EchoLibrary.key(chapter: chapter, question: question)] != nil
    }

    mutating func setEchoFlag(chapter: Int, question: Int, flagged: Bool, now: Date = Date()) {
        let key = EchoLibrary.key(chapter: chapter, question: question)
        var flags = echoFlags ?? [:]
        flags[key] = flagged ? (flags[key] ?? now) : nil
        echoFlags = flags
    }

    /// Flagged questions in book order.
    var echoFlagList: [(chapter: Int, question: Int, flagged: Date)] {
        (echoFlags ?? [:]).compactMap { key, date in EchoLibrary.parse(key).map { ($0.chapter, $0.question, date) } }
            .sorted { ($0.chapter, $0.question) < ($1.chapter, $1.question) }
    }

    func echoFlagCount(chapter: Int) -> Int {
        echoFlagList.filter { $0.chapter == chapter }.count
    }

    /// Completed passes for each scheduled block of a chapter.
    func echoChapterProgress(_ chapter: Int) -> (done: Int, total: Int) {
        let sessions = EchoBoardPlan.sessions.filter { $0.chapter == chapter }
        let done = sessions.filter { echoBoardCompleted?.contains($0.id) == true }.count
        return (done, sessions.count)
    }

    mutating func noteEchoOpened(chapter: Int, question: Int) {
        echoLastOpened = EchoLibrary.key(chapter: chapter, question: max(question, 0))
    }
}

/// The answer sheet for an assigned question range: James taps a letter per question while
/// answering, then sees right and wrong once he reaches the explanations.
extension PlanState {
    static func echoPickKey(pass: Int, chapter: Int, question: Int) -> String {
        "p\(pass)-" + EchoLibrary.key(chapter: chapter, question: question)
    }

    func echoPick(pass: Int, chapter: Int, question: Int) -> String? {
        echoPicks?[Self.echoPickKey(pass: pass, chapter: chapter, question: question)]
    }

    /// Tapping the current pick again clears it.
    mutating func setEchoPick(_ letter: String, pass: Int, chapter: Int, question: Int) {
        let key = Self.echoPickKey(pass: pass, chapter: chapter, question: question)
        var picks = echoPicks ?? [:]
        picks[key] = picks[key] == letter ? nil : letter
        echoPicks = picks
    }

    func echoSelfGrade(pass: Int, chapter: Int, question: Int) -> Bool? {
        echoSelfGrades?[Self.echoPickKey(pass: pass, chapter: chapter, question: question)]
    }

    mutating func setEchoSelfGrade(_ right: Bool?, pass: Int, chapter: Int, question: Int) {
        var grades = echoSelfGrades ?? [:]
        grades[Self.echoPickKey(pass: pass, chapter: chapter, question: question)] = right
        echoSelfGrades = grades
    }
}

enum EchoAnswerKey {
    static let letters = ["A", "B", "C", "D", "E"]

    private static let numbered = try! NSRegularExpression(
        pattern: #"(?:^|[^0-9A-Za-z])(\d{1,3})\s*[.):]?\s*(?:Answer|ANSWER|Correct answer|CORRECT ANSWER)\s*(?:is\s*)?[:.\-–—]?\s*\(?([A-E])(?![A-Za-z])"#)
    private static let plain = try! NSRegularExpression(
        pattern: #"(?:Answer|ANSWER)\s*[:.\-–—]\s*\(?([A-E])(?![A-Za-z])"#)

    /// Correct letters by question number, read from explanation text such as "12. Answer: C".
    /// Without numbers, "Answer: C" lines are used only when there is exactly one per question.
    static func parse(_ text: String, questions: ClosedRange<Int>) -> [Int: String] {
        let range = NSRange(text.startIndex..., in: text)
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
        var key: [Int: String] = [:]
        for match in numbered.matches(in: text, range: range) {
            guard let number = group(match, 1).flatMap(Int.init), questions.contains(number), key[number] == nil,
                  let letter = group(match, 2) else { continue }
            key[number] = letter
        }
        if key.isEmpty {
            let letters = plain.matches(in: text, range: range).compactMap { group($0, 1) }
            if letters.count == questions.count {
                for (number, letter) in zip(questions, letters) { key[number] = letter }
            }
        }
        return key
    }
}
