import SwiftUI

struct EchoBoardRow: View {
    @EnvironmentObject var store: Store
    let session: EchoBoardSession

    var body: some View {
        let done = store.state.isDone(.echoBoards, on: session.date)
        NavigationLink {
            List { EchoAssignment(session: session) }
                .navigationTitle("Echo assignment")
        } label: {
            HStack(spacing: 12) {
                Image(systemName: done ? "checkmark.circle.fill" : "book")
                    .foregroundStyle(done ? Color.green : Color.indigo)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(session.date.formatted(.dateTime.month().day())) · Pass \(session.pass)")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(session.topic).font(.headline)
                    Text(session.assignment).font(.subheadline)
                }
            }
        }
    }
}

private struct EchoAssignment: View {
    @EnvironmentObject var store: Store
    let session: EchoBoardSession

    var body: some View {
        let done = store.state.isDone(.echoBoards, on: session.date)
        VStack(alignment: .leading, spacing: 8) {
            Text(session.actionTitle).font(.title2.bold())
            Text(session.topic).font(.headline)
            Text("Pass \(session.pass) · \(EchoBoardPlan.passNames[session.pass - 1])")
                .font(.subheadline).foregroundStyle(.secondary)
            Text(session.firstQuestion == 0 ? "Check each formula and its units against the appendix." :
                session.pass == 3 ? "Time this question set, then check the explanations and figures for any misses." :
                session.pass == 2 ? "Answer closed-book, then use the explanations and figures to check your recall." :
                "Answer each question before looking at its explanation and figures.")
        }.padding(.vertical, 4)
        EchoStudyLinks(session: session)
        if session.date <= Day.add(0, to: store.today) {
            Button {
                store.edit { plan in
                    guard plan.echoSession(on: session.date)?.id == session.id,
                          plan.isDone(.echoBoards, on: session.date) == done else { return }
                    plan.toggle(.echoBoards, on: session.date)
                }
            } label: {
                Label(done ? "Undo completion" : "Mark assignment done",
                      systemImage: done ? "arrow.uturn.backward" : "checkmark")
            }
        }
    }
}

struct EchoBoardSchedule: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let schedule = store.state.echoSchedule(asOf: store.today)
        List {
            Section {
                NavigationLink {
                    EchoLibraryView()
                } label: {
                    Label("Browse and search the book", systemImage: "magnifyingglass")
                }
                NavigationLink {
                    EchoFlaggedView()
                } label: {
                    LabeledContent {
                        Text("\(store.state.echoFlagList.count)")
                    } label: {
                        Label("Flagged questions", systemImage: "flag.fill").foregroundStyle(.orange)
                    }
                }
            }
            if let today = schedule.first(where: { Day.key($0.date) == Day.key(store.today) }) {
                Section("Today’s assignment") {
                    EchoAssignment(session: today)
                }
            } else if let next = schedule.first(where: { $0.date > store.today }) {
                Section("Next assignment") { EchoBoardRow(session: next) }
            }
            Section("Clinical Echocardiography Review · 3rd edition") {
                LabeledContent("Registration closes", value: "May 13, 2027")
                LabeledContent("Adult ASCeXAM", value: "July 15, 2027")
                Link("NBE exam details", destination: URL(string: "https://www.echoboards.org/examination/ascexam/")!)
                Text("Work the assigned questions, then review the matching answers and figures. An unfinished assignment moves to the next day. Later sessions shift into available days.")
            }
            if let finish = schedule.map(\.date).max() {
                LabeledContent("Projected finish", value: finish.formatted(.dateTime.month().day().year()))
                if Day.key(finish) >= "2027-07-15" { Text("At one assignment per day, the plan now extends to or beyond exam day.").foregroundStyle(.orange) }
            }
            ForEach(1...3, id: \.self) { pass in
                let sessions = schedule.filter { $0.pass == pass }
                let done = sessions.filter { store.state.echoBoardCompleted?.contains($0.id) == true }.count
                DisclosureGroup {
                    ForEach(sessions) { EchoBoardRow(session: $0) }
                } label: {
                    VStack(alignment: .leading) {
                        Text("Pass \(pass) · \(EchoBoardPlan.passNames[pass - 1])")
                        Text("\(done) of \(sessions.count) sessions").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Echo board plan")
    }
}
