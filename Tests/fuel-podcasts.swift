import Foundation
let today = Day.cal.date(from:DateComponents(year:2026,month:11,day:27,hour:12))!
let yesterday = Day.add(-1,to:today)
var p = PlanState()
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]
let legacy = try encoder.encode(p)
p = try JSONDecoder().decode(PlanState.self,from:legacy)
p.migrate(on:yesterday)
let migrated = try encoder.encode(p)
p.migrate(on:today)
let twice = try encoder.encode(p)
precondition(migrated == twice && !p.isScheduled(.fuel,on:Day.add(-2,to:today)))
p.select(.james)
precondition(p.isScheduled(.fuel,on:today) && p.fuel!.goal(on:today).waterOz == 100)
p.fuel!.add(100,water:true,on:today)
p.fuel!.add(-3,water:false,on:today)
precondition(!p.isDone(.fuel,on:today) && p.fuel!.day(today).entries(of: .protein).isEmpty)
let food = p.fuel!.foods[3]
p.fuel!.add(30,water:false,on:today,foodID:food.id)
p.fuel!.add(70,water:false,on:today)
precondition(p.isDone(.fuel,on:today) && p.fuel!.mostUsed!.id == food.id)
let lastProtein = p.fuel!.day(today).entries(of: .protein).last!
p.fuel!.removeEntry(id: lastProtein.id, on: today)
precondition(!p.isDone(.fuel,on:today))
p.toggle(.fuel,on:today)
precondition(p.isDone(.fuel,on:today))
p.toggle(.fuel,on:today)
precondition(!p.isDone(.fuel,on:today))
p.fuel!.goals[Day.key(today)] = FuelGoals(waterOz:75,protein:30)
precondition(p.isDone(.fuel,on:today) && p.fuel!.goal(on:yesterday).protein == 100)
p.changeSchedule(.fuel,weekday:Day.weekday(today),on:today)
p.select(.partner)
precondition(p.visibleHabits.contains(.fuel) && p.fuel!.day(today).ounces == 0 && p.fuel!.goal(on:today).waterOz == 75)
p.select(.james)
precondition(!p.isScheduled(.fuel,on:today) && p.fuel!.day(today).grams == 30)
let restored = try JSONDecoder().decode(PlanState.self,from:encoder.encode(p))
precondition(restored.isDone(.fuel,on:today))
for title in ["0. Introducing Critical Care Time","Introduction to Our Show","Episode 0: meet us","Welcome to Cardiology","Trailer","12. Introducing Our Series"] { precondition(PodcastCatalog.isIntroduction(title),title) }
precondition(!PodcastCatalog.isIntroduction("An Approach to Shock"))
let study = p.podcastStudy(on: today)
let topic = study.guideline!
print("Topic",topic)
for show in ["Critical Care Time","CardioNerds","Cardiology Trials"] {
    let old = PodcastCatalog.groups[show]!.filter { !$0.played && $0.published <= Day.key(today) }.sorted { a,b in
        if a.topics.contains(topic) != b.topics.contains(topic) { return a.topics.contains(topic) }
        return (a.published,a.title,a.guid) < (b.published,b.title,b.guid)
    }.first!
    let new = p.upcoming(shows: [show], study: study, on: today).first!
    print(show,"BEFORE",old.title,"AFTER",new.title,new.published)
}
let show = "Critical Care Time"
let xml = "<rss><channel><item><title><![CDATA[Overview and classification of acute coronary syndromes]]></title><guid>fresh</guid><link>https://example.com/episodes/fresh</link><pubDate>Fri, 27 Nov 2026 12:00:00 +0000</pubDate></item></channel></rss>"
let reader = EpisodeFeedParser(show:show)
let parser = XMLParser(data:Data(xml.utf8))
parser.delegate = reader
precondition(parser.parse() && reader.episodes.count == 1)
p.mergeFeed(reader.episodes)
let fresh = reader.episodes[0]
let testFeed = PodcastCatalog.feeds.first { $0.name == show }!
precondition(p.episode(fresh.id)?.destination(in: testFeed)?.absoluteString == "https://example.com/episodes/fresh")
let seeded = PodcastCatalog.seed.first { $0.show == show }!
precondition(seeded.destination(in: testFeed)?.query() == "i=" + seeded.appleEpisodeID!)
precondition(p.upcoming(shows: [show], study: study, on: today).first?.id == fresh.id)
let played = PodcastCatalog.seed.first { $0.played }!
p.mergeFeed([CatalogEpisode(show:played.show,guid:played.guid,published:Day.key(today),title:"Edited",played:false,lastPlayed:nil,topics:[])])
precondition(p.episode(played.id)!.played)
p.skippedEpisodes = [fresh.id]
precondition(!p.upcoming(shows: [show], study: study, on: today).contains { $0.id == fresh.id })
p.skippedEpisodes = []
p.catalogLog = [Day.key(yesterday):fresh.id]
precondition(!p.upcoming(shows: [show], study: study, on: today).contains { $0.id == fresh.id })
for feed in PodcastCatalog.feeds {
    let list = p.upcoming(shows: [feed.name], study: study, on: today)
    precondition(list.allSatisfy { !$0.played && !PodcastCatalog.isIntroduction($0.title) && $0.published <= Day.key(today) })
    precondition(list.allSatisfy { !$0.topics.isEmpty && !PodcastCatalog.isCareer($0.title) })
    let priorities = list.map { study.match($0).priority }
    precondition(priorities == priorities.sorted(by: >))
}
let guidelineQuestions = p.upcoming(shows: ["CardioNerds"], study: study, on: today)
    .compactMap(PodcastCatalog.guidelineQuestion).filter { $0.series.contains("acs guidelines") }.map(\.number)
precondition(guidelineQuestions.count > 5 && guidelineQuestions.first == 1 && guidelineQuestions == guidelineQuestions.sorted())
precondition(!PodcastCatalog.feedTags(title: "POCUS for AKI and dialysis", summary: nil, show: "Core IM").contains("Echocardiography"))
print("PASS")
let renamed = "<rss xmlns:itunes='urn:itunes'><channel><item><title>A peek ahead</title><itunes:episodeType>trailer</itunes:episodeType><guid>trailer</guid><pubDate>Fri, 27 Nov 2026 12:00:00 +0000</pubDate></item></channel></rss>"
let trailerReader = EpisodeFeedParser(show:show)
let trailerParser = XMLParser(data:Data(renamed.utf8))
trailerParser.delegate = trailerReader
precondition(trailerParser.parse() && trailerReader.episodes.first?.isTrailer == true)
p.mergeFeed(trailerReader.episodes)
precondition(!p.upcoming(shows: [show], study: study, on: today).contains { $0.guid == "trailer" })

var notifications = PlanState()
notifications.select(.james)
notifications.migrate(on:today)
notifications.remindersOn = true
func reminderNamesFuel(_ state: PlanState) -> Bool {
    Reminders.requests(state,now:today).first { $0.identifier == "day-" + Day.key(today) }?.content.body.contains("Fuel") == true
}
let fuelIndependentProgress = notifications.progress(on: today)
precondition(!notifications.scheduled(on: today).contains(.fuel) && !reminderNamesFuel(notifications))
notifications.fuel?.add(100,water:true,on:today)
notifications.fuel?.add(100,water:false,on:today)
precondition(!reminderNamesFuel(notifications) && notifications.progress(on: today) == fuelIndependentProgress)
let waterEntry = notifications.fuel!.day(today).entries(of: .fluid).last!
notifications.fuel?.removeEntry(id: waterEntry.id, on: today)
precondition(!reminderNamesFuel(notifications))
let disk = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer {
    try? FileManager.default.removeItem(at:disk)
    try? FileManager.default.removeItem(at:disk.appendingPathExtension("lock"))
}
try legacy.write(to:disk)
DispatchQueue.concurrentPerform(iterations:20) { _ in
    _ = try! Persistence.update(at:disk) { $0.fuel?.add(8,water:true,on:today) }
}
let saved = try Persistence.read(disk)
precondition(saved.fuel?.day(today).ounces == 160)
print("PASS: RSS metadata, reminder contents and concurrent persistence")

let readings = GuidelineSection.all
precondition(!readings.isEmpty)
for guideline in Set(readings.filter { $0.number != "trial" && !$0.isConsensus && !$0.isUpdatedGuideline
        && !GuidelineSection.replacedDocuments.contains($0.guideline) }.map(\.guideline)) {
    let module = readings.filter { $0.module == guideline }
    precondition(module.first?.deck != nil && module.last?.number == "trial", guideline)
    let positions = readings.indices.filter { readings[$0].module == guideline }
    precondition(positions.last! - positions.first! + 1 == positions.count)
}
var clinicalReadings = PlanState()
precondition(clinicalReadings.guidelineSections(on: today).map(\.number) == ["5"])
clinicalReadings.personal.readingFocus = "2024 Perioperative CV Management for Noncardiac Surgery/1.1"
precondition(clinicalReadings.readingQueue.first?.section == "1.5. Definitions of Surgical Timing and Risk")
clinicalReadings.personal.readingLog[Day.key(yesterday)] = ["2025 Acute Coronary Syndromes/1"]
precondition(clinicalReadings.guidelineSections(on: yesterday).first?.section == "1. Introduction")
precondition(clinicalReadings.ankiReadings(on: yesterday).isEmpty)
clinicalReadings.personal.readingFocus = "2025 Acute Coronary Syndromes/1.1"
clinicalReadings.toggle(.guidelines, on: today)
precondition(clinicalReadings.personal.readingLog[Day.key(today)] == [GuidelineSection.fifthUDMITitle + "/5"])
clinicalReadings.toggle(.guidelines, on: today)
precondition(clinicalReadings.ankiReadings(on: today).map(\.number) == ["5"])
let acs = "2025 Acute Coronary Syndromes/"
let parent = GuidelineSection.byID[acs + "2"]!
let child = GuidelineSection.byID[acs + "2.1"]!
precondition(child.ancestors.map(\.id) == [parent.id])
precondition(GuidelineSection.byID[acs + "3.1.1"]!.ancestors.map(\.number) == ["3", "3.1"])
precondition(GuidelineSection.displayReadings([parent, child]).map(\.id) == [child.id])
precondition(!GuidelineSection.assignedIDs.contains("2020 Valvular Heart Disease/9"))
clinicalReadings.personal.readingLog[Day.key(yesterday)] = [parent.id, child.id]
precondition(clinicalReadings.readingQueue.first?.id == GuidelineSection.fifthUDMITitle + "/5")
precondition(child.currentMIReference?.isFifthUDMI == true && child.deck == nil && child.ankiAssignmentID != child.id)
let emergency = "2022 Evaluation and Disposition of Acute Chest Pain in the Emergency Department/"
precondition(!GuidelineSection.assignedIDs.contains(emergency + "5.7.2"))
precondition(GuidelineSection.byID[emergency + "5.7.2"]?.currentMIReference?.number == "7.2.2")
let periop = GuidelineSection.byID["2024 Perioperative CV Management for Noncardiac Surgery/9.1"]!
precondition(GuidelineSection.assignedIDs.contains(periop.id) && periop.currentMIReference?.number == "16.5")
let fifth = GuidelineSection.byID[GuidelineSection.fifthUDMITitle + "/5"]!
precondition(GuidelineVisualIndex.visuals(for: fifth).map(\.id) == ["Figure 1/p6", "Table 1/p7", "Table 2/p8"])
precondition(!GuidelineVisualIndex.visuals(for: child).contains { $0.id == "Table 4/p13" })
precondition(GuidelineStudyLoad.estimatedMinutes(for: [fifth]) == 15)
precondition(clinicalReadings.ankiReadings(on: yesterday).isEmpty)
clinicalReadings.personal.readingLog[Day.key(yesterday)] = [parent.id]
precondition(clinicalReadings.readingQueue.first?.id == fifth.id)
print("PASS: clinical reading queue across \(Set(readings.filter { $0.number != "trial" }.map(\.guideline)).count) guidelines, archived readings, focus and undo")
var paired = PlanState()
paired.migrate(on: today)
paired.personal.readingFocus = "2015 — PROMISE/trial"
precondition(paired.activeDeck(today)?.hasSuffix("::2015 — PROMISE") == true)
let whey = paired.fuel!.foods.first { $0.name.contains("Gold Standard Whey") }!
precondition(whey.grams == 24)
paired.fuel!.foods.removeAll { $0.id == whey.id }
paired.migrate(on: today)
precondition(!paired.fuel!.foods.contains { $0.name.contains("Gold Standard Whey") })
paired.select(.partner)
precondition(!paired.fuel!.foods.contains { $0.name.contains("Serious Mass") })
precondition(NutritionLabel.macrosPerServing(in: ["8 servings per container", "Serving size 2 scoops", "Protein 50g 100%"])?.protein == 50)
precondition(NutritionLabel.macrosPerServing(in: ["Serving size", "per 100 g", "Protein 24 g"]) == nil)
precondition(NutritionLabel.macrosPerServing(in: ["Serving size", "Protein 24 g 48 g"]) == nil)
precondition(MacroGrams(protein: 50).portion(0.5)?.protein == 25)
precondition(MacroGrams().portion(1) == nil)

