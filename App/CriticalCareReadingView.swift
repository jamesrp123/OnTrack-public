import SwiftUI

/// Partner's critical care reading: today's IBCC sections, the full list by system, and the daily time.
struct CriticalCareReadingView: View {
    @EnvironmentObject var store: Store
    @State private var openTopics: Set<String> = []

    var body: some View {
        List {
            let plan = store.state
            let day = store.today
            let today = plan.criticalCareReadings(on: day)
            let done = plan.isDone(.reading, on: day)
            let read = plan.criticalCareReadIDs
            Section(done ? "Read today" : "Today’s reading") {
                if today.isEmpty { Text("You’ve finished the reading list.").foregroundStyle(.secondary) }
                ForEach(today) { row($0, read: done || read.contains($0.id), plan: plan, inToday: true) }
                if !today.isEmpty, plan.isScheduled(.reading, on: day) {
                    Button(done ? "Undo today’s reading" : "Done with today’s reading") {
                        store.edit { $0.toggle(.reading, on: day) }
                    }
                }
            }
            Section {
                Stepper("Daily reading · \(plan.criticalCareMinutes) min", value: Binding(get: {
                    plan.criticalCareMinutes
                }, set: { minutes in store.edit { $0.criticalCareReadingMinutes = minutes } }),
                        in: CriticalCareReading.minuteRange, step: 5)
                LabeledContent("Progress", value: "\(read.count) of \(CriticalCareReading.all.count) readings")
            } footer: {
                Text("Sections from the Internet Book of Critical Care by Josh Farkas (emcrit.org/ibcc), with the Surviving Sepsis Campaign 2026, ATS 2024 ARDS and SCCM 2025 PADIS guidelines and the landmark trials from your Anki decks placed after their chapters. Tap a reading to open it. Swipe to mark it read or to start the plan there.")
            }
            ForEach(CriticalCareReading.topics, id: \.self) { topic in
                let items = CriticalCareReading.all.filter { $0.topic == topic }
                let finished = items.filter { read.contains($0.id) }.count
                Section {
                    DisclosureGroup(isExpanded: Binding(get: { openTopics.contains(topic) }, set: { open in
                        if open { openTopics.insert(topic) } else { openTopics.remove(topic) }
                    })) {
                        ForEach(items) { row($0, read: read.contains($0.id), plan: plan, inToday: false) }
                    } label: {
                        LabeledContent(topic, value: "\(finished)/\(items.count)")
                    }
                }
            }
        }
        .navigationTitle("Critical care reading")
    }

    @ViewBuilder
    private func row(_ item: CriticalCareReading, read: Bool, plan: PlanState, inToday: Bool) -> some View {
        let content = HStack(alignment: .top) {
            Image(systemName: read ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(read ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                Text(item.label + " · \(item.minutes) min").font(.caption).foregroundStyle(.secondary)
            }
        }
        HStack {
            if let url = item.url {
                Link(destination: url) { content.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                    .foregroundStyle(.primary)
                ReadAloudButton(title: item.title, key: "ibcc:" + item.id,
                                checkoff: store.criticalCareCheckoff(item)) { [stop = item.readAloudStop] in
                    try await item.isTrial || ReadAloudSource.isAbstractLink(url) ? ReadAloudSource.abstract(url)
                        : ReadAloudSource.web(url, stop: stop)
                }
            } else {
                content
            }
        }
        .buttonStyle(.borderless)
        .swipeActions(edge: .trailing) {
            if !inToday {
                let marked = plan.criticalCareReadIDs.contains(item.id)
                Button(marked ? "Unread" : "Read") {
                    store.edit { $0.setCriticalCareRead(item.id, read: !marked) }
                }.tint(marked ? .gray : .green)
                if !marked && !plan.isDone(.reading, on: store.today) {
                    Button("Start here") { store.edit { $0.criticalCareFocus = item.id } }.tint(.blue)
                }
            }
        }
    }
}

extension CriticalCareReading {
    /// The next reading's anchor on the same page, where read aloud stops.
    var readAloudStop: URL? {
        guard let url, url.fragment != nil, let index = Self.all.firstIndex(where: { $0.id == id }) else { return nil }
        let page = url.absoluteString.components(separatedBy: "#")[0]
        return Self.all.dropFirst(index + 1).lazy.compactMap(\.url)
            .first { $0.absoluteString.hasPrefix(page + "#") && $0.fragment != url.fragment }
    }
}

extension Store {
    /// Read aloud marks an IBCC reading read when heard to the end. If that finishes today's readings,
    /// today's reading is marked done too, as "Done with today's reading" does. Undo reverses only those marks.
    func criticalCareCheckoff(_ item: CriticalCareReading) -> ReadAloudCheckoff {
        let owner = state.owner, dayKey = Day.key(today)
        var markedDay = false
        let current = { [unowned self] in self.state.owner == owner && Day.key(self.today) == dayKey }
        return ReadAloudCheckoff(label: item.title,
            isDone: { [unowned self] in self.state.criticalCareReadIDs.contains(item.id) },
            mark: { [unowned self] in
                guard current() else { return false }
                let day = self.today
                let todays = self.state.criticalCareReadings(on: day).map(\.id)
                self.edit { $0.setCriticalCareRead(item.id, read: true) }
                let read = self.state.criticalCareReadIDs
                if todays.contains(item.id), todays.allSatisfy(read.contains),
                   self.state.isScheduled(.reading, on: day), !self.state.isDone(.reading, on: day) {
                    self.edit { $0.toggle(.reading, on: day) }
                    markedDay = self.state.isDone(.reading, on: day)
                }
                return read.contains(item.id)
            },
            unmark: { [unowned self] in
                guard current() else { return }
                let day = self.today
                if markedDay, self.state.isDone(.reading, on: day) { self.edit { $0.toggle(.reading, on: day) } }
                self.edit { $0.setCriticalCareRead(item.id, read: false) }
            })
    }
}
