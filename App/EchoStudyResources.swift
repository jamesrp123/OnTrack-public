import PDFKit
import SwiftUI
import Vision

/// Page numbers refer to single columns captured from James’s copy of the book.
struct EchoStudyResource: Decodable {
    struct Bookmark: Decodable {
        let page: Int
        let top: CGFloat
        let number: Int
    }
    let questions: [Bookmark]
    let explanations: [Bookmark]

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EchoReview", isDirectory: true)
    }

    static func load(chapter: Int) -> EchoStudyResource? {
        let url = directory.appendingPathComponent("chapter-\(chapter).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func bookmark(for question: Int, answers: Bool) -> Bookmark? {
        (answers ? explanations : questions).last { $0.number <= question }
    }
}

struct EchoStudyLinks: View {
    @EnvironmentObject private var store: Store
    let session: EchoBoardSession
    let resource: EchoStudyResource?
    let pdf: URL

    init(session: EchoBoardSession) {
        self.session = session
        resource = EchoStudyResource.load(chapter: session.chapter)
        pdf = EchoStudyResource.directory.appendingPathComponent("chapter-\(session.chapter).pdf")
    }

    var canOpenPages: Bool { resource != nil && FileManager.default.fileExists(atPath: pdf.path) }

    @ViewBuilder func questionReader(answers: Bool = false) -> some View {
        if let resource, canOpenPages {
            EchoSourceReader(session: session, resource: resource, pdf: pdf, answers: answers)
        } else {
            Text("The recorded pages are unavailable on this device.")
        }
    }

    /// Today's entry point: one question at a time for a question set, the appendix pages otherwise.
    @ViewBuilder func studyView(answers: Bool = false) -> some View {
        if let resource, canOpenPages, session.firstQuestion > 0 {
            EchoQuizView(session: session, resource: resource, pdf: pdf)
        } else {
            questionReader(answers: answers)
        }
    }

