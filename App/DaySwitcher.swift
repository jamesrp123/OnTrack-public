import SwiftUI

/// The Today tab holds three views behind one segmented control: the checklist, the week grid and
/// (James only) Email. It replaces the separate Week and Email tabs (December 15, 2026).
enum DaySection: Hashable { case today, week, email }

private struct DaySectionKey: EnvironmentKey { static let defaultValue: Binding<DaySection>? = nil }

extension EnvironmentValues {
    var daySection: Binding<DaySection>? {
        get { self[DaySectionKey.self] }
        set { self[DaySectionKey.self] = newValue }
    }
}

struct DaySwitcher: View {
    @Binding var section: DaySection
    let showsEmail: Bool
    var bar = true

    var body: some View {
        Picker("View", selection: $section) {
            Text("Today").tag(DaySection.today)
            Text("Week").tag(DaySection.week)
            if showsEmail { Text("Email").tag(DaySection.email) }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, bar ? 16 : 0)
        .padding(.vertical, 6)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background(bar ? AnyShapeStyle(.bar) : AnyShapeStyle(.clear))
    }
}

/// First row of the Today and Week lists. It scrolls with the list so the large title stays visible;
/// pushed screens do not carry it, so Back returns to the screen that has it.
struct DaySwitcherRow: View {
    @Environment(\.daySection) private var section
    @EnvironmentObject private var store: Store

    var body: some View {
        if let section {
            Section {
                DaySwitcher(section: section, showsEmail: store.state.owner == .james, bar: false)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
        }
    }
}

/// Today tab: checklist, week grid or Email, one at a time.
struct DayTab: View {
    @Binding var path: [TodayRoute]
    @Binding var section: DaySection
    @EnvironmentObject private var store: Store

    var body: some View {
        Group {
            // Email is James's only; any other profile falls back to the checklist.
            switch section == .email && store.state.owner != .james ? .today : section {
            case .today: TodayView(path: $path)
            case .week: WeekView()
            case .email:
                // EmailTasksView is shared with the Mac and has its own stack with no title bar,
                // so the control sits above it.
                VStack(spacing: 0) {
                    DaySwitcher(section: $section, showsEmail: true)
                    EmailTasksView()
                }
            }
        }
        .environment(\.daySection, $section)
    }
}
