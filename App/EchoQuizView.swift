import PDFKit
import SwiftUI

/// Answer letters already read from the page images this launch, by chapter.
@MainActor enum EchoKeyCache {
    static var letters: [Int: [Int: String]] = [:]
}

extension EchoSegmentBook {
    /// The book's letter for one question, read from its "12. Answer: C." line with on-device text recognition.
    static func readLetter(question: Int, resource: EchoStudyResource, pdf: URL) -> String? {
        guard let mark = resource.explanations.first(where: { $0.number == question }),
              let page = PDFDocument(url: pdf)?.page(at: mark.page - 1),
              let line = answerLine(on: page, at: gapLine(on: page, near: mark.top)) else { return nil }
        return EchoAnswerKey.parse(line, questions: question...question)[question]
    }

    /// One question (or its explanation) as images: from its bookmark to the next one, cropped in the blank gaps.
    /// Without a bookmark of its own it starts at the nearest earlier one.
    static func images(question: Int, answers: Bool, resource: EchoStudyResource, pdf: URL) -> [UIImage] {
        guard let source = PDFDocument(url: pdf) else { return [] }
        let marks = answers ? resource.explanations : resource.questions
        guard let start = resource.bookmark(for: question, answers: answers) ?? marks.first else { return [] }
        let stop = marks.first { $0.number > question } ?? (answers ? nil : resource.explanations.first)
        let first = start.page - 1
        let last = min(source.pageCount - 1, stop.map { $0.page - 1 } ?? source.pageCount - 1, first + 3)
        guard first >= 0, first <= last else { return [] }
        return (first...last).compactMap { index in
            guard let page = source.page(at: index) else { return nil }
            let top = index == first ? gapLine(on: page, near: start.top) : 0
            let bottom = stop.map { index == $0.page - 1 ? gapLine(on: page, near: $0.top) : 1 } ?? 1
            guard bottom - top > 0.005 else { return nil }
            let box = page.bounds(for: .cropBox)
            let scale = 1100 / box.width
            let size = CGSize(width: 1100, height: max(1, (bottom - top) * box.height * scale))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                let cg = context.cgContext
                cg.translateBy(x: 0, y: size.height)
                cg.scaleBy(x: scale, y: -scale)
                cg.translateBy(x: -box.minX, y: -(box.maxY - bottom * box.height))
                page.draw(with: .cropBox, to: cg)
            }
        }
    }
}

