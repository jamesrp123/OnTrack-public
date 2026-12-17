import SwiftUI

struct FuelGoals: Codable {
    var waterOz: Double
    var protein: Double = 100
}

struct MacroGrams: Equatable {
    var protein: Double?
    var carbs: Double?
    var fat: Double?

    var valid: Bool {
        let known = [protein, carbs, fat].compactMap { $0 }
        return !known.isEmpty && known.allSatisfy { $0.isFinite && $0 >= 0 }
    }

    func portion(_ servings: Double) -> Self? {
        guard servings.isFinite, servings > 0 else { return nil }
        let result = Self(protein: protein.map { $0 * servings }, carbs: carbs.map { $0 * servings },
                          fat: fat.map { $0 * servings })
        return result.valid ? result : nil
    }

    var description: String {
        [("Protein", protein), ("Carbs", carbs), ("Fat", fat)].compactMap { label, grams in
            grams.map { "\(label) \($0.formatted()) g" }
        }.joined(separator: " · ")
    }
}

struct ProteinFood: Codable, Identifiable {
    var id = UUID()
    var name: String
    var grams: Double?
    var carbs: Double?
    var fat: Double?
    var macros: MacroGrams { MacroGrams(protein: grams, carbs: carbs, fat: fat) }
}

enum FuelKind: String, Codable {
    case fluid, protein
}

struct FuelEntry: Codable, Identifiable {
    var id = UUID().uuidString
    let kind: FuelKind
    let amount: Double?
    var carbs: Double?
    var fat: Double?
    var macros: MacroGrams { MacroGrams(protein: amount, carbs: carbs, fat: fat) }
    var foodID: UUID?
    var loggedAt: Date?
}

struct FuelDay: Codable {
    var entries: [FuelEntry] = []
    init(entries: [FuelEntry] = []) { self.entries = entries }

    // Stable legacy IDs let a row selected before a widget write still target the same entry.
    private enum LegacyKeys: CodingKey { case water, protein, foodIDs }
    private enum CodingKeys: CodingKey { case entries }

    init(from decoder: Decoder) throws {
        let current = try decoder.container(keyedBy: CodingKeys.self)
        if current.contains(.entries) {
            entries = try current.decode([FuelEntry].self, forKey: .entries)
            return
        }
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        let water = try legacy.decode([Double].self, forKey: .water)
        let protein = try legacy.decode([Double].self, forKey: .protein)
        let ids = try legacy.decodeIfPresent([UUID?].self, forKey: .foodIDs) ?? []
        entries = water.enumerated().map {
            FuelEntry(id: "fluid-\($0.offset)", kind: .fluid, amount: $0.element)
        }
        // The old writer appended food IDs only for the suffix logged after IDs existed.
        let firstTagged = protein.count - ids.count
        entries += protein.enumerated().map { index, amount in
            let tag = index - firstTagged
            return FuelEntry(id: "protein-\(index)", kind: .protein, amount: amount,
                             foodID: ids.indices.contains(tag) ? ids[tag] : nil)
        }
    }

    func entries(of kind: FuelKind) -> [FuelEntry] { entries.filter { $0.kind == kind } }
    var ounces: Double { entries(of: .fluid).reduce(0) { $0 + ($1.amount ?? 0) } }
    var grams: Double { entries(of: .protein).reduce(0) { $0 + ($1.amount ?? 0) } }
    func total(_ field: KeyPath<MacroGrams, Double?>, days: Int = 1) -> String {
        let meals = entries(of: .protein)
        let amounts = meals.compactMap { $0.macros[keyPath: field] }
        guard !amounts.isEmpty else { return meals.isEmpty ? "0 g" : "—" }
        let partial = amounts.count < meals.count
        return (partial ? "≥" : "") + (amounts.reduce(0, +) / Double(days)).formatted(.number.precision(.fractionLength(0...2))) + " g"
    }
    func macroSummary(days: Int = 1) -> String {
        "Protein " + total(\.protein, days: days) + " · Carbs " + total(\.carbs, days: days)
            + " · Fat " + total(\.fat, days: days)
    }
    func met(_ goals: FuelGoals) -> Bool { ounces + 0.000001 >= goals.waterOz && grams >= goals.protein }
}

