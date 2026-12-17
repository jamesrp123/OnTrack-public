import SwiftUI
import WidgetKit

@main
struct OnTrackMacApp: App {
    @State private var tab = 0
    var body: some Scene {
        WindowGroup("On Track") {
            TabView(selection: $tab) {
                MacChecklistView().tabItem { Label("Today", systemImage: "checklist") }.tag(0)
                EmailTasksView().tabItem { Label("Email", systemImage: "envelope") }.tag(1)
            }
            .frame(minWidth: 540, minHeight: 500)
            .onOpenURL { url in if url.scheme == "ontrack-mac", url.host == "email" { tab = 1 } }
        }
        .defaultSize(width: 680, height: 740)
    }
}

private struct MacChecklistView: View {
    @State private var snapshot = MacChecklist.read()
    private let refresh = Timer.publish(every: 10, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let snapshot {
                Text(snapshot.isToday ? "Today" : snapshot.date).font(.largeTitle.bold())
                Text("\(snapshot.completed) of \(snapshot.items.count) complete").foregroundStyle(.secondary)
                List(snapshot.items) { item in
                    Label(item.title, systemImage: item.done ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(item.done ? Color.teal : Color.primary)
                }
                if !snapshot.isToday { Text("Waiting for today’s checklist from your devices.").foregroundStyle(.secondary) }
            } else {
                ContentUnavailableView("Waiting for your checklist", systemImage: "checklist",
                                       description: Text("Open On Track on your paired iPhone or iPad."))
            }
        }
        .padding()
        .onReceive(refresh) { _ in
            let updated = MacChecklist.read()
            guard updated != snapshot else { return }
            snapshot = updated
            WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackMacChecklist")
        }
    }
}
