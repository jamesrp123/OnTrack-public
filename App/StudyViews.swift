import SwiftUI

struct GuidelineListView: View {
    @EnvironmentObject var store: Store
    var day: Date?
    var body: some View {
        let read = store.state.readIDs
        let date = day ?? (store.state.checklistStartsTomorrow(on: store.today) ? PlanState.checklistStart : store.today)
        let assigned = GuidelineSection.displayReadings(store.state.guidelineSections(on: date))
        let isToday = Day.key(date) == Day.key(store.today)
        let completed = store.state.isDone(.guidelines, on: date)
        let expected = store.state.guidelineSections(on: date).map(\.id)
        let checklist = isToday && store.state.isScheduled(.guidelines, on: date)
            && expected.allSatisfy { GuidelineSection.byID[$0] != nil }
        let steps = GuidelineStepDay.steps(for: assigned)
        let minutes = GuidelineStudyLoad.estimatedMinutes(for: assigned)
        let remaining = steps.filter { !store.state.guidelineStepDone($0, on: date) }
        let heading = isToday ? (completed ? "Completed today" : "Today’s readings")
            : date.formatted(date: .abbreviated, time: .omitted)
        List {
            if !assigned.isEmpty {
                Section(heading) {
                    if checklist {
                        Text("About \(minutes) min · \(steps.count - remaining.count) of \(steps.count) steps done")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    GuidelineReadingRows(items: assigned, visualRow: checklist ? { item, visual in
                        AnyView(checklistRow(item: item, visual: visual, date: date, expected: expected, next: remaining.first))
                    } : nil) { item in
                        if checklist {
                            checklistRow(item: item, visual: nil, date: date, expected: expected, next: remaining.first)
                        } else {
                            ReadingSourceLink(item: item) {
                                Text(item.section)
                            }
                        }
                    }
                    let earlier = assigned.flatMap(\.earlierReadings).reduce(into: [GuidelineSection]()) { result, item in
                        if !result.contains(where: { $0.id == item.id }) { result.append(item) }
                    }
                    if !earlier.isEmpty {
                        DisclosureGroup("Earlier guidance · optional comparison") {
                            Text(assigned.compactMap(\.updateContext).first ?? "Use the updated reading above for current definitions. Earlier sections are optional background.")
                                .font(.caption).foregroundStyle(.secondary)
                            ForEach(earlier) { item in
                                ReadingSourceLink(item: item) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.section)
                                        Text(item.guideline).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    let modules = assigned.map(\.pdfSection).filter { !$0.topic.isEmpty }.reduce(into: [GuidelineSection]()) { result, item in
                        if !result.contains(where: { $0.topic == item.topic && $0.module == item.module }) { result.append(item) }
                    }
                    ForEach(modules) { item in
                        NavigationLink {
                            ReadingModuleView(topic: item.topic, module: item.module, scrollTo: item.id)
                        } label: {
                            Text(modules.count == 1 ? "Paired trials and Anki decks" : "Study module · " + item.module)
                                .font(.subheadline)
                        }
                    }
                }
            }
            if isToday && completed {
                let next = store.state.nextGuidelineSet
                if !next.isEmpty {
                    Section("Next reading set") {
                        let estimate = GuidelineStudyLoad.estimatedMinutes(for: next)
                        let count = GuidelineStepDay.steps(for: next).count
                        Text("About \(estimate) min · \(count) \(count == 1 ? "step" : "steps")")
                            .font(.subheadline).foregroundStyle(.secondary)
                        GuidelineReadingRows(items: next, showVisuals: false) { item in
                            ReadingSourceLink(item: item) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.section)
                                    if item.isFifthUDMI {
                                        Text(item.guideline).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if let update = GuidelineSection.byID[GuidelineSection.fifthUDMITitle + "/5"],
               !assigned.contains(where: \.isFifthUDMI) {
                Section("Updated MI definition") {
                    ReadingSourceLink(item: update) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(update.guideline)
                            Text("MI and myocardial injury · includes the Fourth–Fifth comparison table")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !read.contains(update.id) {
                        Button("Study this update next") {
                            store.edit { $0.personal.readingFocus = update.id }
                        }
                    }
                }
            }
            if !GuidelineSection.consensus.isEmpty {
                Section("Guidelines and expert consensus") {
                    let documents = GuidelineSection.consensus.filter { !GuidelineSection.replacedDocuments.contains($0.guideline) }.reduce(into: [GuidelineSection]()) { list, item in
                        if list.last?.guideline != item.guideline { list.append(item) }
                    }
                    ForEach(documents) { item in
                        NavigationLink(item.guideline) { ReadingModuleView(topic: item.topic, module: item.module) }
                    }
                }
            }
            Section("Topics") {
                ForEach(GuidelineSection.topics, id: \.self) { topic in
                    let items = GuidelineSection.grouped[topic] ?? []
                    NavigationLink { TopicView(topic: topic) } label: {
                        LabeledContent(topic, value: "\(items.filter { read.contains($0.id) }.count)/\(items.count)")
                    }
                }
            }
        }.navigationTitle("Guidelines & trials")
    }

    /// The row's checkoff; read aloud may also mark it, for today's assignment and the profile that opened it.
    private func readAloudCheckoff(id: String, date: Date, expected: [String], done: Bool,
                                   toggle: @escaping () -> Void) -> GuidelineReaderCheckoff {
        let store = store, owner = store.state.owner, dayKey = Day.key(date)
        let current = { store.state.owner == owner && Day.key(store.today) == dayKey }
        return GuidelineReaderCheckoff(done: done, toggle: toggle,
            isDone: { store.state.guidelineStepDone(id, on: date) },
            mark: {
                guard current() else { return false }
                store.edit { $0.setGuidelineStep(id, done: true, on: date, expected: expected) }
                return store.state.guidelineStepDone(id, on: date)
            },
            unmark: {
                guard current() else { return }
                store.edit { $0.setGuidelineStep(id, done: false, on: date, expected: expected) }
            })
    }

    private func checklistRow(item: GuidelineSection, visual: GuidelineVisual?, date: Date,
                              expected: [String], next: String?) -> some View {
        let id = visual.map { GuidelineStepDay.visualID(item, $0) } ?? GuidelineStepDay.readingID(item)
        let done = store.state.guidelineStepDone(id, on: date)
        let name = visual?.label ?? item.section
        let toggle = {
            store.edit { $0.setGuidelineStep(id, done: !done, on: date, expected: expected) }
        }
        return HStack(spacing: 8) {
            Button(action: toggle) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(done ? Color.green : .secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }.buttonStyle(.borderless)
                .accessibilityLabel(done ? "Undo " + name : "Mark " + name + " done")
            ReadingSourceLink(item: item, visual: visual, checkoff: readAloudCheckoff(id: id, date: date, expected: expected, done: done, toggle: toggle)) {
                VStack(alignment: .leading, spacing: 3) {
                    if next == id { Text("Up next").font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor) }
                    Text(name)
                    if visual == nil && (item.isConsensus || item.isUpdatedGuideline) {
                        Text(item.guideline).font(.caption).foregroundStyle(.secondary)
                    }
                    if let visual, !visual.title.isEmpty {
                        Text(visual.title).font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.borderless)
        }
    }
}

private struct GuidelineReadingRows<Content: View>: View {
    let items: [GuidelineSection]
    var showVisuals = true
    var visualRow: ((GuidelineSection, GuidelineVisual) -> AnyView)? = nil
    @ViewBuilder let reading: (GuidelineSection) -> Content

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
            let parents = item.pdfSection.ancestors
            let previousParents = offset > 0 ? items[offset - 1].pdfSection.ancestors.map(\.id) : []
            let sharedCount = zip(parents.map(\.id), previousParents).prefix { $0.0 == $0.1 }.count
            ForEach(Array(parents.enumerated().dropFirst(sharedCount)), id: \.element.id) { depth, parent in
                ReadingSourceLink(item: parent) {
                    Text(parent.section)
                        .font(.subheadline.weight(.semibold))
                        .padding(.leading, indent(depth))
                        .accessibilityAddTraits(.isHeader)
                }
            }
            reading(item).padding(.leading, indent(parents.count))
            if showVisuals {
                let previous = Set(items.prefix(offset).flatMap { prior in
                    GuidelineVisualIndex.visuals(for: prior).map { GuidelineStepDay.visualID(prior, $0) }
                })
                ForEach(GuidelineVisualIndex.visuals(for: item)) { visual in
                    if let visualRow {
                        if !previous.contains(GuidelineStepDay.visualID(item, visual)) {
                            visualRow(item, visual).padding(.leading, indent(parents.count) + 12)
                        }
                    } else {
                    ReadingSourceLink(item: item, visual: visual) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(visual.label).font(.subheadline)
                                if !visual.title.isEmpty {
                                    Text(visual.title).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        } icon: {
                            Image(systemName: visual.label.hasPrefix("Table") ? "tablecells" : "chart.bar.xaxis")
                        }
                        .padding(.leading, indent(parents.count) + 12)
                    }
                    }
                }
            }
        }
    }

    private func indent(_ depth: Int) -> CGFloat { CGFloat(min(depth, 3)) * 8 }
}

private struct ReadingSourceLink<Content: View>: View {
    let item: GuidelineSection
    var visual: GuidelineVisual? = nil
    var checkoff: GuidelineReaderCheckoff? = nil
    @ViewBuilder let label: () -> Content

    var body: some View {
        if item.number == "trial", let url = URL(string: item.source) {
            HStack {
                Link(destination: url) { label().frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                if ReadAloudSource.isAbstractLink(url) {
                    ReadAloudButton(title: item.section, key: "abstract:" + url.absoluteString,
                                    checkoff: checkoff?.readAloud(item.section)) {
                        try await ReadAloudSource.abstract(url)
                    }
                }
            }
            .buttonStyle(.borderless)
        } else if let url = GuidelinePDFLibrary.file(for: item.pdfTitle) {
            NavigationLink {
                GuidelinePDFReader(item: item.pdfSection, url: url,
                                   location: visual?.location ?? GuidelinePDFLibrary.sections[item.pdfSection.id],
                                   visual: visual, checkoff: checkoff)
            } label: { label() }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                label()
                Text("Local section unavailable").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct TopicView: View {
    @EnvironmentObject var store: Store
    let topic: String
    var body: some View {
        let items = GuidelineSection.grouped[topic] ?? []
        let modules = items.reduce(into: [String]()) { names, item in
            if names.last != item.module { names.append(item.module) }
        }
        List {
            ForEach(modules, id: \.self) { module in
                let readings = items.filter { $0.module == module }
                NavigationLink { ReadingModuleView(topic: topic, module: module) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(module)
                        Text(readings.filter { $0.number == "trial" }.map(\.section).joined(separator: " · "))
                            .font(.footnote).foregroundStyle(.secondary)
                        Text("\(readings.filter { store.state.readIDs.contains($0.id) }.count)/\(readings.count) read")
                            .font(.caption)
                    }
                }
            }
        }.navigationTitle(topic)
    }
}

private struct ReadingModuleView: View {
    @EnvironmentObject var store: Store
    let topic: String
    let module: String
    var scrollTo: String?
    var body: some View {
        let original = (GuidelineSection.grouped[topic] ?? []).filter { $0.module == module }
        let items = original.isEmpty ? GuidelineSection.schedule.filter { $0.module == module } : original
        let read = store.state.readIDs
        let skipped = store.state.personal.skipped
        let assignment = store.state.isDone(.guidelines, on: store.today)
            ? store.state.nextGuidelineSet : store.state.guidelineSections(on: store.today)
        let current = Set(assignment.map(\.id))
        ScrollViewReader { proxy in
            List {
                if let first = items.first(where: { !read.contains($0.id) && !skipped.contains($0.id) }) {
                    Button("Make this my next reading") { store.edit { $0.personal.readingFocus = first.id } }
                }
                ForEach(["Guideline sections", "Landmark trials"], id: \.self) { heading in
                    let group = items.filter { ($0.number == "trial") == (heading == "Landmark trials") }
                    if !group.isEmpty {
                        Section(heading) {
                            GuidelineReadingRows(items: group) { item in
                                VStack(alignment: .leading, spacing: 4) {

                                    Label(item.section, systemImage: read.contains(item.id) ? "checkmark.circle.fill" :
                                            skipped.contains(item.id) ? "forward.end" : current.contains(item.id) ? "arrow.right.circle.fill" : "circle")
                                        .foregroundStyle(current.contains(item.id) ? Color.accentColor : Color.primary)
                                    Text(item.pages).font(.footnote)
                                    if item.number == "trial", item.deck == nil {
                                        Text("No trial deck in your inventory").font(.caption).foregroundStyle(.secondary)
                                    }
                                    ReadingSourceLink(item: item) {
                                        Label(item.number == "trial" ? "Read trial" : "Open local PDF", systemImage: item.number == "trial" ? "link" : "doc.text")
                                            .font(.subheadline)
                                    }
                                }.id(item.id)
                                .swipeActions {
                                    if !read.contains(item.id) {
                                        Button(skipped.contains(item.id) ? "Restore" : "Skip") {
                                            store.edit { plan in
                                                if plan.personal.skipped.contains(item.id) { plan.personal.skipped.remove(item.id) }
                                                else { plan.personal.skipped.insert(item.id) }
                                            }
                                        }
                                        Button("Start here") {
                                            store.edit { $0.personal.skipped.remove(item.id); $0.personal.readingFocus = item.id }
                                        }.tint(.blue)
                                    }
                                }
                            }
                        }
                    }
                }
                if let first = items.first, !first.earlierReadings.isEmpty {
                    Section("Earlier guidance · optional comparison") {
                        Text(first.updateContext ?? "Earlier definitions are available for comparison.")
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(first.earlierReadings) { earlier in
                            ReadingSourceLink(item: earlier) { Text(earlier.guideline) }
                        }
                    }
                }
                Section("Anki decks") {
                    ForEach(items.compactMap(\.deck).reduce(into: [String]()) { decks, path in
                        if !decks.contains(path) { decks.append(path) }
                    }, id: \.self) { deck in
                        Text(deck.replacingOccurrences(of: "::", with: " › "))
                            .font(.footnote).textSelection(.enabled)
                    }
                    NavigationLink("Open Anki study plan") { AnkiView() }
                }
            }.onAppear { if let scrollTo { proxy.scrollTo(scrollTo, anchor: .top) } }
        }.navigationTitle(module).navigationBarTitleDisplayMode(.inline)
    }
}

struct AnkiView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let plan = store.state
        let preview = plan.checklistStartsTomorrow(on: store.today)
        let assignmentDay = preview ? PlanState.checklistStart : store.today
        let key = Day.key(store.today)
        let deck = plan.activeDeck(store.today)
        Form {
            Section(preview ? "Monday’s Anki" : "Today") {
                Text(plan.detail(.anki, on: assignmentDay))
                if plan.owner == .partner, let deck { Text(deck.replacingOccurrences(of: "::", with: " › ")).font(.footnote) }
                if preview {
                    Text("Your paired Mac will prepare this queue on Monday.").font(.footnote)
                } else if plan.owner != .partner {
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        let request = AnkiQueuePlan(state: plan, today: store.today)
                        if let receipt = AnkiQueueReceipt.read(for: request) {
                            if let progress = store.ankiProgress, progress.required > 0 {
                                Text("\(progress.answered) of \(progress.required) assigned cards answered")
                            }
                            Text("Mac synced at \(receipt.checkedAt.formatted(date: .omitted, time: .shortened)) · \(receipt.newCount) new · \(receipt.reviewCount) learning or review")
                                .font(.footnote)
                        } else {
                            Text("Waiting for your paired Mac to prepare this reading queue.").font(.footnote)
                        }
                    }
                    let queue = AnkiQueuePlan(state: plan, today: store.today)
                    if AnkiQueueReceipt.read(for: queue) != nil, let link = queue.cardSearchURL {
                        Link("Show matched cards in Anki", destination: link)
                    }
                    Link("Sync AnkiMobile", destination: URL(string: "anki://x-callback-url/sync")!)
                    let assignmentPlan = AnkiQueuePlan(state: plan, today: store.today)
                    if !assignmentPlan.readings.isEmpty {
                        ShareLink(item: assignmentPlan.cardPrompt) {
                            Label("Share assignment card prompt", systemImage: "square.and.arrow.up")
                        }
                    }
                } else { Link("Open Anki", destination: URL(string: "anki://")!) }
            }
            Section("Reviews first") {
                Stepper("\(plan.personal.reviewMinutes) minutes of reviews", value: store.binding(\.personal.reviewMinutes), in: 5...90, step: 5)
                Stepper("\(plan.personal.newCards) new cards per day", value: store.binding(\.personal.newCards), in: 0...50)
                if plan.owner != .partner { Stepper("Start new cards below \(plan.personal.dueLimit) due", value: store.binding(\.personal.dueLimit), in: 5...500, step: 5)
                if store.today < Day.add(14, to: plan.personal.rampStart) {
                    Toggle("Allow matched new cards during re-entry", isOn: Binding(
                        get: { plan.personal.startMatchedCardsNow != false },
                        set: { on in store.edit { $0.personal.startMatchedCardsNow = on } }))
                }
                Text("The Mac checks your due count in Anki before releasing new cards. Today’s build-up stage asks for \(plan.ankiReviewMinutes(on: store.today)) minutes and up to \(plan.ankiNewCards(on: store.today)) new cards.").font(.footnote) }
            }
            Section("Manual log") {
                if plan.owner == .partner { numberField("Remaining due", key: key, path: \.personal.due) }
                numberField("Minutes spent", key: key, path: \.personal.minutes)
            }
            if plan.owner == .partner {
                Section("New-card deck") {
                    Picker("Study", selection: store.binding(\.personal.pinnedDeck)) {
                        Text("Follow critical care sequence").tag(nil as String?)
                        ForEach(BeginnerProgram.decks, id: \.self) { name in
                            Text(name.components(separatedBy: "::").last ?? name).tag(Optional(name))
                        }
                    }
                    if let deck {
                        Button("Finish or skip this deck") {
                            store.edit { $0.personal.finishedDecks.insert(deck); $0.personal.pinnedDeck = nil }
                        }
                    }
                    if !plan.personal.finishedDecks.isEmpty {
                        Button("Restore skipped and finished decks") { store.edit { $0.personal.finishedDecks = [] } }
                    }
                }
            } else {
                Section("Assignments used for today's Anki queue") {
                    let assigned = AnkiQueuePlan(state: plan, today: assignmentDay).readings
                    ForEach(Array(assigned.enumerated()), id: \.offset) { _, item in
                        Text(item.section).font(.footnote)
                    }
                    if assigned.isEmpty { Text("No study assignments scheduled.") }
                }
            }
        }.navigationTitle("Anki")
    }

    private func numberField(_ title: String, key: String, path: WritableKeyPath<PlanState,[String:Int]>) -> some View {
        LabeledContent(title) {
            TextField("Optional", text: Binding(get: { store.state[keyPath: path][key].map(String.init) ?? "" },
                set: { input in
                    if input.isEmpty { store.edit { $0[keyPath: path].removeValue(forKey: key) } }
                    else if let value = Int(input), value >= 0 { store.edit { $0[keyPath: path][key] = value } }
                })).keyboardType(.numberPad).multilineTextAlignment(.trailing)
        }
    }
}

struct SpeakView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let week = Day.key(Day.startOfWeek(store.today))
        let p = store.state.personal
        Form {
            if store.state.owner != .partner {
                let preview = store.state.checklistStartsTomorrow(on: store.today)
                let day = preview ? PlanState.checklistStart : store.today
                let task = store.state.speakPractice(on: day)
                let done = store.state.isDone(.spanish, on: day)
                Section(preview ? "Monday in Speak" : "Today in Speak") {
                    if let lessons = task.lessons {
                        Text("2 lessons · about \(task.minutes) min").font(.title3.bold())
                        ForEach(lessons) { lesson in
                            let checked = p.speakLessonChecks?[Day.key(day)]?.contains(lesson.id) == true
                            VStack(alignment: .leading, spacing: 5) {
                                Text(lesson.unit + " · " + lesson.position).font(.caption).foregroundStyle(.secondary)
                                Text(lesson.title).font(.headline)
                                if let skill = lesson.skill { Text(skill).font(.subheadline) }
                                Button(checked ? "Undo this lesson" : "Mark lesson finished") {
                                    store.edit { state in
                                        guard state.speakPractice(on: day).lessons == lessons else { return }
                                        state.setSpeakLesson(lesson.id, finished: !checked, on: day)
                                    }
                                }.buttonStyle(.bordered).disabled(preview).accessibilityLabel((checked ? "Undo " : "Mark finished: ") + lesson.title)
                            }
                        }
                    } else {
                        Text(task.title).font(.headline)
                        Button(done ? "Undo today’s practice" : "Finished today’s practice") {
                            store.edit { state in
                                if state.isDone(.spanish, on: day) == done { state.toggle(.spanish, on: day) }
                            }
                        }.disabled(preview)
                    }
                    Text(task.directions).font(.footnote)
                    Link("Speak in the App Store", destination: URL(string: "https://apps.apple.com/us/app/speak-language-learning/id1286609883")!)
                }
            }
            Section("Daily practice") {
                Stepper("Time per lesson · \(p.speakMinutes) min", value: store.binding(\.personal.speakMinutes), in: 1...60)
                if store.state.owner == .partner {
                    Stepper("Say \(p.phrases) phrases aloud", value: store.binding(\.personal.phrases), in: 1...30)
                }
            }
            if store.state.owner == .james {
                Section("Beginner Part 1 course outline") {
                    ForEach(SpeakCourse.units.indices, id: \.self) { index in
                        let unit = SpeakCourse.units[index]
                        DisclosureGroup("Unit \(index + 1) · \(unit.name) · \(unit.count) lessons") {
                            ForEach(unit.skills, id: \.self) { Text($0).font(.subheadline) }
                        }
                    }
                }
            }
            Section("New modules this week") {
                Stepper("\(p.modules[week] ?? 0) of \(p.weeklyTarget) completed", onIncrement: {
                    store.edit { $0.personal.modules[week, default: 0] += 1 }
                }, onDecrement: {
                    store.edit { $0.personal.modules[week] = max(0, ($0.personal.modules[week] ?? 0) - 1) }
                })
                Stepper("Weekly target · \(p.weeklyTarget)", value: store.binding(\.personal.weeklyTarget), in: 0...14)
            }
        }.navigationTitle("Spanish (Speak)")
    }
}