struct FuelPlan: Codable {
    static let mlPerOz = 29.5735295625
    var start: String
    var goals: [String: FuelGoals]
    var days: [String: FuelDay] = [:]
    var useML = false
    var normalGoals: FuelGoals?
    var setupSeen = false
    var addedOptimumNutrition: Bool?
    var foods = [
        ProteinFood(name: "Protein shake", grams: 25), ProteinFood(name: "3 eggs", grams: 18),
        ProteinFood(name: "Greek yogurt cup", grams: 17), ProteinFood(name: "Chicken breast palm", grams: 30),
        ProteinFood(name: "Can of tuna", grams: 25)
    ]
    init(owner: Owner?, date: Date) {
        start = Day.key(date)
        goals = [start: FuelGoals(waterOz: owner == .partner ? 75 : 100)]
    }
    func goal(on date: Date) -> FuelGoals {
        let key = Day.key(date)
        return goals[goals.keys.filter { $0 <= key }.max() ?? start] ?? FuelGoals(waterOz: 100)
    }
    func day(_ date: Date) -> FuelDay { days[Day.key(date)] ?? FuelDay() }
    func fluid(_ ounces: Double) -> String {
        let amount = useML ? ounces * Self.mlPerOz : ounces
        return amount.formatted(.number.precision(.fractionLength(0...(useML ? 0 : 1)))) + (useML ? " mL" : " oz")
    }
    var mostUsed: ProteinFood? {
        let counts = days.values.flatMap(\.entries).compactMap(\.foodID)
            .reduce(into: [UUID: Int]()) { $0[$1, default: 0] += 1 }
        return foods.max { counts[$0.id, default: 0] < counts[$1.id, default: 0] }
    }
    mutating func removeEntry(id: String, on date: Date) {
        days[Day.key(date)]?.entries.removeAll { $0.id == id }
    }

    mutating func addMeal(_ macros: MacroGrams, on date: Date, foodID: UUID? = nil) {
        guard macros.valid else { return }
        let entry = FuelEntry(kind: .protein, amount: macros.protein, carbs: macros.carbs,
                              fat: macros.fat, foodID: foodID, loggedAt: Date())
        days[Day.key(date), default: FuelDay()].entries.append(entry)
    }

    mutating func add(_ value: Double, water: Bool, on date: Date, foodID: UUID? = nil) {
        guard value.isFinite, value > 0 else { return }
        let entry = FuelEntry(kind: water ? .fluid : .protein, amount: value,
                              foodID: water ? nil : foodID, loggedAt: Date())
        days[Day.key(date), default: FuelDay()].entries.append(entry)
    }
}

extension PlanState {
    mutating func migrateFuel(on date: Date) {
        if fuel == nil { fuel = FuelPlan(owner: owner, date: date) }
        if owner != .partner, fuel?.addedOptimumNutrition != true {
            let presets = [
                ProteinFood(name: "ON Gold Standard Whey · 1 serving", grams: 24),
                ProteinFood(name: "ON Serious Mass · 1 serving (2 scoops)", grams: 50)
            ]
            for food in presets where fuel?.foods.contains(where: { $0.name == food.name }) == false {
                fuel?.foods.append(food)
            }
            fuel?.addedOptimumNutrition = true
        }
        if schedule[Habit.fuel.rawValue] == nil { schedule[Habit.fuel.rawValue] = Array(1...7) }
    }
    func fuelMet(on date: Date) -> Bool {
        guard let fuel, let goals = fuelGoal(on: date) else { return false }
        return fuel.day(date).met(goals)
    }
}

struct FuelRings: View {
    let plan: FuelPlan
    let day: Date
    /// The day's ramped goals. Defaults to the full targets.
    var goals: FuelGoals? = nil

    var body: some View {
        let totals = plan.day(day)
        let goals = goals ?? plan.goal(on: day)
        HStack(spacing: 5) {
            ring("drop.fill", .blue, totals.ounces / goals.waterOz, "Fluids " + plan.fluid(totals.ounces))
            ring("fork.knife", .teal, totals.grams / goals.protein, "Protein \(totals.grams.formatted()) grams")
        }
    }
    private func ring(_ icon: String, _ color: Color, _ fraction: Double, _ label: String) -> some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: 3)
            Circle().trim(from: 0, to: min(1, fraction)).stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: icon).font(.caption2).foregroundStyle(color)
        }.frame(width: 23, height: 23).accessibilityLabel(label)
    }
}
