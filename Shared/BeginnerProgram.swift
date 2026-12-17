import Foundation

enum BeginnerProgram {
    static let decks: [String] = {
        guard let file = Bundle.main.url(forResource: "critical-care", withExtension: "txt"),
              let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.components(separatedBy: .newlines).filter { !$0.isEmpty }
    }()

    static let squatSteps = ["Supported mini-squat", "Assisted sit-to-stand", "Bodyweight box squat",
                             "Goblet box squat", "Goblet squat", "Barbell back squat"]
    static let clips = ["Supported mini-squat":"mini-squat", "Supported weight shifts":"shifts",
                        "Assisted sit-to-stand":"assisted-stand", "Bodyweight box squat":"bench-squat",
                        "Goblet squat":"goblet-squat", "Chest-supported row":"row",
                        "Supported hip extension":"hip-extension", "Hip hinge to wall":"hinge",
                        "Wall push-up":"wall-pushup", "Light chest press":"press", "Supported hip abduction":"abduction",
                        "Wall plank":"wall-plank", "Supported bird dog":"bird-dog",
                        "Upper-back rotation":"rotation", "Side taps":"side-taps", "Wall slides":"wall-slides"]
    static func move(_ name: String) -> Exercise {
        let dose: String
        let cue: String
        switch name {
        case "Supported mini-squat":
            dose = "1 × 3–5"; cue = "Hold a fixed rack upright with both hands, sit back 1–2 inches and stand tall."
        case "Supported weight shifts":
            dose = "1 × 5/side"; cue = "Hold the upright and shift gently from side to side with both feet down."
        case "Wall push-up":
            dose = "1 × 6–8"; cue = "Place hands at shoulder height. Bend your elbows without leading with your chin. Breathe out as you push away."
        case "Chest-supported row":
            dose = "1 × 6–8"; cue = "Rest your chest comfortably on the pad. Keep your head relaxed and draw your elbows back without shrugging."
        case "Wall slides":
            dose = "1 × 6–8"; cue = "Face the wall with forearms supported. Slide them up within a comfortable range and keep your shoulders relaxed."
        case "Hip hinge to wall":
            dose = "1 × 6–8"; cue = "Stand a small step from the wall. Send your hips back toward it with soft knees and your neck in line with your back."
        case "Assisted sit-to-stand", "Bodyweight box squat":
            dose = "1 × 3–5"; cue = "Use a stable high bench. Keep your feet flat, use your hands as needed and breathe out as you stand."
        case "Goblet squat":
            dose = "1 × 3–5"; cue = "Hold a comfortable weight near your chest. Sit back to a comfortable depth and breathe out as you stand."
        case "Wall plank":
            dose = "2 × 10 sec"; cue = "Place forearms on the wall. Step back slightly and breathe normally."
        case "Supported bird dog":
            dose = "1 × 4/side"; cue = "Support hands on a fixed counter and reach one leg back without twisting."
        case "Upper-back rotation":
            dose = "1 × 4/side"; cue = "Sit tall with arms crossed and turn gently."
        case "Side taps", "Supported hip extension", "Supported hip abduction":
            dose = "1 × 6/side"; cue = "Hold the rack, move one foot a few inches and keep the trunk steady."
        case "Easy walk or bike":
            dose = "1 × 5 min"; cue = "Stay at an easy conversational pace."
        case "Barbell back squat":
            dose = "1 × 3–5"; cue = "Start with a supervised light technique bar and set the rack safeties."
        default:
            dose = "1 × 6–8"; cue = "Start with a comfortable range and leave several reps in reserve."
        }
        return Exercise(name: name, prescription: dose, cue: cue)
    }

    static var workouts: [Workout] {
        [("Squat, row & glutes", ["Supported mini-squat","Chest-supported row","Supported hip extension","Wall plank"]),
         ("Hinge, thighs & press", ["Hip hinge to wall","Supported mini-squat","Wall push-up","Supported bird dog"]),
         ("Glutes & full body", ["Supported mini-squat","Supported hip abduction","Chest-supported row","Wall plank"]),
         ("Easy walk & mobility", ["Easy walk or bike","Upper-back rotation","Side taps"]),
         ("Balance & core", ["Supported weight shifts","Hip hinge to wall","Wall slides","Wall plank"])]
            .map { Workout(name: $0.0, exercises: $0.1.map(move)) }
    }

    static func changeSquat(_ name: String, in plan: inout PlanState) {
        for i in plan.workouts.indices where i < plan.workouts.count - 2 {
            if let j = plan.workouts[i].exercises.firstIndex(where: { squatSteps.contains($0.name) || $0.name == "Supported weight shifts" }) {
                plan.workouts[i].exercises[j] = move(name)
            }
        }
    }
}
