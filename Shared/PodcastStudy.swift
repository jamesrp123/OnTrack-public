import Foundation
import CryptoKit

/// Advance the study sequence when an episode ends so all of its listening ranges stay together.
struct PodcastStudy {
    enum Goal {
        case guideline, echo, trial, coverage
    }
    let goal: Goal
    let guideline: String?
    let sections: [String]
    let trials: [String]
    let echo: EchoBoardSession?
    let coverage: String
    let preferredShow: String
    let canSuggestCardioNerds: Bool
    let completedEpisodes: Int

    enum ListeningSlot: Equatable {
        case weekly, criticalCare, curbsiders, journalClub, guest
    }

    // Seeded draws keep Today, the widget and reminders in agreement until an episode is completed.
    private func draw(_ label: String, count: Int) -> Int {
        let seed = Data("OnTrack-podcasts/\(completedEpisodes / 5)/\(label)".utf8)
        let value = SHA256.hash(data: seed).prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return Int(value) % count
    }

    var listeningSlot: ListeningSlot {
        var slots: [ListeningSlot] = [.weekly, .criticalCare, .journalClub, .curbsiders]
        slots.insert(.guest, at: 1 + draw("guest position", count: slots.count))
        return slots[completedEpisodes % slots.count]
    }

    static func slot(for item: CatalogEpisode) -> ListeningSlot {
        if item.show == PodcastCatalog.cardioNerds { return .guest }
        if item.show == "Cardiology Trials" || PodcastCatalog.normalizedTitle(item).contains(" journal club ") { return .journalClub }
        switch item.show {
        case PodcastCatalog.weekly: return .weekly
        case "Critical Care Time": return .criticalCare
        case "The Curbsiders": return .curbsiders
        default: return .guest
        }
    }

    func pick(from ranked: [CatalogEpisode]) -> CatalogEpisode? {
        let allowed = canSuggestCardioNerds ? ranked : ranked.filter { $0.show != PodcastCatalog.cardioNerds }
        let slot = listeningSlot
        let candidates = allowed.filter { Self.slot(for: $0) == slot }
        guard let first = candidates.first else { return allowed.first ?? ranked.first }
        switch slot {
        case .weekly:
            return candidates.max { $0.published < $1.published }
        case .journalClub:
            let useTrialFeed = (completedEpisodes / 5).isMultiple(of: 2)
            return candidates.first { ($0.show == "Cardiology Trials") == useTrialFeed } ?? first
        case .guest:
            // Each show gets one entry in the draw. Its entry is its best available clinical match.
            var seen: Set<String> = []
            let bestByShow = candidates.filter { seen.insert($0.show).inserted }
            let betterMatches = bestByShow.filter { match($0).priority >= 2 }
            let pool = (betterMatches.isEmpty ? bestByShow : betterMatches).sorted { $0.show < $1.show }
            return pool[draw("guest show", count: pool.count)]
        default:
            return first
        }
    }

    static let domains = ["Heart failure", "Atrial fibrillation", "Valvular heart disease", "Chronic coronary disease",
        "Cardiomyopathy", "Syncope, bradycardia and VA", "Pulmonary vascular disease", "Critical care and hemodynamics",
        "Acute coronary syndromes", "Pericardial disease", "Adult congenital heart disease", "Aortic and vascular disease",
        "Hypertension", "Prevention and lipids", "Peripheral artery disease", "Supraventricular tachycardia",
        "Perioperative cardiology", "Cardiovascular-kidney-metabolic syndrome"]

    // Phrases are chapter-specific. General echo episodes are a separate fallback.
    static let echoTerms: [Int: [String]] = [
        36: ["bernoulli", "continuity equation", "doppler"], 1: ["ultrasound physics", "transducer", "instrumentation"],
        2: ["ultrasound physics", "physics of ultrasound"], 3: ["ultrasound artifact", "echo artifacts"], 4: ["m mode"],
        5: ["chamber quantification", "atrial volume"], 6: ["3d echo", "three dimensional echo"],
        7: ["tee", "transesophageal", "intraoperative echo"], 8: ["doppler", "hemodynamics"],
        9: ["strain imaging", "tissue doppler", "global longitudinal strain"], 10: ["contrast echo", "ultrasound enhancing"],
        11: ["ejection fraction", "systolic function"], 12: ["diastology", "diastolic dysfunction", "diastolic function"],
        13: ["stress echo", "stress echocardiography"], 14: ["dyssynchrony", "resynchronization"],
        15: ["aortic stenosis"], 16: ["aortic regurgitation", "aortic insufficiency"], 17: ["mitral regurgitation"],
        18: ["mitral stenosis"], 19: ["tricuspid regurgitation", "pulmonic stenosis"], 20: ["prosthetic valve", "prosthetic valves"],
        21: ["endocarditis"], 22: ["mitraclip", "teer", "tavr", "tavi"], 23: ["tricuspid intervention", "left atrial appendage closure", "septal reduction"],
        24: ["cardiomyopathy", "amyloidosis", "hcm"], 25: ["lvad", "heart transplantation", "mechanical circulatory support"],
        26: ["cardio oncology", "cardiac sarcoidosis"], 27: ["pericarditis", "pericardial", "tamponade"],
        28: ["aortic dissection", "aortic aneurysm", "aortopathy"], 29: ["atrial fibrillation", "afib"],
        30: ["pulmonary hypertension", "right ventricular", "rv failure"], 31: ["myxoma", "cardiac mass", "cardiac tumor"],
        32: ["atrial septal defect", "ventricular septal defect", "coarctation"], 33: ["tetralogy", "fontan", "transposition"],
        34: ["cardiac pocus", "focused cardiac ultrasound", "cardiac point of care ultrasound"], 35: ["ultrafast ultrasound", "ultrasound technology"]
    ].mapValues { $0.map(PodcastCatalog.words) }