var prenatalPlan = PlanState()
prenatalPlan.select(.partner)
let savedWorkouts = prenatalPlan.workouts
prenatalPlan.fuel!.goals[Day.key(today)] = FuelGoals(waterOz: 83, protein: 94)
prenatalPlan.fuel!.add(12, water: true, on: today)
precondition(prenatalPlan.family == nil && !prenatalPlan.prenatalTraining)
let due = Day.add(83, to: today)
prenatalPlan.setDueDate(due, on: today)
let family = prenatalPlan.family!
for (days, expectedWeek, expectedDay, expectedTrimester) in [(183,13,6,1), (182,14,0,2), (85,27,6,2), (84,28,0,3), (0,40,0,3), (-1,40,1,3)] {
    let status = family.status(on: Day.add(-days, to: due))!
    precondition(status.week == expectedWeek && status.day == expectedDay && status.trimester == expectedTrimester && status.remaining == days)
}
precondition(family.status(on: Day.add(-281, to: due)) == nil)
precondition(FamilyPregnancy.date("2026-02-31") == nil)
precondition(prenatalPlan.fuel!.goal(on: today).protein == 71)
precondition(abs(prenatalPlan.fuel!.goal(on: today).waterOz * FuelPlan.mlPerOz - 2300) < 0.001)
prenatalPlan.family!.entries[0].done = true
prenatalPlan.family!.entries[0].date = Day.key(today)
prenatalPlan.family!.entries[0].note = "Ask about follow-up"
let originalExercise = prenatalPlan.workouts[0].exercises[0]
prenatalPlan.workouts[0].exercises[0] = BeginnerProgram.move("Barbell back squat")
let adjusted = prenatalPlan.session(in: 0, on: today)
precondition(adjusted.moves.contains { $0.name == "Supported mini-squat" })
precondition(!adjusted.moves.contains { ["Barbell back squat", "Chest-supported row"].contains($0.name) })
prenatalPlan.workouts[0].exercises[0] = originalExercise
prenatalPlan.sessionChoices = [Day.key(today): TrainingChoice(prenatalGentle: true)]
var gentleSession = prenatalPlan.session(in: 0, on: today)
precondition(gentleSession.light && gentleSession.minutes == 6 && gentleSession.moves.first?.name == "Easy walk or bike")
gentleSession.backSymptoms = false
prenatalPlan.finish(gentleSession, on: today)
precondition(prenatalPlan.isDone(.exercise, on: today))
prenatalPlan.fuel!.goals[Day.key(today)] = FuelGoals(waterOz: 80, protein: 75)
prenatalPlan.setDueDate(Day.add(1, to: due), on: today)
prenatalPlan.select(.james)
precondition(!prenatalPlan.prenatalTraining && prenatalPlan.fuel!.goal(on: today).waterOz == 100)
precondition(prenatalPlan.family?.entries.first?.done == true)
prenatalPlan.family?.timelineEdits = ["checks/example": Data("null".utf8)]
prenatalPlan.setDueDate(nil, on: today)
prenatalPlan = try JSONDecoder().decode(PlanState.self, from: encoder.encode(prenatalPlan))
prenatalPlan.select(.partner)
precondition(prenatalPlan.family?.due == nil && prenatalPlan.family?.promptDismissed == true)
precondition(prenatalPlan.family?.timelineEdits?["checks/example"] == Data("null".utf8))
precondition(prenatalPlan.workouts == savedWorkouts && prenatalPlan.fuel!.goal(on: today).protein == 94)
precondition(prenatalPlan.fuel!.goal(on: today).waterOz == 83 && prenatalPlan.fuel!.day(today).ounces == 12)
precondition(prenatalPlan.exerciseHistory?.last == gentleSession && prenatalPlan.family?.entries[0].note == "Ask about follow-up")
print("PASS: pregnancy dates, profile isolation, exercise swaps and logging, reversible Fuel targets and saved history")

// Ultrasound scans: older saved plans decode without them, duplicates are skipped, ages follow the due date,
// and they stay with the shared family plan across profile switches.
let oldFamily = try JSONDecoder().decode(FamilyPregnancy.self, from: Data(#"{"due":"2027-07-31","promptDismissed":true,"cleared":false,"entries":[]}"#.utf8))
precondition(oldFamily.scans == nil && oldFamily.scanAlbum == nil && oldFamily.scansNewestFirst.isEmpty)
var scanFamily = FamilyPregnancy()
scanFamily.due = "2027-07-31"
let sixWeeks = PregnancyScan(id: String(repeating: "a", count: 64), file: "a.png", video: false, date: "2026-12-11")
let clip = PregnancyScan(id: String(repeating: "b", count: 64), file: "b.mp4", video: true, date: "2026-12-11", note: "Heartbeat seen")
precondition(scanFamily.addScan(sixWeeks) && scanFamily.addScan(clip) && !scanFamily.addScan(sixWeeks))
precondition(scanFamily.scans?.count == 2 && scanFamily.scansNewestFirst.map(\.id) == [clip.id, sixWeeks.id])
precondition(scanFamily.gestationLabel(for: sixWeeks) == "6w 6d")
let later = PregnancyScan(id: String(repeating: "c", count: 64), file: "c.png", video: false, date: "2027-01-01")
scanFamily.addScan(later)
precondition(scanFamily.scansNewestFirst.first?.id == later.id && scanFamily.gestationLabel(for: later) == "9w 6d")
precondition(scanFamily.gestationLabel(for: PregnancyScan(id: "d", file: "d.png", video: false, date: "2025-01-01")) == nil)
var noDue = scanFamily
noDue.due = nil
precondition(noDue.gestationLabel(for: later) == nil)
var scanPlan = prenatalPlan
scanPlan.family = scanFamily
scanPlan = try JSONDecoder().decode(PlanState.self, from: encoder.encode(scanPlan))
scanPlan.select(.james)
precondition(scanPlan.family?.scans == scanFamily.scans)
scanPlan.select(.partner)
precondition(scanPlan.family?.scans?.count == 3 && scanPlan.family?.scans?.last?.note == nil && scanPlan.family?.scans?[1].note == "Heartbeat seen")
print("PASS: pregnancy scans decode, de-duplicate, date by gestational age and stay with the family plan")

// Twins and the gestational age widget: older plans decode as one baby; week and day follow the due date.
precondition(oldFamily.babies == nil && !oldFamily.twins)
var twinFamily = scanFamily
twinFamily.babies = 2
let twinRoundTrip = try JSONDecoder().decode(FamilyPregnancy.self, from: encoder.encode(twinFamily))
precondition(twinRoundTrip.twins)
let midFirst = twinFamily.status(on: Day.date(from: "2027-01-28")!)!
precondition(midFirst.label == "13w 5d" && abs(midFirst.fraction - 96.0 / 280) < 1e-9)
precondition(Gestation(remaining: -10).fraction == 1 && Gestation(remaining: 280).fraction == 0)
precondition(Gestation(remaining: 280 - 7 * 7).size == "a blueberry" && Gestation(remaining: 280 - 7 * 7).sizeNoun == "blueberry")
precondition(Gestation(remaining: 280 - 8 * 7).sizeNoun == "grape" && Gestation(remaining: 280 - 15 * 7 - 5).sizeNoun == "russet potato" && Gestation(remaining: 280 - 3 * 7).size == nil)
// Weeks 4 to 23: item sizes never shrink day to day and, from week 5, stay within 0.8 to 1.25 times the typical length.
precondition(Gestation.dailySizeMM.count == 20 && Gestation.dailySizeMM.allSatisfy { $0.count == 7 })
do {
    var previous = 0.0
    for elapsed in 28..<(24 * 7) {
        let g = Gestation(remaining: 280 - elapsed)
        let mm = Gestation.dailySizeMM[g.week - 4][g.day]
        let ratio = mm / g.lengthToday!
        let (low, high) = g.week == 4 ? (0.5, 1.5) : (0.8, 1.25)
        precondition(mm >= previous && ratio >= low && ratio <= high, "size step at \(g.label): \(mm) mm vs \(g.lengthToday!)")
        previous = mm
    }
}
// A new comparison every day from 4w 0d to 40w 6d, none repeated, then none after week 40.
let dailyComparisons = (28...286).compactMap { Gestation(remaining: 280 - $0).size }
precondition(dailyComparisons.count == 259 && Set(dailyComparisons).count == 259 && Gestation(remaining: 280 - 287).size == nil)
// Widgets: one emoji of the day's item per baby, the same shape as the daily list.
precondition(Gestation.dailyEmoji.count == Gestation.dailySizes.count && Gestation.dailyEmoji.allSatisfy { $0.count == 7 && $0.allSatisfy { !$0.isEmpty } })
precondition(Gestation(remaining: 280 - 49).sizeEmoji(babies: 2) == "🫐🫐" && Gestation(remaining: 280 - 49).sizeEmoji(babies: 1) == "🫐" && Gestation(remaining: 280 - 287).sizeEmoji(babies: 2) == nil)
precondition(Gestation.dailySizes.allSatisfy { $0.count == 7 } && Gestation.dailySizesJSON.hasPrefix("[[\"a poppy seed\""))
// Daily length: interpolated within a week, held across the week 19 to 20 change in measurement.
let sixThree = Gestation(remaining: 280 - 45)
precondition(sixThree.week == 6 && sixThree.lengthLabel == "~7.0 mm" && sixThree.growthSinceYesterday == "+0.6 mm")
// Weeks 5 to 13 follow the Robinson CRL curve (9.8 mm at 7w 0d) and meet the NHS figures at 14w 0d without a step.
precondition(Gestation(remaining: 280 - 49).lengthLabel == "~9.8 mm" && abs(Gestation(remaining: 280 - 97).lengthToday! - 82.8) < 0.1)
precondition(Gestation(remaining: 280 - 98).lengthToday == 85 && Gestation(remaining: 280 - 35).lengthToday == 2)
do {
    var previous = 0.0
    for elapsed in 28..<(19 * 7) {
        let mm = Gestation(remaining: 280 - elapsed).lengthToday!
        precondition(mm >= previous, "typical length shrinks at day \(elapsed)")
        previous = mm
    }
}
precondition(Gestation(remaining: 280 - 19 * 7 - 6).lengthLabel == "~15.3 cm" && Gestation(remaining: 280 - 20 * 7).lengthLabel == "~25.6 cm")
precondition(sixThree.summary == "Typical 7.0 mm · navy bean · \(sixThree.remaining) days to go" && Gestation(remaining: 0).summary.hasSuffix("Due today"))
precondition(Gestation(remaining: 280 - 4 * 7 - 3).growthSinceYesterday == nil && Gestation(remaining: 280 - 3 * 7).lengthToday == nil)
do {
    var fresh = PlanState()
    precondition(!fresh.seedFamilyDueDate(on: Date()) && fresh.family?.due == nil) // No built-in due date.
    fresh.setDueDate(FamilyPregnancy.date("2027-07-30"), on: Date())
    fresh.family?.babies = 2
    var kept = PlanState()
    kept.setDueDate(FamilyPregnancy.date("2027-07-30"), on: Date())
    precondition(kept.family?.due == "2027-07-30" && kept.family?.babies == nil)
    // Panorama to-do: twins only, once per device, after genetic screening, dated 9w0d.
    precondition(!kept.seedPanorama() && !kept.family!.entries.contains { $0.id == "panorama" })
    precondition(fresh.seedPanorama() && !fresh.seedPanorama())
    let ids = fresh.family!.entries.map(\.id)
    precondition(ids.firstIndex(of: "panorama") == ids.firstIndex(of: "screen")! + 1)
    // First-heartbeats milestone: twins only, once per device, first in the list and not yet done.
    precondition(!kept.seedHeartbeats() && !kept.family!.entries.contains { $0.id == "heartbeats" })
    precondition(fresh.seedHeartbeats() && !fresh.seedHeartbeats())
    precondition(fresh.family!.entries.first?.id == "heartbeats" && fresh.family!.entries.first?.done == false)
    let panorama = fresh.family!.entries.first { $0.id == "panorama" }!
    precondition(panorama.date == "2026-12-25" && panorama.note.contains("not checked today") && !panorama.done)
}
do {
    // Reads delivered from the Mac fill empty days and update their own text, never a read edited on the phone.
    var family = FamilyPregnancy()
    precondition(family.mergeDeliveredReads(["2026-12-08": "A", "bad": "x", "2026-12-07": "  "]))
    precondition(family.reads == ["2026-12-08": "A"] && !family.mergeDeliveredReads(["2026-12-08": "A"]))
    precondition(family.mergeDeliveredReads(["2026-12-08": "A2"]) && family.reads?["2026-12-08"] == "A2")
    family.reads?["2026-12-08"] = "mine"
    precondition(family.mergeDeliveredReads(["2026-12-08": "A3"]) && family.reads?["2026-12-08"] == "mine")
    // A pasted file name is not a read, so a delivered read replaces it.
    family.reads?["2026-12-07"] = "Screenshot 2026-12-08 at 04.22.49.png"
    precondition(family.mergeDeliveredReads(["2026-12-07": "B"]) && family.reads?["2026-12-07"] == "B")
    precondition(!FamilyPregnancy.looksLikeFileName("Two sacs.\nSee clip.png"))
    // Already delivered while a file name sat in the read: the next merge still fixes it.
    family.reads?["2026-12-07"] = "IMG_0001.PNG"
    precondition(family.mergeDeliveredReads(["2026-12-07": "B"]) && family.reads?["2026-12-07"] == "B")
}
do {
    var twins = FamilyPregnancy()
    twins.due = "2027-07-30"
    twins.babies = 2
    let dec7 = FamilyPregnancy.date("2026-12-04")!
    let status = twins.status(on: dec7)!
    precondition(status.label == "6w 0d" && status.delivery?.short == "~35w" && status.summary.hasSuffix("204 days to ~35w"))
    twins.chorionicity = "dichorionic"
    precondition(twins.status(on: dec7)!.delivery == DeliveryWindow(start: 266, end: 272, short: "38w", note: DeliveryWindow.twins("dichorionic").note))
    precondition(twins.status(on: dec7)!.summary.hasSuffix("224 days to 38w"))
    twins.chorionicity = "monodi"
    precondition(twins.status(on: dec7)!.delivery?.start == 238 && twins.status(on: dec7)!.delivery?.end == 265)
    twins.babies = nil
    precondition(twins.status(on: dec7)!.delivery == nil && twins.status(on: dec7)!.summary.hasSuffix("238 days to go"))
}
do {
    // Ultrasound of the day: a task while the pregnancy plan is on, done once a scan dated that day is saved.
    var plan = PlanState()
    let day = Day.cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    precondition(!plan.visibleHabits.contains(.ultrasound) && !plan.isScheduled(.ultrasound, on: day))
    plan.setDueDate(Day.add(200, to: day), on: day)
    precondition(plan.visibleHabits.first == .ultrasound && plan.scheduled(on: day).first == .ultrasound)
    precondition(!plan.isDone(.ultrasound, on: day))
    plan.family?.scans = [PregnancyScan(id: "a", file: "a.png", video: false, date: Day.key(day))]
    precondition(plan.isDone(.ultrasound, on: day) && !plan.isDone(.ultrasound, on: Day.add(1, to: day)))
    precondition(plan.detail(.ultrasound, on: day) == "1 scan saved today")
}
print("PASS: twins setting and week-and-day widget label size and daily length")

// Growth time-lapse: one scan a day, every calendar day covered, fades land exactly on the next scan.
var lapse = FamilyPregnancy()
lapse.due = "2027-07-31"
let s1 = PregnancyScan(id: "s1", file: "s1.png", video: false, date: "2027-01-01")
let s1clip = PregnancyScan(id: "s1v", file: "s1.mp4", video: true, date: "2027-01-01")
let s2 = PregnancyScan(id: "s2", file: "s2.png", video: false, date: "2027-01-05")
let s3 = PregnancyScan(id: "s3", file: "s3.png", video: false, date: "2027-01-06")
var skipped = PregnancyScan(id: "s4", file: "s4.png", video: false, date: "2027-01-03")
skipped.inVideo = false
for scan in [s1, s1clip, s2, s3, skipped] { lapse.addScan(scan) }
precondition(GrowthTimelapse.keyframes(lapse).map(\.id) == ["s1", "s2", "s3"])
let blend = GrowthTimelapse.days(lapse, pacing: .blend)
precondition(blend.map(\.key) == ["2027-01-01", "2027-01-02", "2027-01-03", "2027-01-04", "2027-01-05", "2027-01-06"])
precondition(blend.filter(\.isScanDay).map(\.from) == ["s1", "s2", "s3"])
precondition(blend[1].to == "s2" && blend[1].mixStart == 0 && blend[3].mixEnd == 1)
precondition(abs(blend[2].mixStart - 1.0 / 3) < 1e-9 && abs(blend[2].mixEnd - 2.0 / 3) < 1e-9)
let hold = GrowthTimelapse.days(lapse, pacing: .hold)
precondition(hold.count == 6 && hold[1...3].allSatisfy { $0.from == "s1" && $0.to == nil })
precondition(GrowthTimelapse.framesPerDay(fps: 30, daysPerSecond: 4) == 8 && GrowthTimelapse.framesPerDay(fps: 30, daysPerSecond: 100) == 1)
precondition(GrowthTimelapse.days(FamilyPregnancy(), pacing: .blend).isEmpty)
var starred = lapse
starred.keyScans = ["2027-01-01": "s1v"]
precondition(GrowthTimelapse.keyframes(starred).map(\.id) == ["s1v", "s2", "s3"])
print("PASS: growth time-lapse covers every day at an even pace and fades between scans")

import AppKit
let labelImage = NSImage(size: NSSize(width: 900, height: 560), flipped: false) { bounds in
    NSColor.white.setFill()
    bounds.fill()
    let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 42), .foregroundColor: NSColor.black]
    for (text, x, y) in [("Nutrition Facts", 30, 470), ("Serving size 2 scoops", 30, 380),
                         ("Total Fat", 30, 290), ("4 g", 620, 290),
                         ("Total Carbohydrate", 30, 185), ("80 g", 620, 185),
                         ("Protein", 30, 75), ("50 g", 620, 75)] {
        (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: style)
    }
    return true
}
let photoEstimate = try NutritionLabel.estimate(from: labelImage.tiffRepresentation!)
precondition(photoEstimate == MacroGrams(protein: 50, carbs: 80, fat: 4))
print("PASS: guideline and deck pairing, profile-specific foods, and on-device label OCR")

