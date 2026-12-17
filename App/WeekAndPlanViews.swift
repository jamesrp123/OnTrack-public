import SwiftUI

struct WeekView: View {
    @EnvironmentObject var store: Store
    @ViewState private var offset = 0

    var body: some View {
        let start = Day.add(offset * 7, to: Day.startOfWeek(store.today))
        let days = (0..<7).map { Day.add($0, to: start) }
        let todayStart = Day.add(0, to: store.today)
        NavigationStack {
            List {
                DaySwitcherRow()
                Section {
                    Grid(horizontalSpacing: 4, verticalSpacing: 10) {
                        GridRow {
                            Text("")
                            ForEach(days, id: \.self) { d in
                                VStack(spacing: 0) {
                                    Text(d.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(.secondary)
                                    Text(d.formatted(.dateTime.day())).font(.caption)
                                        .fontWeight(d == todayStart ? .bold : .regular)
                                        .foregroundStyle(d == todayStart ? Color.accentColor : Color.primary)
                                }
                            }
                            Text("")
                        }
                        ForEach(store.state.visibleHabits.filter { $0 != .fuel }) { h in
                            let hits = days.filter { store.state.isScheduled(h, on: $0) && store.state.isDone(h, on: $0) }.count
                            let goal = days.filter { store.state.isScheduled(h, on: $0) }.count
                            GridRow {
                                Label(h.short, systemImage: h.symbol).labelStyle(.iconOnly)
                                    .foregroundStyle(h.tint).frame(width: 26)
                                    .accessibilityLabel(h.title)
                                ForEach(days, id: \.self) { d in
                                    cell(h, d, future: d > todayStart)
                                }
                                Text("\(hits)/\(goal)").font(.caption).monospacedDigit()
                                    .foregroundStyle(goal > 0 && hits >= goal ? Color.green : Color.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                } footer: {
                    Text("Tap a square to check it off or undo it. Faded squares are days the item is not planned.")
                }
                if store.state.owner != .partner {
                    let sessions = store.state.echoSchedule(asOf: store.today).filter { days.map(Day.key).contains(Day.key($0.date)) }
                    if !sessions.isEmpty {
                        Section("Echo boards") {
                            ForEach(sessions) { EchoBoardRow(session: $0) }
                        }
                    }
                }
                let statusDate = offset == 0 ? todayStart : days[6]
                PregnancyTimelineSection(on: statusDate)
                if let fuel = store.state.fuel { FuelWeek(plan: fuel, days: days, today: todayStart, scheduled: { store.state.isScheduled(.fuel, on: $0) }, goal: { store.state.fuelGoal(on: $0) }) }
                if offset == 0 && store.state.owner != .partner && !store.state.workouts.isEmpty {
                    Section("Training cycle · seven sessions") {
                        let current = store.state.workoutLog[Day.key(store.today)] ?? store.state.nextWorkout
                        ForEach(0..<7, id: \.self) { day in
                            let slot = current / 7 * 7 + day
                            let completedDay = store.state.workoutLog.first { $0.value == slot }?.key
                            let historical = completedDay.flatMap { key in store.state.exerciseHistory?.first { $0.date.map(Day.key) == key } }
                            let i = slot == current ? store.state.effectiveIndex(store.today) : store.state.scheduledIndex(slot, on: store.today)
                            let saved = completedDay.flatMap { store.state.priorWorkoutDays?[$0] }
                            let optional = completedDay == nil && slot != current && day == 5 && store.state.accessoryEligible(on: store.today)
                            LabeledContent("\(day + 1). " + (historical?.name ?? saved?.name ?? (optional ? "Walk or shoulders & arms" : store.state.workouts[i].name)),
                                value: (slot == current ? "Today · " : "") + (optional ? "Readiness check" : (historical?.light ?? saved.flatMap { workout in store.state.workouts.firstIndex { $0.id == workout.id } }.map { $0 >= store.state.workouts.count - 2 } ?? (i >= store.state.workouts.count - 2)) ? "Light" : "Strength"))
                        }
                    }
                }
                Section("Week") {
                    ForEach(store.state.visibleHabits.filter { $0 != .fuel }) { h in
                        let hits = days.filter { store.state.isScheduled(h, on: $0) && store.state.isDone(h, on: $0) }.count
                        let goal = days.filter { store.state.isScheduled(h, on: $0) }.count
                        HStack {
                            Label(h.title, systemImage: h.symbol)
                            Spacer()
                            ProgressView(value: Double(min(hits, max(goal, 1))), total: Double(max(goal, 1)))
                                .tint(h.tint).frame(width: 110)
                        }
                    }
                    LabeledContent("Streak", value: "\(store.state.streak(asOf: min(days[6], todayStart), dayStillOpen: offset == 0)) days")
                    NavigationLink("Exercise history") { ExerciseHistoryView(week: start) }
                    if store.state.owner != .partner { LabeledContent("Guideline sections read",
                                   value: "\(Set(store.state.personal.readingLog.filter { $0.key <= Day.key(days[6]) }.values.joined()).intersection(GuidelineSection.assignedIDs).count) of \(GuidelineSection.assignedSections.count)") }
                }
            }
            .navigationTitle(offset == 0 ? "This week" : "Week of \(start.formatted(.dateTime.month().day()))")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { offset -= 1 } label: { Image(systemName: "chevron.left") }
                    Button { offset += 1 } label: { Image(systemName: "chevron.right") }.disabled(offset >= 0)
                }
            }
        }
        .readAloudBar()
    }

    func cell(_ h: Habit, _ d: Date, future: Bool) -> some View {
        let done = store.state.isDone(h, on: d)
        let planned = store.state.isScheduled(h, on: d)
        let owner = store.state.owner
        let selection = h == .podcast && !future ? store.state.podcastSelectionID(on: d) : nil
        let readingIDs = h == .guidelines && !future ? store.state.guidelineSections(on: d).map(\.id) : []
        return Button {
            store.edit { state in
                guard state.owner == owner, state.isDone(h, on: d) == done,
                      h != .guidelines || state.guidelineSections(on: d).map(\.id) == readingIDs,
                      h != .podcast || state.podcastSelectionID(on: d) == selection else { return }
                state.toggle(h, on: d)
            }
        } label: {
            RoundedRectangle(cornerRadius: 6)
                .fill(done ? h.tint : Color.secondary.opacity(planned ? 0.22 : 0.07))
                .frame(height: 30)
                .overlay { if done { Image(systemName: "checkmark").font(.caption).bold().foregroundStyle(.white) } }
        }
        .buttonStyle(.borderless)
        .disabled(future || (store.state.checklistStartsTomorrow(on: d) && !done) || (h == .echoBoards && !planned && !done) || (h == .fuel && store.state.fuelMet(on: d)))
        .accessibilityLabel("\(h.title), \(d.formatted(.dateTime.weekday(.wide))), \(done ? "done" : planned ? "open" : "not planned")")
    }
}

struct PlanView: View {
    @EnvironmentObject var store: Store
    private let letters = ["S", "M", "T", "W", "T", "F", "S"]

    var body: some View {
        NavigationStack {
            Form {
                if store.state.owner != .partner {
                    NavigationLink("Adult echo boards") { EchoBoardSchedule() }
                    NavigationLink("Echo library and flagged questions") { EchoLibraryView() }
                }
                Section("Profile") {
                    Picker("Plan for", selection: Binding(get: { store.state.owner ?? .james }, set: { person in store.edit { $0.select(person) } })) {
                        ForEach(Owner.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if store.state.owner == .partner {
                        Toggle("Include Anki", isOn: Binding(get: { store.state.ankiEnabled != false }, set: { on in store.edit { $0.ankiEnabled = on } }))
                    }
                }
                Section {
                    ForEach(store.state.visibleHabits.filter { $0 != .echoBoards && $0 != .fuel && $0 != .ultrasound }) { h in
                        VStack(alignment: .leading, spacing: 8) {
                            Label(h.title, systemImage: h.symbol)
                            HStack(spacing: 6) {
                                ForEach(1...7, id: \.self) { wd in
                                    let on = (store.state.schedule[h.rawValue] ?? PlanState.defaultDays(h)).contains(wd)
                                    Button {
                                        store.edit { $0.changeSchedule(h, weekday: wd, on: Date()) }
                                    } label: {
                                        Text(letters[wd - 1]).font(.subheadline).fontWeight(.medium)
                                            .frame(maxWidth: .infinity, minHeight: 32)
                                            .background(on ? h.tint : Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 7))
                                            .foregroundStyle(on ? Color.white : Color.primary)
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(store.state.owner != .partner && h == .exercise)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("Planned days")
                } footer: {
                    Text("Only planned days count toward the ring, the widget and the streak.")
                }
                if store.state.habitRampActive {
                    Section {
                        ForEach(HabitRamp.habits.filter { store.state.visibleHabits.contains($0) }) { h in
                            LabeledContent {
                                Text(store.state.rampSummary(h, on: store.today)).multilineTextAlignment(.trailing)
                            } label: { Label(h.short, systemImage: h.symbol) }
                        }
                    } header: {
                        Text("Daily build-up")
                    } footer: {
                        Text("Like the workout plan, each habit starts small. After \(HabitRamp.buildAfter) completed days it moves to Build, and after \(HabitRamp.progressAfter) to your full targets below. A break of more than \(HabitRamp.breakDays) days starts that habit again at Show up.")
                    }
                }
                Section("Fuel") { NavigationLink("Daily targets and usual foods") { FuelSettings() } }
                Section("Study") {
                    if store.state.owner != .partner {
                        Stepper("Guideline study target · \(store.state.guidelineStudyMinutes) min",
                                value: store.binding(\.guidelineStudyMinutes), in: GuidelineStudyLoad.minuteRange, step: 5)
                        Stepper("Maximum sections per day · \(store.state.guidelinesPerDay)",
                                value: store.binding(\.guidelinesPerDay), in: 1...6)
                        NavigationLink("Guideline reading list") { GuidelineListView() }
                    }
                    if store.state.owner == .partner { NavigationLink("Critical care reading") { CriticalCareReadingView() } }
                    if store.state.visibleHabits.contains(.anki) { NavigationLink("Anki plan") { AnkiView() } }
                    NavigationLink("Spanish practice and modules") { SpeakView() }
                    NavigationLink(store.state.owner == .partner ? "Podcasts" : "Podcasts and rotation") { PodcastQueueView() }
                }
                Section("Exercise") {
                    Picker("Weight unit", selection: store.binding(\.unit)) { ForEach(LoadUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    NavigationLink("Workouts and logs") { WorkoutView() }
                }
                Section {
                    Toggle("Evening reminder", isOn: Binding(
                        get: { store.state.remindersOn },
                        set: { on in
                            if on { Reminders.enable { allowed in store.edit { $0.remindersOn = allowed } } } else { store.edit { $0.remindersOn = false } }
                        }))
                    if store.state.remindersOn {
                        DatePicker("Time", selection: Binding(
                            get: {
                                Day.cal.date(bySettingHour: store.state.reminderHour, minute: store.state.reminderMinute,
                                             second: 0, of: Date()) ?? Date()
                            },
                            set: {
                                let c = Day.cal.dateComponents([.hour, .minute], from: $0)
                                store.edit {
                                    $0.reminderHour = c.hour ?? 19
                                    $0.reminderMinute = c.minute ?? 30
                                }
                            }), displayedComponents: .hourAndMinute)
                    }
                } header: {
                    Text("Reminder")
                } footer: {
                    Text("One notification naming what is still open. Nothing is sent on a day that is already finished.")
                }
            }
            .navigationTitle("Plan")
        }
        .readAloudBar()
    }
}