    var body: some View {
        if let resource, canOpenPages {
            if session.firstQuestion == 0 {
                sourceLink("Open formula appendix", resource: resource, answers: false)
            } else {
                NavigationLink {
                    EchoQuizView(session: session, resource: resource, pdf: pdf)
                } label: {
                    VStack(alignment: .leading) {
                        Label("Quiz · one question at a time", systemImage: "questionmark.bubble")
                        Text("Tap an answer to see right or wrong and the explanation, then Next")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                sourceLink("Questions \(session.questionRange), answers right after", resource: resource, answers: false)
                sourceLink("Go straight to the answers", resource: resource, answers: true)
            }
        }
        if let deck = EchoAnkiDeck.forChapter(session.chapter), let url = EchoAnkiDeck.searchURL(deck.path) {
            Link("Find \(deck.title) cards in Anki", destination: url)
        }
    }

    private func sourceLink(_ title: String, resource: EchoStudyResource, answers: Bool) -> some View {
        let anchor = resource.bookmark(for: session.firstQuestion, answers: answers)
        let step = session.firstQuestion == 0 ? "formulas" : answers ? "explanations" : "questions"
        let done = store.state.echoStepDone(step, session: session)
        return NavigationLink {
            EchoSourceReader(session: session, resource: resource, pdf: pdf, answers: answers)
        } label: {
            VStack(alignment: .leading) {
                Label(title, systemImage: done ? "checkmark.circle.fill" : "circle")
                if anchor?.number != session.firstQuestion {
                    Text(anchor.map { "Opens at \(answers ? "answer" : "question") \($0.number)" } ?? "Opens at the start of the chapter")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

}

/// The assigned segment as one continuous document: its question pages, an “Answers” divider,
/// then the explanation pages for the same questions. Pages are cropped at the bookmarks so the
/// segment neither starts mid-way through the previous question nor runs into the next one.
struct EchoSegmentBook {
    let url: URL
    let answersPage: Int  // One-based page of the divider in the composite.
    /// Zero-based chapter page -> zero-based composite page, per part, so the spoken line can be tinted.
    let questionPages: [Int: Int]
    let answerPages: [Int: Int]
    /// The book's answer letter per question, read from the explanation text. Missing when not found.
    /// Filled from the text layer here and then by `readKey` after the reader is showing.
    var key: [Int: String]

    func page(forSource index: Int, answers: Bool) -> Int? { (answers ? answerPages : questionPages)[index] }

    var questionsLocation: GuidelinePDFLocation { .init(page: 1, heading: [0, 0, 1, 0.03]) }
    var answersLocation: GuidelinePDFLocation { .init(page: answersPage, heading: [0, 0, 1, 0.03]) }

    private struct Mark {
        let page: Int  // One-based page in the chapter PDF.
        let top: CGFloat
    }

    /// Where the segment's questions and explanations start and stop in the chapter PDF.
    /// Questions stop at the next question's bookmark, or at the first explanation when the segment ends the chapter.
    /// Explanations stop at the next explanation's bookmark, or at the end of the chapter.
    static func bounds(session: EchoBoardSession, resource: EchoStudyResource)
        -> (questions: (start: EchoStudyResource.Bookmark?, stop: EchoStudyResource.Bookmark?),
            explanations: (start: EchoStudyResource.Bookmark, stop: EchoStudyResource.Bookmark?))? {
        guard session.firstQuestion > 0,
              let answerStart = resource.bookmark(for: session.firstQuestion, answers: true) ?? resource.explanations.first
        else { return nil }
        let questionStart = resource.bookmark(for: session.firstQuestion, answers: false)
        let questionStop = resource.questions.first { $0.number > session.lastQuestion } ?? resource.explanations.first
        let answerStop = resource.explanations.first { $0.number > session.lastQuestion }
        return (questions: (start: questionStart, stop: questionStop), explanations: (start: answerStart, stop: answerStop))
    }

    static func build(session: EchoBoardSession, resource: EchoStudyResource, pdf: URL) -> EchoSegmentBook? {
        guard let parts = bounds(session: session, resource: resource), let source = PDFDocument(url: pdf) else { return nil }
        let mark = { (bookmark: EchoStudyResource.Bookmark?) in bookmark.map { Mark(page: $0.page, top: $0.top) } }
        let book = PDFDocument()
        let questionPages = append(from: mark(parts.questions.start) ?? Mark(page: 1, top: 0), to: mark(parts.questions.stop),
                                   source: source, into: book)
        let questionCount = book.pageCount
        guard questionCount > 0 else { return nil }
        let width = book.page(at: 0)?.bounds(for: .cropBox).width ?? 400
        let banner = divider("Answers · Questions \(session.questionRange)", width: width)  // Kept alive until written.
        if let page = banner?.page(at: 0) { book.insert(page, at: book.pageCount) }
        let answersPage = book.pageCount
        let answerPages = append(from: Mark(page: parts.explanations.start.page, top: parts.explanations.start.top),
                                 to: mark(parts.explanations.stop), source: source, into: book)
        guard book.pageCount > answersPage else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-segment-\(session.chapter)-\(session.firstQuestion)-\(session.lastQuestion).pdf")
        try? FileManager.default.removeItem(at: url)
        guard book.write(to: url) else { return nil }
        let questions = session.firstQuestion...session.lastQuestion
        let explanations = answerPages.keys.sorted().compactMap { book.page(at: answerPages[$0]!)?.string }.joined(separator: "\n")
        let key = EchoAnswerKey.parse(explanations, questions: questions)
        return .init(url: url, answersPage: questionCount + 1, questionPages: questionPages, answerPages: answerPages, key: key)
    }

    /// Letters the text layer did not give. The chapter PDFs are page images with no text layer,
    /// so each "12. Answer: C." line under an explanation bookmark is read with on-device text recognition.
    /// Slow on first use (the recognizer loads), so it runs after the reader is showing.
    static func readKey(session: EchoBoardSession, resource: EchoStudyResource, pdf: URL, known: [Int: String]) -> [Int: String] {
        let questions = session.firstQuestion...session.lastQuestion
        guard session.firstQuestion > 0, known.count < questions.count, let source = PDFDocument(url: pdf) else { return [:] }
        let lines = resource.explanations.filter { questions.contains($0.number) && known[$0.number] == nil }.compactMap { mark in
            source.page(at: mark.page - 1).flatMap { answerLine(on: $0, at: gapLine(on: $0, near: mark.top)) }
        }
        return EchoAnswerKey.parse(lines.joined(separator: "\n"), questions: questions).filter { known[$0.key] == nil }
    }

    /// Copies pages from `start` up to (not including) `stop`, cropping the first and last page at the bookmark lines.
    /// Returns where each copied chapter page landed in the composite.
    @discardableResult
    private static func append(from start: Mark, to stop: Mark?, source: PDFDocument, into book: PDFDocument) -> [Int: Int] {
        var placed: [Int: Int] = [:]
        let first = start.page - 1
        let last = min(source.pageCount - 1, stop.map { $0.page - 1 } ?? source.pageCount - 1)
        guard first >= 0, first <= last else { return placed }
        for index in first...last {
            guard let page = source.page(at: index), let copy = page.copy() as? PDFPage else { continue }
            let top = index == first ? gapLine(on: page, near: start.top) : 0
            let bottom = stop.map { index == $0.page - 1 ? gapLine(on: page, near: $0.top) : 1 } ?? 1
            guard bottom - top > 0.01 else { continue }
            let box = page.bounds(for: .cropBox)
            copy.setBounds(CGRect(x: box.minX, y: box.maxY - bottom * box.height,
                                  width: box.width, height: (bottom - top) * box.height), for: .cropBox)
            placed[index] = book.pageCount
            book.insert(copy, at: book.pageCount)
        }
        return placed
    }

    /// The middle of the blank gap at a bookmark line, as a fraction of the crop box from the top.
    /// Bookmarks sit at the bottom of the previous line, so a fixed offset would cut through its last line.
    static func gapLine(on page: PDFPage, near top: CGFloat) -> CGFloat {
        guard top > 0.005, top < 0.995 else { return top }
        let box = page.bounds(for: .cropBox)
        let width = 600, height = max(1, Int(CGFloat(width) * box.height / max(box.width, 1)))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return top }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / box.width, y: CGFloat(height) / box.height)
        context.translateBy(x: -box.minX, y: -box.minY)
        page.draw(with: .cropBox, to: context)
        // Rows run from the top of the page down; a row is blank with at most two dark pixels.
        func blank(_ row: Int) -> Bool {
            var ink = 0
            for x in (width / 20)..<(width - width / 20) where pixels[row * width + x] < 110 {
                ink += 1
                if ink > 2 { return false }
            }
            return true
        }
        let from = max(0, Int((top - 0.006) * CGFloat(height))), to = min(height - 1, Int((top + 0.025) * CGFloat(height)))
        guard from < to else { return top }
        var row = from
        while row <= to {
            guard blank(row) else { row += 1; continue }
            var end = row
            while end + 1 < height, blank(end + 1) { end += 1 }
            if end - row >= 2 { return CGFloat(row + end) / 2 / CGFloat(height) }
            row = end + 1
        }
        return top
    }

    /// The first printed line below `top`, read with on-device text recognition.
    /// The strip holds a few lines inside a white margin: Vision often finds nothing in a tight one-line crop.
    static func answerLine(on page: PDFPage, at top: CGFloat) -> String? {
        let box = page.bounds(for: .cropBox), strip: CGFloat = 0.08, margin = 48
        let width = 1200, height = max(8, Int(CGFloat(width) * box.height * min(strip, 1 - top) / box.width))
        guard let context = CGContext(data: nil, width: width + 2 * margin, height: height + 2 * margin, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width + 2 * margin, height: height + 2 * margin))
        context.clip(to: CGRect(x: margin, y: margin, width: width, height: height))
        context.translateBy(x: CGFloat(margin), y: CGFloat(margin))
        let scale = CGFloat(width) / box.width
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -(box.maxY - min(1, top + strip) * box.height))
        page.draw(with: .cropBox, to: context)
        guard let image = context.makeImage() else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).max { $0.boundingBox.maxY < $1.boundingBox.maxY }?.topCandidates(1).first?.string
    }

    /// A short banner page between the questions and their explanations.
    private static func divider(_ title: String, width: CGFloat) -> PDFDocument? {
        let size = CGSize(width: width, height: max(48, width * 0.16))
        let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { context in
            context.beginPage()
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.systemIndigo.setFill()
            context.fill(CGRect(x: 0, y: size.height - 3, width: size.width, height: 3))
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let text = NSAttributedString(string: title, attributes: [
                .font: UIFont.systemFont(ofSize: max(12, width * 0.05), weight: .semibold),
                .foregroundColor: UIColor.systemIndigo, .paragraphStyle: style])
            let height = text.boundingRect(with: size, options: .usesLineFragmentOrigin, context: nil).height
            text.draw(in: CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height))
        }
        return PDFDocument(data: data)
    }
}