let savedFood = UUID()
let oldFuelJSON = Data(#"{"water":[8,8,16],"protein":[10,24,24],"foodIDs":["\#(savedFood)",null]}"#.utf8)
var log = FuelPlan(owner: .james, date: yesterday)
log.days[Day.key(yesterday)] = try JSONDecoder().decode(FuelDay.self, from: oldFuelJSON)
let oldDay = log.day(yesterday)
precondition(oldDay.entries(of: .protein).map(\.foodID) == [nil, savedFood, nil])
precondition(oldDay.entries.allSatisfy { $0.loggedAt == nil })
let fluidToDelete = oldDay.entries(of: .fluid)[1].id
let proteinToDelete = oldDay.entries(of: .protein)[1].id
log.add(8, water: true, on: yesterday)
log.add(24, water: false, on: today, foodID: savedFood)
log = try JSONDecoder().decode(FuelPlan.self, from: encoder.encode(log))
log.removeEntry(id: fluidToDelete, on: yesterday)
log.removeEntry(id: proteinToDelete, on: yesterday)
log.removeEntry(id: fluidToDelete, on: yesterday)
precondition(log.day(yesterday).ounces == 32 && log.day(yesterday).grams == 34)
precondition(log.day(yesterday).entries(of: .fluid).first?.id == oldDay.entries(of: .fluid).first?.id)
precondition(log.day(yesterday).entries(of: .protein).last?.id == oldDay.entries(of: .protein).last?.id)
precondition(log.day(today).grams == 24 && log.day(today).entries.first?.foodID == savedFood)
print("PASS: legacy fuel logs, duplicate servings, selective deletion and date isolation")

let labelMacros = NutritionLabel.macrosPerServing(in: ["Serving size 1 scoop", "Total Fat 2 g 3%",
    "Saturated Fat 1 g 5%", "Total Carbohydrate 6 g 2%", "Total Sugars 3 g", "Protein 24 g"])
precondition(labelMacros == MacroGrams(protein: 24, carbs: 6, fat: 2))
let halfScoop = labelMacros!.portion(0.5)!
precondition(halfScoop == MacroGrams(protein: 12, carbs: 3, fat: 1))
precondition(!MacroGrams(fat: -1).valid && MacroGrams(fat: 0).valid)
log.addMeal(halfScoop, on: today)
log.addMeal(MacroGrams(carbs: 20, fat: 0), on: today)
log = try JSONDecoder().decode(FuelPlan.self, from: encoder.encode(log))
precondition(log.day(today).grams == 36 && log.day(today).total(\.carbs) == "≥23 g")
precondition(log.day(yesterday).total(\.fat) == "—")
log.removeEntry(id: log.day(today).entries.last!.id, on: today)
precondition(log.day(today).total(\.carbs) == "≥3 g" && log.day(today).total(\.fat) == "≥1 g")
print("PASS: label macros, servings, partial totals, legacy data, persistence and whole-meal deletion")

var cardPlan = PlanState()
cardPlan.personal.rampStart = today
precondition(!cardPlan.ankiRampActive(today) && cardPlan.activeDeck(today) == nil)
cardPlan.personal.startMatchedCardsNow = false
precondition(cardPlan.ankiRampActive(today) && !cardPlan.ankiRampActive(Day.add(14, to: today)))
cardPlan.personal.pinnedDeck = "manual selection"
precondition(cardPlan.activeDeck(today) == nil)

let echoDeck = BeginnerProgram.decks.first { $0.hasPrefix("Cardio Anki::04 ASE Echocardiography::") }!
let previousEchoDeck = echoDeck.replacingOccurrences(of: "Cardio Anki::04 ASE Echocardiography::", with: "ASE::")
var echoPlan = PlanState()
echoPlan.select(.partner)
echoPlan.personal.pinnedDeck = previousEchoDeck
echoPlan.personal.finishedDecks = [previousEchoDeck]
echoPlan.select(.james)
echoPlan.migrate(on: today)
echoPlan.select(.partner)
precondition(echoPlan.activeDeck(today) == echoDeck && echoPlan.personal.finishedDecks == [echoDeck])

// Use the actual entry points with a returning lifter in the Build phase.
var lifter = PlanState()
lifter.select(.james)
lifter.migrate(on: today)
for day in -18 ... -5 { lifter.toggle(.exercise, on: Day.add(day, to: today)) }
func benchSession(_ offset: Int, loads: [Double], reps: [Int], effort: String?, skipped: Int? = nil) -> ExerciseSession {
    let date = Day.add(offset, to: today)
    var record = lifter.session(in: 0, on: date)
    let index = record.moves.firstIndex { $0.name == "Dumbbell bench press" }!
    record.moves[index].sets = zip(loads, reps).enumerated().map { n, pair in
        LoggedSet(pounds: pair.0, count: pair.1, done: n != skipped)
    }
    record.moves[index].effort = effort
    record.backSymptoms = false
    return record
}
func benchTarget(_ plan: PlanState) -> [LoggedSet] {
    plan.session(in: 0, on: today).moves.first { $0.name == "Dumbbell bench press" }!.sets
}
precondition(benchTarget(lifter).allSatisfy { $0.pounds == nil && !$0.done })
var firstBench = benchSession(-4, loads: [30, 25], reps: [10, 9], effort: "Right")
lifter.finish(firstBench, on: Day.add(-4, to: today))
precondition(benchTarget(lifter).map(\.pounds) == [30, 25] && benchTarget(lifter).map(\.count) == [11, 10])
firstBench.moves[firstBench.moves.firstIndex { $0.name == "Dumbbell bench press" }!].sets[1].done = false
lifter.finish(firstBench, on: Day.add(-4, to: today))
precondition(benchTarget(lifter).map(\.pounds) == [30, nil] && benchTarget(lifter).map(\.count) == [10, 8])
for day in [-4, -2] {
    let record = benchSession(day, loads: [30,30], reps: [12,12], effort: "Right")
    lifter.finish(record, on: Day.add(day, to: today))
}
precondition(benchTarget(lifter).allSatisfy { $0.pounds == 32.5 && $0.count == 8 && !$0.done })
var repsOnly = lifter
for i in repsOnly.exerciseHistory!.indices {
    for j in repsOnly.exerciseHistory![i].moves.indices { repsOnly.exerciseHistory![i].moves[j].effort = nil }
}
let noEffortTarget = benchTarget(repsOnly)
precondition(noEffortTarget.allSatisfy { $0.pounds == 32.5 && $0.count == 8 })
lifter.liftIncrements = ["Dumbbell bench press": 5]
precondition(benchTarget(lifter).allSatisfy { $0.pounds == 30 && $0.count == 12 })
lifter.liftIncrements = ["Dumbbell bench press": 2.5]
lifter.unit = .kg
let kgLifter = try JSONDecoder().decode(PlanState.self, from: encoder.encode(lifter))
precondition(benchTarget(kgLifter).allSatisfy { $0.pounds == 32.5 && abs(kgLifter.unit.display($0.pounds!) - 14.742) < 0.01 })
var hardBench = benchSession(-2, loads: [30,30], reps: [8,7], effort: "Hard")
lifter.finish(hardBench, on: Day.add(-2, to: today))
precondition(benchTarget(lifter).allSatisfy { $0.pounds == 27.5 && $0.count == 8 })
hardBench.backSymptoms = true
lifter.finish(hardBench, on: Day.add(-2, to: today))
precondition(benchTarget(lifter).allSatisfy { $0.pounds == nil })
var resting = kgLifter
resting.sessionChoices = [Day.key(today): TrainingChoice(minimum: true)]
precondition(resting.session(in: 0, on: today).moves.first!.sets.allSatisfy { $0.pounds == nil })
var easyPhase = PlanState()
easyPhase.migrate(on: today)
let easyFirst = easyPhase.session(in: 0, on: yesterday)
var practice = easyFirst
practice.moves[0].sets = [LoggedSet(pounds: 20, count: 6, done: true)]
practice.backSymptoms = false
easyPhase.finish(practice, on: yesterday)
precondition(easyPhase.session(in: 0, on: today).moves[0].sets.first?.pounds == 20)
let afterBreak = easyPhase.session(in: 0, on: Day.add(29, to: today))
precondition(afterBreak.moves[0].sets.first?.pounds == nil)
easyPhase.select(.partner)
precondition(easyPhase.history(practice.moves[0].name).isEmpty)
print("PASS: actual working sets, partial and mixed loads, equipment steps, kg, recovery, return from break and profile isolation")


do {
    var plan = PlanState()
    let start = Day.add(-105, to: today)
    plan.select(.james)
    plan.migrate(on: start)
    func day(_ offset: Int) -> Date { Day.add(offset, to: start) }
    func complete(_ offset: Int, in state: inout PlanState) {
        let visit = day(offset)
        var record = state.session(in: state.effectiveIndex(visit), on: visit)
        record.backSymptoms = false
        for i in record.moves.indices {
            for j in record.moves[i].sets.indices { record.moves[i].sets[j].done = true }
        }
        state.finish(record, on: visit)
    }
    for offset in 0..<14 { complete(offset, in: &plan) }
    let intro = plan.session(in: plan.effectiveIndex(day(14)), on: day(14))
    precondition(plan.trainingStage(day(14)).buildIntro && intro.minutes == 25)
    precondition(intro.moves.map(\.plannedSets) == [2, 2, 1, 1, 1])
    for offset in 14..<21 { complete(offset, in: &plan) }
    let regular = plan.session(in: plan.effectiveIndex(day(21)), on: day(21))
    precondition(!plan.trainingStage(day(21)).buildIntro && regular.minutes == 32)
    precondition(regular.moves.map(\.plannedSets) == [2, 2, 2, 2, 1])
    for offset in 21..<49 { complete(offset, in: &plan) }
    precondition(plan.trainingStage(day(49)).phase == 3 && plan.sessionMinutes(day(49)) == 45)
    // Visit 47 (offset 46) was the last regular lift. Walks are still attendance.
    for offset in 49..<75 {
        if plan.sessionChoices == nil { plan.sessionChoices = [:] }
        plan.sessionChoices?[Day.key(day(offset))] = TrainingChoice(poorSleep: true)
        plan.toggle(.exercise, on: day(offset))
    }
    precondition(plan.trainingStage(day(74)).phase == 3)
    let restart = plan.trainingStage(day(75))
    precondition(restart.phase == 1 && restart.returning && restart.week == 1)
    precondition(plan.session(in: 0, on: day(75)).moves.allSatisfy { $0.plannedSets == 1 })
    for offset in 75..<82 { complete(offset, in: &plan) }
    precondition(plan.trainingStage(day(82)).phase == 1 && plan.trainingStage(day(82)).returning)
    precondition(plan.isDone(.exercise, on: start) && plan.session(in: 0, on: day(21)).moves.map(\.plannedSets) == regular.moves.map(\.plannedSets))
    for offset in 82..<95 { complete(offset, in: &plan) }
    precondition(plan.trainingStage(day(95)).phase == 2 && plan.trainingStage(day(95)).week <= 3)
    var walksOnly = PlanState()
    walksOnly.migrate(on: start)
    for offset in 0..<21 {
        if walksOnly.sessionChoices == nil { walksOnly.sessionChoices = [:] }
        walksOnly.sessionChoices?[Day.key(day(offset))] = TrainingChoice(poorSleep: true)
        walksOnly.toggle(.exercise, on: day(offset))
    }
    precondition(walksOnly.trainingStage(day(21)).phase == 1 && walksOnly.workoutLog.count == 21)

    var bench = kgLifter.session(in: 0, on: today).moves.first { $0.name == "Dumbbell bench press" }!
    bench.plannedSets = 3
    let held = kgLifter.liftSuggestion(for: bench, on: today, stage: kgLifter.trainingStage(today))!
    precondition(held.sets.count == 3 && held.sets.allSatisfy { $0.pounds == 30 && $0.count == 8 })
    var uneven = kgLifter
    let benchDay = Day.add(-2, to: today)
    var newer = benchSession(-2, loads: [30,30,30], reps: [12,12,12], effort: "Right")
    let benchIndex = newer.moves.firstIndex { $0.name == bench.name }!
    newer.moves[benchIndex].plannedSets = 3
    uneven.finish(newer, on: benchDay)
    precondition(uneven.liftSuggestion(for: bench, on: today, stage: uneven.trainingStage(today))!.sets.allSatisfy { $0.pounds == 30 })
    var older = newer
    older.date = Day.add(-4, to: today)
    uneven.finish(older, on: older.date!)
    precondition(uneven.liftSuggestion(for: bench, on: today, stage: uneven.trainingStage(today))!.sets.allSatisfy { $0.pounds == 32.5 })
    var third = newer
    third.date = Day.add(-3, to: today)
    uneven.finish(third, on: third.date!)
    precondition(uneven.qualifying(bench.name, gate: true, on: today) == 30)
    precondition(uneven.qualifying(bench.name, gate: true, on: Day.add(29, to: today)) == nil)
    uneven.toggle(.exercise, on: third.date!)
    precondition(uneven.qualifying(bench.name, gate: true, on: today) == nil)

    func effortLog(_ count: Int, sets: Int) -> ExerciseSession {
        var record = newer
        var move = newer.moves[benchIndex]
        move.plannedSets = sets
        move.sets = (0..<sets).map { _ in LoggedSet(pounds: 30, count: count, done: true) }
        record.moves = [move]
        return record
    }
    precondition(TrainingStage.twoDeclines([effortLog(12, sets: 2), effortLog(11, sets: 2), effortLog(10, sets: 2)]))
    precondition(!TrainingStage.twoDeclines([effortLog(12, sets: 2), effortLog(11, sets: 2), effortLog(8, sets: 3)]))
    print("PASS: introductory volume, full progression, attendance during a lifting break, re-entry, preserved sessions and earned load at today's set count")
}

// Archived plans used shorter titles and a different numbering scheme for AF.
for old in GuidelineSection.legacy where old.pdfSectionID != nil {
    precondition(old.pdfSection.id == old.pdfSectionID && old.pdfSection.guideline == old.pdfTitle)
}
precondition(GuidelineSection.legacy[0].pdfSection.number == "2.2")
precondition(GuidelineSection.legacy[3].pdfSection.number == "2.1")
precondition(GuidelineSection.legacy[60].pdfSectionID == nil)
print("PASS: archived local PDF links use the matched edition and section")

do {
    var plan = PlanState()
    let session = EchoBoardPlan.sessions[0]
    plan.toggle(.echoBoards, on: session.date)
    let date = session.date
    precondition(plan.scheduled(on: date).contains(.echoBoards) && plan.isDone(.echoBoards, on: date))
    let checked = plan.progress(on: date)
    plan.toggle(.echoBoards, on: date)
    precondition(plan.remaining(on: date).contains(.echoBoards) && plan.progress(on: date).done == checked.done - 1)
    plan.toggle(.echoBoards, on: date)
    precondition(plan.echoBoardCompleted == [session.id])
    let beforePlan = Day.add(-1, to: date)
    plan.toggle(.echoBoards, on: beforePlan)
    precondition(!plan.isScheduled(.echoBoards, on: beforePlan) && plan.echoBoardCompleted == [session.id])
    plan.select(.partner)
    precondition(!plan.visibleHabits.contains(.echoBoards) && !plan.isScheduled(.echoBoards, on: date))
    plan.select(.james)
    precondition(plan.isDone(.echoBoards, on: date))
    print("PASS: echo board daily check, saved schedule progress, undo and profile isolation")
}

do {
    var plan = PlanState()
    let start = EchoBoardPlan.sessions[0].date
    let late = Day.add(3, to: start)
    let sunday = Day.add(-1, to: start)
    precondition(Day.key(start) == "2026-11-30" && plan.scheduled(on: start).count == plan.visibleHabits.filter { $0 != .fuel && $0 != .ite }.count)
    precondition(plan.scheduled(on: sunday).isEmpty && plan.remaining(on: sunday).isEmpty)
    plan.remindersOn = true
    let reminders = Reminders.requests(plan, now: sunday).map(\.identifier)
    precondition(!reminders.contains("day-2026-11-29") && reminders.contains("day-2026-11-30"))
    plan.toggle(.spanish, on: sunday)
    precondition(!plan.isDone(.spanish, on: sunday))
    precondition(plan.speakPractice(on: start).lessons?.map(\.id) == [0, 1])
    var partner = plan
    partner.select(.partner)
    precondition(!partner.scheduled(on: sunday).isEmpty)
    precondition(plan.echoSession(on: late, asOf: late)?.id == EchoBoardPlan.sessions[0].id)
    let shifted = plan.echoSchedule(asOf: late)
    precondition(shifted.count == 207 && Set(shifted.map { Day.key($0.date) }).count == 207)
    precondition(shifted[0].date == late && shifted[1].date == Day.add(1, to: late))
    plan.toggle(.echoBoards, on: start)
    precondition(plan.echoSession(on: late, asOf: late)?.id == EchoBoardPlan.sessions[1].id)
    plan.echoCompletionDays = nil
    precondition(plan.isDone(.echoBoards, on: start))
    plan.echoCompletionDays = [EchoBoardPlan.sessions[0].id: Day.cal.dateComponents([.year, .month, .day], from: sunday)]
    precondition(plan.isDone(.echoBoards, on: sunday) && plan.echoSession(on: sunday)?.id == EchoBoardPlan.sessions[0].id)
    precondition(plan.echoSession(on: start)?.id == EchoBoardPlan.sessions[1].id)
    print("PASS: launch day checklist, missed-session rollover, projected dates and legacy completions")
}

do {
    // Every chapter sits in exactly one topic group.
    let grouped = EchoLibrary.groups.flatMap(\.chapters)
    precondition(grouped.sorted() == Array(1...36) && Set(grouped).count == 36)
    precondition(EchoLibrary.jump("8.12") == .init(chapter: 8, question: 12))
    precondition(EchoLibrary.jump("ch 8 q 12") == .init(chapter: 8, question: 12))
    precondition(EchoLibrary.jump("c21q58") == .init(chapter: 21, question: 58))
    precondition(EchoLibrary.jump("21.59") == .init(chapter: 21, question: nil))
    precondition(EchoLibrary.jump("Chapter 27") == .init(chapter: 27, question: nil))
    precondition(EchoLibrary.jump("37") == nil && EchoLibrary.jump("3d") == nil && EchoLibrary.jump("pisa") == nil)
    precondition(EchoLibrary.search("PISA") == [8, 17])
    precondition(EchoLibrary.search("tamponade").first == 27)
    precondition(EchoLibrary.search("aortic stenosis").first == 15)
    precondition(EchoLibrary.search("as").contains(15) && !EchoLibrary.search("as").contains(1) && !EchoLibrary.search("as").contains(8))
    precondition(EchoLibrary.search("lvad") == [25])
    precondition(EchoLibrary.search("zzz").isEmpty && EchoLibrary.search("  ").isEmpty)

    var plan = PlanState()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    plan.setEchoFlag(chapter: 8, question: 12, flagged: true, now: now)
    plan.setEchoFlag(chapter: 3, question: 4, flagged: true, now: now)
    plan.setEchoFlag(chapter: 8, question: 12, flagged: true, now: now.addingTimeInterval(60))
    precondition(plan.echoFlags?["c8-q12"] == now) // Re-flagging keeps the first date.
    precondition(plan.echoFlagList.map { "\($0.chapter).\($0.question)" } == ["3.4", "8.12"])
    precondition(plan.echoFlagged(chapter: 8, question: 12) && plan.echoFlagCount(chapter: 8) == 1)
    plan.noteEchoOpened(chapter: 8, question: 12)
    let restored = try JSONDecoder().decode(PlanState.self, from: JSONEncoder().encode(plan))
    precondition(restored.echoFlagList.count == 2 && restored.echoLastOpened == "c8-q12")
    plan.setEchoPick("C", pass: 1, chapter: 8, question: 12)
    plan.setEchoPick("B", pass: 2, chapter: 8, question: 12)
    precondition(plan.echoPick(pass: 1, chapter: 8, question: 12) == "C" && plan.echoPick(pass: 2, chapter: 8, question: 12) == "B")
    plan.setEchoPick("C", pass: 1, chapter: 8, question: 12)  // Tapping the same letter clears it.
    precondition(plan.echoPick(pass: 1, chapter: 8, question: 12) == nil)
    plan.setEchoSelfGrade(false, pass: 2, chapter: 8, question: 12)
    let picked = try JSONDecoder().decode(PlanState.self, from: JSONEncoder().encode(plan))
    precondition(picked.echoPick(pass: 2, chapter: 8, question: 12) == "B" && picked.echoSelfGrade(pass: 2, chapter: 8, question: 12) == false)
    precondition(EchoAnswerKey.parse("11. Answer: D. Explanation\n12. Answer: C. The PISA radius 13. Answer B.\n14. ANSWER: (A)", questions: 12...14)
                 == [12: "C", 13: "B", 14: "A"])
    precondition(EchoAnswerKey.parse("Answer: A. text Answer: E. text", questions: 3...4) == [3: "A", 4: "E"])
    precondition(EchoAnswerKey.parse("Answer: A. answer B is wrong", questions: 3...4).isEmpty)
    // One recognized line per explanation, as read on the device from page images (made-up text).
    precondition(EchoAnswerKey.parse("21. Answer: E. A made-up explanation that wraps vol-\n22. Answer: A. Another made-up line",
                                     questions: 21...22) == [21: "E", 22: "A"])
    plan.setEchoFlag(chapter: 8, question: 12, flagged: false)
    precondition(!plan.echoFlagged(chapter: 8, question: 12) && plan.echoFlagList.count == 1)
    plan.select(.partner)
    precondition(plan.echoFlagList.isEmpty)
    plan.select(.james)
    precondition(plan.echoFlagList.count == 1)
    let session = EchoBoardPlan.sessions.first { $0.chapter == 8 }!
    plan.toggle(.echoBoards, on: session.date)
    precondition(plan.echoChapterProgress(8).done <= 1 && plan.echoChapterProgress(8).total == EchoBoardPlan.sessions.filter { $0.chapter == 8 }.count)
    print("PASS: echo library topics, search, chapter.question jump, flags and profile isolation")
}


do {
    let monday = Day.add(3, to: today)
    let tuesday = Day.add(1, to: monday)
    let friday = Day.add(4, to: monday)
    let saturday = Day.add(5, to: monday)
    let sunday = Day.add(6, to: monday)
    var plan = PlanState()
    plan.owner = .james
    plan.episodePlanVersion = 2
    plan.schedule[Habit.podcast.rawValue] = [2, 3, 4, 5, 6]
    plan.migrate(on: monday)
    precondition(plan.isScheduled(.podcast, on: saturday) && plan.isScheduled(.podcast, on: sunday))
    precondition(!plan.isScheduled(.podcast, on: Day.add(-2, to: monday)))
    plan.migrate(on: tuesday)
    plan.habitRampStart = nil // Full listening targets here. The build-up has its own test below.
    let long = CatalogEpisode(show: "Core IM", guid: "runtime-test", published: Day.key(monday),
        title: "Overview and classification of ACS", played: false, lastPlayed: nil, topics: ["Acute coronary syndromes"], durationSeconds: 48 * 60 + 35)
    let short = CatalogEpisode(show: "Core IM", guid: "short-test", published: Day.key(monday),
        title: "A short episode", played: false, lastPlayed: nil, topics: [], durationSeconds: 212)
    plan.mergeFeed([long, short])
    plan.episodes = [Episode(long.title, id: "queued-long"), Episode(short.title, id: "queued-short")]
    // 48:35 on a 15-minute day: three even parts of about 16 minutes, never a 3:35 tail.
    precondition(plan.podcastPart(on: monday)!.rangeText == "0:00–16:00")
    plan.toggle(.podcast, on: monday)
    precondition(plan.isDone(.podcast, on: monday) && plan.listeningDays?[Day.key(monday)]?.finished == false)
    plan = try JSONDecoder().decode(PlanState.self, from: encoder.encode(plan))
    precondition(plan.podcastPart(on: friday)!.rangeText == "16:00–32:00")
    plan.sessionChoices = [Day.key(friday): TrainingChoice(poorSleep: true)]
    precondition(plan.podcastPart(on: friday)!.rangeText == "16:00–27:00")
    plan.listeningBudgets = [Day.key(friday): 5]
    plan.toggle(.podcast, on: friday)
    precondition(plan.listeningDays?[Day.key(friday)]?.rangeText == "16:00–21:00")
    let final = plan.podcastPart(on: saturday)! // 27:35 left on a 25-minute weekend: finish it.
    precondition(final.finished && final.rangeText == "21:00–48:35")
    plan.toggle(.podcast, on: saturday)
    precondition(plan.podcastPart(on: sunday)!.title == short.title && plan.podcastPart(on: sunday)!.finished)
    plan.toggle(.podcast, on: sunday)
    let nextDay = Day.add(1, to: sunday)
    plan.toggle(.podcast, on: friday) // Undo the middle without replaying a later part.
    let gap = plan.podcastPart(on: nextDay)!
    precondition(!gap.finished && gap.id == "queued-long" && gap.rangeText == "16:00–21:00")
    plan.toggle(.podcast, on: nextDay, finishEpisode: true)
    precondition(plan.listeningDays?[Day.key(nextDay)]?.rangeText == "16:00–21:00")
    // Even splits: 30 minutes at 15 is 15 + 15; after 10 heard, the last 20 is one part; 23 left stays whole
    // rather than two parts under 15; 40 left on a 25-minute weekend is 20 + 20.
    precondition(PlanState.evenStop(from: 0, to: 1800, budget: 900) == 900)
    precondition(PlanState.evenStop(from: 600, to: 1800, budget: 900) == 1800)
    precondition(PlanState.evenStop(from: 0, to: 1380, budget: 900) == 1380)
    precondition(PlanState.evenStop(from: 0, to: 2400, budget: 1500) == 1200)
    precondition(PlanState.evenStop(from: 0, to: 2700, budget: 900) == 900)
    precondition(PlanState.evenStop(from: 0, to: 300, budget: 900) == 300)
    precondition(PlanState.evenStop(from: 60, to: nil, budget: 900) == 960)
    for day in [nextDay, sunday, saturday, monday] { plan.toggle(.podcast, on: day) }
    precondition(plan.episodes.map(\.id) == ["queued-long", "queued-short"])
    plan.skipPodcastPart(plan.podcastPart(on: nextDay)!)
    precondition(plan.podcastPart(on: nextDay)!.id == "queued-short")
    plan.episodes = [Episode("User entered title without duration", id: "manual")]
    precondition(plan.podcastPart(on: monday)!.duration == nil && !plan.podcastPart(on: monday)!.finished)
    plan.toggle(.podcast, on: monday)
    plan.toggle(.podcast, on: tuesday, finishEpisode: true)
    precondition(plan.listeningDays?[Day.key(tuesday)]?.rangeText == "15:00–end")
    precondition(plan.podcastPart(on: friday)?.id != "manual")
    var catalogPlan = PlanState()
    catalogPlan.personal.shows = [PodcastShow(name: long.show, weekday: 2)]
    catalogPlan.mergeFeed([long])
    catalogPlan.toggle(.podcast, on: monday)
    precondition(catalogPlan.podcastPart(on: tuesday)?.catalogID == long.id)
    catalogPlan.skipPodcastPart(catalogPlan.podcastPart(on: tuesday)!)
    precondition(catalogPlan.podcastPart(on: tuesday)?.catalogID != long.id)
    let old = PlanState()
    var legacyDone = old
    legacyDone.done = [Day.key(today): [Habit.podcast.rawValue]]
    legacyDone.podcastLog = [Day.key(today): "My old manual pick"]
    precondition(legacyDone.detail(.podcast, on: today) == "My old manual pick")
    legacyDone.toggle(.podcast, on: today)
    precondition(legacyDone.episodes.first?.title == "My old manual pick")
    for (input, output) in [("123",123),("12:03",723),("1:02:03",3723),("1:99",0),("",0),("-2",0),("0",0)] {
        precondition((EpisodeFeedParser.duration(input) ?? 0) == output)
    }
    let timedXML = xml.replacingOccurrences(of: "<rss>", with: "<rss xmlns:itunes='urn:itunes'>")
        .replacingOccurrences(of: "</title>", with: "</title><itunes:duration>1:02:03</itunes:duration>")
    let timedReader = EpisodeFeedParser(show: show)
    let timedParser = XMLParser(data: Data(timedXML.utf8))
    timedParser.delegate = timedReader
    precondition(timedParser.parse() && timedReader.episodes.first?.durationSeconds == 3723)
    precondition(seeded.destination(in: testFeed, startingAt: 900)?.query()?.hasSuffix("&t=900") == true)
    precondition(PodcastCatalog.seed.filter { ($0.durationSeconds ?? 0) > 0 }.count > 2400)
    print("PASS: weekend schedule, timed parts, skipped days, call overrides, undo gaps, manual and catalog queues, offline and RSS runtimes")

    let mentor = CatalogEpisode(show: "CardioNerds", guid: "mentor", published: Day.key(monday),
        title: "Mentorship, Sponsorship, & Coaching in Heart Failure", played: false, lastPlayed: nil, topics: ["Heart failure"])
    var curated = PlanState()
    curated.select(.james)
    curated.mergeFeed([mentor])
    curated.episodes = [Episode(mentor.title)]
    curated.listeningDays = [Day.key(sunday): PodcastPart(id: mentor.id, title: mentor.title, catalogID: mentor.id,
        start: 0, stop: 300, duration: 3600, finished: false)]
    precondition(curated.podcastPart(on: nextDay)?.title != mentor.title)
    precondition(curated.podcastPart(on: sunday)?.title == mentor.title)
    curated.personal.shows = []
    curated.toggle(.podcast, on: nextDay)
    precondition(!curated.isDone(.podcast, on: nextDay))
    curated.personal.shows = PodcastShow.defaults
    let liverTrial = PodcastCatalog.seed.first { $0.title.contains("MAESTRO-NASH & ESSENCE") }!
    precondition(!liverTrial.topics.contains("Acute coronary syndromes"))
    var oldTag = liverTrial
    oldTag.topics = ["Acute coronary syndromes"]
    curated.feedEpisodes?[liverTrial.id] = oldTag
    precondition(curated.episode(liverTrial.id)?.topics.contains("Acute coronary syndromes") == false)
    precondition(!PodcastCatalog.tags(liverTrial.title, show: liverTrial.show).contains("Acute coronary syndromes"))
    precondition(PodcastCatalog.tags("Review of the ESSENCE Trial", show: "Cardiology Trials").contains("Acute coronary syndromes"))
    precondition(curated.catalogPick(on: nextDay)?.show != PodcastCatalog.cardioNerds)
    let order: [PodcastStudy.Goal] = [.guideline, .echo, .trial, .coverage]
    for (offset, goal) in order.enumerated() {
        let day = Day.add(offset, to: nextDay)
        precondition(curated.podcastStudy(on: day).goal == goal)
        let part = curated.podcastPart(on: day)!
        let item = curated.episode(part.catalogID!)!
        print("Clinical study", goal, item.title, curated.podcastStudy(on: day).match(item).reason)
        precondition(!item.topics.isEmpty && !PodcastCatalog.isCareer(item.title))
        curated.toggle(.podcast, on: day, finishEpisode: true)
    }
    let fifthDay = Day.add(4, to: nextDay)
    precondition(curated.podcastStudy(on: fifthDay).canSuggestCardioNerds)
    // An explicit choice still plays in order and its completion resets the spacing.
    let cardio = curated.upcoming(shows: [PodcastCatalog.cardioNerds], study: study, on: fifthDay).first!
    curated.episodes = [Episode(cardio.title)]
    precondition(curated.podcastPart(on: fifthDay)?.catalogID == cardio.id)
    curated.toggle(.podcast, on: fifthDay, finishEpisode: true)
    let sixthDay = Day.add(1, to: fifthDay)
    precondition(!curated.podcastStudy(on: sixthDay).canSuggestCardioNerds)
    precondition(curated.catalogPick(on: sixthDay)?.show != PodcastCatalog.cardioNerds)
    curated.personal.shows = [PodcastShow(name: PodcastCatalog.cardioNerds, weekday: 2)]
    precondition(curated.catalogPick(on: sixthDay)?.show == PodcastCatalog.cardioNerds)
    // A legacy completion and a multi-part episode each count once, even with overlapping logs.
    var mixedHistory = PlanState()
    let otherIDs = PodcastCatalog.seed.filter { $0.show == "Cardiology Trials" }.prefix(4).map(\.id)
    mixedHistory.catalogLog = [Day.key(nextDay): otherIDs[0], Day.key(Day.add(1, to: nextDay)): otherIDs[1],
                               Day.key(Day.add(2, to: nextDay)): otherIDs[2]]
    let partial = PodcastPart(id: otherIDs[3], title: "Clinical trial review", catalogID: otherIDs[3],
                              start: 0, stop: 60, duration: 120, finished: false)
    mixedHistory.listeningDays = [Day.key(Day.add(3, to: nextDay)): partial]
    precondition(!mixedHistory.podcastStudy(on: fifthDay).canSuggestCardioNerds)
    var ending = partial
    ending.start = 60; ending.stop = 120; ending.finished = true
    mixedHistory.listeningDays?[Day.key(fifthDay)] = ending
    mixedHistory.catalogLog?[Day.key(fifthDay)] = otherIDs[3]
    precondition(mixedHistory.podcastStudy(on: sixthDay).canSuggestCardioNerds)
    mixedHistory.catalogLog?[Day.key(sixthDay)] = cardio.id
    precondition(!mixedHistory.podcastStudy(on: Day.add(1, to: sixthDay)).canSuggestCardioNerds)
    var rotation = PlanState()
    rotation.select(.james)
    var guests: Set<String> = []
    var guestPositions: Set<Int> = []
    for block in 0..<5 {
        var slots: [PodcastStudy.ListeningSlot] = []
        for index in 0..<5 {
            let day = Day.add(block * 5 + index, to: monday)
            let study = rotation.podcastStudy(on: day)
            let chosen = rotation.catalogPick(on: day)!
            let slot = PodcastStudy.slot(for: chosen)
            precondition(slot == study.listeningSlot && chosen.id == rotation.podcastPart(on: day)?.catalogID)
            slots.append(slot)
            if slot == .guest {
                guests.insert(chosen.show)
                guestPositions.insert(index)
                precondition(study.canSuggestCardioNerds || chosen.show != PodcastCatalog.cardioNerds)
            }
            if block == 0 && index == 0 {
                precondition(chosen.show == PodcastCatalog.weekly)
                let roundups = rotation.upcoming(shows: [PodcastCatalog.weekly], study: study, on: day)
                precondition(chosen.published == roundups.map(\.published).max())
                print("Monday podcast", chosen.title, rotation.podcastPart(on: day)!.rangeText)
            }
            rotation.toggle(.podcast, on: day, finishEpisode: true)
        }
        precondition(slots.filter { $0 != .guest } == [.weekly, .criticalCare, .journalClub, .curbsiders])
    }
    precondition(guests.count > 1 && guestPositions.count > 1)
    print("PASS: four favorites and one stable varied guest per five completed episodes")
    precondition(PodcastCatalog.feedTags(title: "Nov 20 This Week in Cardiology", summary:
        "The LAAC and AF trials. This podcast is intended for health professionals. heart failure",
        show: PodcastCatalog.weekly) == ["Atrial fibrillation"])
    var course = PlanState()
    course.select(.james)
    let initial = course.speakPractice(on: monday)
    precondition(initial.lessons?.map(\.title) == ["¡Buenas! · Tutor Lesson", "¡Buenas! · Speaking Drill"])
    precondition(initial.minutes == 20 && course.speakPractice(on: friday) == initial)
    course.setSpeakLesson(0, finished: true, on: monday)
    precondition(!course.isDone(.spanish, on: monday) && course.speakPractice(on: monday) == initial)
    precondition(course.speakPractice(on: tuesday).lessons?.map(\.id) == [1, 2])
    course.toggle(.spanish, on: tuesday)
    precondition(course.isDone(.spanish, on: tuesday))
    course = try JSONDecoder().decode(PlanState.self, from: encoder.encode(course))
    precondition(course.speakPractice(on: friday).lessons?.map(\.title) == ["¿Qué tal? · Tutor Lesson", "¿Qué tal? · Speaking Drill"])
    course.setSpeakLesson(1, finished: false, on: tuesday)
    precondition(!course.isDone(.spanish, on: tuesday) && course.speakPractice(on: friday).lessons?.map(\.id) == [1, 3])
    course.toggle(.spanish, on: tuesday)
    course.toggle(.spanish, on: tuesday)
    precondition(course.speakPractice(on: friday).lessons?.map(\.id) == [1, 2])
    course.sessionChoices = [Day.key(friday):TrainingChoice(minimum: true)]
    precondition(course.speakPractice(on: friday).lessons?.count == 2)
    precondition(SpeakCourse.lesson(19).position == "Lesson 17 of 17" && SpeakCourse.lesson(20).unit.hasPrefix("Unit 3"))
    precondition(SpeakCourse.lesson(57).position == "Lesson 38 of 38")
    precondition(SpeakCourse.lesson(58).title == "Dos tacos de asada, por favor. · Video Lesson" && SpeakCourse.lesson(94).position == "Lesson 37 of 37")
    precondition(SpeakCourse.lesson(95).title == "Al aeropuerto, por favor. · Video Lesson")
    precondition(SpeakCourse.lesson(122).position == "Lesson 28 of 28")
    precondition(SpeakCourse.beginnerPartOneCount == 123 && SpeakCourse.lesson(123).position == "Activity 1 after Part 1")
    course.select(.partner)
    precondition(course.detail(.spanish, on: monday).contains("today's lesson") && !course.visibleHabits.contains(.guidelines))
    print("PASS: two daily Speak lessons, replay, per-lesson carryover and undo, verified unit counts, and profile isolation")
}

do {
    let date = Day.date(from: "2026-12-01")!
    let followingDay = Day.add(1, to: date)
    var phone = PlanState()
    phone.owner = .james
    var pad = phone
    let assigned = phone.guidelineSections(on: date).map(\.id)
    precondition(assigned.count == 1)
    var phoneJournal = try CheckoffSync.bootstrap(phone)
    var padJournal = try CheckoffSync.bootstrap(pad)

    let originalPad = pad
    pad.toggle(.guidelines, on: date)
    try padJournal.recordEdit(from: originalPad, to: pad, now: date.addingTimeInterval(1))
    try phoneJournal.merge(padJournal, into: &phone)
    precondition(phone.isDone(.guidelines, on: date))
    precondition(phone.guidelineSections(on: date).map(\.id) == assigned)
    let upcoming = phone.guidelineSections(on: followingDay).map(\.id)
    precondition(upcoming == pad.guidelineSections(on: followingDay).map(\.id))
    precondition(Set(upcoming).isDisjoint(with: assigned))

    let completedPhone = phone
    phone.toggle(.guidelines, on: date)
    phone.toggle(.anki, on: date)
    try phoneJournal.recordEdit(from: completedPhone, to: phone, now: date.addingTimeInterval(2))
    try padJournal.merge(phoneJournal, into: &pad)
    precondition(!pad.isDone(.guidelines, on: date) && pad.isDone(.anki, on: date))
    precondition(pad.guidelineSections(on: date).map(\.id) == assigned)
    try phoneJournal.merge(padJournal, into: &phone)
    precondition(!phone.isDone(.guidelines, on: date) && phone.isDone(.anki, on: date))

    let padBefore = pad
    let lesson = pad.speakPractice(on: date).lessons!.first!
    pad.setSpeakLesson(lesson.id, finished: true, on: date)
    try padJournal.recordEdit(from: padBefore, to: pad, now: date.addingTimeInterval(3))
    try phoneJournal.merge(padJournal, into: &phone)
    precondition(phone.personal.speakLessonChecks?[Day.key(date)] == [lesson.id])
    precondition(!phone.isDone(.spanish, on: date))

    var historyA = PlanState()
    historyA.owner = .james
    historyA.toggle(.guidelines, on: date)
    var historyB = PlanState()
    historyB.owner = .james
    historyB.personal.readingFocus = upcoming.first
    historyB.toggle(.guidelines, on: date)
    var historyAJournal = try CheckoffSync.bootstrap(historyA)
    var historyBJournal = try CheckoffSync.bootstrap(historyB)
    try historyAJournal.merge(historyBJournal, into: &historyA)
    try historyBJournal.merge(historyAJournal, into: &historyB)
    precondition(Set(assigned + upcoming).isSubset(of: historyA.readIDs))
    precondition(historyA.readIDs == historyB.readIDs)
    precondition(historyA.guidelineSections(on: followingDay).map(\.id) == historyB.guidelineSections(on: followingDay).map(\.id))
    print("PASS: two-device reading completion, exact next set, undo, independent check-off, partial Speak, and initial history reconciliation")
}

do {
    let day = Day.date(from: "2026-12-01")!
    let following = Day.add(1, to: day)
    var plan = PlanState()
    plan.owner = .james
    let items = plan.guidelineSections(on: day)
    let ids = items.map(\.id)
    let steps = GuidelineStepDay.steps(for: items)
    precondition(steps.count == 4 && Set(steps).count == steps.count)
    precondition(GuidelineStudyLoad.estimatedMinutes(for: items) == 15)
    precondition(GuidelineStudyLoad.estimatedMinutes(for: []) == 0)
    var longer = PlanState()
    longer.guidelineStudyMinutes = 30
    let earlierSet = longer.guidelineSections(on: Day.add(-1, to: day))
    precondition(earlierSet.first?.id == fifth.id && earlierSet.count == 2)
    precondition(GuidelineStepDay.steps(for: earlierSet).count > 4)
    var resizing = longer
    let original = resizing.guidelineSections(on: day)
    let originalIDs = original.map(\.id)
    let firstSteps = GuidelineStepDay.steps(for: [original[0]])
    for step in firstSteps {
        resizing.setGuidelineStep(step, done: true, on: day, expected: originalIDs, now: day)
    }
    precondition(!resizing.isDone(.guidelines, on: day))
    resizing.guidelineStudyMinutes = 15
    let fit = resizing.resizedGuidelineDay(on: day)!
    precondition(fit.sections == [original[0].id] && fit.complete)
    resizing.saveGuidelineSteps(fit, on: day)
    precondition(resizing.isDone(.guidelines, on: day))
    precondition(resizing.ankiReadings(on: day).map(\.id) == fit.sections)
    precondition(resizing.guidelineSections(on: following).first?.id == original[1].id)

    var deferred = longer
    let extra = GuidelineStepDay.readingID(original[1])
    deferred.setGuidelineStep(extra, done: true, on: day, expected: originalIDs, now: day)
    deferred.guidelineStudyMinutes = 15
    deferred.saveGuidelineSteps(deferred.resizedGuidelineDay(on: day)!, on: day)
    for step in firstSteps {
        deferred.setGuidelineStep(step, done: true, on: day, expected: fit.sections, now: day)
    }
    precondition(deferred.guidelineStepDone(extra, on: following))
    let firstReading = GuidelineStepDay.readingID(earlierSet[0])
    longer.setGuidelineStep(firstReading, done: true, on: Day.add(-1, to: day),
                            expected: earlierSet.map(\.id), now: day)
    longer.guidelineStudyMinutes = 15
    precondition(longer.guidelineSections(on: day).map(\.id) == earlierSet.map(\.id))
    precondition(longer.guidelineStepDone(firstReading, on: day))
    var less = PlanState()
    less.guidelineStudyMinutes = 5
    precondition(less.guidelineSections(on: day).map(\.number) == ["5"])
    less.guidelineStudyMinutes = 25
    let preferences = try CheckoffSync.bootstrap(less)
    var receivingPlan = PlanState()
    var receiving = try CheckoffSync.bootstrap(receivingPlan)
    try receiving.merge(preferences, into: &receivingPlan)
    precondition(receivingPlan.guidelineStudyMinutes == 25)
    precondition(steps.filter { $0.hasPrefix("visual|" + GuidelineSection.fifthUDMITitle + "|Table 1/") }.count == 1)
    let baseline = plan
    plan.setGuidelineStep(steps[0], done: true, on: day, expected: ids, now: day)
    precondition(!plan.isDone(.guidelines, on: day) && plan.guidelineStepDone(steps[0], on: following))
    var peer = baseline
    for step in steps.dropFirst() { peer.setGuidelineStep(step, done: true, on: day, expected: ids, now: day) }
    precondition(!peer.isDone(.guidelines, on: day))
    var localSync = try CheckoffSync.bootstrap(baseline)
    var peerSync = try CheckoffSync.bootstrap(baseline)
    try localSync.recordEdit(from: baseline, to: plan, now: day)
    try peerSync.recordEdit(from: baseline, to: peer, now: day)
    try localSync.merge(peerSync, into: &plan)
    precondition(plan.isDone(.guidelines, on: day) && Set(ids).isSubset(of: plan.readIDs))
    plan.setGuidelineStep(steps[1], done: false, on: day, expected: ids, now: day.addingTimeInterval(1))
    precondition(!plan.isDone(.guidelines, on: day) && plan.guidelineStepDone(steps[0], on: day))

    let regular = baseline.readingQueue.filter { !$0.isConsensus }.prefix(8).map(\.id)
    plan = baseline
    plan.personal.readingLog[Day.key(Day.add(-1, to: day))] = regular + [fifth.id]
    precondition(plan.guidelineSections(on: day).contains(where: \.isConsensus))
    precondition(Set(GuidelineSection.consensus.map(\.guideline)).count == 9)

    let part = baseline.podcastPart(on: day)!
    var progress = baseline.playbackProgress(for: part, on: day)
    progress.observe(from: Double(part.start), to: Double(part.stop), elapsed: 1)
    precondition(!progress.finished && progress.cursor == Double(part.start))
    progress.observe(from: Double(part.start), to: Double(part.start + 30), elapsed: 30)
    plan = baseline
    plan.savePodcastPlayback(progress, on: day)
    precondition(!plan.isDone(.podcast, on: day) && plan.playbackProgress(for: part, on: day).cursor == progress.cursor)
    progress.observe(from: progress.cursor, to: Double(part.stop), elapsed: Double(part.stop) - progress.cursor)
    plan.savePodcastPlayback(progress, on: day)
    precondition(plan.isDone(.podcast, on: day) && plan.listeningDays?[Day.key(day)]?.stop == part.stop)

    plan = baseline
    let echo = plan.echoSession(on: day)!
    if echo.firstQuestion > 0 {
        plan.setEchoStep("questions", done: true, session: echo, now: day)
        precondition(plan.echoStepDone("questions", session: echo) && !plan.isDone(.echoBoards, on: day))
        plan.setEchoStep("explanations", done: true, session: echo, now: day)
        precondition(plan.isDone(.echoBoards, on: day))
    }
    print("PASS: individual reading and visual checkoffs, carryover and peer merge, ACC consensus cadence, verified playback, and echo steps")
}

do {
    let day = Day.date(from: "2026-12-02")!
    var plan = PlanState()
    let old = GuidelineSection.byID[GuidelineSection.acsDefinitionID]!
    let update = old.updatedReading
    let oldStep = GuidelineStepDay.readingID(old)
    plan.personal.guidelineStepDays = [Day.key(day): .init(sections: [old.id], marks: [oldStep: .init(done: true, time: 1)])]
    precondition(plan.guidelineSections(on: day).map(\.id) == [update.id])
    let migrated = plan.resizedGuidelineDay(on: day)!
    precondition(migrated.sections == [update.id] && !migrated.complete)
    precondition(migrated.marks[oldStep]?.done == true)
    plan.saveGuidelineSteps(migrated, on: day)
    precondition(plan.ankiReadings(on: day).map(\.id) == [update.id])
    precondition(!plan.guidelineStepDone(GuidelineStepDay.readingID(update), on: day))
    precondition(update.earlierReadings.contains { $0.id == old.id })
    plan.personal.readingLog[Day.key(Day.add(-1, to: day))] = [old.id]
    precondition(plan.guidelineSections(on: Day.add(-1, to: day)).first?.id == old.id)
    print("PASS: updated daily assignments, preserved historical marks, edition-specific Anki, and earlier comparison")
}

do {
    let day = Day.date(from: "2026-12-02")!
    let schedule = GuidelineSection.schedule
    precondition(Set(schedule.map(\.id)).count == schedule.count)
    precondition(!schedule.contains { GuidelineSection.replacedDocuments.contains($0.guideline) })
    for update in GuidelineSection.updates {
        let current = schedule.filter { $0.guideline == update.current }
        precondition(!current.isEmpty, update.current)
        let previous = GuidelineSection.all.first { $0.guideline == update.previous }!
        var plan = PlanState()
        plan.personal.readingFocus = previous.id
        precondition(plan.readingQueue.first?.guideline == update.current, update.previous)
        plan.personal.guidelineStepDays = [Day.key(day): .init(sections: [previous.id])]
        precondition(plan.guidelineSections(on: day).first?.guideline == update.current)
        let fit = plan.resizedGuidelineDay(on: day)!
        plan.saveGuidelineSteps(fit, on: day)
        precondition(plan.ankiReadings(on: day).first?.guideline == update.current)
        precondition(current[0].earlierReadings.contains { $0.guideline == update.previous })
        precondition(current.allSatisfy { $0.number.split(separator: ".").count <= 2 })
    }
    let trials = Set(GuidelineSection.all.filter { $0.number == "trial" }.map(\.id))
    precondition(trials.isSubset(of: Set(schedule.map(\.id))))
    print("PASS: complete schedule uses updated editions with unique assignments, retained trials, history, and Anki")
}
for (topic, items) in GuidelineSection.grouped {
    let modules = items.reduce(into: [String]()) { result, item in
        if result.last != item.module { result.append(item.module) }
    }
    precondition(Set(modules).count == modules.count, "Duplicate module in " + topic)
}

do {
    let start = Day.cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 12))! // A Monday
    func day(_ offset: Int) -> Date { Day.add(offset, to: start) }
    var plan = PlanState()
    plan.owner = .james
    // Saved state from before the build-up keeps the full targets until it migrates.
    precondition(plan.listeningMinutes(on: start) == 15 && plan.speakActivities(on: start) == 2)
    plan.migrate(on: start)
    precondition(plan.habitRampStart == Day.key(start))
    plan.migrate(on: day(5))
    precondition(plan.habitRampStart == Day.key(start))
    precondition(plan.listeningMinutes(on: start) == 15 && plan.listeningMinutes(on: day(5)) == 15) // Never below 15.
    precondition(plan.guidelineLimit(on: start) == 1 && plan.guidelineMinutes(on: start) == 5)
    precondition(plan.ankiReviewMinutes(on: start) == 5 && plan.ankiNewCards(on: start) == 3)
    precondition(plan.ankiInstruction(start).hasPrefix("Reviews 5 min"))
    precondition(plan.speakPractice(on: start).lessons?.count == 1 && plan.speakPractice(on: start).minutes == 10)
    precondition(plan.fuelGoal(on: start)!.waterOz == 75 && plan.fuelGoal(on: start)!.protein == 75)
    plan.fuel!.add(75, water: true, on: start)
    plan.fuel!.add(75, water: false, on: start)
    precondition(plan.isDone(.fuel, on: start))
    for offset in 0..<14 { plan.done[Day.key(day(offset)), default: []].append(Habit.podcast.rawValue) }
    precondition(plan.habitStage(.podcast, on: day(14)).phase == 2 && plan.habitStage(.anki, on: day(14)).phase == 1)
    precondition(plan.listeningMinutes(on: day(14)) == 15 && plan.listeningMinutes(on: day(19)) == 20)
    precondition(plan.iteQuestionCap(on: start, full: 5) == 2 && plan.iteSAPToday(on: day(5)) == 10 && plan.ankiNewCards(on: day(14)) == 3)
    plan.weekdayListeningMinutes = 5
    precondition(plan.listeningMinutes(on: day(14)) == 5) // A lower saved target still wins.
    plan.weekdayListeningMinutes = nil
    for offset in 14..<49 { plan.done[Day.key(day(offset)), default: []].append(Habit.podcast.rawValue) }
    precondition(plan.habitStage(.podcast, on: day(49)).phase == 3 && plan.listeningMinutes(on: day(49)) == 15)
    precondition(plan.listeningMinutes(on: day(54)) == 25)
    precondition(plan.habitStage(.podcast, on: day(49 + 29)).phase == 1) // A long break starts again at Show up.
    let restored = try JSONDecoder().decode(PlanState.self, from: encoder.encode(plan))
    precondition(restored.habitRampStart == Day.key(start) && restored.habitStage(.podcast, on: day(49)).phase == 3)

    var older = PlanState()
    older.owner = .james
    for offset in 1...60 { older.done[Day.key(day(-offset)), default: []].append(Habit.podcast.rawValue) }
    older.migrate(on: start)
    precondition(older.listeningMinutes(on: start) == 15) // Earlier logs do not skip the starting stage.

    var partner = PlanState()
    partner.select(.partner)
    partner.migrate(on: start)
    // Partner's build-up starts when her profile first runs this version, with her own smaller steps.
    precondition(partner.habitRampActive && partner.ankiReviewMinutes(on: start) == 10 && partner.ankiNewCards(on: start) == 2)
    precondition(partner.speakPhrases(on: start) == 2 && partner.criticalCareMinutes(on: start) == 5 && partner.listeningMinutes(on: start) <= 10)
    precondition(partner.detail(.spanish, on: start).contains("say 2 phrases"))
    for offset in 0..<14 { partner.done[Day.key(day(offset)), default: []].append(contentsOf: [Habit.anki.rawValue, Habit.reading.rawValue, Habit.spanish.rawValue]) }
    partner.habitRampStart = Day.key(start)
    precondition(partner.ankiNewCards(on: day(14)) == 3 && partner.criticalCareMinutes(on: day(14)) == 10 && partner.speakPhrases(on: day(14)) == 3)
    for offset in 14..<49 { partner.done[Day.key(day(offset)), default: []].append(contentsOf: [Habit.anki.rawValue, Habit.reading.rawValue]) }
    precondition(partner.ankiNewCards(on: day(49)) == 5 && partner.criticalCareMinutes(on: day(49)) == 15 && partner.ankiReviewMinutes(on: day(49)) == 15)
    print("PASS: daily build-up for podcast, study, Anki, Spanish and Fuel, with saved targets, and Partner's own build-up")
}

