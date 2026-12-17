import SwiftUI
import WidgetKit

struct MacChecklistEntry: TimelineEntry {
    let date: Date
    let checklist: MacChecklist?
}

struct MacChecklistProvider: TimelineProvider {
    func placeholder(in context: Context) -> MacChecklistEntry { .init(date: Date(), checklist: nil) }
    func getSnapshot(in context: Context, completion: @escaping (MacChecklistEntry) -> Void) {
        completion(.init(date: Date(), checklist: MacChecklist.read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<MacChecklistEntry>) -> Void) {
        let now = Date()
        completion(Timeline(entries: [.init(date: now, checklist: MacChecklist.read())],
                            policy: .after(now.addingTimeInterval(15 * 60))))
    }
}

struct MacChecklistWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MacChecklistEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("On Track").font(.headline)
            if let checklist = entry.checklist, checklist.isToday {
                if !checklist.items.isEmpty {
                    Text("\(checklist.completed)/\(checklist.items.count) complete")
                        .font(family == .systemSmall ? .title3.bold() : .subheadline.bold())
                        .monospacedDigit()
                    let columns = family == .systemSmall ? 1 : 2
                    let limit = family == .systemSmall ? 2 : family == .systemMedium ? 6 : 12
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: columns),
                              alignment: .leading, spacing: family == .systemLarge ? 10 : 3) {
                        ForEach(checklist.items.prefix(limit)) { item in
                            Label(item.title, systemImage: item.done ? "checkmark.circle.fill" : "circle")
                                .font(.caption)
                                .foregroundStyle(item.done ? Color.teal : Color.primary)
                                .lineLimit(1)
                                .accessibilityLabel(item.title + (item.done ? ", complete" : ", open"))
                        }
                    }
                } else {
                    Text("Nothing planned today").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Waiting for today’s checklist").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "ontrack-mac://today"))
    }
}

@main
struct OnTrackMacWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OnTrackMacChecklist", provider: MacChecklistProvider()) { entry in
            MacChecklistWidgetView(entry: entry)
        }
        .configurationDisplayName("On Track")
        .description("See today’s checklist and completed assignments.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