private struct EchoSourceReader: View {
    @EnvironmentObject private var store: Store
    let session: EchoBoardSession
    let resource: EchoStudyResource
    let pdf: URL
    @ViewState var answers: Bool
    @ViewState private var book: EchoSegmentBook?
    @ViewState private var built = false
    @ViewState private var readingKey = false
    @ViewState private var sheetOpen = false

    var body: some View {
        let step = session.firstQuestion == 0 ? "formulas" : answers ? "explanations" : "questions"
        let done = store.state.echoStepDone(step, session: session)
        let anchor = resource.bookmark(for: session.firstQuestion, answers: answers)
        let top = anchor?.top ?? 0
        let location = GuidelinePDFLocation(page: anchor?.page ?? 1,
                                            heading: [0, top, 1, min(1, top + 0.03)])
        Group {
            if let book {
                // Questions, then the answers to the same questions, in one scroll.
                SectionPDFView(url: book.url, location: answers ? book.answersLocation : book.questionsLocation,
                               returnToSection: 0, readAloudKey: "echo:\(session.id):\(answers)",
                               highlightPage: { [answers] in book.page(forSource: $0, answers: answers) })
                    .id(answers)
            } else if built || session.firstQuestion == 0 {
                SectionPDFView(url: pdf, location: location, returnToSection: 0, readAloudKey: "echo:\(session.id):\(answers)")
                    .id(answers)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            guard session.firstQuestion > 0, !built else { return }
            let session = session, resource = resource, pdf = pdf
            book = await Task.detached(priority: .userInitiated) {
                EchoSegmentBook.build(session: session, resource: resource, pdf: pdf)
            }.value
            built = true
            guard let known = book?.key else { return }
            readingKey = true
            let found = await Task.detached(priority: .utility) {
                EchoSegmentBook.readKey(session: session, resource: resource, pdf: pdf, known: known)
            }.value
            book?.key.merge(found) { current, _ in current }
            readingKey = false
        }
        .safeAreaInset(edge: .bottom) {
            let today = Day.key(session.date) == Day.key(store.today)
            if today || session.firstQuestion > 0 {
                HStack {
                    if session.firstQuestion > 0 {
                        Button { sheetOpen = true } label: { Label("Answer sheet", systemImage: "checklist") }
                            .buttonStyle(.bordered)
                    }
                    if today {
                        Button(done ? "Undo checkoff" : step == "questions" ? "Questions done · Go to answers" : "Mark reviewed") {
                            store.edit { $0.setEchoStep(step, done: !done, session: session) }
                            if step == "questions" && !done { answers = true }
                        }.buttonStyle(.borderedProminent)
                    }
                }
                .padding(8).frame(maxWidth: .infinity).background(.regularMaterial)
            }
        }
        .sheet(isPresented: $sheetOpen) {
            EchoAnswerSheet(session: session, key: book?.key ?? [:], reading: readingKey || !built,
                            reveal: answers || store.state.echoStepDone("questions", session: session))
                .presentationDetents([.height(300), .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .height(300)))
        }
        .navigationTitle(session.firstQuestion == 0 ? "Equations and formulas" :
            "\(answers ? "Answers" : "Questions") \(session.questionRange)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ReadAloudButton(title: session.firstQuestion == 0 ? "Echo formulas" :
                                "Echo \(answers ? "explanations" : "questions") \(session.questionRange)",
                            key: "echo:\(session.id):\(answers)",
                            checkoff: echoCheckoff(step)) { [pdf, location, stop = readAloudStop] in
                try await ReadAloudSource.pdf(pdf, start: location, stop: stop)
            }
            if session.firstQuestion > 0 {
                EchoRangeFlagMenu(session: session)
                Button(answers ? "Questions" : "Answers") { answers.toggle() }
            }
        }
    }