do {
    // Partner's critical care podcasts, with Anki back on once, and James's plan untouched.
    let start = Day.cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 12))!
    let next = Day.add(1, to: start)
    var james = PlanState()
    james.owner = .james
    james.migrate(on: start)
    precondition(james.visibleHabits == Habit.allCases.filter { $0 != .reading && $0 != .ultrasound } && james.partnerPodcastStart == nil)
    precondition(PodcastCatalog.feeds.count == 8 && !PodcastCatalog.feeds.contains { $0.name == "EMCrit" })
    let mine = PodcastCatalog.feeds(for: .partner).map(\.name)
    precondition(mine == ["Critical Care Time", "Critical Care Reviews Podcast", "EMCrit", "SCCM Podcast", "Critical Care Scenarios"])

    var partner = PlanState()
    partner.select(.partner)
    partner.ankiEnabled = false
    partner.partnerPodcastStart = nil // As saved before this update.
    precondition(!partner.isScheduled(.podcast, on: start) && partner.podcastPart(on: start) == nil)
    partner.migrate(on: start)
    precondition(partner.partnerPodcastStart == Day.key(start) && partner.ankiEnabled == nil)
    precondition(partner.visibleHabits == [.exercise, .spanish, .fuel, .anki, .reading, .podcast])
    precondition(partner.isScheduled(.podcast, on: start) && !partner.isScheduled(.podcast, on: Day.add(-1, to: start)))
    partner.ankiEnabled = false
    partner.migrate(on: next)
    precondition(partner.ankiEnabled == false) // Her own later choice stands.
    partner.ankiEnabled = nil

    let eligible = PodcastCatalog.groups["Critical Care Time"]!.filter {
        $0.published <= Day.key(start) && $0.isTrailer != true && !PodcastCatalog.isIntroduction($0.title) && !PodcastCatalog.isCareer($0.title)
    }
    let part = partner.podcastPart(on: start)!
    let pick = partner.episode(part.catalogID!)!
    precondition(pick.show == "Critical Care Time" && pick.published == eligible.map(\.published).max())
    if let heard = eligible.first(where: \.played) { // James's listening history does not hide episodes from her.
        precondition(partner.upcoming(shows: ["Critical Care Time"], study: partner.podcastStudy(on: start), on: start).contains { $0.id == heard.id })
    }
    precondition(partner.podcastReason(pick, study: partner.podcastStudy(on: start)).hasPrefix("Critical care"))

    let xml = "<rss><channel><item><title>EMCrit 439 - An Airway Discussion</title><guid>emcrit-439</guid><link>https://emcrit.org/439</link><pubDate>Sat, 28 Nov 2026 19:10:00 -0500</pubDate></item></channel></rss>"
    let reader = EpisodeFeedParser(show: "EMCrit")
    let parser = XMLParser(data: Data(xml.utf8))
    parser.delegate = reader
    precondition(parser.parse() && reader.episodes.count == 1)
    partner.mergeFeed(reader.episodes)
    partner.toggle(.podcast, on: start, finishEpisode: true)
    precondition(partner.isDone(.podcast, on: start) && partner.listeningDays?[Day.key(start)]?.finished == true)
    precondition(partner.episode(partner.podcastPart(on: next)!.catalogID!)!.show == "EMCrit") // Rotates to the next show with episodes.

    var shared = james
    shared.done[Day.key(start)] = [Habit.podcast.rawValue]
    let jamesBefore = try encoder.encode(shared)
    shared.select(.partner)
    shared.migrate(on: start)
    // Switching profiles starts Partner's podcasts on the real today, so only check that it happened.
    precondition(shared.partnerPodcastStart == Day.key(Date()) || shared.partnerPodcastStart == Day.key(start))
    shared.select(.james)
    shared.profileArchive = nil
    var compare = try JSONDecoder().decode(PlanState.self, from: jamesBefore)
    compare.profileArchive = nil
    let afterData = try encoder.encode(shared), beforeData = try encoder.encode(compare)
    precondition(afterData == beforeData) // James's saved plan comes back byte for byte.
    precondition(shared.owner == .james && shared.partnerPodcastStart == nil && shared.done[Day.key(start)] == [Habit.podcast.rawValue])
    print("PASS: Partner's critical care podcasts and Anki, kept separate from James's plan")
}

