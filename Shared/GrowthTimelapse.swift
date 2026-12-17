import Foundation

/// Day-by-day plan for the growth time-lapse. Every calendar day from the first scan to the last gets the same
/// screen time, so sparse scans keep an even pace. A scan day shows that scan; the days between two scans either
/// cross-fade from the earlier scan to the later one or hold the earlier scan.
enum GrowthTimelapse {
    enum Pacing: String, CaseIterable, Identifiable {
        case blend, hold
        var id: String { rawValue }
        var title: String { self == .blend ? "Fade between scans" : "Hold each scan" }
    }

    struct Step: Equatable {
        /// yyyy-MM-dd
        let key: String
        /// Scan shown underneath.
        let from: String
        /// Scan faded in on top, if any.
        let to: String?
        /// Opacity of `to` at the start and end of the day, 0...1.
        let mixStart: Double
        let mixEnd: Double
        let isScanDay: Bool
    }

    /// One scan per day, oldest first. The day's starred key view wins; otherwise an image wins over a clip and the latest added wins.
    static func keyframes(_ family: FamilyPregnancy) -> [PregnancyScan] {
        var byDay: [String: PregnancyScan] = [:]
        for scan in family.scans ?? [] where scan.inVideo != false && FamilyPregnancy.date(scan.date) != nil {
            if let kept = byDay[scan.date], !kept.video, scan.video { continue }
            byDay[scan.date] = scan
        }
        // A starred key view beats the default pick.
        for (date, id) in family.keyScans ?? [:] {
            if let scan = family.scans?.first(where: { $0.id == id && $0.date == date }) { byDay[date] = scan }
        }
        return byDay.values.sorted { $0.date < $1.date }
    }

    static func days(_ family: FamilyPregnancy, pacing: Pacing) -> [Step] {
        let frames = keyframes(family)
        guard let first = frames.first else { return [] }
        var result = [Step(key: first.date, from: first.id, to: nil, mixStart: 0, mixEnd: 0, isScanDay: true)]
        for (earlier, later) in zip(frames, frames.dropFirst()) {
            guard let start = FamilyPregnancy.date(earlier.date), let end = FamilyPregnancy.date(later.date),
                  let gap = Day.cal.dateComponents([.day], from: start, to: end).day, gap > 0 else { continue }
            for k in 1..<gap {
                let key = Day.key(Day.add(k, to: start))
                if pacing == .hold {
                    result.append(Step(key: key, from: earlier.id, to: nil, mixStart: 0, mixEnd: 0, isScanDay: false))
                } else {
                    let steps = Double(gap - 1)
                    result.append(Step(key: key, from: earlier.id, to: later.id,
                                      mixStart: Double(k - 1) / steps, mixEnd: Double(k) / steps, isScanDay: false))
                }
            }
            result.append(Step(key: later.date, from: later.id, to: nil, mixStart: 0, mixEnd: 0, isScanDay: true))
        }
        return result
    }

    /// Frames each day gets at `fps` for a speed of `daysPerSecond`; at least one.
    static func framesPerDay(fps: Int, daysPerSecond: Double) -> Int {
        max(1, Int((Double(fps) / max(daysPerSecond, 0.1)).rounded()))
    }
}
