import Foundation

@main struct EmailChecks {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = EmailTaskStore(directory: root)
        let card = EmailTaskCard(messageId: "abcdef1234567890", threadId: "abcdef0000000000", subject: "Synthetic task", from: "Test", summary: "Test", kind: "action", reviewedAt: "2026-12-01T12:00:00Z")
        store.packet = EmailTaskPacket(version: 1, account: "you@example.edu", cards: [card], summaries: [], feedback: [], updatedAt: card.reviewedAt)
        store.record("importance", "important", for: card)
        store.record("status", "done", for: card)
        precondition(store.error == nil)
        precondition(store.value("importance", for: card) == "important")
        precondition(store.value("status", for: card) == "done")
        let second = EmailTaskStore(directory: root)
        second.packet = store.packet
        second.reload()
        precondition(second.value("status", for: card) == "done")
        var newer = card
        newer.messageId = "abcdef1234567891"
        precondition(second.value("status", for: newer) == "todo")
        precondition(second.value("importance", for: newer) == "important")
        second.record("importance", "notImportant", for: card)
        store.reload()
        precondition(store.value("importance", for: card) == "notImportant")
        let attrs = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(EmailTaskStore.feedbackName).path)
        precondition((attrs[.posixPermissions] as? Int) == 0o600)
        precondition(card.gmailURL?.host == "mail.google.com")
        print("Native feedback checkoffs, reopen, priority, private readback: passed")
    }
}