do {
    // Partner's critical care reading: IBCC sections plus her guidelines and trials, James untouched.
    // Today, because switching profiles starts her reading build-up on the real today.
    let start = Day.cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    let next = Day.add(1, to: start)
    let all = CriticalCareReading.all
    precondition(all.count > 1000 && Set(all.map(\.id)).count == all.count)
    precondition(all.allSatisfy { $0.url?.scheme == "https" && $0.minutes > 0 })
    precondition(all.first?.source == "Guide to supportive care in critical illness")
    let trials = all.filter(\.isTrial).map(\.source)
    precondition(trials.count == 11 && trials.contains("Trial: ARMA") && trials.contains("Trial: REVISE"))
    precondition(all.filter(\.isGuideline).count == 3)
    let ards = all.firstIndex { $0.source == "ARDS" }!, armaIndex = all.firstIndex { $0.source == "Trial: ARMA" }!
    precondition(ards < armaIndex) // Trials follow their chapter.

    var james = PlanState()
    james.owner = .james
    james.migrate(on: start)
    precondition(!james.visibleHabits.contains(.reading) && !james.isScheduled(.reading, on: start))
    precondition(james.partnerReadingStart == nil && james.criticalCareReadingLog == nil)

    var partner = PlanState()
    partner.select(.partner)
    partner.partnerReadingStart = nil // As saved before this update.
    partner.migrate(on: start)
    precondition(partner.partnerReadingStart != nil && partner.visibleHabits.contains(.reading))
    precondition(partner.isScheduled(.reading, on: start) && !partner.isScheduled(.reading, on: Day.add(-2, to: start)))
    let today = partner.criticalCareReadings(on: start)
    precondition(!today.isEmpty && today[0].id == all[0].id)
    precondition(today.count == 1 || today.reduce(0) { $0 + $1.minutes } <= partner.criticalCareMinutes)
    precondition(partner.detail(.reading, on: start).hasPrefix("IBCC · Guide to supportive care"))
    partner.toggle(.reading, on: start)
    precondition(partner.isDone(.reading, on: start) && partner.criticalCareReadIDs == Set(today.map(\.id)))
    precondition(partner.criticalCareReadings(on: start) == today) // A checked-off day keeps its readings.
    let tomorrow = partner.criticalCareReadings(on: next)
    precondition(!tomorrow.contains { today.contains($0) })
    partner.toggle(.reading, on: start)
    precondition(!partner.isDone(.reading, on: start) && partner.criticalCareReadIDs.isEmpty)
    partner.criticalCareFocus = "Trial: ARMA/trial"
    precondition(partner.criticalCareReadings(on: start).first?.source == "Trial: ARMA")
    partner.toggle(.reading, on: start)
    precondition(partner.criticalCareFocus == nil && partner.criticalCareReadings(on: next).first?.id == all[0].id)
    partner.setCriticalCareRead(all[0].id, read: true)
    precondition(partner.criticalCareReadings(on: next).first?.id == all[1].id)
    partner.setCriticalCareRead("Trial: ARMA/trial", read: false)
    precondition(partner.criticalCareReadingLog?[Day.key(start)] == [])
    let restored = try JSONDecoder().decode(PlanState.self, from: encoder.encode(partner))
    precondition(restored.criticalCareReadIDs == partner.criticalCareReadIDs && restored.partnerReadingStart == partner.partnerReadingStart)

    var shared = james
    let before = try encoder.encode(shared)
    shared.select(.partner)
    shared.toggle(.reading, on: start)
    shared.select(.james)
    shared.profileArchive = nil
    var compare = try JSONDecoder().decode(PlanState.self, from: before)
    compare.profileArchive = nil
    let afterData = try encoder.encode(shared), beforeData = try encoder.encode(compare)
    precondition(afterData == beforeData)
    print("PASS: Partner's critical care reading (IBCC, guidelines and trials), kept separate from James's plan")
}

