import SwiftUI
import WidgetKit
import AppIntents

struct PlanEntry: TimelineEntry {
    let date: Date
    let state: PlanState
}

struct PlanProvider: TimelineProvider {
    func placeholder(in context: Context) -> PlanEntry { PlanEntry(date: Date(), state: PlanState()) }
    func getSnapshot(in context: Context, completion: @escaping (PlanEntry) -> Void) {
        completion(PlanEntry(date: Date(), state: Persistence.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<PlanEntry>) -> Void) {
        let now = Date()
        let tomorrow = Day.add(1, to: now)
        let state = Persistence.load()
        completion(Timeline(entries: [PlanEntry(date: now, state: state), PlanEntry(date: tomorrow, state: state)],
                            policy: .after(tomorrow)))
    }
}

struct OnTrackWidgetView: View {
    @Environment(\.widgetFamily) private var widgetFamily
    /// Lets the layout snapshot tool render a given size; the widget itself leaves it nil.
    var familyOverride: WidgetFamily? = nil
    var family: WidgetFamily { familyOverride ?? widgetFamily }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let entry: PlanEntry

    var state: PlanState { entry.state }
    var progress: (done: Int, total: Int) { state.progress(on: entry.date) }
    var next: Habit? { state.remaining(on: entry.date).first }
    var nextLine: String {
        if state.checklistStartsTomorrow(on: entry.date) { return "Checklist starts tomorrow" }
        if progress.total == 0 { return "Nothing planned" }
        return next.map(shortDetail) ?? "All done"
    }

    /// Gestational age when the pregnancy plan has a due date (hidden three weeks after it).
    var pregnancy: Gestation? { state.family?.status(on: entry.date).flatMap { $0.remaining >= -21 ? $0 : nil } }
    var twins: Bool { state.family?.twins == true }