    /// Read aloud marks this step (questions, explanations or formulas) when heard to the end, only for
    /// today's session and the profile that started it. It does not open the explanations.
    private func echoCheckoff(_ step: String) -> ReadAloudCheckoff? {
        guard Day.key(session.date) == Day.key(store.today) else { return nil }
        let store = store, session = session, owner = store.state.owner
        let current = { store.state.owner == owner && Day.key(session.date) == Day.key(store.today) }
        return ReadAloudCheckoff(label: "Echo \(step) \(session.questionRange)",
            isDone: { store.state.echoStepDone(step, session: session) },
            mark: {
                guard current() else { return false }
                store.edit { $0.setEchoStep(step, done: true, session: session) }
                return store.state.echoStepDone(step, session: session)
            },
            unmark: { if current() { store.edit { $0.setEchoStep(step, done: false, session: session) } } })
    }

    /// Read aloud covers the part in view (questions or answers) and stops where the segment's pages stop.
    private var readAloudStop: GuidelinePDFLocation? {
        guard let parts = EchoSegmentBook.bounds(session: session, resource: resource),
              let next = answers ? parts.explanations.stop : parts.questions.stop
        else { return nil }
        return GuidelinePDFLocation(page: next.page, heading: [0, next.top, 1, min(1, next.top + 0.03)])
    }
}

