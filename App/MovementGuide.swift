import SwiftUI
import AVKit

struct Coaching {
    let cue, mistake, easier, harder: String
    init(_ cue: String, _ mistake: String, _ easier: String, _ harder: String) {
        (self.cue,self.mistake,self.easier,self.harder) = (cue,mistake,easier,harder)
    }

    static let byName: [String:Coaching] = [
        "Goblet box squat": Coaching("Hold the weight at your chest. Touch the box softly.", "Rocking back on the box or letting the knees collapse.", "Use a higher box with body weight.", "Lower the box slightly or add a small load."),
        "Dumbbell bench press": Coaching("Stack wrists over elbows. Press both weights above the chest.", "Flaring elbows or bouncing at the bottom.", "Use lighter weights or a floor press.", "Pause at the bottom before pressing."),
        "Dumbbell Romanian deadlift": Coaching("Soften the knees. Send hips back while weights skim the thighs.", "Reaching for the floor or letting the weights drift forward.", "Practice the unloaded hinge to a wall.", "Add load while maintaining the same range."),
        "Seated cable row": Coaching("Sit tall with feet braced. Draw the handle toward the lower ribs.", "Shrugging or rocking the trunk to start the pull.", "Use a lighter pin setting.", "Pause with the elbows back."),
        "Incline dumbbell press": Coaching("Set the backrest about 30 degrees. Plant both feet and press above the upper chest.", "Shrugging or arching to finish the rep.", "Lower the load and use a comfortable depth.", "Pause briefly at the bottom before pressing."),
        "Lat pulldown": Coaching("Secure thighs under the pad. Pull the bar toward the upper chest, leading with the elbows.", "Swinging back or pulling behind the neck.", "Select a lighter pin and keep the torso still.", "Pause at the chest and control the return."),
        "Dumbbell lateral raise": Coaching("With soft elbows, lift out and slightly forward to shoulder height.", "Shrugging or swinging the weights up.", "Use lighter weights and a shorter arc.", "Lower slowly with the same quiet trunk."),
        "Dumbbell curl": Coaching("Face palms forward and curl with elbows beside the ribs.", "Rocking backward or driving elbows forward.", "Use a lighter pair.", "Pause near the top and lower under control."),
        "Cable triceps pushdown": Coaching("Set the pulley high. Pin elbows to the sides and straighten the arms.", "Moving the shoulders to push the handle down.", "Drop the pin weight and shorten the range.", "Pause at extension and return slowly."),
        "Long-lever heel bridge": Coaching("Lie on your back with heels farther from the hips than a standard bridge. Press the heels down and raise the pelvis.", "Arching the back or letting the heels slide.", "Bring the heels closer and use a smaller lift.", "Pause at the top while keeping the pelvis level."),
        "Dead bug": Coaching("Start with hips and knees at right angles. Reach opposite arm and heel away.", "Arching the low back to reach farther.", "Move one heel at a time with arms still.", "Extend the leg farther while keeping ribs down."),
        "Bird dog": Coaching("Start on hands and knees. Reach the opposite arm and heel away.", "Lifting the heel above the trunk or shifting sideways.", "Slide one foot back with toes on the floor.", "Hold the full reach for three seconds."),
        "Leg press": Coaching("Plant the whole foot. Lower only while the pelvis stays on the pad.", "Locking knees or curling the pelvis off the seat.", "Use a lighter sled and shorter range.", "Slow the lowering phase."),
        "Glute bridge": Coaching("Plant heels under knees. Finish with shoulders, hips and knees in line.", "Pushing through the neck or lifting by arching the back.", "Use a smaller lift.", "Pause for three seconds at the top."),
        "Side plank from knees": Coaching("Place the elbow below the shoulder. Lift the waist with knees bent behind you.", "Rolling the top shoulder forward or hiking the hips.", "Use shorter holds.", "Straighten the legs and support yourself on the feet."),
        "Suitcase carry": Coaching("Stand tall and walk with one dumbbell beside the thigh. Switch hands.", "Leaning toward the load or hiking one shoulder.", "Use a lighter dumbbell and shorter trips.", "Build the hold to 35 seconds per side before adding weight."),
        "Brisk walk": Coaching("Use comfortable strides. Swing opposite arm and leg.", "Overstriding or racing the pace.", "Walk more slowly on level ground.", "Add a gentle incline."),
        "Easy walk or bike": Coaching("Walk with relaxed shoulders, or pedal smoothly at light resistance.", "Starting too fast to speak comfortably.", "Reduce pace or resistance.", "Increase cadence slightly."),
        "Hip flexor stretch": Coaching("Half-kneel on a pad. Squeeze the rear glute and shift slightly forward.", "Arching the back to get farther forward.", "Use a support and a smaller shift.", "Reach the rear-side arm overhead."),
        "Barbell back squat": Coaching("Center the bar on the upper back. Track knees over the feet.", "Losing the brace or lifting the heels.", "Return to the goblet box squat.", "Increase load gradually after controlled repetitions."),
        "Barbell Romanian deadlift": Coaching("Unlock knees. Slide the bar along the thighs as hips travel back.", "Turning the hinge into a squat or rounding the back.", "Use the dumbbells or an unloaded hinge.", "Pause at the bottom of the controlled range.")
    ]
}

struct PrepMove: Identifiable {
    let name, dose, cue: String
    var id: String { name }
    let clip: String?
    init(_ name: String, _ dose: String, _ cue: String, _ clip: String? = nil) {
        (self.name,self.dose,self.cue,self.clip) = (name,dose,cue,clip)
    }
    static func warmup(_ index: Int) -> [Self] {
        let walk = Self("Easy walk or bike", "3 min", "Build gently from an easy pace.")
        let squat = Self("Bodyweight box squat", "1 min", "Touch down softly, then stand.", "bench-squat")
        let hinge = Self("Hip hinge to wall", "1 min", "Reach the hips back to tap the wall.", "hinge")
        let shoulders = Self("Shoulder circles", "1 min", "Make small, slow circles in both directions.", "shoulder-circles")
        let steps = Self("Gentle side steps", "1 min", "Keep knees soft and toes pointing ahead.", "side-steps")
        let pairs = [[squat,shoulders],[hinge,shoulders],[squat,steps],[steps,shoulders],[hinge,steps]]
        return [walk] + pairs[min(index,pairs.count-1)]
    }
}

struct ClipFigure: View {
    let stem: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var player: AVPlayer?
    var body: some View {
        Group {
            if let player, !reduceMotion { VideoPlayer(player: player) }
            else if let url = Bundle.main.url(forResource: stem, withExtension: "jpg"),
                    let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).resizable().scaledToFit()
            }
        }
        .aspectRatio(16/9, contentMode: .fit)
        .task(id: reduceMotion) {
            player?.pause()
            player = nil
            if !reduceMotion, let url = Bundle.main.url(forResource: stem, withExtension: "mp4") {
                player = AVPlayer(url: url)
                player?.isMuted = true
                player?.play()
            }
        }
        .onDisappear { player?.pause(); player = nil }
    }
}

struct PrepRow: View {
    let move: PrepMove
    var body: some View {
        DisclosureGroup {
            if let clip = move.clip { ClipFigure(stem: clip) }
            else { MovementFigure(name: move.name) }
            Text(move.cue)
        } label: { LabeledContent(move.name, value: move.dose) }
    }
}