// Twins section mirrored from James's phone to Partner's: James's changes apply, her untouched edits stay,
// and key views or notes for scans she has not received yet wait for a later copy.
do {
    var his = FamilyPregnancy()
    his.due = "2027-06-01"; his.babies = 2; his.chorionicity = "dichorionic"
    his.reads = ["2026-12-08": "Two sacs, both with heartbeats."]
    his.scans = [PregnancyScan(id: "a", file: "a.png", video: false, date: "2026-12-08"),
                 PregnancyScan(id: "b", file: "b.png", video: false, date: "2026-12-09")]
    his.scans?[0].note = "Twin A"
    his.keyScans = ["2026-12-09": "b"]
    var hers = FamilyPregnancy()
    hers.scans = [PregnancyScan(id: "a", file: "a.png", video: false, date: "2026-12-08")]
    hers.reads = ["2026-12-07": "Her own note."]
    let first = FamilyMirror(his)
    precondition(hers.applyMirror(first))
    precondition(hers.due == "2027-06-01" && hers.twins && hers.chorionicity == "dichorionic")
    precondition(hers.reads?["2026-12-08"] == "Two sacs, both with heartbeats." && hers.reads?["2026-12-07"] == "Her own note.")
    precondition(hers.scans?[0].note == "Twin A" && hers.keyScans?["2026-12-09"] == nil)
    precondition(!hers.applyMirror(first))
    hers.reads?["2026-12-08"] = "Her edit."
    precondition(!hers.applyMirror(first) && hers.reads?["2026-12-08"] == "Her edit.")
    hers.scans?.append(PregnancyScan(id: "b", file: "b.png", video: false, date: "2026-12-09"))
    his.reads?["2026-12-08"] = "Two sacs; crown-rump lengths match."
    precondition(hers.applyMirror(FamilyMirror(his)))
    precondition(hers.keyScans?["2026-12-09"] == "b" && hers.reads?["2026-12-08"] == "Two sacs; crown-rump lengths match.")
    let round = try! JSONDecoder().decode(FamilyPregnancy.self, from: JSONEncoder().encode(hers))
    precondition(round.mirrored == hers.mirrored)
    print("PASS: twins section mirrored from James's phone to Partner's")
}