    func match(_ item: CatalogEpisode) -> (priority: Int, reason: String) {
        let title = PodcastCatalog.normalizedTitle(item)
        let topics = item.topics
        if goal == .echo, let echo {
            if Self.echoTerms[echo.chapter]?.contains(where: title.contains) == true {
                return (6, "Echo chapter · " + echo.topic)
            }
            if topics.contains("Echocardiography") { return (5, "Echo boards · echocardiography review") }
        }
        if goal == .coverage, topics.contains(coverage) { return (6, "Board review · " + coverage) }
        if goal == .trial, trials.contains(where: title.contains) { return (6, "Landmark trial from your reading") }
        let isEvidence = item.show == "Cardiology Trials" || title.contains(" trial ") || title.contains(" journal club ")
        if let guideline, topics.contains(guideline) {
            if goal == .trial && isEvidence { return (5, "Trial evidence · " + guideline) }
            if goal == .guideline, sections.contains(where: title.contains) { return (6, "Guideline section · " + guideline) }
            return (4, "Guideline topic · " + guideline)
        }
        if goal == .trial && isEvidence { return (3, "Clinical trials · " + (topics.first ?? "cardiology")) }
        if topics.contains(coverage) { return (2, "Board review · " + coverage) }
        return (1, "Clinical review · " + (topics.first ?? "cardiology"))
    }
}

extension PlanState {
    func podcastStudy(on date: Date) -> PodcastStudy {
        let key = Day.key(date)
        let parts = (listeningDays ?? [:]).filter { $0.key < key && $0.value.finished && !PodcastCatalog.isCareer($0.value.title) }
        var finished: Set<String> = []
        var finishedCatalogDates: [String: String] = [:]
        for (day, part) in parts {
            finished.insert(part.catalogID ?? part.id)
            if let id = part.catalogID {
                finishedCatalogDates[id] = max(finishedCatalogDates[id] ?? "", day)
            }
        }
        for (day, id) in catalogLog ?? [:] where day < key {
            if let episode = episode(id), !PodcastCatalog.isCareer(episode.title) {
                finished.insert(id)
                finishedCatalogDates[id] = max(finishedCatalogDates[id] ?? "", day)
            }
        }
        let lastCardioNerds = finishedCatalogDates.filter { $0.key.hasPrefix(PodcastCatalog.cardioNerds + "/") }.values.max()
        let otherEpisodesSince = finishedCatalogDates.values.filter { $0 > (lastCardioNerds ?? "") }.count
        let readings = ankiReadings(on: date)
        let topic = readings.first(where: { $0.number != "trial" })?.topic ?? readings.first?.topic
        let heading = PodcastCatalog.words(readings.filter { $0.number != "trial" }.map(\.section).joined(separator: " "))
        let clinicalTerms = ["antiplatelet", "reperfusion", "aspirin", "revascularization", "invasive strategy",
            "troponin", "diagnosis", "classification", "overview", "assessment", "cardiogenic shock",
            "anticoagulation", "rate control", "rhythm control", "ablation", "diuresis", "stemi", "nstemi"]
        let sectionTerms = clinicalTerms.map(PodcastCatalog.words).filter(heading.contains)
        let trialNames = readings.filter { $0.number == "trial" }.compactMap {
            $0.section.components(separatedBy: " — ").last.map(PodcastCatalog.words)
        }
        let goals: [PodcastStudy.Goal] = [.guideline, .echo, .trial, .coverage]
        return PodcastStudy(goal: goals[finished.count % goals.count], guideline: topic, sections: sectionTerms, trials: trialNames,
            echo: echoSession(on: date, asOf: date), coverage: PodcastStudy.domains[(finished.count / goals.count) % PodcastStudy.domains.count],
            preferredShow: suggestedShow(date), canSuggestCardioNerds: otherEpisodesSince >= 4, completedEpisodes: finished.count)
    }
}
