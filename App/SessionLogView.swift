import SwiftUI
import Charts

struct SessionEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @ViewState var session: ExerciseSession

    var body: some View {
        let stage = store.state.trainingStage(session.date ?? store.today)
        Form {
            Section(session.name) {
                Text("Enter the weight and reps you actually did for each working set, then check it off. Only checked sets count toward your next workout.")
                    .font(.subheadline)
                Stepper("Duration: \(session.minutes) min", value: $session.minutes, in: 1...600)
                Toggle("Warm-up done", isOn: $session.warmup)
                if session.light {
                    LabeledContent("Distance (mi)") {
                        TextField("Optional", value: $session.distanceMiles, format: .number)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                }
            }
            ForEach($session.moves) { $move in
                Section(move.name) {
                    if let day = session.date, let advice = store.state.liftSuggestion(for: move, on: day, stage: stage) {
                        LiftGuidanceRow(move: $move, suggestion: advice)
                    }
                    ForEach($move.sets) { $set in
                        let number = (move.sets.firstIndex { $0.id == set.id } ?? 0) + 1
                        SetEntry(set: $set, number: number, unit: store.state.unit, measure: move.measure) {
                            let id = set.id
                            move.sets.removeAll { $0.id == id }
                        }
                    }
                    Button("Add set") {
                        let last = move.sets.last
                        move.sets.append(LoggedSet(pounds: last?.pounds, count: last?.count ?? move.target))
                    }
                    Picker("Effort", selection: $move.effort) {
                        Text("Choose effort").tag(nil as String?)
                        ForEach(["Easy", "Right", "Hard"], id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    TextField("Exercise note", text: Binding(get: { move.note ?? "" }, set: { move.note = $0 }), axis: .vertical)
                    if session.prenatal != true, store.state.owner == .partner, let load = store.state.qualifying(move.name, gate: false, on: store.today) {
                        let lower = ["squat","deadlift","leg press","hip thrust","lunge","glute","leg curl","leg extension"].contains { move.name.lowercased().contains($0) }
                        let unit = store.state.unit
                        let next = unit.display(load) + (unit == .lb ? (lower ? 10 : 5) : (lower ? 5 : 2.5))
                        Text("Two sessions at target. Suggested next load: \(next.formatted(.number.precision(.fractionLength(0...2)))) \(unit.rawValue).")
                    }
                }
            }
            Section {
                Picker("Any back symptoms?", selection: $session.backSymptoms) {
                    Text("Choose").tag(nil as Bool?)
                    Text("No").tag(Optional(false))
                    Text("Yes").tag(Optional(true))
                }
                Button("Finish and save session") {
                    store.edit { $0.finish(session, on: store.today) }
                    if store.saveError == nil { dismiss() }
                }
                .disabled(session.date.map(Day.key) != Day.key(store.today) || session.backSymptoms == nil ||
                    ((store.state.owner != .partner || !session.light) && session.moves.allSatisfy { $0.completed.isEmpty }) ||
                    session.moves.flatMap(\.completed).contains { $0.count <= 0 || ($0.pounds ?? 0) < 0 } || (session.distanceMiles ?? 0) < 0)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Session log")
        .onChange(of: session) { _, changed in store.edit { if changed.prenatal == true { $0.prenatalDraft = changed } else { $0.sessionDraft = changed } } }
    }
}

private struct SetEntry: View {
    @Binding var set: LoggedSet
    @ViewState private var weightText = ""
    @FocusState private var editingWeight: Bool
    let number: Int
    let unit: LoadUnit
    let measure: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button {
                set.done.toggle()
            } label: {
                Image(systemName: set.done ? "checkmark.square.fill" : "square")
                Text("\(number)").monospacedDigit()
            }
            .accessibilityLabel("Set \(number) done").accessibilityValue(set.done ? "Yes" : "No")
            Spacer(minLength: 0)
            TextField("–", text: $weightText)
                .keyboardType(.decimalPad).focused($editingWeight).accessibilityLabel("Set \(number) weight in \(unit.rawValue)")
                .multilineTextAlignment(.trailing).frame(minWidth: 45, maxWidth: 66)
                .textFieldStyle(.roundedBorder)
            Text(unit.rawValue).foregroundStyle(.secondary)
            Text("×").foregroundStyle(.secondary)
            TextField("0", value: $set.count, format: .number)
                .keyboardType(.numberPad).accessibilityLabel("Set \(number) \(measure)")
                .multilineTextAlignment(.trailing).frame(width: 44).textFieldStyle(.roundedBorder)
            Text(measure).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button(action: remove) { Image(systemName: "minus.circle") }
                .accessibilityLabel("Remove set \(number)")
        }.buttonStyle(.borderless)
        .onAppear { showSavedWeight() }
        .onChange(of: set.pounds) { if !editingWeight { showSavedWeight() } }
        .onChange(of: unit) { showSavedWeight() }
        .onChange(of: weightText) {
            guard editingWeight else { return }
            let raw = weightText.trimmingCharacters(in: .whitespaces)
            if raw.isEmpty { set.pounds = nil; return }
            let separator = Locale.current.decimalSeparator ?? "."
            let normalized = raw.replacingOccurrences(of: separator, with: ".")
            // Leave the user's decimal separator in the field while a fractional load is being typed.
            let pounds = Double(normalized).map(unit.pounds)
            set.pounds = pounds?.isFinite == true ? pounds : -1
        }
    }

    private func showSavedWeight() {
        weightText = set.pounds.map { unit.display($0).formatted(.number.grouping(.never).precision(.fractionLength(0...3))) } ?? ""
    }
}

private struct LiftGuidanceRow: View {
    @EnvironmentObject private var store: Store
    @Binding var move: LoggedMove
    let suggestion: LiftSuggestion

    var body: some View {
        let unit = store.state.unit
        let step = store.state.liftIncrement(move.name)
        let sets = suggestion.sets
        let weighted = sets.contains { $0.pounds != nil }
        VStack(alignment: .leading, spacing: 6) {
            if let last = suggestion.lastSession {
                Text("Last logged · " + last).font(.footnote).foregroundStyle(.secondary)
            }
            if weighted {
                let labels = sets.map { set in
                    (set.pounds.map(unit.label) ?? "Choose weight") + " × \(set.count)"
                }
                let allSame = labels.allSatisfy { $0 == labels.first }
                Text("Suggested · " + (allSame ? "\(sets.count) × (\(labels[0]))" : labels.joined(separator: ", ")))
                    .font(.subheadline.weight(.semibold))
            }
            Text(suggestion.reason).font(.footnote)
            if move.name.localizedCaseInsensitiveContains("dumbbell") {
                Text("Enter the weight of one dumbbell.").font(.caption).foregroundStyle(.secondary)
            } else if move.name.localizedCaseInsensitiveContains("barbell") {
                Text("Enter the total including the bar.").font(.caption).foregroundStyle(.secondary)
            }
            Menu("Equipment step · " + unit.label(step)) {
                let steps: [Double] = unit == .lb ? [1, 1.25, 2.5, 5, 10, 20] : [0.5, 1, 1.25, 2.5, 5, 10]
                ForEach(steps, id: \.self) { value in
                    Button("\(value.formatted()) \(unit.rawValue)") {
                        store.edit { plan in
                            if plan.liftIncrements == nil { plan.liftIncrements = [:] }
                            plan.liftIncrements?[move.name] = unit.pounds(value)
                        }
                    }
                }
            }.font(.footnote)
            if weighted && zip(move.sets, sets).contains(where: { !$0.0.done && ($0.0.pounds != $0.1.pounds || $0.0.count != $0.1.count) }) {
                Button("Use suggestion for unchecked sets") {
                    for i in move.sets.indices where sets.indices.contains(i) && !move.sets[i].done {
                        move.sets[i].pounds = sets[i].pounds
                        move.sets[i].count = sets[i].count
                    }
                }.font(.footnote).buttonStyle(.borderless)
            }
        }
    }
}

struct ExerciseHistoryView: View {
    @EnvironmentObject var store: Store
    @ViewState var week: Date
    var body: some View {
        let history = store.state.exerciseHistory ?? []
        let records = history.filter { $0.date.map(Day.startOfWeek) == week }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        List {
            Section("Week of " + week.formatted(date: .abbreviated, time: .omitted)) {
                HStack {
                    Button("Previous") { week = Day.add(-7, to: week) }
                    Spacer()
                    Button("Next") { week = Day.add(7, to: week) }.disabled(week >= Day.startOfWeek(store.today))
                }.buttonStyle(.borderless)
                Text("\(records.count) sessions · \(records.reduce(0) { $0 + $1.minutes }) min")
                Text("\(records.filter { !$0.light }.count) strength · \(records.filter(\.light).count) light")
                ForEach(records) { record in
                    NavigationLink(record.name) { List {
                        Text("\(record.date!.formatted(date: .abbreviated, time: .omitted)) · \(record.minutes) min")
                        if let miles = record.distanceMiles { Text("\(miles.formatted()) mi") }
                        Text(record.warmup ? "Warm-up completed" : "Warm-up unchecked")
                        Toggle("Back symptoms during or after session", isOn: Binding(get: { store.state.exerciseHistory?.first(where: { $0.id == record.id })?.backSymptoms == true }, set: { symptoms in
                            store.edit { plan in
                                if let i = plan.exerciseHistory?.firstIndex(where: { $0.id == record.id }) {
                                    plan.exerciseHistory?[i].backSymptoms = symptoms
                                    if plan.sessionDraft?.id == record.id { plan.sessionDraft?.backSymptoms = symptoms }
                                }
                            }
                        }))
                        ForEach(record.moves) { move in Section(move.name) { MoveSummary(move: move, unit: store.state.unit) } }
                    }.navigationTitle(record.name) }
                }
            }
            Section("Exercises") {
                ForEach(Set(history.flatMap { $0.moves.map(\.name) }).sorted(), id: \.self) { name in
                    NavigationLink(name) { LiftHistory(name: name) }
                }
            }
            if !store.state.loads.isEmpty {
                Section("Original last-load entries") {
                    let exercises = (store.state.workouts + (store.state.legacyWorkouts ?? [])).flatMap(\.exercises)
                    ForEach(store.state.loads.keys.sorted(), id: \.self) { key in
                        LabeledContent(exercises.first { $0.id.uuidString == key }?.name ?? key, value: store.state.loads[key] ?? "")
                    }
                }
            }
        }.navigationTitle("Exercise history")
    }
}

private struct MoveSummary: View {
    let move: LoggedMove
    let unit: LoadUnit
    var body: some View {
        ForEach(move.sets) { set in
            let load = set.pounds.map { " × " + unit.display($0).formatted(.number.precision(.fractionLength(0...2))) + " " + unit.rawValue } ?? ""
            Label("\(set.count) \(move.measure)\(load)", systemImage: set.done ? "checkmark.square" : "square")
        }
        if let effort = move.effort { Text("Effort: " + effort) }
        if let note = move.note, !note.isEmpty { Text(note) }
    }
}

private struct LiftHistory: View {
    @EnvironmentObject var store: Store
    let name: String
    var body: some View {
        let rows = store.state.history(name)
        let unit = store.state.unit
        List {
            if let best = rows.compactMap({ $0.1.best }).max(by: { ($0.pounds ?? 0, $0.count) < ($1.pounds ?? 0, $1.count) }) {
                let weight = unit.display(best.pounds ?? 0)
                LabeledContent("Best set", value: "\(weight.formatted()) \(unit.rawValue) × \(best.count)")
                if let max = rows.compactMap({ $0.1.estimatedMax }).max() {
                    LabeledContent("Estimated 1RM (Epley)", value: "\(unit.display(max).formatted(.number.precision(.fractionLength(0...1)))) \(unit.rawValue)")
                }
                Section("Top set (\(unit.rawValue))") {
                    Chart {
                        ForEach(rows.map { $0.0 }.reversed()) { session in
                            if let date = session.date, let load = session.moves.first(where: { $0.name == name })?.best?.pounds {
                                LineMark(x: .value("Date", date), y: .value("Weight", unit.display(load))).symbol(.circle)
                            }
                        }
                    }.frame(height: 150)
                }
            } else if let best = rows.flatMap({ $0.1.completed }).max(by: { $0.count < $1.count }) {
                let measure = rows.first?.1.measure ?? "reps"
                LabeledContent("Best set", value: "\(best.count) \(measure)")
                Section("Completed volume (\(measure))") {
                    Chart {
                        ForEach(rows.map { $0.0 }.reversed()) { session in
                            if let date = session.date, let move = session.moves.first(where: { $0.name == name && $0.measure == measure }), !move.completed.isEmpty {
                                LineMark(x: .value("Date", date), y: .value(measure, move.completed.reduce(0) { $0 + $1.count })).symbol(.circle)
                            }
                        }
                    }.frame(height: 150)
                }
            }
            ForEach(rows.map { $0.0 }) { record in
                Section(record.date?.formatted(date: .abbreviated, time: .omitted) ?? "Imported · date unknown") {
                    if let move = record.moves.first(where: { $0.name == name }) { MoveSummary(move: move, unit: unit) }
                }
            }
        }.navigationTitle(name)
    }
}
