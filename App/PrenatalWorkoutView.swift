import SwiftUI

struct PrenatalWorkoutSections: View {
    @EnvironmentObject var store: Store
    let index: Int
    var body: some View {
        let plan = store.state
        let day = store.today
        let trimester = plan.family?.status(on: day)?.trimester ?? 1
        let workout = plan.prenatalWorkout(in: index, on: day)
        Section("Before each session") {
            Text("Stop and call your prenatal clinician for bleeding, leaking fluid, belly pain, painful regular contractions, breathlessness before activity, chest pain, dizziness, headache, weakness affecting balance, or calf pain or swelling.")
            Text("Get urgent help for fainting, heavy bleeding, severe one-sided pelvic pain or severe chest pain.")
            DisclosureGroup("When exercise needs medical review") {
                Text("Wait for advice from your prenatal clinician before exercising with significant heart or lung disease, severe anemia, cervical insufficiency or cerclage, multiples with preterm birth risk, placenta previa after 26 weeks, persistent bleeding, preterm labor, ruptured membranes, preeclampsia or pregnancy-related hypertension. Follow your clinician’s restrictions.")
            }
            Toggle("My prenatal clinician has cleared me to exercise", isOn: Binding(get: { plan.family?.cleared == true }, set: { value in store.edit { $0.family?.cleared = value } }))
        }
        Section("Trimester \(trimester) · movement") {
            Text(["Start with short, comfortable bouts. On days with nausea or fatigue, choose gentle movement as tolerated.",
                  "Use upright exercises and avoid prolonged work flat on your back. Make room for your belly and use a rail for balance.",
                  "Choose a stable stance, short steps and hand support. Shorten your range and take breaks as balance and comfort change."][trimester - 1])
            Text("If cleared, move gently each day and build toward 150 minutes of moderate aerobic activity a week. At moderate effort you can still talk. Sip water, keep loads moderate, exhale on effort, and skip maximal lifts, breath-holding, contact sports, fall-risk activities and hot environments.")
            Text("Hold your squat progression at the current comfortable step or use more support. The barbell can wait. Your clinician can help tailor this plan.")
            Toggle("Fatigue or nausea · short gentle session", isOn: Binding(get: { plan.choice(day).prenatalGentle == true }, set: { value in
                store.edit {
                    var choice = $0.choice(day)
                    choice.prenatalGentle = value
                    if $0.sessionChoices == nil { $0.sessionChoices = [:] }
                    $0.sessionChoices?[Day.key(day)] = choice
                    $0.prenatalDraft = nil
                }
            })).disabled(plan.isDone(.exercise, on: day))
        }
        Section("\(workout.name) · \(plan.sessionMinutes(day, index: index)) min") {
            Text("Start and finish at an easy pace. Keep your neck relaxed. With severe neck pain, seek assessment before lifting and stick to comfortable unloaded movement. New weakness, clumsy hands, trouble walking or sudden severe pain needs urgent assessment.")
            ForEach(workout.exercises) { move in
                VStack(alignment: .leading) {
                    Text(move.name).font(.headline)
                    Text(move.prescription)
                    Text(move.name == "Easy walk or bike" ? "Choose level ground or a stationary bike. Sit tall with relaxed shoulders." : move.cue ?? "")
                    if move.name == "Chest-supported row" {
                        Text("Use chest support only while it fits comfortably without belly pressure. Keep your chin level.")
                    }
                    if let clip = BeginnerProgram.clips[move.name] {
                        DisclosureGroup("Technique") { ClipFigure(stem: clip) }
                    }
                }
            }
            Text("Reduce range or resistance if neck symptoms build or remain worse the next morning.")
            DisclosureGroup("Pelvic floor practice") {
                HStack {
                    PelvicFloorPhase(lifting: true)
                    Spacer()
                    PelvicFloorPhase(lifting: false)
                }.font(.subheadline)
                Text("Sit comfortably. Gently close and lift around the pelvic openings as you breathe out. Release fully with the next breath. Try a few comfortable cycles. Ask your clinician if this causes pain or pressure.")
            }
        }
        NavigationLink("Log today's session") { SessionEditor(session: plan.session(in: index, on: day)) }
        NavigationLink("Exercise history") { ExerciseHistoryView(week: Day.startOfWeek(day)) }
    }
}

// A schematic sling between its two attachments illustrates the small lift and release.
private struct PelvicFloorPhase: View {
    let lifting: Bool

    var body: some View {
        VStack {
            Canvas { context, size in
                let left = CGPoint(x: size.width * 0.15, y: 12)
                let right = CGPoint(x: size.width * 0.85, y: 12)
                var sling = Path()
                sling.move(to: left)
                sling.addQuadCurve(to: right, control: CGPoint(x: size.width / 2, y: lifting ? 28 : 62))
                context.stroke(sling, with: .color(.accentColor), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                for point in [left, right] {
                    context.fill(Path(ellipseIn: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)), with: .color(.secondary))
                }
            }
            .frame(height: 44)
            .accessibilityHidden(true)
            Label(lifting ? "Exhale · lift" : "Inhale · release", systemImage: lifting ? "arrow.up" : "arrow.down")
        }
    }
}