/// The day's questions one at a time: the question, A–E below it, right or wrong as soon as a letter is
/// tapped, then that question's explanation beside it (below on a phone held upright), and Next.
/// Picks are the same per-pass picks as the answer sheet.
struct EchoQuizView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    let session: EchoBoardSession
    let resource: EchoStudyResource
    let pdf: URL
    @ViewState private var number: Int
    @ViewState private var question: [UIImage] = []
    @ViewState private var explanation: [UIImage] = []
    @ViewState private var loading = true
    @ViewState private var letters: [Int: String] = [:]
    @ViewState private var reading: Set<Int> = []

    @ViewState private var started = false

    /// Opens at the first question not yet answered in this pass, chosen on appear: EchoStudyLinks builds
    /// this view outside the hierarchy, where the Store environment object is not available yet.
    init(session: EchoBoardSession, resource: EchoStudyResource, pdf: URL) {
        self.session = session
        self.resource = resource
        self.pdf = pdf
        _number = ViewState(initialValue: session.firstQuestion)
    }

    private var range: ClosedRange<Int> { session.firstQuestion...session.lastQuestion }
    private func pick(_ n: Int) -> String? { store.state.echoPick(pass: session.pass, chapter: session.chapter, question: n) }

    /// Right, wrong, or nil when unanswered or the letter is unknown and not self-marked.
    private func result(_ n: Int) -> Bool? {
        guard let mine = pick(n) else { return nil }
        if let answer = letters[n] { return mine == answer }
        return store.state.echoSelfGrade(pass: session.pass, chapter: session.chapter, question: n)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                if geometry.size.width > 700 {
                    HStack(alignment: .top, spacing: 16) {
                        questionColumn.frame(maxWidth: .infinity)
                        explanationColumn.frame(maxWidth: .infinity)
                    }.padding()
                } else {
                    VStack(alignment: .leading, spacing: 16) { questionColumn; explanationColumn }.padding()
                }
            }
            .id(number)
        }
        .background(Color(.secondarySystemBackground))
        .safeAreaInset(edge: .bottom) { footer }
        .navigationTitle("Question \(number) · \(EchoLibrary.label(session.chapter))")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            EchoFlagButton(chapter: session.chapter, question: number)
            NavigationLink {
                EchoStudyLinks(session: session).questionReader()
            } label: {
                Label("Pages", systemImage: "doc.text")
            }
        }
        .onChange(of: allAnswered) { _, done in if done { checkOff() } }
        .onAppear {
            letters = EchoKeyCache.letters[session.chapter] ?? [:]
            guard !started else { return }
            number = range.first { pick($0) == nil } ?? session.firstQuestion
            started = true
        }
        .task(id: number) { if started { await load(number) } }
        .task(id: started) { if started { await readLetters() } }
    }

    @ViewBuilder private var questionColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let mark = resource.bookmark(for: number, answers: false), mark.number != number {
                Text("Shown from question \(mark.number): question \(number) has no page mark.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            pages(question, empty: "This question's page could not be shown.")
            bubbles
            verdict
        }
    }

    @ViewBuilder private var explanationColumn: some View {
        if pick(number) != nil {
            VStack(alignment: .leading, spacing: 8) {
                Text("Explanation").font(.headline)
                pages(explanation, empty: "The explanation page could not be shown.")
            }
        }
    }

    @ViewBuilder private func pages(_ images: [UIImage], empty: String) -> some View {
        if loading {
            ProgressView().frame(maxWidth: .infinity, minHeight: 160)
        } else if images.isEmpty {
            Text(empty).foregroundStyle(.secondary)
        } else {
            VStack(spacing: 0) {
                ForEach(images.indices, id: \.self) { index in
                    Image(uiImage: images[index]).resizable().scaledToFit()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private var bubbles: some View {
        let mine = pick(number)
        let answer = mine == nil ? nil : letters[number]
        return HStack(spacing: 10) {
            ForEach(EchoAnswerKey.letters, id: \.self) { letter in
                let chosen = mine == letter, correct = answer == letter
                let tint: Color = chosen ? (result(number) == false ? .red : result(number) == true ? .green : .accentColor)
                    : correct ? .green : .accentColor
                Button {
                    guard mine == nil else { return }
                    store.edit { $0.setEchoPick(letter, pass: session.pass, chapter: session.chapter, question: number) }
                } label: {
                    Text(letter).font(.title3.bold())
                        .frame(width: 50, height: 50)
                        .foregroundStyle(chosen ? Color.white : tint)
                        .background(chosen ? tint : Color(.systemBackground), in: Circle())
                        .overlay(Circle().stroke(tint, lineWidth: correct && !chosen ? 3 : 1.5))
                }
                .buttonStyle(.plain)
                .disabled(mine != nil && !chosen && !correct)
                .accessibilityLabel("\(letter)\(chosen ? ", your answer" : "")\(correct ? ", correct answer" : "")")
            }
        }
        .frame(maxWidth: .infinity)
        .sensoryFeedback(trigger: mine) { _, new in
            guard new != nil, let right = result(number) else { return nil }
            return right ? .success : .error
        }
    }

    @ViewBuilder private var verdict: some View {
        if let mine = pick(number) {
            VStack(alignment: .leading, spacing: 8) {
                if let answer = letters[number] {
                    Label(mine == answer ? "Right" : "Wrong · the answer is \(answer)",
                          systemImage: mine == answer ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.headline).foregroundStyle(mine == answer ? .green : .red)
                } else if reading.contains(number) {
                    HStack {
                        ProgressView()
                        Text("Checking the book's answer…").foregroundStyle(.secondary)
                    }
                } else {
                    let grade = store.state.echoSelfGrade(pass: session.pass, chapter: session.chapter, question: number)
                    Text("The answer letter wasn't found. Check the explanation and mark it:").font(.subheadline)
                    HStack {
                        Button("Right") { selfGrade(true) }.buttonStyle(.bordered).tint(grade == true ? .green : nil)
                        Button("Wrong") { selfGrade(false) }.buttonStyle(.bordered).tint(grade == false ? .red : nil)
                    }
                }
                Button("Change answer") {
                    store.edit { plan in
                        plan.setEchoPick(mine, pass: session.pass, chapter: session.chapter, question: number)
                        plan.setEchoSelfGrade(nil, pass: session.pass, chapter: session.chapter, question: number)
                    }
                }
                .font(.subheadline)
            }
        }
    }

    private func selfGrade(_ right: Bool) {
        store.edit { $0.setEchoSelfGrade(right, pass: session.pass, chapter: session.chapter, question: number) }
    }

    private var footer: some View {
        let right = range.filter { result($0) == true }.count
        let answered = range.filter { pick($0) != nil }.count
        let last = number == session.lastQuestion
        return HStack {
            Button { number -= 1 } label: { Label("Previous", systemImage: "chevron.left") }
                .disabled(number == session.firstQuestion)
            Spacer()
            VStack(spacing: 0) {
                Text("\(number - session.firstQuestion + 1) of \(range.count)").font(.subheadline.monospacedDigit())
                Text("\(right) of \(answered) right").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                if last { finish() } else { number += 1 }
            } label: {
                Text(last ? "Done" : "Next").frame(minWidth: 70)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal).padding(.vertical, 10)
        .background(.regularMaterial)
    }

    private var allAnswered: Bool { range.allSatisfy { pick($0) != nil } }

    /// Answering every question in the set checks it off in On Track (both steps), only for today's
    /// session; setEchoStep also checks the session is the one scheduled that day. Done does the same.
    private func checkOff() {
        guard Day.key(session.date) == Day.key(store.today),
              !session.steps.allSatisfy({ store.state.echoStepDone($0, session: session) }) else { return }
        store.edit { plan in
            for step in session.steps { plan.setEchoStep(step, done: true, session: session) }
        }
    }

    private func finish() {
        checkOff()
        dismiss()
    }

    private func load(_ n: Int) async {
        loading = true
        let resource = resource, pdf = pdf
        let (q, e) = await Task.detached(priority: .userInitiated) {
            (EchoSegmentBook.images(question: n, answers: false, resource: resource, pdf: pdf),
             EchoSegmentBook.images(question: n, answers: true, resource: resource, pdf: pdf))
        }.value
        guard n == number else { return }
        question = q
        explanation = e
        loading = false
        store.edit { $0.noteEchoOpened(chapter: session.chapter, question: n) }
    }

    /// Reads letters from the current question onward, so the one on screen is ready first.
    private func readLetters() async {
        let resource = resource, pdf = pdf, chapter = session.chapter
        var order = Array(number...session.lastQuestion) + Array(session.firstQuestion..<number)
        while !order.isEmpty {
            if Task.isCancelled { return }
            // Jump ahead to the question on screen if it isn't read yet.
            if let at = order.firstIndex(of: number) { order.swapAt(0, at) }
            let n = order.removeFirst()
            if letters[n] != nil { continue }
            reading.insert(n)
            let letter = await Task.detached(priority: .utility) {
                EchoSegmentBook.readLetter(question: n, resource: resource, pdf: pdf)
            }.value
            reading.remove(n)
            if let letter {
                letters[n] = letter
                EchoKeyCache.letters[chapter, default: [:]][n] = letter
            }
        }
    }
}