do {
    // ITE remediation: bank, daily set, auto check-off, schedule default and Partner exclusion.
    precondition(ITEPlan.questions.count >= 50 && ITEPlan.blocks.count == 12)
    precondition(Set(ITEPlan.questions.map(\.id)).count == ITEPlan.questions.count)
    for q in ITEPlan.questions { precondition(q.choices.count == 5 && (0..<5).contains(q.answer) && (1...12).contains(q.block), q.id) }
    let tue = Day.date(from: "2026-12-15")!, sat = Day.date(from: "2026-12-19")!
    var plan = try! JSONDecoder().decode(PlanState.self, from: encoder.encode(PlanState()))
    plan.select(.james)
    precondition(!plan.isScheduled(.ite, on: Day.date(from: "2026-12-10")!) && plan.isScheduled(.ite, on: tue))
    precondition(ITEPlan.block(on: tue)?.number == 1 && ITEPlan.block(on: Day.date(from: "2026-12-21")!)?.number == 2)
    precondition(ITEPlan.block(on: Day.date(from: "2026-12-12")!)?.number == 1 && ITEPlan.block(on: Day.date(from: "2027-03-08")!) == nil)
    // Pin "today" to Tuesday so the set doesn't depend on the run date (past days show only answers).
    let set = plan.iteQuestions(on: tue, asOf: tue)
    precondition(set.count == 5 && set.prefix(4).allSatisfy { $0.block == 1 } && plan.iteQuestions(on: sat, asOf: tue).count == 10)
    for (i, q) in set.enumerated() { plan.setITEPick(i == 0 ? "E" : q.letter, question: q.id, on: tue, asOf: tue) }
    precondition(plan.isDone(.ite, on: tue) && plan.iteScore().right == 4 && plan.iteMissed.count == 1)
    precondition(plan.iteQuestions(on: tue, asOf: tue).map(\.id) == set.map(\.id))
    plan.setITEPick("A", question: set[0].id, on: tue, asOf: tue)
    precondition(plan.iteAnswerLog[set[0].id]?.pick == "E")
    plan.changeSchedule(.ite, weekday: 3, on: tue)
    precondition(!plan.isScheduled(.ite, on: Day.add(7, to: tue)) && plan.isScheduled(.ite, on: Day.add(8, to: tue)))
    let round = try! JSONDecoder().decode(PlanState.self, from: encoder.encode(plan))
    precondition(round.iteAnswerLog == plan.iteAnswerLog)
    plan.select(.partner)
    precondition(!plan.visibleHabits.contains(.ite) && !plan.isScheduled(.ite, on: tue))
    print("PASS: ITE questions daily set, check-off and schedule")
}
