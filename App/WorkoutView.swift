import SwiftUI

struct WorkoutView: View {
    @EnvironmentObject var store: Store
    @ViewState private var index: Int?
    @ViewState private var newName = ""
    @ViewState private var newDose = ""
    @ViewState private var confirmTechniqueBar = false

    var body: some View {
        let count = store.state.workouts.count
        let preview = store.state.checklistStartsTomorrow(on: store.today)
        let planned = count == 0 ? 0 : store.state.effectiveIndex(store.today)
        let i = min(index ?? planned, max(count - 1, 0))
        let james = store.state.owner != .partner
        let choice = store.state.choice(store.today)
        let stage = store.state.trainingStage(store.today)
        List {
            if let slot = store.state.legacyWorkoutSlots?[Day.key(store.today)],
               let archive = store.state.legacyWorkouts, !archive.isEmpty {
                Section("Completed today · previous program") {
                    Text(archive[slot % archive.count].name)
                    Button("Undo completion") { store.edit { if $0.isDone(.exercise, on: store.today) { $0.toggle(.exercise, on: store.today) } } }
                }
            }
            if count > 0 && store.state.prenatalTraining {
                PrenatalWorkoutSections(index: planned)
            } else if count > 0 {
                if i == planned {
                    Section(james ? store.state.workouts[i].name : "Session log") {
                        if james {
                            ForEach(store.state.sessionExercises(in: i, on: store.today)) { exercise in
                                LabeledContent(exercise.name, value: store.state.trainingDose(exercise, in: i, on: store.today))
                                    .font(.subheadline)
                            }
                        }
                        NavigationLink {
                            SessionEditor(session: store.state.session(in: i, on: store.today))
                        } label: {
                            Label("Log weight and reps", systemImage: "list.clipboard")
                        }.disabled(preview)
                    }
                }
                if james {
                    Section("Phase \(stage.phase) · \(stage.title) · Visit block \(stage.week)") {
                        let slot = store.state.workoutLog[Day.key(store.today)] ?? store.state.nextWorkout
                        if let start = store.state.rotationStart, i == start + 2 {
                            Text("Short upper-body visit. Keep three reps in reserve on shoulders and arms.")
                        } else {
                            Text(store.state.scheduledIndex(slot, on: store.today) != planned ? "Recovery replaces today's strength session." : ["Full body with a squat emphasis.", "Light day after squat-focused training.", "Full body with a hinge emphasis.", "Light day after hinge-focused training.", "Full body with supported leg work.", "Light day after leg press and bridges.", "Easy mobility before the next strength session."][slot % 7])
                        }
                        if i == planned, store.state.workouts[i].exercises.first?.name == "Brisk walk", let miles = store.state.walkingDistanceGoal(store.today) {
                            Text("Optional distance · \(miles.formatted(.number.precision(.fractionLength(2)))) mi. Stay conversational and finish at the time cap.")
                        }
                        if let reason = stage.reason { Text("Deload · " + reason + ". Use an easy load and comfortable range.") }
                        if stage.returning {
                            Text("Four weeks away from regular lifting. Start with easy practice sets and log a fresh working weight.")
                        }
                        if i >= count - 2 {
                            Text("Keep the walk or bike conversational and the core work comfortable.")
                        } else if !stage.reduced && !choice.minimum && store.state.rotationStart.map({ $0 + 2 }) != i {
                            Text(["Choose an easy weight you could lift at least four more times.", stage.buildIntro ? "Give the first two lifts a second set. Leave about three reps in reserve." : "Leave about three reps in reserve on each working set.", "Finish each working set with about two reps in reserve."][stage.phase - 1])
                        }
                    }
                    Section("Readiness") {
                        let slot = store.state.workoutLog[Day.key(store.today)] ?? store.state.nextWorkout
                        if slot % 7 == 5 && stage.phase == 3 {
                            if store.state.accessoryEligible(on: store.today) {
                                Toggle("Feeling recovered for shoulders & arms", isOn: Binding(get: {
                                    choice.accessoryReady == true
                                }, set: { value in
                                    index = nil
                                    store.edit { plan in
                                        var selected = plan.choice(store.today)
                                        selected.accessoryReady = value
                                        if plan.sessionChoices == nil { plan.sessionChoices = [:] }
                                        plan.sessionChoices?[Day.key(store.today)] = selected
                                        plan.sessionDraft = nil
                                    }
                                }))
                            } else {
                                Text("Keep the walk until your last three full lifts within 14 days were comfortable and the deload is over.")
                            }
                        }
                        Toggle("Poor sleep after call", isOn: choiceBinding(\.poorSleep))
                        Toggle("Soreness limits normal movement", isOn: choiceBinding(\.sore))
                        Toggle("Back more symptomatic today", isOn: choiceBinding(\.back))
                        Toggle("Minimum day · 10 minutes", isOn: choiceBinding(\.minimum))
                    }.disabled(store.state.isDone(.exercise, on: store.today))
                }
                Section {
                    Picker("Workout", selection: Binding(get: { i }, set: { index = $0 })) {
                        ForEach((0..<count).filter { n in
                            guard let start = store.state.rotationStart else { return true }
                            if n == start + 2 { return planned == n }
                            if stage.phase == 1 { return n != start && n != start + 1 }
                            return n != 1 && n != 2 || n == planned
                        }, id: \.self) { n in
                            Text(store.state.workouts[n].name + (n == planned ? (preview ? " (Monday)" : " (today)") : "")).tag(n)
                        }
                    }
                    TextField("Workout name", text: store.binding(\.workouts)[i].name)
                }
                Section("Session") {
                    Text("\(james ? "About " : "")\(store.state.sessionMinutes(store.today, index: i)) minutes")
                    if store.state.owner == .partner { Text("Keep your neck relaxed and use chest support on rows. Reduce range or resistance if symptoms worsen during exercise or the next morning. Severe pain needs assessment before lifting. New weakness, clumsy hands, trouble walking or sudden severe neck pain needs urgent assessment.")
                        Text("Keep several comfortable reps in reserve. Repeat a shorter session whenever needed.") } else if i < count - 2 {
                        Text("On challenging squats, hinges, presses and pulls, rest about 2–3 minutes. For lighter accessory and core sets, 60–90 seconds usually works. Take longer if you need it for the next set.")
                        Text("Use the 10-minute minimum on call. Shorten the core lever or range if your back feels worse.")
                    }
                }.font(.subheadline)
                Section(store.state.owner == .partner ? "Warm-up · 2 min" : choice.minimum ? "Warm-up · 2 min" : i >= count - 2 ? "Warm-up · 3 min" : "Warm-up · 5 min") {
                    if store.state.owner == .partner {
                        PrepRow(move: PrepMove("Gentle side steps", "1 min", "Take small, easy steps.", "side-steps"))
                        PrepRow(move: PrepMove("Shoulder circles", "1 min", "Keep the circles comfortable.", "shoulder-circles"))
                    } else if choice.minimum || i >= count - 2 {
                        PrepRow(move: PrepMove("Easy walk or bike", choice.minimum ? "2 min" : "3 min", "Start slowly and ease into a conversational pace."))
                    } else {
                        let prepIndex = store.state.rotationStart.map { start in
                            i == start ? 1 : i == start + 1 ? 2 : i == start + 2 ? 3 : i
                        } ?? i
                        ForEach(PrepMove.warmup(prepIndex)) { PrepRow(move: $0) }
                    }
                }
                Section("Exercises") {
                    ForEach(store.binding(\.workouts)[i].exercises) { $ex in
                        if store.state.sessionExercises(in: i, on: store.today).contains(where: { $0.id == ex.id }) {
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("Exercise", text: $ex.name).font(.headline)
                            TextField("Technique cue", text: Binding(get: { ex.cue ?? "" }, set: { ex.cue = $0 }))
                                .font(.caption).foregroundStyle(.secondary)
                            if store.state.owner == .partner, let clip = BeginnerProgram.clips[ex.name] {
                                DisclosureGroup("Technique") { ClipFigure(stem: clip) }
                            } else if let guide = Coaching.byName[ex.name] {
                                DisclosureGroup("Technique and variations") {
                                    MovementFigure(name: ex.name)
                                    Text(guide.cue)
                                    LabeledContent("Common mistake", value: guide.mistake)
                                    LabeledContent("Easier", value: guide.easier)
                                    LabeledContent("Harder", value: guide.harder)
                                }.font(.subheadline)
                            }
                            TextField("Sets x reps", text: Binding(get: {
                                    store.state.trainingDose(ex, in: i, on: store.today)
                                }, set: { value in ex.prescription = value; ex.customDose = true }))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    }
                    .onDelete { offsets in store.edit { $0.workouts[i].exercises.remove(atOffsets: offsets) } }
                    .onMove { offsets, target in store.edit { $0.workouts[i].exercises.move(fromOffsets: offsets, toOffset: target) } }
                }
                if store.state.owner == .partner {
                    Section("Cool-down") { Text("Finish with one minute of easy breathing.") }
                    if i < count - 2 {
                        Section("Squat progression") {
                            Text("After two steady, comfortable visits, deepen the mini-squat or reduce hand support. Build to 6–8 smooth reps. Advance one step at a time. Before the bar, rehearse with a dowel, check bar weight and rack safeties, and arrange qualified supervision.")
                            Picker("Current step", selection: Binding(get: {
                                store.state.workouts[i].exercises.first { BeginnerProgram.squatSteps.contains($0.name) || $0.name == "Supported weight shifts" }?.name ?? ""
                            }, set: { name in
                                if name == "Barbell back squat" { confirmTechniqueBar = true }
                                else { store.edit { BeginnerProgram.changeSquat(name, in: &$0) } }
                            })) {
                                let isGobletOrBar = store.state.workouts[i].exercises.contains { ["Goblet squat", "Barbell back squat"].contains($0.name) }
                                let steps = BeginnerProgram.squatSteps.filter { $0 != "Barbell back squat" || isGobletOrBar }
                                ForEach(["Supported weight shifts"] + steps, id: \.self) { Text($0).tag($0) }
                            }
                            if let j = store.state.workouts[i].exercises.firstIndex(where: { ["Wall push-up","Light chest press"].contains($0.name) }) {
                                Button("Switch to " + (store.state.workouts[i].exercises[j].name == "Wall push-up" ? "light chest press" : "wall push-up")) {
                                    store.edit { plan in
                                        plan.workouts[i].exercises[j] = BeginnerProgram.move(plan.workouts[i].exercises[j].name == "Wall push-up" ? "Light chest press" : "Wall push-up")
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Section("Cool-down · 1 min") {
                        if i >= count - 2 { Text("Slow your walk and let breathing settle.") } else {
                        PrepRow(move: PrepMove("Hip flexor stretch", "30 s/side", "Breathe slowly and hold a gentle stretch.")) }
                    }
                    progression("Goblet box squat", to: "Barbell back squat", in: i,
                                criteria: "Three sessions of 3 × 10 at the same recorded goblet load, with controlled depth and no back symptoms during or the next day.",
                                cue: "Set rack safeties, brace and start with the empty bar.")
                    progression("Dumbbell Romanian deadlift", to: "Barbell Romanian deadlift", in: i,
                                criteria: "Three sessions of 3 × 10 at the same recorded dumbbell load with a controlled hip hinge and no back symptoms during or the next day.",
                                cue: "Start with the empty bar, keep it close and hinge at the hips.")
                }
                if let archive = store.state.legacyWorkouts {
                    Section {
                        DisclosureGroup("Previous exercises and loads") {
                            ForEach(archive) { workout in
                                Text(workout.name).font(.headline)
                                ForEach(workout.exercises) { exercise in
                                    LabeledContent(exercise.name, value: store.state.loads[exercise.id.uuidString] ?? exercise.prescription)
                                }
                            }
                        }
                    }
                }
                Section("Add exercise") {
                    TextField("Exercise", text: $newName)
                    TextField("Sets x reps", text: $newDose)
                    Button("Add") {
                        store.edit { $0.workouts[i].exercises.append(Exercise(name: newName, prescription: newDose)) }
                        newName = ""; newDose = ""
                    }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Section {
                    NavigationLink("Exercise history") { ExerciseHistoryView(week: Day.startOfWeek(store.today)) }
                }
            }
        }
        .navigationTitle("Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .confirmationDialog("Ready for a technique bar?", isPresented: $confirmTechniqueBar) {
            Button("Criteria met · switch") { store.edit { BeginnerProgram.changeSquat("Barbell back squat", in: &$0) } }
            Button("Keep goblet squats", role: .cancel) {}
        } message: {
            Text("Confirm two comfortable, steady goblet sessions with reps in reserve, comfortable dowel practice, a known light bar weight, rack safeties and qualified supervision.")
        }
    }
    private func choiceBinding(_ path: WritableKeyPath<TrainingChoice, Bool>) -> Binding<Bool> {
        Binding(get: { store.state.choice(store.today)[keyPath: path] }, set: { value in
            index = nil
            store.edit { plan in
                var selected = plan.choice(store.today)
                selected[keyPath: path] = value
                if plan.sessionChoices == nil { plan.sessionChoices = [:] }
                plan.sessionChoices?[Day.key(store.today)] = selected
                plan.sessionDraft = nil
            }
        })
    }

    @ViewBuilder
    private func progression(_ from: String, to: String, in index: Int, criteria: String, cue: String) -> some View {
        if let exercise = store.state.workouts[index].exercises.first(where: { $0.name == from }) {
            Section("Barbell progression") {
                Text(criteria).font(.subheadline)
                let ready = store.state.qualifying(from, gate: true, on: store.today) != nil && !store.state.trainingStage(store.today).reduced && !store.state.choice(store.today).recover && !store.state.choice(store.today).minimum
                Text(ready ? "Log criteria met. Confirm technique and next-day comfort." : "Earn this step with three qualifying visits in the past four weeks and good readiness today.")
                Button("Confirm technique and comfort · switch to \(to)") {
                    store.edit { plan in
                        if let position = plan.workouts[index].exercises.firstIndex(where: { $0.id == exercise.id }) {
                            plan.workouts[index].exercises[position] = Exercise(name: to, prescription: "2 × 8", cue: cue)
                        }
                    }
                }.disabled(!ready)
            }
        }
    }
}
