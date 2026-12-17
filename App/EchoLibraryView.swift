import SwiftUI

/// Browse the echo board book by topic, search it, jump to any chapter and question,
/// and review flagged questions. Opening pages here never checks off the daily assignment.
struct EchoLibraryView: View {
    @EnvironmentObject private var store: Store
    @ViewState private var query = ""

    var body: some View {
        List {
            let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                pickUp
                ForEach(EchoLibrary.groups) { group in
                    Section {
                        ForEach(group.chapters, id: \.self) { EchoChapterRow(chapter: $0) }
                    } header: {
                        Label(group.title, systemImage: group.symbol)
                    }
                }
            } else {
                if let jump = EchoLibrary.jump(text) {
                    Section("Go to") {
                        if let question = jump.question {
                            NavigationLink {
                                EchoBookReader(chapter: jump.chapter, question: question)
                            } label: {
                                Label("\(EchoLibrary.label(jump.chapter)), question \(question)", systemImage: "arrow.right.circle")
                            }
                        }
                        EchoChapterRow(chapter: jump.chapter)
                    }
                }
                let matches = EchoLibrary.search(text).filter { $0 != EchoLibrary.jump(text)?.chapter }
                if !matches.isEmpty {
                    Section("Chapters") { ForEach(matches, id: \.self) { EchoChapterRow(chapter: $0) } }
                }
                let flagged = store.state.echoFlagList.filter { matches.contains($0.chapter) }
                if !flagged.isEmpty {
                    Section("Flagged in these chapters") {
                        ForEach(flagged.map { EchoLibrary.key(chapter: $0.chapter, question: $0.question) }, id: \.self) { key in
                            if let item = EchoLibrary.parse(key) { EchoFlagRow(chapter: item.chapter, question: item.question) }
                        }
                    }
                }
                if matches.isEmpty && EchoLibrary.jump(text) == nil {
                    Text("No chapter matches “\(text)”. Try a topic (PISA, tamponade, LVAD) or a location like 8.12.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .searchable(text: $query, prompt: "Topic, or chapter.question like 8.12")
        .navigationTitle("Echo library")
    }

    @ViewBuilder private var pickUp: some View {
        let flags = store.state.echoFlagList
        Section {
            if let last = store.state.echoLastOpened.flatMap(EchoLibrary.parse) {
                NavigationLink {
                    EchoBookReader(chapter: last.chapter, question: last.question)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Continue where you left off", systemImage: "bookmark")
                        Text(last.question > 0 ? "\(EchoLibrary.label(last.chapter)) · question \(last.question) · \(EchoLibrary.name(last.chapter))" :
                                "\(EchoLibrary.label(last.chapter)) · \(EchoLibrary.name(last.chapter))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            NavigationLink {
                EchoFlaggedView()
            } label: {
                LabeledContent {
                    Text("\(flags.count)")
                } label: {
                    Label("Flagged for review", systemImage: "flag.fill").foregroundStyle(.orange)
                }
            }
        } footer: {
            Text("Flag a question you missed or want to revisit from its page or the chapter grid.")
        }
    }
}

private struct EchoChapterRow: View {
    @EnvironmentObject private var store: Store
    let chapter: Int

    var body: some View {
        let progress = store.state.echoChapterProgress(chapter)
        let flags = store.state.echoFlagCount(chapter: chapter)
        NavigationLink {
            EchoChapterView(chapter: chapter)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(EchoLibrary.label(chapter)) · \(EchoLibrary.name(chapter))")
                HStack(spacing: 8) {
                    if EchoLibrary.questionCount(chapter) > 0 { Text("\(EchoLibrary.questionCount(chapter)) questions") }
                    Text("\(progress.done) of \(progress.total) sessions")
                    if flags > 0 { Label("\(flags)", systemImage: "flag.fill").foregroundStyle(.orange) }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct EchoQuestionTarget: Hashable, Identifiable {
    let question: Int
    let answers: Bool
    var id: String { "\(question)-\(answers)" }
}

struct EchoChapterView: View {
    @EnvironmentObject private var store: Store
    let chapter: Int
    @ViewState private var target: EchoQuestionTarget?

    var body: some View {
        let count = EchoLibrary.questionCount(chapter)
        let available = EchoBookFiles(chapter: chapter).available
        List {
            Section {
                if available {
                    Button { target = .init(question: count > 0 ? 1 : 0, answers: false) } label: {
                        Label(count > 0 ? "Open questions" : "Open formula appendix", systemImage: "book")
                    }
                    if count > 0 {
                        Button { target = .init(question: 1, answers: true) } label: {
                            Label("Open explanations", systemImage: "text.book.closed")
                        }
                    }
                } else {
                    Text("The recorded pages are unavailable on this device.").foregroundStyle(.secondary)
                }
                if let deck = EchoAnkiDeck.forChapter(chapter), let url = EchoAnkiDeck.searchURL(deck.path) {
                    Link(destination: url) { Label("Find \(deck.title) cards in Anki", systemImage: "rectangle.stack") }
                }
            }
            if count > 0 {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], spacing: 8) {
                        ForEach(1...count, id: \.self) { number in
                            let flagged = store.state.echoFlagged(chapter: chapter, question: number)
                            Button { target = .init(question: number, answers: false) } label: {
                                Text("\(number)")
                                    .font(.callout.monospacedDigit())
                                    .frame(maxWidth: .infinity, minHeight: 36)
                                    .background(flagged ? Color.orange.opacity(0.25) : Color.secondary.opacity(0.12),
                                                in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(alignment: .topTrailing) {
                                        if flagged { Image(systemName: "flag.fill").font(.system(size: 8)).foregroundStyle(.orange).padding(3) }
                                    }
                            }
                            .buttonStyle(.borderless)
                            .disabled(!available)
                            .contextMenu {
                                Button { target = .init(question: number, answers: true) } label: {
                                    Label("Open explanation", systemImage: "text.book.closed")
                                }
                                Button {
                                    store.edit { $0.setEchoFlag(chapter: chapter, question: number, flagged: !flagged) }
                                } label: {
                                    Label(flagged ? "Remove flag" : "Flag for review", systemImage: flagged ? "flag.slash" : "flag")
                                }
                            }
                            .accessibilityLabel("Question \(number)\(flagged ? ", flagged" : "")")
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Questions")
                } footer: {
                    Text("Tap a number to open it. Touch and hold to flag it or open its explanation.")
                }
            }
            Section("Schedule") {
                ForEach(store.state.echoSchedule(asOf: store.today).filter { $0.chapter == chapter }) { EchoBoardRow(session: $0) }
            }
        }
        .navigationTitle(EchoLibrary.label(chapter))
        .navigationDestination(item: $target) { target in
            EchoBookReader(chapter: chapter, question: target.question, answers: target.answers)
        }
    }
}

struct EchoFlaggedView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        let flags = store.state.echoFlagList
        List {
            if flags.isEmpty {
                Text("No flagged questions yet. Use the flag on a question page, or touch and hold a number in a chapter.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(Set(flags.map(\.chapter))).sorted(), id: \.self) { chapter in
                Section("\(EchoLibrary.label(chapter)) · \(EchoLibrary.name(chapter))") {
                    ForEach(flags.filter { $0.chapter == chapter }, id: \.question) { item in
                        EchoFlagRow(chapter: chapter, question: item.question)
                    }
                }
            }
        }
        .navigationTitle("Flagged questions")
    }
}

private struct EchoFlagRow: View {
    @EnvironmentObject private var store: Store
    let chapter: Int
    let question: Int

    var body: some View {
        let date = store.state.echoFlags?[EchoLibrary.key(chapter: chapter, question: question)]
        NavigationLink {
            EchoBookReader(chapter: chapter, question: question)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Question \(question)")
                if let date { Text("Flagged \(date.formatted(.dateTime.month().day()))").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .swipeActions {
            Button("Remove flag") {
                store.edit { $0.setEchoFlag(chapter: chapter, question: question, flagged: false) }
            }.tint(.orange)
        }
    }
}

struct EchoBookFiles {
    let resource: EchoStudyResource?
    let pdf: URL

    init(chapter: Int) {
        resource = EchoStudyResource.load(chapter: chapter)
        pdf = EchoStudyResource.directory.appendingPathComponent("chapter-\(chapter).pdf")
    }

    var available: Bool { resource != nil && FileManager.default.fileExists(atPath: pdf.path) }

    func location(question: Int, answers: Bool) -> GuidelinePDFLocation {
        let anchor = resource?.bookmark(for: question, answers: answers)
        let top = anchor?.top ?? 0
        return GuidelinePDFLocation(page: anchor?.page ?? 1, heading: [0, top, 1, min(1, top + 0.03)])
    }
}

/// Free reading at any chapter and question. Does not change the daily checkoff.
struct EchoBookReader: View {
    @EnvironmentObject private var store: Store
    let chapter: Int
    let question: Int
    @ViewState var answers: Bool

    init(chapter: Int, question: Int, answers: Bool = false) {
        self.chapter = chapter
        self.question = question
        _answers = ViewState(initialValue: answers)
    }

    var body: some View {
        let files = EchoBookFiles(chapter: chapter)
        Group {
            if files.available {
                SectionPDFView(url: files.pdf, location: files.location(question: question, answers: answers), returnToSection: 0)
                    .id(answers)
            } else {
                Text("The recorded pages are unavailable on this device.").foregroundStyle(.secondary).padding()
            }
        }
        .navigationTitle(question > 0 ? "\(EchoLibrary.label(chapter)) · \(answers ? "Explanation" : "Question") \(question)" :
                            EchoLibrary.name(chapter))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if question > 0 {
                EchoFlagButton(chapter: chapter, question: question)
                Button(answers ? "Question" : "Answer") { answers.toggle() }
            }
        }
        .onAppear { store.edit { $0.noteEchoOpened(chapter: chapter, question: question) } }
    }
}

struct EchoFlagButton: View {
    @EnvironmentObject private var store: Store
    let chapter: Int
    let question: Int

    var body: some View {
        let flagged = store.state.echoFlagged(chapter: chapter, question: question)
        Button {
            store.edit { $0.setEchoFlag(chapter: chapter, question: question, flagged: !flagged) }
        } label: {
            Label(flagged ? "Remove flag" : "Flag question \(question)", systemImage: flagged ? "flag.fill" : "flag")
        }
        .tint(.orange)
    }
}

/// Flag any question in today's assigned range from the assignment reader.
struct EchoRangeFlagMenu: View {
    @EnvironmentObject private var store: Store
    let session: EchoBoardSession

    var body: some View {
        let flagged = (session.firstQuestion...session.lastQuestion).filter {
            store.state.echoFlagged(chapter: session.chapter, question: $0)
        }
        Menu {
            Section("Flag questions to revisit") {
                ForEach(session.firstQuestion...session.lastQuestion, id: \.self) { number in
                    let on = flagged.contains(number)
                    Button {
                        store.edit { $0.setEchoFlag(chapter: session.chapter, question: number, flagged: !on) }
                    } label: {
                        Label("Question \(number)", systemImage: on ? "flag.fill" : "flag")
                    }
                }
            }
        } label: {
            Label("Flag", systemImage: flagged.isEmpty ? "flag" : "flag.fill")
        }
        .menuActionDismissBehavior(.disabled)
        .tint(.orange)
    }
}

enum EchoAnkiDeck {
    static func forChapter(_ chapter: Int) -> (title: String, path: String)? {
        let document: String?
        switch chapter {
        case 5: document = "2015 — Cardiac Chamber Quantification by Echo in Adults"
        case 9: document = "2025 — Clinical Applications of Strain Echocardiography"
        case 12: document = "2025 — Left Ventricular Diastolic Function"
        case 25: document = "2024 — Multimodality Imaging of LVADs and TMCS"
        default: document = nil
        }
        if let document {
            return ("related ASE", "01 Ventricular Function & Hemodynamics::" + document)
        }
        return foundation(chapter).map { ($0, "00 Echo Foundations::" + $0) }
    }

    private static func foundation(_ chapter: Int) -> String? {
        switch chapter {
        case 1, 2, 4: "Physics & Instrumentation"
        case 3, 34: "Image Recognition"
        case 6, 10, 35: "Advanced Techniques"
        case 7: "TEE"
        case 8: "Doppler & Hemodynamics"
        case 11, 14: "LV Systolic Function"
        case 13: "Ischemia & Stress Echo"
        case 15...19, 22, 23: "Valvular Disease"
        case 20: "Prosthetic Valves"
        case 21: "Endocarditis"
        case 24: "Cardiomyopathies"
        case 27: "Pericardial Disease"
        case 28: "Aortic Disease"
        case 30: "RV & Pulmonary Hypertension"
        case 31: "Masses & Embolic Sources"
        case 32, 33: "Adult Congenital"
        default: nil
        }
    }

    static func searchURL(_ deck: String) -> URL? {
        var url = URLComponents(string: "anki://x-callback-url/search")
        url?.queryItems = [URLQueryItem(name: "query", value: "\"deck:Cardio Anki::04 ASE Echocardiography::\(deck)\"")]
        return url?.url
    }
}
