import Foundation

/// One-way twins sync, James → Partner (Shared/FamilyMirror.swift). James's phone keeps its copy in
/// Documents up to date; any phone that finds an inbox copy from the Mac applies it.
extension Store {
    private static var lastExport: Data?
    private static var lastInboxDate: Date?

    @MainActor
    func syncFamilyMirror() {
        let documents = URL.documentsDirectory
        if state.owner == .james, let family = state.family, let data = FamilyMirror(family).encoded(),
           data != Self.lastExport {
            do {
                try data.write(to: documents.appending(path: FamilyMirror.exportName), options: .atomic)
                Self.lastExport = data
            } catch { saveError = "Couldn’t share the twins section: " + error.localizedDescription }
        }
        let inbox = documents.appending(path: FamilyMirror.inboxName)
        guard state.owner != .james,
              let modified = (try? inbox.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
              modified != Self.lastInboxDate else { return }
        Self.lastInboxDate = modified
        guard let data = try? Data(contentsOf: inbox),
              let incoming = try? JSONDecoder().decode(FamilyMirror.self, from: data), incoming.version == 1 else { return }
        var probe = state.family ?? FamilyPregnancy()
        guard probe.applyMirror(incoming) else { return }
        edit { state in
            if state.family == nil { state.family = FamilyPregnancy() }
            state.family?.applyMirror(incoming)
        }
    }
}
