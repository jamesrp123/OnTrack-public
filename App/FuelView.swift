import SwiftUI

struct FuelView: View {
    @EnvironmentObject var store: Store
    @ViewState private var setup = false
    @ViewState private var customWater = ""

    var body: some View {
        List {
            if let plan = store.state.fuel {
                let day = store.today
                let totals = plan.day(day)
                let goal = store.state.fuelGoal(on: day) ?? plan.goal(on: day)
                let starter = goal.protein < plan.goal(on: day).protein || goal.waterOz < plan.goal(on: day).waterOz
                Section {
                    HStack {
                        FuelRings(plan: plan, day: day, goals: goal)
                        VStack(alignment: .leading) {
                            Text("Fluids  \(plan.fluid(totals.ounces)) / \(plan.fluid(goal.waterOz))")
                            Text("Protein  \(totals.total(\.protein)) / \(goal.protein.formatted()) g")
                            Text("Carbs  \(totals.total(\.carbs))")
                            Text("Fat  \(totals.total(\.fat))")
                        }
                    }
                } footer: {
                    if starter { Text("Starter targets while the habit builds. They rise to your full targets in Plan › Daily build-up.") }
                }
                NavigationLink("View or delete entries") { FuelEntriesView(date: day) }
                Section("Fluids") {
                    Picker("Unit", selection: Binding(get: { plan.useML }, set: { value in
                        customWater = ""
                        store.edit { $0.fuel?.useML = value }
                    })) { Text("oz").tag(false); Text("mL").tag(true) }.pickerStyle(.segmented)
                    HStack {
                        ForEach([8.0, 16.9, 20], id: \.self) { oz in
                            Button("+ " + plan.fluid(oz)) { add(oz, water: true) }.buttonStyle(.bordered)
                        }
                    }
                    custom("Custom " + (plan.useML ? "mL" : "oz"), value: $customWater) { value in
                        add(plan.useML ? value / FuelPlan.mlPerOz : value, water: true)
                    }
                    undoButton("Undo last fluid entry", entry: totals.entries(of: .fluid).last, on: day)
                }
                Section("Food and macros") {
                    NavigationLink {
                        FoodLogView { macros in store.edit { $0.fuel?.addMeal(macros, on: store.today) } }
                    } label: {
                        Label("Log food or scan a label", systemImage: "fork.knife")
                    }
                    ForEach(plan.foods) { food in
                        Button { store.edit { $0.fuel?.addMeal(food.macros, on: store.today, foodID: food.id) } } label: {
                            VStack(alignment: .leading) {
                                Text(food.name)
                                Text(food.macros.description).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    undoButton("Undo last food entry", entry: totals.entries(of: .protein).last, on: day)
                }
                NavigationLink("Edit targets and usual foods") { FuelSettings() }
            }
        }
        .navigationTitle("Fuel")
        .onAppear { if !store.state.prenatalTraining && store.state.fuel?.setupSeen == false { setup = true } }
        .sheet(isPresented: $setup) { ProteinSetup().presentationDetents([.medium]).interactiveDismissDisabled() }
    }

    private func undoButton(_ title: String, entry: FuelEntry?, on day: Date) -> some View {
        let owner = store.state.owner
        return Button(title) {
            guard let entry else { return }
            store.edit { state in
                guard state.owner == owner else { return }
                state.fuel?.removeEntry(id: entry.id, on: day)
            }
        }.disabled(entry == nil)
    }

    private func add(_ value: Double, water: Bool, foodID: UUID? = nil) {
        store.edit { $0.fuel?.add(value, water: water, on: store.today, foodID: foodID) }
    }
    private func custom(_ label: String, value: Binding<String>, save: @escaping (Double) -> Void) -> some View {
        HStack {
            TextField(label, text: value).keyboardType(.decimalPad)
            Button("Add") {
                if let amount = positive(value.wrappedValue) { save(amount); value.wrappedValue = "" }
            }.disabled(positive(value.wrappedValue) == nil)
        }
    }
}

private struct FuelEntriesView: View {
    @EnvironmentObject var store: Store
    @ViewState var date: Date

    var body: some View {
        List {
            DatePicker("Log date", selection: $date, in: ...store.today, displayedComponents: .date)
            if let plan = store.state.fuel {
                let day = plan.day(date)
                if day.entries.isEmpty {
                    Text("No fuel entries for this day.").foregroundStyle(.secondary)
                } else {
                    entriesSection(.fluid, day: day, plan: plan)
                    entriesSection(.protein, day: day, plan: plan)
                }
            }
        }
        .navigationTitle("Fuel entries")
    }

    @ViewBuilder private func entriesSection(_ kind: FuelKind, day: FuelDay, plan: FuelPlan) -> some View {
        let entries = day.entries(of: kind)
        let owner = store.state.owner
        let logDate = date
        if !entries.isEmpty {
            let total = kind == .fluid ? plan.fluid(day.ounces) : day.macroSummary()
            Section("\(kind == .fluid ? "Fluids" : "Food") · \(total)") {
                ForEach(entries.reversed()) { entry in
                    let amount = kind == .fluid ? plan.fluid(entry.amount ?? 0) : entry.macros.description
                    let food = plan.foods.first { $0.id == entry.foodID }
                    HStack {
                        VStack(alignment: .leading) {
                            Text(food.map { "\($0.name) · \(amount)" } ?? amount)
                            if let time = entry.loggedAt { Text(time, style: .time).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Button(role: .destructive) {
                            store.edit { state in
                                guard state.owner == owner else { return }
                                state.fuel?.removeEntry(id: entry.id, on: logDate)
                            }
                        } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Delete \(food?.name ?? (kind == .fluid ? "fluid" : "food")) entry, \(amount)")
                    }
                }
            }
        }
    }
}

private func positive(_ text: String) -> Double? {
    guard let value = try? Double(text, format: .number), value.isFinite, value > 0 else { return nil }
    return value
}

private struct ProteinSetup: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @ViewState private var weight = ""
    @ViewState private var pounds = true
    var body: some View {
        Form {
            Section("Protein starting target") {
                Text("Use 1.6 g/kg of body weight per day. You can edit this in Plan.")
                TextField("Body weight", text: $weight).keyboardType(.decimalPad)
                Picker("Unit", selection: $pounds) { Text("lb").tag(true); Text("kg").tag(false) }.pickerStyle(.segmented)
                Button("Use weight-based target") {
                    guard let weight = positive(weight) else { return }
                    let grams = (weight / (pounds ? 2.20462262 : 1) * 1.6).rounded()
                    guard grams.isFinite else { return }
                    store.edit { state in
                        guard var goal = state.fuel?.goal(on: store.today) else { return }
                        goal.protein = max(1, grams)
                        state.fuel?.goals[Day.key(store.today)] = goal
                        state.fuel?.setupSeen = true
                    }
                    dismiss()
                }.disabled(positive(weight) == nil)
                Button("Skip · keep current grams target") {
                    store.edit { $0.fuel?.setupSeen = true }; dismiss()
                }
            }
        }
    }
}

struct FuelSettings: View {
    @EnvironmentObject var store: Store
    @ViewState private var water = ""
    @ViewState private var protein = ""
    @ViewState private var food: ProteinFood?
    var body: some View {
        Form {
            if let plan = store.state.fuel {
                Section {
                    LabeledContent("Fluids (\(plan.useML ? "mL" : "oz"))") {
                        TextField("Target", text: $water).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Protein (g)") {
                        TextField("Target", text: $protein).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    Button("Save targets") {
                        guard let w = positive(water), let p = positive(protein) else { return }
                        store.edit {
                            $0.fuel?.goals[Day.key(store.today)] = FuelGoals(waterOz: plan.useML ? w / FuelPlan.mlPerOz : w, protein: p)
                            if !$0.prenatalTraining { $0.fuel?.setupSeen = true }
                        }
                    }.disabled(positive(water) == nil || positive(protein) == nil)
                } header: { Text("Daily targets") } footer: { Text(store.state.prenatalTraining ? "Pregnancy starting points: 71 g protein and 2.3 L of beverages daily. Adjust with your prenatal clinician." : "Editable starting points for training and everyday beverages.") }
                Section("My usual foods") {
                    ForEach(plan.foods) { item in
                        Button { food = item } label: { LabeledContent(item.name, value: item.macros.description) }
                    }
                    .onMove { from, to in store.edit { $0.fuel?.foods.move(fromOffsets: from, toOffset: to) } }
                    .onDelete { offsets in
                        let ids = offsets.map { plan.foods[$0].id }
                        store.edit { $0.fuel?.foods.removeAll { ids.contains($0.id) } }
                    }
                    Button("Add a usual food") { food = ProteinFood(name: "", grams: nil) }
                }
            }
        }
        .navigationTitle("Fuel settings").toolbar { EditButton() }
        .onAppear {
            guard let plan = store.state.fuel else { return }
            let goals = plan.goal(on: store.today)
            water = (goals.waterOz * (plan.useML ? FuelPlan.mlPerOz : 1)).formatted(.number.precision(.fractionLength(0...3)))
            protein = goals.protein.formatted()
        }
        .sheet(item: $food) { item in FoodEditor(item: item) }
    }
}

private struct FoodEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let item: ProteinFood
    @ViewState private var name = ""
    @ViewState private var fields = MacroFields()
    var body: some View {
        Form {
            TextField("Food or serving", text: $name)
            MacroFieldsView(fields: $fields)
            Button("Save food") {
                guard let macros = fields.macros else { return }
                let updated = ProteinFood(id: item.id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), grams: macros.protein, carbs: macros.carbs, fat: macros.fat)
                store.edit { state in
                    if let index = state.fuel?.foods.firstIndex(where: { $0.id == item.id }) { state.fuel?.foods[index] = updated }
                    else { state.fuel?.foods.append(updated) }
                }
                dismiss()
            }.disabled(fields.macros == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }.onAppear { name = item.name; fields = MacroFields(item.macros) }
        .presentationDetents([.medium])
    }
}

struct FuelWeek: View {
    let plan: FuelPlan
    let days: [Date]
    let today: Date
    let scheduled: (Date) -> Bool
    var goal: (Date) -> FuelGoals? = { _ in nil }
    var body: some View {
        Section("Fuel · fluids and macros") {
            ForEach(days, id: \.self) { date in
                let active = date <= today && Day.key(date) >= plan.start
                let total = plan.day(date)
                let goals = goal(date) ?? plan.goal(on: date)
                LabeledContent(date.formatted(.dateTime.weekday(.abbreviated))) {
                    if active {
                        let pending = !scheduled(date) ? "off" : date == today ? "open" : "miss"
                        Text("\(plan.fluid(total.ounces)) \(total.ounces + 0.000001 >= goals.waterOz ? "✓" : pending) · \(total.macroSummary()) \(total.grams >= goals.protein ? "✓ protein goal" : "")")
                    } else { Text("—") }
                }
            }
            if let end = days.last.map({ min($0, today) }), Day.key(end) >= plan.start {
                let window = (-6...0).map { Day.add($0, to: end) }.filter { Day.key($0) >= plan.start }
                let totals = window.map(plan.day)
                let combined = FuelDay(entries: totals.flatMap(\.entries))
                let n = Double(window.count)
                LabeledContent("\(window.count)-day average", value: plan.fluid(totals.reduce(0) { $0 + $1.ounces } / n)
                    + " · " + combined.macroSummary(days: window.count))
            }
        }.font(.subheadline)
    }
}