    /// Week and day, a 40-week fill bar and today's size (with one emoji per baby), shown above the task list.
    @ViewBuilder
    func pregnancyStrip(compact: Bool, showsScan: Bool = true) -> some View {
        if let p = pregnancy {
            VStack(alignment: .leading, spacing: compact ? 3 : 5) {
                HStack(spacing: 6) {
                    GestationRing(status: p, lineWidth: compact ? 3 : 4, showsText: false)
                        .frame(width: compact ? 14 : 18, height: compact ? 14 : 18)
                    Text((twins ? "Twins · " : "") + p.label)
                        .font(compact ? .caption.weight(.bold) : .subheadline.weight(.bold))
                        .monospacedDigit()
                    if let pair = p.sizeEmoji(babies: twins ? 2 : 1) {
                        SizeEmoji(pair: pair).font(compact ? .caption2 : .caption)
                    }
                    if let size = [p.lengthLabel, p.sizeNoun].compactMap({ $0 }).joined(separator: " · ").nilIfEmpty {
                        Text(size)
                            .font(compact ? .caption2 : .caption)
                            .foregroundStyle(.secondary)
                            .layoutPriority(-1)
                    }
                    Spacer(minLength: 4)
                    if showsScan { scanBadge(compact: compact) }
                }
                .lineLimit(1)
                if !compact { GestationBar(status: p, height: 6) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(twins ? "Twins, " : "")\(p.week) weeks \(p.day) days\(p.lengthToday.map { ", typically about " + Gestation.lengthText($0) } ?? "")\(p.size.map { ", the size of " + $0 } ?? "")")
        }
    }

    /// "Scan today" until today's ultrasound is saved, then "Scan saved".
    @ViewBuilder
    func scanBadge(compact: Bool) -> some View {
        if pregnancy != nil, state.isScheduled(.ultrasound, on: entry.date) {
            let scanned = state.isDone(.ultrasound, on: entry.date)
            Label(scanned ? "Scan saved" : "Scan today",
                  systemImage: scanned ? "checkmark.circle.fill" : Habit.ultrasound.symbol)
                .font(compact ? .caption2.weight(.semibold) : .caption.weight(.semibold))
                .foregroundStyle(Habit.ultrasound.tint)
                .fixedSize()
        }
    }

    func shortDetail(_ habit: Habit) -> String {
        switch habit {
        case .podcast:
            return state.podcastRowTitle(on: entry.date)
        case .guidelines:
            guard let item = GuidelineSection.displayReadings(state.guidelineSections(on: entry.date)).first
            else { return "Reading complete" }
            if item.number == "trial" { return String(item.section.dropFirst(7)) }
            let short = ["Acute coronary syndromes": "ACS", "Chronic coronary disease": "CCD",
                         "Heart failure": "HF", "Atrial fibrillation": "AF", "Hypertension": "HTN",
                         "Prevention and lipids": "Prevention", "Syncope, bradycardia and VA": "EP",
                         "Aortic and vascular disease": "Aorta", "Peripheral artery disease": "PAD",
                         "Adult congenital heart disease": "ACHD", "Pulmonary vascular disease": "PE",
                         "Cardiovascular-kidney-metabolic syndrome": "CKM", "Valvular heart disease": "Valves",
                         "Perioperative cardiology": "Periop", "Cardiomyopathy": "HCM"]
            return "\(short[item.topic] ?? item.guideline) · § \(item.topic.isEmpty ? String(item.section.prefix(while: { !$0.isWhitespace })) : item.number)"
        case .anki: return "Reviews · \(state.ankiReviewMinutes(on: entry.date)) min"
        case .ultrasound:
            let count = state.family?.scans?.filter { $0.date == Day.key(entry.date) }.count ?? 0
            return count == 0 ? "Today’s scan" : "\(count) saved"
        case .reading:
            guard let item = state.criticalCareReadings(on: entry.date).first else { return "Reading complete" }
            return item.label
        case .echoBoards:
            guard let session = state.echoSession(on: entry.date, asOf: entry.date) else { return "Review complete" }
            return session.firstQuestion == 0 ? "Review formulas" : "Ch. \(session.chapter) · Q\(session.questionRange)"
        case .fuel: return state.detail(habit, on: entry.date)
        case .ite:
            let set = state.iteQuestions(on: entry.date)
            return set.isEmpty ? "SAP \(state.iteSAPToday(on: entry.date))" : "\(state.iteAnsweredCount(on: entry.date))/\(set.count) · SAP \(state.iteSAPToday(on: entry.date))"
        case .exercise: return state.detail(habit, on: entry.date)
        case .spanish:
            guard state.owner != .partner else { return "Speak · \(state.personal.speakMinutes) min" }
            let practice = state.speakPractice(on: entry.date)
            return "\(practice.minutes) min · \(practice.title)"
        }
    }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: Double(progress.done), in: 0...Double(max(progress.total, 1))) {
                Image(systemName: "checkmark")
            } currentValueLabel: {
                Text("\(progress.done)/\(progress.total)")
            }
            .gaugeStyle(.accessoryCircularCapacity)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text("On Track \(progress.done)/\(progress.total)").font(.headline)
                Text(nextLine).lineLimit(1)
                if let p = pregnancy {
                    Text([p.label, p.lengthLabel, p.sizeNoun].compactMap { $0 }.joined(separator: " · ")).lineLimit(1).foregroundStyle(.secondary)
                } else {
                    Text("Streak \(state.streak(asOf: entry.date)) d").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemSmall:
            if let p = pregnancy {
                VStack(spacing: 6) {
                    HStack(spacing: 8) {
                        ProgressRing(done: progress.done, total: progress.total, lineWidth: 5)
                            .frame(width: 58, height: 58)
                            .accessibilityLabel("\(progress.done) of \(progress.total) complete")
                        GestationRing(status: p, lineWidth: 5)
                            .frame(width: 58, height: 58)
                    }
                    HStack(spacing: 4) {
                        if let pair = p.sizeEmoji(babies: twins ? 2 : 1) { SizeEmoji(pair: pair) }
                        Text(twins ? "Twins · " + (p.sizeNoun ?? p.label) : (p.sizeNoun ?? p.label))
                    }
                    .font(.caption.weight(.semibold)).lineLimit(1)
                    Text([p.lengthLabel, p.growthSinceYesterday].compactMap { $0 }.joined(separator: "  "))
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                }
            } else {
                VStack(spacing: 10) {
                    ProgressRing(done: progress.done, total: progress.total, lineWidth: 7)
                        .frame(width: 62, height: 62)
                    Text(nextLine).font(.caption).fontWeight(.medium)
                        .multilineTextAlignment(.center).lineLimit(2)
                }
            }
        case .systemLarge, .systemExtraLarge:
            expandedContent
        default:
            mediumContent
        }
    }

    /// Tasks for the grid. The ultrasound shows in the pregnancy line instead.
    func gridItems(limit: Int? = nil) -> [Habit] {
        let all = state.scheduled(on: entry.date).filter { $0 != .fuel && !($0 == .ultrasound && pregnancy != nil) }
        guard let limit, all.count > limit else { return all }
        // Keep unfinished tasks first so what's left stays visible.
        let open = all.filter { !state.isDone($0, on: entry.date) }
        return Array((open + all.filter { state.isDone($0, on: entry.date) }).prefix(limit))
    }

