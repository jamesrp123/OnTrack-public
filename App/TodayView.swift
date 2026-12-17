import SwiftUI

enum TodayRoute: Hashable {
    case habit(Habit)
    case echoQuestions(String)
    case podcastSegment
    case iteQuiz

    static func open(_ habit: Habit, store: Store) -> [Self] {
        var route: [Self] = [.habit(habit)]
        if habit == .echoBoards, let session = store.state.echoSession(on: store.today),
           EchoStudyLinks(session: session).canOpenPages {
            route.append(.echoQuestions(session.id))
        }
        if habit == .ite, !store.state.iteQuestions(on: store.today).isEmpty,
           !store.state.isDone(.ite, on: store.today) {
            route.append(.iteQuiz)
        }
        if habit == .podcast, !store.state.isDone(.podcast, on: store.today),
           store.state.podcastPart(on: store.today)?.catalogID.flatMap(store.state.episode) != nil {
            route.append(.podcastSegment)
        }
        return route
    }
}

struct TodayView: View {
    @Binding var path: [TodayRoute]
    @EnvironmentObject var store: Store

    var body: some View {
        let day = store.today
        let planned = store.state.scheduled(on: day)
        let startsTomorrow = store.state.checklistStartsTomorrow(on: day)
        let extras = store.state.visibleHabits.filter { !planned.contains($0) && $0 != .echoBoards }
        let p = store.state.progress(on: day)
        NavigationStack(path: $path) {
            List {
                DaySwitcherRow()
                PregnancyTimelineSection {
                    if planned.contains(.ultrasound) { row(.ultrasound, day: day, planned: true) }
                }
                Section {
                    HStack(spacing: 16) {
                        ProgressRing(done: p.done, total: p.total, lineWidth: 10).frame(width: 76, height: 76)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(startsTomorrow ? "Your checklist starts tomorrow" : p.total == 0 ? "Nothing planned" : p.done == p.total ? "All done" : "\(p.total - p.done) left today")
                                .font(.title3).fontWeight(.semibold)
                            Label("\(store.state.streak(asOf: day)) day streak", systemImage: "flame.fill")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                let rest = planned.filter { $0 != .ultrasound }
                if !rest.isEmpty {
                    Section {
                        ForEach(rest) { row($0, day: day, planned: true) }
                    } header: {
                        Text("Today")
                    } footer: {
                        Text("Tap the circle to check off an assignment.")
                    }
                }
                if startsTomorrow {
                    let start = PlanState.checklistStart
                    Section(start.formatted(.dateTime.weekday(.wide).month().day())) {
                        ForEach(store.state.scheduled(on: start)) { habit in
                            HabitLabel(habit: habit, day: start, done: false)
                        }
                    }
                }
                if let fuel = extras.first(where: { $0 == .fuel }) {
                    Section("Optional") { row(fuel, day: day) }
                }
                let otherExtras = extras.filter { $0 != .fuel }
                if !startsTomorrow, !otherExtras.isEmpty {
                    Section("Not planned today") { ForEach(otherExtras) { row($0, day: day) } }
                }
            }
            .navigationDestination(for: TodayRoute.self) { route in
                switch route {
                case .habit(let habit):
                    switch habit {
                    case .echoBoards: EchoBoardSchedule()
                    case .ite: ITEPlanView()
                    case .podcast: PodcastQueueView()
                    case .guidelines: GuidelineListView(day: day)
                    case .exercise: WorkoutView()
                    case .anki: AnkiView()
                    case .spanish: SpeakView()
                    case .fuel: FuelView()
                    case .reading: CriticalCareReadingView()
                    case .ultrasound: PregnancyScansView()
                    }
                case .echoQuestions(let id):
                    // Today's session carries today's date (byID has the original plan date), so its
                    // check-offs, including the quiz's automatic one, land on today.
                    if let session = store.state.echoSession(on: day).flatMap({ $0.id == id ? $0 : nil }) ?? EchoBoardPlan.byID[id] {
                        EchoStudyLinks(session: session).studyView(answers:
                            session.firstQuestion > 0 && store.state.echoStepDone("questions", session: session))
                    }
                case .iteQuiz:
                    ITEQuizView(day: day, ids: store.state.iteQuestions(on: day).map(\.id))
                case .podcastSegment:
                    if let part = store.state.podcastPart(on: day), let episode = part.catalogID.flatMap(store.state.episode) {
                        AssignedPodcastPlayer(part: part, episode: episode, day: day)
                    }
                }
            }
            .navigationTitle(day.formatted(.dateTime.weekday(.wide).month().day()))
        }
        .readAloudBar()
    }
    private func row(_ habit: Habit, day: Date, planned: Bool = false) -> some View {
        let echoSession = habit == .echoBoards ? store.state.echoSession(on: day) : nil
        return HabitRow(habit: habit, day: day, planned: planned, echoSession: echoSession) {
            path = habit == .podcast || habit == .ite ? TodayRoute.open(habit, store: store) : [.habit(habit)]
        } openBook: { session in
            path = [.habit(.echoBoards), .echoQuestions(session.id)]
        }
    }
}

struct HabitRow: View {
    @EnvironmentObject var store: Store
    @Environment(\.openURL) private var openURL
    let habit: Habit
    let day: Date
    let planned: Bool
    let echoSession: EchoBoardSession?
    let open: () -> Void
    let openBook: (EchoBoardSession) -> Void

    var body: some View {
        let plan = store.state
        let done = plan.isDone(habit, on: day)
        let automaticCompletion = habit == .fuel && plan.fuelMet(on: day)
        HStack(alignment: .top, spacing: 8) {
            if planned {
                Button {
                    toggle(from: plan, wasDone: done)
                } label: {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(done ? Color.green : Color.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(automaticCompletion)
                .accessibilityLabel(automaticCompletion ? "Fuel goals reached" : done ? "Undo \(habit.title) completion" : "Mark \(habit.title) complete")
                .accessibilityIdentifier("today.check." + habit.rawValue)
            }
            VStack(alignment: .leading, spacing: 4) {
                Button(action: open) {
                    HStack(spacing: 8) {
                        HabitLabel(habit: habit, day: day, done: done, showsCheckmark: !planned)
                        Spacer(minLength: 0)
                        if habit == .fuel, let fuel = plan.fuel { FuelRings(plan: fuel, day: day, goals: plan.fuelGoal(on: day)) }
                        Image(systemName: "chevron.right")
                            .font(.caption.bold()).foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("today.open." + habit.rawValue)
                taskAction(plan)
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier(habit == .echoBoards ? "today.echo.book" : "today.action." + habit.rawValue)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !automaticCompletion {
                Button {
                    toggle(from: plan, wasDone: done)
                } label: {
                    Label(done ? "Undo" : "Done", systemImage: done ? "arrow.uturn.backward" : "checkmark")
                }.tint(done ? .gray : .green)
            }
        }
    }

    @ViewBuilder
    private func taskAction(_ plan: PlanState) -> some View {
        switch habit {
        case .podcast:
            let part = plan.podcastPart(on: day)
            let episode = (part?.catalogID ?? plan.catalogLog?[Day.key(day)]).flatMap(plan.episode)
            Button(episode != nil && part != nil ? "Open assigned segment" : "Open podcast queue", action: open)
        case .guidelines:
            let hasVisuals = plan.guidelineSections(on: day).contains { !GuidelineVisualIndex.visuals(for: $0).isEmpty }
            Button(hasVisuals ? "Open readings, figures & tables" : "Open assigned readings", action: open)
        case .echoBoards:
            if let echoSession, EchoStudyLinks(session: echoSession).canOpenPages {
                Button("Open book") { openBook(echoSession) }
                    .accessibilityHint(echoSession.firstQuestion == 0 ? "Opens the formula appendix" :
                        "Opens chapter \(echoSession.chapter) at the assigned questions")
            } else {
                Button("Open Echo Boards plan", action: open)
            }
        case .anki:
            if plan.owner == .partner {
                Link("Open AnkiMobile", destination: URL(string: "anki://")!)
            } else {
                let queue = AnkiQueuePlan(state: plan, today: day)
                if AnkiQueueReceipt.read(for: queue) != nil, let url = queue.cardSearchURL {
                    Link("Open matched Anki cards", destination: url)
                } else {
                    Link("Sync AnkiMobile", destination: URL(string: "anki://x-callback-url/sync")!)
                }
            }
        case .exercise:
            Button("Open workout", action: open)
        case .spanish:
            Button("Open Speak") {
                openURL(URL(string: "speak://")!) { opened in
                    if !opened { openURL(URL(string: "https://apps.apple.com/us/app/speak-language-learning/id1286609883")!) }
                }
            }
        case .fuel:
            Button("Log food or fluids", action: open)
        case .reading:
            if let item = plan.criticalCareReadings(on: day).first, let url = item.url {
                Link("Open today’s reading", destination: url)
                ReadAloudButton(title: item.title, key: "ibcc:" + item.id, label: "Listen",
                                checkoff: store.criticalCareCheckoff(item)) { [stop = item.readAloudStop] in
                    try await item.isTrial || ReadAloudSource.isAbstractLink(url) ? ReadAloudSource.abstract(url)
                        : ReadAloudSource.web(url, stop: stop)
                }
            }
            Button("Open reading list", action: open)
        case .ultrasound:
            Button("Open scans", action: open)
        case .ite:
            Button(plan.isDone(.ite, on: day) ? "Review ITE plan" : "Answer today’s questions", action: open)
        }
    }

    private func toggle(from displayedPlan: PlanState, wasDone: Bool) {
        guard Day.key(day) == Day.key(Date()) else { store.reload(); return }
        store.edit { plan in
            guard plan.owner == displayedPlan.owner, plan.isDone(habit, on: day) == wasDone,
                  !planned || plan.isScheduled(habit, on: day),
                  habit != .guidelines || plan.guidelineSections(on: day).map(\.id) == displayedPlan.guidelineSections(on: day).map(\.id),
                  habit != .podcast || plan.podcastSelectionID(on: day) == displayedPlan.podcastSelectionID(on: day),
                  habit != .echoBoards || plan.echoSession(on: day)?.id == displayedPlan.echoSession(on: day)?.id else { return }
            plan.toggle(habit, on: day)
        }
    }
}

extension CatalogEpisode {
    func playbackLink(startingAt seconds: Int) -> (title: LocalizedStringKey, url: URL)? {
        guard let feed = PodcastCatalog.feed(named: show) else { return nil }
        if let url = destination(in: feed, startingAt: seconds) { return ("Open assigned episode", url) }
        return ("Open show in Podcasts", feed.page)
    }
}

private struct HabitLabel: View {
    @EnvironmentObject var store: Store
    let habit: Habit
    let day: Date
    let done: Bool
    var showsCheckmark = true

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(habit.title, systemImage: done && showsCheckmark ? "checkmark.circle.fill" : habit.symbol)
                .font(.headline).foregroundStyle(done ? .secondary : .primary)
            if habit == .echoBoards, let session = store.state.echoSession(on: day) {
                Text(session.actionTitle).font(.subheadline.bold())
                Text(session.topic).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(habit == .podcast ? store.state.podcastRowTitle(on: day) : store.state.detail(habit, on: day))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            }
        }
    }
}

struct PodcastQueueView: View {
    @EnvironmentObject var store: Store
    @Environment(\.openURL) private var openURL
    @ViewState private var visibleCounts: [String:Int] = [:]
    @ViewState private var draft = ""
    @ViewState private var showName = ""
    @ViewState private var weekday = 2

    var body: some View {
        List {
            let plan = store.state
            let preview = plan.checklistStartsTomorrow(on: store.today)
            let day = preview ? PlanState.checklistStart : store.today
            let key = Day.key(day)
            let done = plan.isDone(.podcast, on: day)
            let part = plan.podcastPart(on: day)
            let pick = (part?.catalogID ?? plan.catalogLog?[key]).flatMap(plan.episode)
            let study = plan.podcastStudy(on: day)
            Section(preview ? "Monday’s listening" : "Today’s listening") {
                if let part {
                    Text("Listen " + part.rangeText).font(.title3.bold()).monospacedDigit()
                    Text(part.title).font(.headline)
                    if let duration = part.duration {
                        Text("Episode length " + PodcastPart.clock(duration)).foregroundStyle(.secondary)
                    } else {
                        Text("Duration unavailable. If you reach the end early, tap Finished episode.").foregroundStyle(.secondary)
                    }
                } else {
                    Text(plan.detail(.podcast, on: day)).font(.headline)
                }
                if let pick {
                    Text(pick.show + " · " + pick.published)
                    Text(part?.manual != nil ? "Manual queue" : (part?.start ?? 0) > 0 ? "Continue your episode" : plan.podcastReason(pick, study: study)).foregroundStyle(.secondary)
                    if let part, !preview, !done {
                        NavigationLink("Listen in On Track") {
                            AssignedPodcastPlayer(part: part, episode: pick, day: day)
                        }
                    }
                    if let playback = pick.playbackLink(startingAt: part?.start ?? 0) {
                        Link(playback.title, destination: playback.url)
                    }
                }
                if !preview, !done, part != nil, plan.personal.podcastPlayback?[key] == nil {
                    Stepper("Time today · \(plan.listeningMinutes(on: day)) min", value: Binding(get: {
                        plan.listeningMinutes(on: day)
                    }, set: { minutes in
                        store.edit { state in
                            guard !state.isDone(.podcast, on: day) else { return }
                            if state.listeningBudgets == nil { state.listeningBudgets = [:] }
                            state.listeningBudgets?[key] = minutes
                        }
                    }), in: 5...90, step: 5)
                }
                if !preview && (done || part != nil) {
                    Button(done ? "Undo listening" : part?.finished == true ? "Finished episode" : "Done with today’s part") {
                        toggle(on: day, plan: plan, finishEpisode: false)
                    }
                    if !done, let part {
                        if !part.finished {
                            Button("Finished episode") { toggle(on: day, plan: plan, finishEpisode: true) }
                        }
                        Button("Skip episode") {
                            store.edit { current in
                                guard !current.isDone(.podcast, on: day), current.podcastSelectionID(on: day) == plan.podcastSelectionID(on: day) else { return }
                                current.skipPodcastPart(part)
                            }
                        }
                    }
                }
            }
            Section("Usual listening time") {
                Stepper("Weekdays · \(plan.weekdayListeningMinutes ?? 15) min", value: Binding(get: {
                    plan.weekdayListeningMinutes ?? 15
                }, set: { minutes in store.edit { $0.weekdayListeningMinutes = minutes } }), in: 5...90, step: 5)
                Stepper("Weekends · \(plan.weekendListeningMinutes ?? 25) min", value: Binding(get: {
                    plan.weekendListeningMinutes ?? 25
                }, set: { minutes in store.edit { $0.weekendListeningMinutes = minutes } }), in: 5...90, step: 5)
                Text("These are your full targets. While the habit builds, listening starts at 10 minutes a day (see Plan › Daily build-up). A minimum workout or poor sleep after call shortens listening to 10 minutes or less.").font(.footnote)
            }
            Section("Up next by show") {
                ForEach(PodcastCatalog.feeds(for: plan.owner), id: \.name) { feed in
                    DisclosureGroup(feed.name) {
                        let limit = visibleCounts[feed.name] ?? 4
                        let next = plan.upcoming(shows: [feed.name], study: study, on: day)
                        if next.isEmpty { Text("No matching unplayed episodes").foregroundStyle(.secondary) }
                        ForEach(next.prefix(limit)) { item in
                            VStack(alignment: .leading) {
                                Text(item.title)
                                Text(item.published + " · " + plan.podcastReason(item, study: study))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if next.count > limit {
                            Button("Show more episodes") { visibleCounts[feed.name] = limit + 10 }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
            Section("Add an episode or show") {
                HStack {
                    TextField("Episode or show", text: $draft).onSubmit(add)
                    Button("Add", action: add).disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section("Manual queue") {
                if store.state.podcastQueue.isEmpty {
                    Text("Empty. The listening plan chooses today’s episode.").foregroundStyle(.secondary)
                }
                ForEach(store.state.episodes) { Text($0.title) }
                    .onDelete { offsets in
                        let ids = offsets.map { store.state.episodes[$0].id }
                        store.edit { plan in
                            plan.episodes.removeAll { ids.contains($0.id) }
                        }
                    }
                    .onMove { offsets, target in
                        var ordered = store.state.episodes
                        ordered.move(fromOffsets: offsets, toOffset: target)
                        store.edit { plan in
                            // Keep entries added or consumed since these rows were displayed.
                            let current = Dictionary(uniqueKeysWithValues: plan.episodes.map { ($0.id, $0) })
                            let visible = Set(ordered.map(\.id))
                            var merged = ordered.compactMap { current[$0.id] }
                                + plan.episodes.filter { !visible.contains($0.id) }
                            for i in merged.indices { merged[i].restoredOrder = nil }
                            plan.episodes = merged
                        }
                    }
            }
            if plan.owner == .partner {
                Section("Your shows") {
                    Text("Each day gives you the newest episode you haven’t heard, rotating through " + PodcastCatalog.feeds(for: .partner).map(\.name).joined(separator: ", ") + ".").font(.footnote)
                }
            } else {
            Section("Shows in your study plan") {
                ForEach(store.binding(\.personal.shows)) { $show in
                    VStack(alignment: .leading) {
                        TextField("Show", text: $show.name)
                        Picker("Weekday", selection: $show.weekday) {
                            ForEach(1...7, id: \.self) { Text(Day.cal.weekdaySymbols[$0 - 1]).tag($0) }
                        }
                    }
                }
                .onMove { offsets, target in store.edit { $0.personal.shows.move(fromOffsets: offsets, toOffset: target) } }
                .onDelete { offsets in store.edit { $0.personal.shows.remove(atOffsets: offsets) } }
                TextField("New show", text: $showName)
                Picker("Weekday", selection: $weekday) {
                    ForEach(1...7, id: \.self) { Text(Day.cal.weekdaySymbols[$0 - 1]).tag($0) }
                }
                Button("Add show") {
                    store.edit { $0.personal.shows.append(PodcastShow(name: showName.trimmingCharacters(in: .whitespaces), weekday: weekday)) }
                    showName = ""
                }.disabled(showName.trimmingCharacters(in: .whitespaces).isEmpty)
                Text("Every five new episodes, aim for one each from This Week in Cardiology, Critical Care Time, The Curbsiders, and journal club, plus a guest show picked at random.").font(.footnote)
                Text("The weekly slot gives you the newest eligible roundup. Other slots follow your guideline, echo, trial, and board topics. CardioNerds is an occasional guest after four other completed episodes.").font(.footnote)
            }
            }
            let parts = (plan.listeningDays ?? [:]).mapValues { $0.title + " · " + $0.rangeText }
            let heard = parts.merging(plan.podcastLog.merging(plan.personal.rotationLog) { first, _ in first }) { part, _ in part }.sorted { $0.key > $1.key }
            if !heard.isEmpty {
                Section("Listened") {
                    ForEach(heard, id: \.key) { item in
                        VStack(alignment: .leading) {
                            Text(item.value)
                            Text(item.key).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Podcasts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
            ToolbarItem(placement: .bottomBar) {
                Button("Open Podcasts") { if let u = URL(string: "podcasts://") { openURL(u) } }
            }
        }
    }

    private func toggle(on day: Date, plan: PlanState, finishEpisode: Bool) {
        store.edit { current in
            guard current.owner == plan.owner, current.isDone(.podcast, on: day) == plan.isDone(.podcast, on: day),
                  current.podcastSelectionID(on: day) == plan.podcastSelectionID(on: day) else { return }
            current.toggle(.podcast, on: day, finishEpisode: finishEpisode)
        }
    }

    func add() {
        let t = draft.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !store.state.podcastQueue.contains(t) else { return }
        store.edit { if !$0.podcastQueue.contains(t) { $0.episodes.append(Episode(t)) } }
        draft = ""
    }
}
