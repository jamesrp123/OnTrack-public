import Foundation

struct PrenatalEntry: Identifiable, Codable {
    var id: String
    var title: String
    var timing: String
    var done = false
    var date: String?
    var note = ""

    static let milestones = [
        ("intake", "First prenatal visit and routine labs", "Ideally before 10 weeks"),
        ("screen", "Discuss genetic screening options", "Early pregnancy · cell-free DNA from 10 weeks"),
        ("visits", "Plan follow-up visits with your clinician", "First trimester · revisit the schedule as needed"),
        ("anatomy", "Anatomy ultrasound", "18–22 weeks"),
        ("followup", "Routine prenatal follow-up", "Second trimester · date agreed with your clinician"),
        ("glucose", "Gestational diabetes screen", "24–28 weeks"),
        ("tdap", "Tdap vaccination", "27–36 weeks · preferably early in this window"),
        ("birthplan", "Routine visit and birth planning", "Third trimester · date agreed with your clinician"),
        ("gbs", "Group B strep swab", "36–37 weeks")
    ].map { PrenatalEntry(id: $0.0, title: $0.1, timing: $0.2) }

    /// Twin cell-free DNA screen that also reports zygosity. Dated to 9 weeks 0 days from the due date.
    static func panorama(due: Date) -> PrenatalEntry {
        PrenatalEntry(id: "panorama", title: "Ask OB to order Panorama (NIPT + zygosity)",
                      timing: "Draw at 9–10 weeks or later · mark twins on the requisition",
                      date: Day.key(Day.add(-(280 - 63), to: due)), note: panoramaNote)
    }

    /// Twins: the first-heartbeats milestone, done and dated from `PersonalConfig.firstHeartbeats` when set.
    static var firstHeartbeats: PrenatalEntry {
        let seen = PersonalConfig.shared.firstHeartbeats
        return PrenatalEntry(id: "heartbeats", title: "First heartbeats seen", timing: "Milestone",
                             done: seen != nil, date: seen?.date, note: seen?.note ?? "")
    }

    static let panoramaNote = """
    If they haven't had cfDNA screening yet, ask the OB to order Panorama specifically. It isn't a separate add-on test: it's the standard NIPT that screens for trisomies 21/18/13, and it also reports zygosity. A few things to get right on the order:

    • Mark it as a twin pregnancy on the requisition. That's what triggers the twin analysis, including zygosity and the individual fetal fractions. Fetal sex for each twin is optional, so check that box if they want to know.
    • Draw at ≥9–10 weeks. Earlier draws risk a low fetal fraction and a no-call.
    • If they already had a different NIPT (Harmony, MaterniT21, etc.), Panorama can still be drawn just for zygosity. Insurance may not cover a second screen, though, so it could end up self-pay. Ask Natera for an estimate first. I don't have current pricing.

    If they skip it, nothing is lost clinically. Zygosity doesn't change DCDA management, and a buccal DNA kit after birth settles it definitively.

    The details on how the order works (twin requisition, optional sex) are from my training, not checked today. Natera's ordering page or the OB office can confirm the current form.
    """
}

struct FamilyPregnancy: Codable {
    var due: String?
    var timelineEdits: [String: Data]?
    var promptDismissed = false
    var cleared = false
    var entries = PrenatalEntry.milestones
    /// Ultrasound images and clips kept in the app group's PregnancyScans folder (newest last).
    var scans: [PregnancyScan]?
    /// Written reads of each scan day, keyed yyyy-MM-dd. Kept on this device only.
    var reads: [String: String]?
    /// Reads last delivered from the Mac (date -> text), so a newer delivery replaces them
    /// but never a read edited on this device.
    var deliveredReads: [String: String]?
    /// The scan chosen as each day's key view (date -> scan id): the day's thumbnail and its time-lapse frame.
    var keyScans: [String: String]?
    /// Set once capture times have been filled in for scans saved before times were kept.
    var scanTimesFilled: Bool?
    /// Photos album On Track imports new scans from, and the assets it has already taken.
    var scanAlbum: String?
    var scanAlbumSeen: [String]?
    /// Number of babies; nil means one. 2 = twins.
    var babies: Int?
    /// Set once the family's known due date has been filled in on this device.
    var dueSeeded: Bool?
    /// Set once the Panorama to-do has been added on this device.
    var panoramaSeeded: Bool?
    /// Set once the first-heartbeats milestone has been added on this device.
    var heartbeatsSeeded: Bool?
    /// Twins only: "dichorionic", "monodi" or "monomono"; nil while not known.
    var chorionicity: String?
    /// On Partner's phone: the last copy of James's twins section taken from the Mac (Shared/FamilyMirror.swift).
    var mirrored: FamilyMirror?

    var twins: Bool { babies == 2 }