    /// Medium: Work on the left (ring and today's open items, each a check-off button) and Home on the
    /// right (lights, TV, Spotify, apps). Both profiles; the Work side shows the profile's own items.
    var mediumContent: some View {
        HStack(spacing: 10) {
            workHalf
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            HomeWidgetHalf(date: entry.date)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var workHalf: some View {
        let items = gridItems(limit: 4)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                // ProgressRing's count label does not fit at this size; the count is in the line beside it.
                let fraction = progress.total == 0 ? 0 : Double(progress.done) / Double(progress.total)
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 4)
                    Circle().trim(from: 0, to: fraction)
                        .stroke(fraction >= 1 ? Color.green : Color.teal, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 24, height: 24)
                .accessibilityLabel("\(progress.done) of \(progress.total) complete")
                VStack(alignment: .leading, spacing: 0) {
                    Text("Work").font(.caption.weight(.bold))
                    Text("\(progress.done)/\(progress.total) · \(state.streak(asOf: entry.date))d streak")
                        .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                }
                .lineLimit(1)
            }
            if progress.total == 0 || items.isEmpty {
                Text(nextLine).font(.caption).foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity, alignment: .center)
            } else {
                ForEach(items, id: \.self) { habit in
                    let done = state.isDone(habit, on: entry.date)
                    Button(intent: ToggleHabitIntent(habit, on: entry.date, completed: !done,
                                                     episodeID: habit == .podcast ? state.podcastSelectionID(on: entry.date) : nil,
                                                     echoID: habit == .echoBoards ? state.echoSession(on: entry.date)?.id : nil,
                                                     owner: state.owner)) {
                        HStack(spacing: 5) {
                            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(habit.tint)
                            Text(habit.short).font(.caption.weight(.semibold))
                                .strikethrough(done).foregroundStyle(done ? .secondary : .primary)
                            Spacer(minLength: 0)
                        }
                        .lineLimit(1)
                        .frame(maxHeight: .infinity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(habit.title)\(done ? ", complete" : ""), \(shortDetail(habit))")
                }
            }
        }
    }

