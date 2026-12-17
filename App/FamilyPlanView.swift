import SwiftUI

struct PregnancyStatusRow: View {
    @EnvironmentObject var store: Store
    let status: Gestation

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(status.label)
                    .font(.system(.title3, design: .rounded).bold())
                    .monospacedDigit()
                if store.state.family?.twins == true {
                    Text("Twins")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Color.mint.opacity(0.2), in: Capsule())
                }
            }
            GestationBar(status: status)
            Text(status.summary).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

struct FamilyPlanView: View {
    @EnvironmentObject var store: Store
    @ViewState private var editingDue = false
    @ViewState private var calendarDate = Date()
    @ViewState private var confirmOff = false
    @ViewState private var title = ""
    @ViewState private var kind = "Appointment"

    private var dueSaved: Date? { FamilyPregnancy.date(store.state.family?.due) }

    var body: some View {
        Form {
            Section {
                if let due = dueSaved, !editingDue {
                    Button {
                        calendarDate = due
                        editingDue = true
                    } label: {
                        LabeledContent("Due date", value: due.formatted(.dateTime.month(.abbreviated).day().year()))
                    }
                    .tint(.primary)
                    Picker("Babies", selection: Binding(
                        get: { store.state.family?.babies ?? 1 },
                        set: { count in store.edit { $0.family?.babies = count == 1 ? nil : count } })) {
                        Text("One").tag(1)
                        Text("Twins").tag(2)
                    }
                    if store.state.family?.twins == true {
                        Picker("Placentas", selection: Binding(
                            get: { store.state.family?.chorionicity ?? "" },
                            set: { value in store.edit { $0.family?.chorionicity = value.isEmpty ? nil : value } })) {
                            Text("Not known yet").tag("")
                            Text("Two (di-di)").tag("dichorionic")
                            Text("One, two sacs (mono-di)").tag("monodi")
                            Text("One sac (mono-mono)").tag("monomono")
                        }
                    }
                } else {
                    DatePicker("Due date", selection: $calendarDate, in: ...Day.add(280, to: store.today), displayedComponents: .date)
                    Button("Save due date") {
                        store.edit { $0.setDueDate(calendarDate, on: store.today) }
                        editingDue = false
                    }
                    if dueSaved != nil { Button("Cancel", role: .cancel) { editingDue = false } }
                }
            }
            if let family = store.state.family, family.due != nil {
                Section("Visits and milestones") {
                    ForEach(family.entries) { entry in
                        NavigationLink {
                            PrenatalEntryView(id: entry.id)
                        } label: {
                            VStack(alignment: .leading) {
                                Label(entry.title, systemImage: entry.timing == "Milestone" ? (entry.done ? "star.fill" : "star") : entry.done ? "checkmark.circle.fill" : "circle")
                                Text([entry.timing, entry.date].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    HStack {
                        TextField(kind == "Question" ? "Add a question" : kind == "Milestone" ? "Add a milestone" : "Add a visit", text: $title)
                            .onSubmit(add)
                        Picker("Type", selection: $kind) {
                            Text("Visit").tag("Appointment")
                            Text("Question").tag("Question")
                            Text("Milestone").tag("Milestone")
                        }
                        .labelsHidden()
                        .fixedSize()
                        if !title.trimmingCharacters(in: .whitespaces).isEmpty {
                            Button(action: add) { Image(systemName: "plus.circle.fill").font(.title3) }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Add")
                        }
                    }
                }
                Section {
                    Button("Turn pregnancy plan off", role: .destructive) { confirmOff = true }
                }
            }
        }
        .navigationTitle("Due date and visits")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            calendarDate = min(dueSaved ?? store.today, Day.add(280, to: store.today))
        }
        .confirmationDialog("Turn off pregnancy planning and restore \(PersonalConfig.partnerName)’s regular targets and workouts?", isPresented: $confirmOff) {
            Button("Turn off and keep entries", role: .destructive) {
                store.edit { $0.setDueDate(nil, on: store.today) }
                editingDue = false
            }
        }
    }

    private func add() {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        store.edit { $0.family?.entries.append(PrenatalEntry(id: UUID().uuidString, title: text, timing: kind)) }
        title = ""
    }
}

struct PrenatalEntryView: View {
    @EnvironmentObject var store: Store
    let id: String
    var entry: PrenatalEntry? { store.state.family?.entries.first { $0.id == id } }

    func change(_ edit: (inout PrenatalEntry) -> Void) {
        store.edit { state in
            guard let i = state.family?.entries.firstIndex(where: { $0.id == id }) else { return }
            edit(&state.family!.entries[i])
        }
    }

    var body: some View {
        Form {
            if let entry {
                Text(entry.timing)
                Toggle("Done", isOn: Binding(get: { entry.done }, set: { value in change { $0.done = value } }))
                if let date = FamilyPregnancy.date(entry.date) {
                    DatePicker("Date", selection: Binding(get: { date }, set: { value in change { $0.date = Day.key(value) } }), displayedComponents: .date)
                    Button("Clear date") { change { $0.date = nil } }
                } else {
                    Button("Add date") { change { $0.date = Day.key(store.today) } }
                }
                TextField("Notes for your clinician", text: Binding(get: { entry.note }, set: { value in change { $0.note = value } }), axis: .vertical)
            }
        }
        .navigationTitle(entry?.title ?? "Milestone")
    }
}
