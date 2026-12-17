import SwiftUI
import notify
import WidgetKit

final class Store: ObservableObject {
    @Published private(set) var state = PlanState() {
        didSet {
            do {
                try AnkiQueuePlan.publish(state, today: Date())
                try publishCheckoffs()
            }
            catch { saveError = error.localizedDescription }
        }
    }
    @Published var today = Date()
    @Published var saveError: String?
    @Published private(set) var ankiProgress: AnkiQueueReceipt.Progress?

    private var token: Int32 = 0
    private var lastCheckoffInbox: Data?

    init() {
        do {
            state = try Persistence.initialState()
            fitGuidelinesToday()
            try AnkiQueuePlan.publish(state, today: Date())
        }
        catch { saveError = error.localizedDescription }
        notify_register_dispatch("com.jamesplumb.ontrack.widget-edit", &token, .main) { [weak self] _ in
            guard let self else { return }
            do { self.state = try Persistence.read(Persistence.fileURL()) }
            catch { self.saveError = error.localizedDescription }
        }
    }

    deinit { notify_cancel(token) }

    private func refreshReminders() {
        Task { @MainActor in
            do { try await Reminders.refresh() }
            catch { saveError = error.localizedDescription }
        }
    }

    func edit(_ change: (inout PlanState) -> Void) {
        refreshCheckoffs()
        do {
            let previous = state
            state = try Persistence.update(at: Persistence.fileURL(), change)
            fitGuidelinesToday()
            WidgetCenter.shared.reloadAllTimelines()
            if previous.remindersOn != state.remindersOn || previous.reminderHour != state.reminderHour
                || previous.reminderMinute != state.reminderMinute || previous.schedule != state.schedule
                || previous.fuelMet(on: Date()) != state.fuelMet(on: Date()) || previous.done != state.done || previous.echoBoardCompleted != state.echoBoardCompleted || previous.owner != state.owner || previous.ankiEnabled != state.ankiEnabled {
                refreshReminders()
            }
        } catch { saveError = error.localizedDescription }
    }

    private func publishCheckoffs() throws {
        guard state.owner == .james, var sync = state.checkoffSync else { return }
        let url = AnkiQueuePlan.documents.appendingPathComponent(CheckoffSync.exportName)
        sync.today = CheckoffSync.ChecklistDay(state, on: Date())
        let data = try CheckoffSync.stableJSON(sync)
        if (try? Data(contentsOf: url)) != data { try data.write(to: url, options: .atomic) }
    }

    func refreshCheckoffs() {
        guard state.owner == .james else { return }
        let inbox = AnkiQueuePlan.documents.appendingPathComponent(CheckoffSync.importName)
        let data = try? Data(contentsOf: inbox)
        guard state.checkoffSync == nil || data != lastCheckoffInbox else { return }
        let peer = data.flatMap { try? JSONDecoder().decode(CheckoffSync.self, from: $0) }
        do {
            let previous = state.checkoffSync
            state = try Persistence.update(at: Persistence.fileURL(), recordCheckoffs: false) { state in
                guard state.owner == .james else { return }
                var sync = try state.checkoffSync ?? CheckoffSync.bootstrap(state)
                if let peer { try sync.merge(peer, into: &state) }
                state.checkoffSync = sync
            }
            lastCheckoffInbox = data
            fitGuidelinesToday()
            if previous != state.checkoffSync {
                refreshReminders()
                WidgetCenter.shared.reloadAllTimelines()
            }
        } catch { saveError = error.localizedDescription }
    }

    func refreshAnkiCompletion() {
        let day = Date()
        let key = Day.key(day)
        let request = AnkiQueuePlan(state: state, today: day)
        let receipt = state.owner == .james && state.isScheduled(.anki, on: day) ? AnkiQueueReceipt.read(for: request) : nil
        let progress = receipt.flatMap { Day.key($0.checkedAt) == key ? $0.progress : nil }
        if ankiProgress != progress { ankiProgress = progress }
        guard progress?.complete == true, !state.isDone(.anki, on: day), state.personal.ankiAutoDay != key else { return }
        edit { plan in
            guard plan.owner == .james, plan.isScheduled(.anki, on: day), !plan.isDone(.anki, on: day),
                  plan.personal.ankiAutoDay != key, AnkiQueuePlan(state: plan, today: day) == request else { return }
            plan.personal.ankiAutoDay = key
            plan.toggle(.anki, on: day)
        }
    }

    func binding<Value>(_ path: WritableKeyPath<PlanState, Value>) -> Binding<Value> {
        Binding(get: { self.state[keyPath: path] }, set: { value in
            self.edit { $0[keyPath: path] = value }
        })
    }

    func reload() {
        do {
            state = try Persistence.read(Persistence.fileURL())
            today = Date()
            fitGuidelinesToday()
            refreshReminders()
            WidgetCenter.shared.reloadAllTimelines()
        } catch { saveError = error.localizedDescription }
    }

    private func fitGuidelinesToday() {
        let day = Date()
        guard state.resizedGuidelineDay(on: day) != nil else { return }
        do {
            state = try Persistence.update(at: Persistence.fileURL()) { plan in
                if let fit = plan.resizedGuidelineDay(on: day) {
                    plan.saveGuidelineSteps(fit, on: day)
                }
            }
            WidgetCenter.shared.reloadAllTimelines()
        } catch { saveError = error.localizedDescription }
    }
}