/// Tap a letter for each question while answering; once the questions are done (or the answers are
/// showing) each pick is marked right or wrong against the book's answer. Picks are saved per pass.
private struct EchoAnswerSheet: View {
    @EnvironmentObject private var store: Store
    let session: EchoBoardSession
    let key: [Int: String]
    /// The answer letters are still being read from the page images.
    let reading: Bool
    let reveal: Bool
    @ViewState private var showResults = false

    private var questions: ClosedRange<Int> { session.firstQuestion...session.lastQuestion }

    var body: some View {
        let shown = reveal || showResults
        NavigationStack {
            List {
                if shown { summary }
                ForEach(questions, id: \.self) { row($0, shown: shown) }
                if !shown {
                    Button("Check my answers") { showResults = true }
                } else if !missed.isEmpty {
                    Button {
                        store.edit { plan in
                            for number in missed { plan.setEchoFlag(chapter: session.chapter, question: number, flagged: true) }
                        }
                    } label: {
                        Label("Flag the \(missed.count) I missed", systemImage: "flag")
                    }.tint(.orange)
                }
            }
            .navigationTitle("Answer sheet · \(session.questionRange)")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func pick(_ number: Int) -> String? {
        store.state.echoPick(pass: session.pass, chapter: session.chapter, question: number)
    }

    /// Right, wrong, or nil when unanswered or not yet graded.
    private func result(_ number: Int) -> Bool? {
        guard let pick = pick(number) else { return nil }
        if let answer = key[number] { return pick == answer }
        return store.state.echoSelfGrade(pass: session.pass, chapter: session.chapter, question: number)
    }

    private var missed: [Int] { questions.filter { result($0) == false } }

    @ViewBuilder private var summary: some View {
        let right = questions.filter { result($0) == true }.count
        let answered = questions.filter { pick($0) != nil }.count
        VStack(alignment: .leading, spacing: 2) {
            Text("\(right) of \(answered) right").font(.headline)
            if answered < questions.count {
                Text("\(questions.count - answered) not answered").font(.caption).foregroundStyle(.secondary)
            }
            if reading && key.count < questions.count {
                Text("Reading the book's answer letters…").font(.caption).foregroundStyle(.secondary)
            } else if key.count < questions.count {
                Text(key.isEmpty ? "The book's answer letters weren't found, so mark each one yourself." :
                        "Some answer letters weren't found; mark those yourself.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ number: Int, shown: Bool) -> some View {
        let mine = pick(number)
        let answer = shown ? key[number] : nil
        return HStack(spacing: 6) {
            Text("\(number)").font(.callout.monospacedDigit().bold()).frame(minWidth: 28, alignment: .leading)
            ForEach(EchoAnswerKey.letters, id: \.self) { letter in
                let chosen = mine == letter
                let correct = answer == letter
                let tint: Color = shown && chosen ? (result(number) == false ? .red : result(number) == true ? .green : .accentColor)
                    : correct ? .green : .accentColor
                Button {
                    store.edit { $0.setEchoPick(letter, pass: session.pass, chapter: session.chapter, question: number) }
                } label: {
                    Text(letter).font(.callout.bold())
                        .frame(width: 34, height: 34)
                        .foregroundStyle(chosen ? Color.white : tint)
                        .background(chosen ? tint : Color.clear, in: Circle())
                        .overlay(Circle().stroke(tint, lineWidth: correct && !chosen ? 2.5 : 1))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Question \(number), \(letter)\(chosen ? ", your answer" : "")\(correct ? ", correct answer" : "")")
            }
            Spacer(minLength: 4)
            if shown, mine != nil {
                if key[number] == nil && reading {
                    ProgressView().controlSize(.small)
                } else if key[number] != nil {
                    Image(systemName: result(number) == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(result(number) == true ? .green : .red)
                } else {
                    selfGrade(number)
                }
            }
        }
    }

    /// When the answer letter wasn't found in the explanation text.
    private func selfGrade(_ number: Int) -> some View {
        let grade = store.state.echoSelfGrade(pass: session.pass, chapter: session.chapter, question: number)
        return Menu {
            Button("Right") { store.edit { $0.setEchoSelfGrade(true, pass: session.pass, chapter: session.chapter, question: number) } }
            Button("Wrong") { store.edit { $0.setEchoSelfGrade(false, pass: session.pass, chapter: session.chapter, question: number) } }
            if grade != nil {
                Button("Clear") { store.edit { $0.setEchoSelfGrade(nil, pass: session.pass, chapter: session.chapter, question: number) } }
            }
        } label: {
            Image(systemName: grade == true ? "checkmark.circle.fill" : grade == false ? "xmark.circle.fill" : "questionmark.circle")
                .foregroundStyle(grade == true ? .green : grade == false ? .red : .secondary)
        }
    }
}
