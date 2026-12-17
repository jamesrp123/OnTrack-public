import SwiftUI
import WidgetKit

/// Gestational age as week and day ("14w 3d") from the due date saved in the On Track pregnancy plan.
/// The medium size shows it beside the day's task ring.
struct PregnancyProvider: TimelineProvider {
    func placeholder(in context: Context) -> PlanEntry { PlanEntry(date: Date(), state: PlanState()) }
    func getSnapshot(in context: Context, completion: @escaping (PlanEntry) -> Void) {
        completion(PlanEntry(date: Date(), state: Persistence.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<PlanEntry>) -> Void) {
        let now = Date()
        let state = Persistence.load()
        // One entry now and one at each of the next seven midnights, so the day advances without opening the app.
        let entries = [PlanEntry(date: now, state: state)] + (1...7).map { PlanEntry(date: Day.add($0, to: now), state: state) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct GestationRing: View {
    let status: Gestation?
    var lineWidth: CGFloat = 7
    var showsText = true

    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.2), lineWidth: lineWidth)
            if let status {
                Circle().trim(from: 0, to: status.fraction)
                    .stroke(Color.mint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if showsText { VStack(spacing: -2) {
                    Text("\(status.week)w").font(.system(.headline, design: .rounded))
                    Text("\(status.day)d").font(.system(.caption, design: .rounded)).foregroundStyle(.secondary)
                }
                .monospacedDigit() }
            } else {
                Image(systemName: "calendar.badge.plus").foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.map { "\($0.week) weeks \($0.day) days" } ?? "Due date not set")
    }
}

struct PregnancyWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: PlanEntry

    private var plan: FamilyPregnancy? { entry.state.family }
    private var status: Gestation? { plan?.status(on: entry.date) }
    private var who: String { plan?.twins == true ? "Twins" : "Baby" }
    /// One emoji of the day's size item per baby (two for twins).
    private var babies: Int { plan?.babies ?? 1 }
    private var setUp: String { "Set the due date in On Track" }

    var body: some View {
        switch family {
        case .accessoryInline:
            Text(status.map { "\(who) \($0.label)" } ?? "Due date not set")
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                GestationRing(status: status, lineWidth: 4).padding(2)
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(status.map { "\(who) · \($0.label)" } ?? who).font(.headline)
                if let status {
                    Text("Trimester \(status.trimester)")
                    Text(status.countdown).foregroundStyle(.secondary)
                } else {
                    Text(setUp).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemMedium:
            let progress = entry.state.progress(on: entry.date)
            HStack(spacing: 16) {
                ringColumn(ProgressRing(done: progress.done, total: progress.total, lineWidth: 7), caption: "Today")
                    .accessibilityLabel("\(progress.done) of \(progress.total) complete")
                ringColumn(GestationRing(status: status), caption: who)
                VStack(alignment: .leading, spacing: 3) {
                    Text(status?.label ?? who).font(.headline).monospacedDigit()
                    if let status {
                        GestationBar(status: status, height: 5)
                        if let length = status.lengthLabel {
                            Label(length + (status.growthSinceYesterday.map { "  " + $0 } ?? ""), systemImage: "ruler")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let size = status.sizeNoun {
                            HStack(spacing: 4) {
                                if let pair = status.sizeEmoji(babies: babies) { SizeEmoji(pair: pair) }
                                Text(size).foregroundStyle(.secondary)
                            }
                            .font(.caption)
                        }
                        Text(status.countdown).font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Text(setUp).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        default:
            VStack(spacing: 6) {
                GestationRing(status: status).frame(width: 66, height: 66)
                if let pair = status?.sizeEmoji(babies: babies) { SizeEmoji(pair: pair).font(.title3) }
                Text(status.map { [who, $0.lengthLabel, $0.sizeNoun].compactMap { $0 }.joined(separator: " · ") } ?? setUp)
                    .font(.caption).fontWeight(.medium)
                    .multilineTextAlignment(.center).lineLimit(2)
            }
        }
    }

    private func ringColumn(_ ring: some View, caption: String) -> some View {
        VStack(spacing: 4) {
            ring.frame(width: 62, height: 62)
            Text(caption).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// The day's size item as emoji, one per baby. Kept out of `.secondary` text so it stays full strength in
/// light and dark mode, and accentable so tinted and clear Home Screens draw it in the accent color, not dimmed.
struct SizeEmoji: View {
    let pair: String
    var body: some View {
        Text(pair).foregroundStyle(.primary).widgetAccentable().accessibilityHidden(true)
    }
}

struct PregnancyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: pregnancyWidgetKind, provider: PregnancyProvider()) { entry in
            PregnancyWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "ontrack://today"))
        }
        .configurationDisplayName("Pregnancy week")
        .description("Gestational age in weeks and days, beside today's progress on the medium size.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