@main
struct OnTrackApp: App {
    @StateObject private var store = Store()
    @Environment(\.scenePhase) private var phase

    @ViewState private var tab = 0
    @ViewState private var todayPath: [TodayRoute] = []
    @ViewState private var scansOpen = false
    @ViewState private var homePath: [HomeRoute] = []
    @ViewState private var daySection: DaySection = .today

    var body: some Scene {
        WindowGroup {
            Group {
                if store.state.owner == nil {
                    VStack(spacing: 18) {
                        Text("Choose your plan").font(.title)
                        ForEach(Owner.allCases, id: \.self) { person in
                            Button(person.rawValue) { store.edit { $0.select(person) } }.buttonStyle(.borderedProminent)
                        }
                        Text("You can switch profiles in Plan.").font(.footnote)
                    }
                } else {
                    // Three tabs (December 15, 2026): Today holds the checklist, the week grid and Email
                    // (James) behind a segmented control; Home; Plan. Tags 0, 4 and 2 are kept.
                    TabView(selection: $tab) {
                        DayTab(path: $todayPath, section: $daySection)
                            .tabItem { Label("Today", systemImage: "checklist") }.tag(0)
                        // Home is for both profiles; its settings and keys are per phone.
                        HomeView(path: $homePath).tabItem { Label("Home", systemImage: "house") }.tag(4)
                        PlanView().tabItem { Label("Plan", systemImage: "slider.horizontal.3") }.tag(2)
                    }
                    .id(store.state.owner)
                }
            }
            .onChange(of: store.state.owner) { _, _ in
                todayPath = []
                publishEmailOwner()
                if store.state.owner != .james && daySection == .email { daySection = .today }
            }
            .onAppear { publishEmailOwner() }
            .onOpenURL { url in
                if url.isFileURL {
                    // Images and clips shared from Butterfly (or Files) with "Open in On Track".
                    store.importScans(from: [url])
                    tab = 0
                    daySection = .today
                    todayPath = []
                    scansOpen = true
                    return
                }
                if url.scheme == "ontrack-home", url.host == "govee-app" {
                    HomeAppOpener.open(HomeLaunch.goveeAppSteps(for: HomeStore.loadSettings().config(for: .govee)))
                    return
                }
                if url.scheme == "ontrack-home" {
                    let route: HomeRoute? = switch url.host {
                    case "lights": .lights
                    case "tv": .tv
                    case "spotify": .spotify
                    default: nil
                    }
                    // Switch tabs first, then push on the next turn: a Home tab that has not been shown
                    // yet builds its NavigationStack after this change and would drop a path set together.
                    homePath = []
                    tab = 4
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 150_000_000)
                        homePath = route.map { [$0] } ?? []
                    }
                    return
                }
                if url.scheme == "ontrack", url.host == "email", store.state.owner == .james { tab = 0; daySection = .email; return }
                if url.scheme == "ontrack", url.host == "week" { tab = 0; daySection = .week; return }
                guard url.scheme == "ontrack", url.host == "today" else { return }
                store.reload()
                tab = 0
                daySection = .today
                let components = url.pathComponents.dropFirst()
                if components.count == 2, components.first == store.state.owner?.rawValue,
                   let name = components.last, let habit = Habit(rawValue: name),
                   store.state.visibleHabits.contains(habit), !store.state.checklistStartsTomorrow(on: store.today) {
                    todayPath = TodayRoute.open(habit, store: store)
                } else {
                    todayPath = []
                }
            }
            .sheet(isPresented: $scansOpen) {
                NavigationStack {
                    PregnancyScansView()
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { scansOpen = false } } }
                }
                .environmentObject(store)
            }
            .onChange(of: phase) { _, now in
                if now == .active { GoveeNearbyUpdater.shared.scanIfAllowed(); store.importDeliveredScans(); store.importDeliveredReads(); store.importDeliveredKeys(); store.syncFamilyMirror(); Task { await store.syncScanAlbum() } }
                if now == .background { store.syncFamilyMirror() }
            }
            .environmentObject(store)
            .task(id: store.state.owner) { await store.refreshFeeds() }
            .task {
                while !Task.isCancelled {
                    store.refreshCheckoffs()
                    store.refreshAnkiCompletion()
                    store.syncFamilyMirror()
                    try? await Task.sleep(for: .seconds(5))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in store.reload() }
            .alert("On Track could not finish updating", isPresented: Binding(
                get: { store.saveError != nil }, set: { if !$0 { store.saveError = nil } })) {
                Button("OK") { store.saveError = nil }
            } message: { Text(store.saveError ?? "") }
            .onChange(of: phase) { _, new in if new == .active { store.reload(); store.refreshCheckoffs(); Task { await store.refreshFeeds() } } }
        }
    }
    private func publishEmailOwner() {
        let value = ["owner": store.state.owner == .james ? "james" : "other", "version": "1"]
        if let data = try? JSONEncoder().encode(value) {
            try? data.write(to: AnkiQueuePlan.documents.appendingPathComponent("ontrack-email-owner-v1.json"), options: .atomic)
        }
    }
}

// Use the iOS 17 property wrapper explicitly across SDK versions.
typealias ViewState<Value> = State<Value>
