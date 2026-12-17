import SwiftUI

/// The ITE plan: this week's block, today's questions, the ACC SAP target, the 12-week order,
/// accuracy by block and missed questions.
struct ITEPlanView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        let plan = store.state
        let day = store.today
        let todays = plan.iteQuestions(on: day)
        List {
            Section("This week") {
                if let block = ITEPlan.block(on: day) {
                    Text("Week \(ITEPlan.week(on: day)) · \(block.title)").font(.headline)
                    Text(block.focus).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text("Mixed review of the weakest areas").font(.headline)
                }
                if todays.isEmpty {
                    Text("All On Track questions answered. Keep going with ACC SAP.").foregroundStyle(.secondary)
                } else {
                    NavigationLink {
                        ITEQuizView(day: day, ids: todays.map(\.id))
                    } label: {
                        Label("Today’s questions · \(plan.iteAnsweredCount(on: day))/\(todays.count)", systemImage: "list.bullet.clipboard")
                    }
                }
                Text("Then \(plan.iteSAPToday(on: day)) ACC SAP questions in \(ITEPlan.block(on: day)?.area ?? "your weakest areas"). Turn each miss into an Anki card.")
                    .font(.subheadline)
            }
            Section {
                Stepper("Weekdays: \(plan.iteSAPTarget(on: weekday)) SAP questions",
                        value: binding(\.iteSAPWeekday, fallback: 10), in: 0...60, step: 5)
                Stepper("Weekends: \(plan.iteSAPTarget(on: weekend)) SAP questions",
                        value: binding(\.iteSAPWeekend, fallback: 20), in: 0...100, step: 5)
            } header: {
                Text("ACC SAP target")
            } footer: {
                Text("On Track adds 5 of its own questions on weekdays and 10 on weekends. Turn off call days in Plan › schedule.")
            }
            Section("12-week order (from your 2026 ITE)") {
                ForEach(ITEPlan.blocks, id: \.number) { block in
                    let score = plan.iteScore(block: block.number)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("\(block.number). \(block.title)").font(.subheadline.bold())
                            Spacer()
                            if score.total > 0 {
                                Text("\(score.right)/\(score.total)").monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        Text(weekLabel(block.number)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            let missed = plan.iteMissed
            if !missed.isEmpty {
                Section("Missed · \(missed.count)") {
                    ForEach(missed) { question in
                        NavigationLink {
                            ITEQuizView(day: day, ids: [question.id])
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(question.topic).font(.subheadline.bold())
                                Text(question.stem).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                }
            }
            Section {
                let total = plan.iteScore()
                Text("Answered \(total.total) of \(ITEPlan.questions.count) · \(total.right) right")
            } footer: {
                Text("Original practice questions written for your 2026 ITE gaps, not ACC SAP items. Each lists the document it was checked against.")
            }
        }
        .navigationTitle("ITE questions")
    }

    private var weekday: Date { Day.date(from: "2026-12-14")! }
    private var weekend: Date { Day.date(from: "2026-12-19")! }

    private func weekLabel(_ number: Int) -> String {
        let start = Day.add((number - 1) * 7, to: ITEPlan.blockStart)
        return "Week of " + start.formatted(.dateTime.month(.abbreviated).day())
    }

    private func binding(_ path: WritableKeyPath<PlanState, Int?>, fallback: Int) -> Binding<Int> {
        Binding(get: { store.state[keyPath: path] ?? fallback },
                set: { value in store.edit { $0[keyPath: path] = value } })
    }
}

/// One question at a time: stem, A–E, right or wrong as soon as a letter is tapped, then the explanation
/// and its source. Answers are final; finishing today's set checks the item off.
struct ITEQuizView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    let day: Date
    let ids: [String]
    @ViewState private var index = 0
    @ViewState private var started = false

    private var questions: [ITEQuestion] { ids.compactMap { ITEPlan.byID[$0] } }

    var body: some View {
        let items = questions
        ScrollView {
            if items.indices.contains(index) {
                card(items[index])
                    .padding()
                    .id(items[index].id)
            }
        }
        .background(Color(.secondarySystemBackground))
        .safeAreaInset(edge: .bottom) { footer(count: items.count) }
        .navigationTitle(items.isEmpty ? "ITE questions" : "Question \(index + 1) of \(items.count)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !started else { return }
            index = items.firstIndex { store.state.iteAnswerLog[$0.id] == nil } ?? 0
            started = true
        }
    }

    private func card(_ q: ITEQuestion) -> some View {
        let mine = store.state.iteAnswerLog[q.id]?.pick
        return VStack(alignment: .leading, spacing: 14) {
            // The topic often names the answer ("Vasospastic angina"), so nothing shows above the stem until a pick.
            if mine != nil {
                Text(q.topic.uppercased()).font(.caption.bold()).foregroundStyle(Habit.ite.tint)
            }
            Text(q.stem).font(.body)
            ForEach(q.choices.indices, id: \.self) { i in
                let letter = ITEPlan.letters[i]
                let chosen = mine == letter, correct = mine != nil && q.letter == letter
                Button {
                    guard mine == nil else { return }
                    store.edit { $0.setITEPick(letter, question: q.id, on: day) }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Text(letter).font(.headline).frame(width: 28, height: 28)
                            .background(Circle().stroke(tint(chosen: chosen, correct: correct), lineWidth: 1.5))
                        Text(q.choices[i]).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background((chosen || correct ? tint(chosen: chosen, correct: correct).opacity(0.12) : Color(.systemBackground)),
                                in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(correct ? Color.green : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .disabled(mine != nil)
                .accessibilityLabel("\(letter), \(q.choices[i])\(chosen ? ", your answer" : "")\(correct ? ", correct answer" : "")")
            }
            if let mine {
                Label(mine == q.letter ? "Right" : "Wrong · the answer is \(q.letter)",
                      systemImage: mine == q.letter ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.headline).foregroundStyle(mine == q.letter ? .green : .red)
                Text(q.explanation)
                Text("Source: " + q.source).font(.caption).foregroundStyle(.secondary)
            }
        }
        .sensoryFeedback(trigger: mine) { _, new in
            guard let new else { return nil }
            return new == q.letter ? .success : .error
        }
    }

    private func tint(chosen: Bool, correct: Bool) -> Color {
        correct ? .green : chosen ? .red : .accentColor
    }

    private func footer(count: Int) -> some View {
        HStack {
            Button("Previous") { index -= 1 }.disabled(index == 0)
            Spacer()
            if index + 1 < count {
                Button("Next") { index += 1 }.bold()
            } else {
                Button("Done") { dismiss() }.bold()
            }
        }
        .padding()
        .background(.bar)
    }
}
