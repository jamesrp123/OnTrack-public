import Foundation

/// James's twins section, mirrored one way to Partner's phone through the Mac.
/// James's phone writes `exportName` to its Documents folder; `Tools/auto_deliver.py` copies it into
/// each other phone's Documents as `inboxName`; that phone applies whatever James changed since the
/// last copy it took, so her own edits to anything James has not touched since are kept.
/// Scan files, Mac reads and key views still come straight from the Mac.
struct FamilyMirror: Codable, Equatable {
    static let exportName = "ontrack-family-v1.json"
    static let inboxName = "ontrack-family-inbox-v1.json"

    var version = 1
    var due: String?
    var babies: Int?
    var chorionicity: String?
    /// JSON of the prenatal to-do list ([PrenatalEntry]).
    var entries: Data?
    var reads: [String: String] = [:]
    var keyScans: [String: String] = [:]
    var timelineEdits: [String: Data] = [:]
    /// Per scan (by content hash): its note, and whether it is left out of the time-lapse.
    var scanNotes: [String: String] = [:]
    var scanInVideo: [String: Bool] = [:]

    init() {}

    init(_ family: FamilyPregnancy) {
        due = family.due
        babies = family.babies
        chorionicity = family.chorionicity
        entries = try? Self.encoder.encode(family.entries)
        reads = family.reads ?? [:]
        keyScans = family.keyScans ?? [:]
        timelineEdits = family.timelineEdits ?? [:]
        for scan in family.scans ?? [] {
            if let note = scan.note, !note.isEmpty { scanNotes[scan.id] = note }
            if let inVideo = scan.inVideo { scanInVideo[scan.id] = inVideo }
        }
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    func encoded() -> Data? { try? Self.encoder.encode(self) }
}

extension FamilyPregnancy {
    /// Applies what changed in James's copy since the last one taken (`mirrored`). Map entries are
    /// merged key by key; a key or view for a scan this phone has not received yet waits for a later
    /// copy. Returns whether anything changed, including the record of what was taken.
    @discardableResult
    mutating func applyMirror(_ incoming: FamilyMirror) -> Bool {
        let before = mirrored
        var last = mirrored ?? FamilyMirror()
        var changed = false
        if incoming.due != last.due {
            if due != incoming.due, incoming.due != nil { due = incoming.due; changed = true }
            last.due = incoming.due
        }
        if incoming.babies != last.babies {
            if babies != incoming.babies, incoming.babies != nil { babies = incoming.babies; changed = true }
            last.babies = incoming.babies
        }
        if incoming.chorionicity != last.chorionicity {
            if chorionicity != incoming.chorionicity, incoming.chorionicity != nil { chorionicity = incoming.chorionicity; changed = true }
            last.chorionicity = incoming.chorionicity
        }
        if incoming.entries != last.entries, let data = incoming.entries,
           let list = try? JSONDecoder().decode([PrenatalEntry].self, from: data) {
            entries = list
            last.entries = data
            changed = true
        }
        for (date, text) in incoming.reads where last.reads[date] != text {
            if reads?[date] != text {
                if reads == nil { reads = [:] }
                reads?[date] = text
                changed = true
            }
            last.reads[date] = text
        }
        for (key, bytes) in incoming.timelineEdits where last.timelineEdits[key] != bytes {
            if timelineEdits?[key] != bytes {
                if timelineEdits == nil { timelineEdits = [:] }
                timelineEdits?[key] = bytes
                changed = true
            }
            last.timelineEdits[key] = bytes
        }
        let ids = Set((scans ?? []).map(\.id))
        for (date, id) in incoming.keyScans where last.keyScans[date] != id && ids.contains(id) {
            if keyScans?[date] != id {
                if keyScans == nil { keyScans = [:] }
                keyScans?[date] = id
                changed = true
            }
            last.keyScans[date] = id
        }
        for (id, note) in incoming.scanNotes where last.scanNotes[id] != note {
            guard let index = scans?.firstIndex(where: { $0.id == id }) else { continue }
            if scans?[index].note != note { scans?[index].note = note; changed = true }
            last.scanNotes[id] = note
        }
        for (id, inVideo) in incoming.scanInVideo where last.scanInVideo[id] != inVideo {
            guard let index = scans?.firstIndex(where: { $0.id == id }) else { continue }
            if scans?[index].inVideo != inVideo { scans?[index].inVideo = inVideo; changed = true }
            last.scanInVideo[id] = inVideo
        }
        mirrored = last
        return changed || before != last
    }
}