    static func date(_ key: String?) -> Date? {
        guard let key else { return nil }
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = Day.cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              Day.key(date) == key else { return nil }
        return date
    }

    /// Takes reads delivered from the Mac. A day's read is replaced only when it is empty or still
    /// the last delivered text. Returns whether anything changed.
    @discardableResult
    mutating func mergeDeliveredReads(_ incoming: [String: String]) -> Bool {
        var changed = false
        for (date, raw) in incoming {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let current = reads?[date]
            let replaceable = current == nil || current == deliveredReads?[date] || Self.looksLikeFileName(current!)
            guard Self.date(date) != nil, !text.isEmpty, deliveredReads?[date] != text || (replaceable && current != text) else { continue }
            if replaceable {
                if reads == nil { reads = [:] }
                reads?[date] = text
            }
            if deliveredReads == nil { deliveredReads = [:] }
            deliveredReads?[date] = text
            changed = true
        }
        return changed
    }

    /// A pasted file name (such as "Screenshot 2026-12-08 at 04.22.49.png") is not a read.
    static func looksLikeFileName(_ text: String) -> Bool {
        text.range(of: #"^[^\n]{1,160}\.(png|jpe?g|heic|gif|mp4|mov|pdf)$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Adds a scan unless the same file (by content hash) is already saved. Returns whether it was added.
    @discardableResult
    mutating func addScan(_ scan: PregnancyScan) -> Bool {
        if scans?.contains(where: { $0.id == scan.id }) == true { return false }
        scans = (scans ?? []) + [scan]
        return true
    }

    /// Newest scan date first; same-day scans keep the order they were added in, newest first.
    /// Done milestones dated on a day (yyyy-MM-dd): starred on that scan day.
    func milestones(on day: String) -> [PrenatalEntry] {
        entries.filter { $0.timing == "Milestone" && $0.done && $0.date == day }
    }

    var scansNewestFirst: [PregnancyScan] {
        Array((scans ?? []).enumerated().sorted { a, b in
            a.element.date != b.element.date ? a.element.date > b.element.date : a.offset > b.offset
        }.map(\.element))
    }

    /// Gestational age on the scan's date, such as "6w 2d", from the saved due date.
    func gestationLabel(for scan: PregnancyScan) -> String? {
        guard let day = Self.date(scan.date), let status = status(on: day), status.remaining >= -21 else { return nil }
        return status.label
    }

    func status(on date: Date) -> Gestation? {
        guard let dueDate = Self.date(due),
              let remaining = Day.cal.dateComponents([.day], from: Day.add(0, to: date), to: dueDate).day,
              remaining <= 280 else { return nil }
        var status = Gestation(remaining: remaining)
        if twins { status.delivery = DeliveryWindow.twins(chorionicity) }
        return status
    }
}

/// When twins usually arrive, in days of gestation (280 = the 40-week due date, which stays the dating reference).
/// Planned windows: ACOG Committee Opinion 831 (2021), uncomplicated twins. Average: CDC NVSS 2005, twins 35.2 weeks.
struct DeliveryWindow: Equatable {
    let start: Int
    let end: Int
    /// Short label, such as "38w" or "~35w".
    let short: String
    /// One sentence for the timeline.
    let note: String

    static func twins(_ chorionicity: String?) -> DeliveryWindow {
        switch chorionicity {
        case "dichorionic":
            return DeliveryWindow(start: 266, end: 272, short: "38w",
                                  note: "Planned delivery window for uncomplicated di-di twins: 38w0d to 38w6d.")
        case "monodi":
            return DeliveryWindow(start: 238, end: 265, short: "34w",
                                  note: "Planned delivery window for uncomplicated mono-di twins: 34w0d to 37w6d.")
        case "monomono":
            return DeliveryWindow(start: 224, end: 238, short: "32w",
                                  note: "Planned delivery window for mono-mono twins: 32w0d to 34w0d.")
        default:
            return DeliveryWindow(start: 246, end: 246, short: "~35w",
                                  note: "Twins arrive at about 35 weeks on average. The planned window (34 to 38 weeks) depends on whether they share a placenta.")
        }
    }
}

/// WidgetKit kind of the gestational age widget, reloaded whenever the plan changes.
let pregnancyWidgetKind = "OnTrackPregnancy"

struct PregnancyScan: Codable, Identifiable, Equatable {
    /// SHA-256 of the file's bytes, so the same image or clip is never saved twice.
    var id: String
    /// File name inside the app group's PregnancyScans folder.
    var file: String
    var video: Bool
    /// Day the scan was taken, yyyy-MM-dd.
    var date: String
    var note: String?
    /// False leaves this scan out of the growth time-lapse; nil means include it.
    var inVideo: Bool?
    /// Local time it was taken, HH:mm, when known. Splits a day into scanning sessions.
    var time: String?

    static let folder = "PregnancyScans"
}

struct Gestation {
    let remaining: Int
    /// Twins: when they usually arrive. The countdown and bar use it; week and day still count to 40.
    var delivery: DeliveryWindow?
    var week: Int { (280 - remaining) / 7 }
    var day: Int { (280 - remaining) % 7 }
    var trimester: Int { week < 14 ? 1 : week < 28 ? 2 : 3 }
    /// Week and day, such as "14w 3d".
    var label: String { "\(week)w \(day)d" }
    /// Share of a 40-week (280-day) pregnancy, 0...1.
    var fraction: Double { min(max(Double(280 - remaining) / 280, 0), 1) }
    /// Today's size comparison, such as "a pine nut" at 6w 3d (weeks 4 to 40). It changes every day;
    /// the list is in GestationSizes.swift and the timeline page uses the same one.
    var size: String? { Self.dailySize(week: week, day: day) }
    /// The size without its article, such as "sesame seed", for tight spaces.
    var sizeNoun: String? {
        size.map { $0.hasPrefix("an ") ? String($0.dropFirst(3)) : $0.hasPrefix("a ") ? String($0.dropFirst(2)) : $0 }
    }

    /// Typical length today, millimetres. Weeks 5 to 13: crown-rump length from the Robinson dating curve, day by day
    /// (Robinson and Fleming, Br J Obstet Gynaecol 1975; GA days = 8.052 x sqrt(CRL mm) + 23.73), never below 2 mm.
    /// Otherwise interpolated between the NHS weekly figures (crown-rump to week 19, crown-heel from week 20, so
    /// week 19 holds rather than jumping). The two meet at 14w 0d (85 mm).
    var lengthToday: Double? {
        if (5...13).contains(week) { return max(Self.robinsonCRL(days: 280 - remaining), 2) }
        guard let start = Self.typicalLengthMM[week] else { return nil }
        guard week != 19, let next = Self.typicalLengthMM[week + 1] else { return start }
        return start + (next - start) * Double(day) / 7
    }
    var lengthMeasure: String { week >= 20 ? "head to heel" : week >= 7 ? "head to bottom" : "long" }
    /// Today's typical length for gestational age, such as "~6.6 mm" or "~14.2 cm". The "~" marks it as typical,
    /// not measured: it comes from the due date, never from a scan.
    var lengthLabel: String? { lengthToday.map { "~" + Self.lengthText($0) } }
    /// Typical growth since yesterday, such as "+0.6 mm", or nil when it is flat.
    var growthSinceYesterday: String? {
        guard let today = lengthToday, let yesterday = Gestation(remaining: remaining + 1).lengthToday,
              today - yesterday >= 0.05 else { return nil }
        return "+" + Self.lengthText(today - yesterday)
    }

    /// Robinson crown-rump length for a gestational age in days, millimetres.
    static func robinsonCRL(days: Int) -> Double {
        let root = max(Double(days) - 23.73, 0) / 8.052
        return root * root
    }

    static func lengthText(_ mm: Double) -> String {
        mm < 10 ? String(format: "%.1f mm", mm) : String(format: "%.1f cm", mm / 10)
    }

    static let typicalLengthMM: [Int: Double] = [
        4: 2, 5: 2, 6: 6, 7: 10, 8: 16, 9: 22, 10: 30, 11: 41, 12: 54, 13: 74, 14: 85, 15: 101,
        16: 116, 17: 120, 18: 142, 19: 153, 20: 256, 21: 267, 22: 278, 23: 289, 24: 300, 25: 346,
        26: 356, 27: 366, 28: 376, 29: 386, 30: 399, 31: 411, 32: 424, 33: 437, 34: 450, 35: 462,
        36: 474, 37: 486, 38: 498, 39: 507, 40: 512
    ]

    /// One short line, such as "Typical 7.0 mm · navy bean · 235 days to go".
    var summary: String {
        let left: String
        if let delivery {
            let toStart = delivery.start - (280 - remaining)
            left = toStart > 0 ? "\(toStart) days to \(delivery.short)" : "Delivery window"
        } else {
            left = remaining < 0 ? "\(-remaining) days past due" : remaining == 0 ? "Due today" : "\(remaining) days to go"
        }
        return [lengthToday.map { "Typical " + Self.lengthText($0) }, sizeNoun, left].compactMap { $0 }.joined(separator: " · ")
    }
    var countdown: String {
        if remaining < 0 { return "\(-remaining) days past due date" }
        if remaining == 0 { return "Due today" }
        return "\(remaining) days to due date"
    }
}

private let gentleWalkID = UUID(uuidString: "81D1BE51-E842-4E25-907B-63AEEFDDCF3A")!
private let gentleShiftsID = UUID(uuidString: "9BFB8899-EF5C-4D0A-B92B-81A342DE7B3C")!

extension PlanState {
    var prenatalTraining: Bool { owner == .partner && family?.due != nil }

    /// The family's due date and number of babies from `PersonalConfig` (nil without Personal.config), so
    /// every device shows the pregnancy without typing it in. Runs once per device; later changes in the app win.
    /// Returns true when it changed anything.
    static var familyDue: String? { PersonalConfig.shared.familyDue }
    @discardableResult
    mutating func seedFamilyDueDate(on today: Date) -> Bool {
        guard family?.dueSeeded != true, let key = Self.familyDue, let due = FamilyPregnancy.date(key) else { return false }
        if family?.due == nil {
            setDueDate(due, on: today)
            if family?.babies == nil { family?.babies = PersonalConfig.shared.familyBabies }
        }
        family?.dueSeeded = true
        return true
    }

    /// Adds the Panorama to-do once per device for a twin pregnancy, right after genetic screening.
    @discardableResult
    mutating func seedPanorama() -> Bool {
        guard var plan = family, plan.panoramaSeeded != true, plan.twins,
              let due = FamilyPregnancy.date(plan.due) else { return false }
        if !plan.entries.contains(where: { $0.id == "panorama" }) {
            let at = (plan.entries.firstIndex { $0.id == "screen" }).map { $0 + 1 } ?? plan.entries.count
            plan.entries.insert(PrenatalEntry.panorama(due: due), at: at)
        }
        plan.panoramaSeeded = true
        family = plan
        return true
    }

    /// Adds the first-heartbeats milestone once per device for the twin pregnancy.
    @discardableResult
    mutating func seedHeartbeats() -> Bool {
        guard var plan = family, plan.heartbeatsSeeded != true, plan.twins, plan.due != nil else { return false }
        if !plan.entries.contains(where: { $0.id == PrenatalEntry.firstHeartbeats.id }) {
            plan.entries.insert(PrenatalEntry.firstHeartbeats, at: 0)
        }
        plan.heartbeatsSeeded = true
        family = plan
        return true
    }

    mutating func setDueDate(_ date: Date?, on today: Date) {
        let wasActive = family?.due != nil
        if family == nil { family = FamilyPregnancy() }
        family?.due = date.map(Day.key)
        family?.promptDismissed = true
        guard wasActive != (date != nil) else { return }
        family?.cleared = false
        if owner == .partner {
            reconcilePregnancyFuel(on: today)
        } else if var partner = profileArchive?[Owner.partner.rawValue] {
            partner.family = family
            partner.reconcilePregnancyFuel(on: today)
            partner.family = nil
            profileArchive?[Owner.partner.rawValue] = partner
        }
    }

    mutating func reconcilePregnancyFuel(on today: Date) {
        guard owner == .partner else { return }
        migrateFuel(on: today)
        guard var plan = fuel else { return }
        let key = Day.key(today)
        if prenatalTraining && plan.normalGoals == nil {
            plan.normalGoals = plan.goal(on: today)
            plan.goals[key] = FuelGoals(waterOz: 2300 / FuelPlan.mlPerOz, protein: 71)
        } else if !prenatalTraining, let regular = plan.normalGoals {
            plan.goals[key] = regular
            plan.normalGoals = nil
        }
        fuel = plan
    }

    func prenatalWorkout(in index: Int, on date: Date) -> Workout {
        let original = workouts[index]
        let gentle = choice(date).prenatalGentle == true
        let trimester = family?.status(on: date)?.trimester ?? 1
        var adapted = original
        adapted.name = gentle ? "Gentle walk and mobility" : "Prenatal · " + original.name
        adapted.exercises = original.exercises.compactMap { exercise in
            var name = exercise.name
            if gentle { return nil }
            if ["Light chest press", "Chest-supported row"].contains(name) && (trimester >= 2 || name == "Light chest press") {
                name = name == "Light chest press" ? "Wall push-up" : "Wall slides"
            }
            if name == "Barbell back squat" || name == "Goblet box squat" ||
                (trimester == 3 && ["Goblet squat", "Bodyweight box squat", "Supported bird dog"].contains(name)) {
                name = name == "Supported bird dog" ? "Wall plank" : "Supported mini-squat"
            }
            guard BeginnerProgram.clips[name] != nil || name == "Easy walk or bike" else { return nil }
            var move = BeginnerProgram.move(name)
            move.id = exercise.id
            return move
        }
        if gentle || adapted.exercises.isEmpty {
            adapted.name = "Gentle walk and mobility"
            adapted.exercises = ["Easy walk or bike", "Supported weight shifts"].map { name in
                var move = BeginnerProgram.move(name)
                // Keep SwiftUI rows and log moves stable even if the owner edited the templates.
                move.id = name == "Easy walk or bike" ? gentleWalkID : gentleShiftsID
                return move
            }
        }
        return adapted
    }
}
