import WidgetKit
import notify
import OSLog
import AppIntents

/// Checks an item off (or back on) for today straight from the widget.
struct ToggleHabitIntent: AppIntent {
    static var title: LocalizedStringResource = "Check off item"

    @Parameter(title: "Item") var habit: String

    @Parameter(title: "Displayed day") var dayKey: String?
    @Parameter(title: "Completed") var completed: Bool?

    @Parameter(title: "Displayed episode") var episodeID: String?

    @Parameter(title: "Echo assignment") var echoID: String?

    @Parameter(title: "Displayed profile") var profile: String?

    init() {}
    init(_ h: Habit, on date: Date, completed: Bool, episodeID: String? = nil, echoID: String? = nil, owner: Owner? = nil) {
        profile = (owner ?? .james).rawValue
        habit = h.rawValue
        dayKey = Day.key(date)
        self.completed = completed
        self.episodeID = episodeID
        self.echoID = echoID
    }

    func perform() async throws -> some IntentResult {
        if let h = Habit(rawValue: habit) {
            let now = Date()
            guard dayKey == nil || dayKey == Day.key(now) else { return .result() }
            _ = try Persistence.update(at: Persistence.fileURL()) { state in
                guard (state.owner ?? .james).rawValue == (profile ?? Owner.james.rawValue), state.visibleHabits.contains(h) else { return }
                if h == .podcast, let episodeID, state.podcastSelectionID(on: now) != episodeID { return }
                if h == .echoBoards, state.echoSession(on: now)?.id != echoID { return }
                if completed != state.isDone(h, on: now) { state.toggle(h, on: now) }
            }
            notify_post("com.jamesplumb.ontrack.widget-edit")
            // The check-off is already durable. A notification error must not roll
            // back the toggle's displayed result or delay it until the app reopens.
            do { try await Reminders.refresh() }
            catch { Logger().error("Could not update On Track reminders: \(error.localizedDescription)") }
        }
        return .result()
    }
}

struct FuelAddIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Fuel"
    @Parameter(title: "Displayed day") var day: String
    @Parameter(title: "Displayed profile") var profile: String
    @Parameter(title: "Food") var foodID: String?
    @Parameter(title: "Displayed amount") var amount: Double?

    init() {}
    init(on date: Date, owner: Owner?, food: ProteinFood?) {
        day = Day.key(date)
        profile = (owner ?? .james).rawValue
        foodID = food?.id.uuidString
        amount = food == nil ? 8 : food?.grams
    }

    func perform() async throws -> some IntentResult {
        let now = Date()
        guard day == Day.key(now) else { return .result() }
        _ = try Persistence.update(at: Persistence.fileURL()) { state in
            guard state.owner?.rawValue == profile, state.isScheduled(.fuel, on: now) else { return }
            if let foodID {
                guard let item = state.fuel?.foods.first(where: { $0.id.uuidString == foodID && $0.grams == amount }) else { return }
                state.fuel?.addMeal(item.macros, on: now, foodID: item.id)
            } else if amount == 8 { state.fuel?.add(8, water: true, on: now) }
        }
        notify_post("com.jamesplumb.ontrack.widget-edit")
        WidgetCenter.shared.reloadAllTimelines()
        do { try await Reminders.refresh() }
        catch { Logger().error("Could not update Fuel reminder: \(error.localizedDescription)") }
        return .result()
    }
}