    /// Large keeps the full layout (it fits the iPhone). Extra large (iPad only) tries the full layout
    /// first; where it is too tall, such as on the iPad mini, a dense layout with the water button in the
    /// header, three columns and one-line details takes over, then the same with at most 9 tasks.
    @ViewBuilder
    private var expandedContent: some View {
        if family == .systemExtraLarge {
            ViewThatFits(in: .vertical) {
                fullExpandedContent
                denseExpandedContent(limit: nil)
                denseExpandedContent(limit: 9)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            fullExpandedContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var fullExpandedContent: some View {
        // Large: six items, one line each, so the Home panel fits under them (James, 2026-12-15).
        let items = gridItems(limit: family == .systemExtraLarge ? nil : 6)
        let extraLarge = family == .systemExtraLarge
        let ringSize: CGFloat = extraLarge ? 56 : 50
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ProgressRing(done: progress.done, total: progress.total, lineWidth: 6)
                    .frame(width: ringSize, height: ringSize)
                    .accessibilityLabel("\(progress.done) of \(progress.total) complete")
                if let p = pregnancy {
                    GestationRing(status: p, lineWidth: 6)
                        .frame(width: ringSize, height: ringSize)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.date, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                        .font(extraLarge ? .title2.bold() : .headline)
                    Label("\(state.streak(asOf: entry.date))-day streak", systemImage: "flame.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            // Large drops the scan badge so the size comparison fits (James, 2026-12-16).
            pregnancyStrip(compact: false, showsScan: extraLarge)
            Divider()
            if progress.total == 0 || (extraLarge && items.isEmpty) {
                Text(progress.total == 0 ? nextLine : "No other assignments today")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if extraLarge {
                VStack(spacing: 4) {
                    habitRows(items, expanded: true)
                }
            } else {
                habitRows(items, expanded: true, dense: true)
            }
            if !extraLarge {
                Divider()
                HomeWidgetLightsPanel()
            }
            if extraLarge, let fuel = state.fuel, state.isScheduled(.fuel, on: entry.date) {
                Divider()
                if extraLarge {
                    let fuelDone = state.isDone(.fuel, on: entry.date)
                    HStack(spacing: 12) {
                        Label(fuelDone ? "Fuel complete" : "Fuel",
                              systemImage: fuelDone ? "checkmark.circle.fill" : "fork.knife")
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        waterButton(fuel)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(.secondary)
                    }
                    .font(.caption)
                    .lineLimit(1)
                }
            }
        }
    }

    /// One header line (rings, date and streak, water button), the compact pregnancy line, then tasks
    /// in three columns with one-line details.
    private func denseExpandedContent(limit: Int?) -> some View {
        let items = gridItems(limit: limit)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ProgressRing(done: progress.done, total: progress.total, lineWidth: 4)
                    .frame(width: 36, height: 36)
                    .accessibilityLabel("\(progress.done) of \(progress.total) complete")
                if let p = pregnancy {
                    GestationRing(status: p, lineWidth: 4)
                        .frame(width: 36, height: 36)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.date, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                        .font(.headline)
                    Label("\(state.streak(asOf: entry.date))-day streak", systemImage: "flame.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if let fuel = state.fuel, state.isScheduled(.fuel, on: entry.date) {
                    if state.isDone(.fuel, on: entry.date) {
                        Label("Fuel complete", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        waterButton(fuel)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(.secondary)
                            .font(.caption)
                            .lineLimit(1)
                    }
                }
            }
            pregnancyStrip(compact: true)
            Divider()
            if progress.total == 0 || items.isEmpty {
                Text(progress.total == 0 ? nextLine : "No other assignments today")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            } else {
                habitGrid(items, columns: 3)
            }
        }
    }

    private func habitGrid(_ items: [Habit], columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                HStack(spacing: 12) {
                    ForEach(0..<columns, id: \.self) { offset in
                        if start + offset < items.count {
                            habitRow(items[start + offset], expanded: true, dense: true)
                                .frame(minWidth: 0, maxWidth: .infinity)
                        } else {
                            Color.clear.frame(minWidth: 0, maxWidth: .infinity, maxHeight: 1)
                        }
                    }
                }
            }
        }
    }

    private func habitRows(_ items: [Habit], expanded: Bool = false, dense: Bool = false) -> some View {
        ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { index in
            HStack(spacing: family == .systemExtraLarge ? 24 : (expanded ? 12 : 10)) {
                habitRow(items[index], expanded: expanded, dense: dense)
                    .frame(minWidth: 0, maxWidth: .infinity)
                if index + 1 < items.count {
                    habitRow(items[index + 1], expanded: expanded, dense: dense)
                        .frame(minWidth: 0, maxWidth: .infinity)
                } else {
                    Color.clear.frame(minWidth: 0, maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func fuelButtons(_ fuel: FuelPlan) -> some View {
        waterButton(fuel)
        if let food = fuel.mostUsed {
            Button(intent: FuelAddIntent(on: entry.date, owner: state.owner, food: food)) {
                // The medium header has no room for the food's name next to the count and water.
                if family == .systemMedium {
                    Label(food.name, systemImage: "fork.knife").labelStyle(.iconOnly)
                } else {
                    Label(food.name, systemImage: "fork.knife")
                }
            }
            .accessibilityLabel("Add " + food.name)
        }
    }

    private func waterButton(_ fuel: FuelPlan) -> some View {
        Button(intent: FuelAddIntent(on: entry.date, owner: state.owner, food: nil)) {
            Label("+ " + fuel.fluid(8), systemImage: "drop.fill")
        }
        .accessibilityLabel("Log \(fuel.fluid(8)) of water")
    }

    /// `dense` is the short iPad layout: subheadline titles and a single detail line.
    private func habitRow(_ habit: Habit, expanded: Bool = false, dense: Bool = false) -> some View {
        let done = state.isDone(habit, on: entry.date)
        let extraLarge = family == .systemExtraLarge && !dense
        let titleFont: Font = extraLarge ? .headline : (expanded ? .subheadline.weight(.semibold) : .caption.weight(.semibold))
        let detailFont: Font = expanded ? .caption : .caption2
        let wrapsDetail = !dense && expanded && habit != .fuel && (!extraLarge || dynamicTypeSize < .xxLarge)
        return HStack(spacing: expanded ? 8 : 6) {
            Image(systemName: done ? "checkmark.circle.fill" : habit.symbol)
                .foregroundStyle(habit.tint)
                .frame(width: extraLarge ? 24 : (expanded ? 22 : 18))
            VStack(alignment: .leading, spacing: extraLarge ? 2 : 0) {
                Text(habit.short)
                    .font(titleFont)
                    .lineLimit(1)
                Text(shortDetail(habit))
                    .font(detailFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(wrapsDetail ? 2 : 1, reservesSpace: extraLarge)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(habit.title), \(shortDetail(habit))\(done ? ", complete" : "")")
    }
}

struct OnTrackWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OnTrackWidget", provider: PlanProvider()) { entry in
            OnTrackWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "ontrack://today"))
        }
        .configurationDisplayName("On Track")
        .description("Open daily assignments and log fluids or food.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge,
                            .accessoryCircular, .accessoryRectangular])
    }
}

@main
struct OnTrackWidgetBundle: WidgetBundle {
    var body: some Widget {
        OnTrackWidget()
        PregnancyWidget()
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
