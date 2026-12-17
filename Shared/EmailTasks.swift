import SwiftUI
import Combine
import Darwin
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Reviewed administrative summaries only. This store never opens Gmail or sends messages.
struct EmailTaskPacket: Codable {
    var version: Int
    var account: String
    var cards: [EmailTaskCard]
    var summaries: [EmailTaskSummary]
    var feedback: [EmailTaskFeedback]
    var updatedAt: String
}
struct EmailTaskCard: Codable, Identifiable {
    var messageId: String
    var threadId: String
    var subject: String
    var from: String
    var summary: String
    var kind: String
    var reviewedAt: String
    var draft: EmailProposedDraft?
    var actionURL: String?
    var actionTitle: String?
    var id: String { messageId }
    var gmailURL: URL? {
        guard messageId.allSatisfy({ $0.isHexDigit }), !messageId.isEmpty else { return nil }
        let user = PersonalConfig.emailAccount.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return URL(string: "https://mail.google.com/mail/u/?authuser=" + user + "#all/" + messageId)
    }
}
struct EmailProposedDraft: Codable {
    var to: String
    var cc: String
    var subject: String
    var body: String
}
struct EmailTaskSummary: Codable, Identifiable {
    var id: String
    var title: String
    var text: String
    var at: String
    var coverage: String
}
struct EmailTaskFeedback: Codable, Identifiable {
    var id: String
    var messageId: String
    var threadId: String
    var field: String
    var value: String
    var at: String
    var origin: String
}
private struct EmailFeedbackPacket: Codable {
    var version = 1
    var account = PersonalConfig.emailAccount
    var events: [EmailTaskFeedback] = []
}

@MainActor final class EmailTaskStore: ObservableObject {
    @Published var packet: EmailTaskPacket?
    @Published var error: String?
    @Published private var local: [EmailTaskFeedback] = []
    private let storageDirectory: URL
    init(directory: URL? = nil) { storageDirectory = directory ?? Self.directory }
    static let snapshotName = "ontrack-email-v1.json"
    static let feedbackName = "ontrack-email-feedback-v1.json"

    static var directory: URL {
        #if os(macOS)
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "33U62D4LL2.ontrack.mac")!
        #else
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #endif
    }

    func reload() {
        do {
            let url = storageDirectory.appendingPathComponent(Self.snapshotName)
            if FileManager.default.fileExists(atPath: url.path) {
                let data = try Data(contentsOf: url)
                guard data.count <= 2_000_000 else { throw CocoaError(.fileReadCorruptFile) }
                let value = try JSONDecoder().decode(EmailTaskPacket.self, from: data)
                guard value.version == 1, value.account == PersonalConfig.emailAccount else { throw CocoaError(.fileReadCorruptFile) }
                packet = value
            }
            let feedbackURL = storageDirectory.appendingPathComponent(Self.feedbackName)
            if let data = try? Data(contentsOf: feedbackURL) {
                let feedback = try JSONDecoder().decode(EmailFeedbackPacket.self, from: data)
                guard feedback.version == 1, feedback.account == PersonalConfig.emailAccount else { throw CocoaError(.fileReadCorruptFile) }
                local = feedback.events
            }
        } catch { self.error = error.localizedDescription }
    }

    func value(_ field: String, for card: EmailTaskCard) -> String {
        let events = (packet?.feedback ?? []) + local
        return events.filter { $0.threadId == card.threadId && $0.field == field && (field != "status" || $0.messageId == card.messageId) }
            .max { ($0.at, $0.id) < ($1.at, $1.id) }?.value ?? (field == "status" ? (card.kind == "waiting" ? "waiting" : card.kind == "reference" ? "reference" : "todo") : "default")
    }

    func record(_ field: String, _ value: String, for card: EmailTaskCard) {
        guard (field == "status" && ["todo", "waiting", "done"].contains(value)) ||
                (field == "importance" && ["important", "notImportant", "default"].contains(value)) else { return }
        do {
            let url = storageDirectory.appendingPathComponent(Self.feedbackName)
            let fd = open(url.appendingPathExtension("lock").path, O_CREAT | O_RDWR, 0o600)
            guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
            defer { close(fd) }
            guard flock(fd, LOCK_EX) == 0 else { throw CocoaError(.fileWriteUnknown) }
            var feedback = EmailFeedbackPacket()
            if let data = try? Data(contentsOf: url) {
                feedback = try JSONDecoder().decode(EmailFeedbackPacket.self, from: data)
                guard feedback.account == PersonalConfig.emailAccount, feedback.version == 1 else { throw CocoaError(.fileReadCorruptFile) }
            }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            feedback.events.append(EmailTaskFeedback(id: UUID().uuidString, messageId: card.messageId, threadId: card.threadId,
                field: field, value: value, at: formatter.string(from: Date()), origin: "james-ontrack"))
            feedback.events = Array(feedback.events.suffix(4000))
            let data = try JSONEncoder().encode(feedback)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            local = feedback.events
        } catch { self.error = error.localizedDescription }
    }
}

struct EmailTasksView: View {
    @StateObject private var email = EmailTaskStore()
    @State private var filter = "Open"
    private let refresh = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
    private var cards: [EmailTaskCard] {
        // A substantive update is still visible as a new card; keep one latest card per thread.
        var seen = Set<String>()
        return (email.packet?.cards ?? []).sorted { $0.reviewedAt > $1.reviewedAt }.filter { seen.insert($0.threadId).inserted }
            .filter { card in
                let status = email.value("status", for: card)
                switch filter {
                case "Done": return status == "done"
                case "Waiting": return status == "waiting"
                case "All": return true
                default: return status == "todo" && email.value("importance", for: card) != "notImportant"
                }
            }.sorted { a, b in
                let ap = email.value("importance", for: a) == "important" ? 0 : a.kind == "urgent" ? 1 : 2
                let bp = email.value("importance", for: b) == "important" ? 0 : b.kind == "urgent" ? 1 : 2
                return ap == bp ? a.reviewedAt > b.reviewedAt : ap < bp
            }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Email").font(.largeTitle.bold())
                    Text("Work · James only").foregroundStyle(.secondary)
                    if let latest = email.packet?.summaries.first {
                        GroupBox {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(latest.title).font(.headline)
                                Text("Reviewed " + displayDate(latest.at)).font(.caption).foregroundStyle(.secondary)
                                DisclosureGroup("Read the review") {
                                    Text(latest.text).textSelection(.enabled)
                                    DisclosureGroup("Coverage") {
                                        Text(latest.coverage).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Text("Mark what matters to you. Your choices stay with the thread and guide later reviews.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Picker("Show", selection: $filter) {
                        ForEach(["Open", "Waiting", "Done", "All"], id: \.self) { Text($0).tag($0) }
                    }.pickerStyle(.segmented)
                    if cards.isEmpty {
                        ContentUnavailableView(email.packet == nil ? "Waiting for email review" : "No items in this view",
                            systemImage: "tray", description: Text(email.packet == nil ? "The Mac delivers reviewed email tasks when connected." : "Choose All to see reference items and your other choices."))
                    }
                    ForEach(cards) { card in
                        GroupBox {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(card.subject).font(.headline)
                                Text(card.from).font(.caption).foregroundStyle(.secondary)
                                Text(card.summary).textSelection(.enabled)
                                Text("Reviewed " + displayDate(card.reviewedAt)).font(.caption).foregroundStyle(.secondary)
                                if let draft = card.draft {
                                    DisclosureGroup("Proposed reply") {
                                        VStack(alignment: .leading, spacing: 8) {
                                            Text("To: " + draft.to).font(.caption)
                                            if !draft.cc.isEmpty { Text("Cc: " + draft.cc).font(.caption) }
                                            Text(draft.subject).font(.subheadline.bold())
                                            Text(draft.body).textSelection(.enabled)
                                            Button("Copy reply") {
                                                #if os(macOS)
                                                NSPasteboard.general.clearContents()
                                                NSPasteboard.general.setString(draft.body, forType: .string)
                                                #else
                                                UIPasteboard.general.string = draft.body
                                                #endif
                                            }
                                            Text("Proposed only · awaiting your approval to send").font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                if let action = card.actionURL, let url = URL(string: action),
                                   url.scheme == "https", url.query == nil, url.fragment == nil,
                                   ["accountsetup.tgh.org", "link.tgh.org"].contains(url.host ?? "") {
                                    Link(card.actionTitle ?? "Open task", destination: url).buttonStyle(.borderedProminent)
                                }
                                HStack {
                                    if let url = card.gmailURL { Link(destination: url) { Label("Open email", systemImage: "envelope.open") } }
                                    Spacer()
                                    Menu {
                                        Button("To do") { email.record("status", "todo", for: card) }
                                        Button("Waiting") { email.record("status", "waiting", for: card) }
                                        Button("Done") { email.record("status", "done", for: card) }
                                    } label: {
                                        Label(email.value("status", for: card) == "done" ? "Done" : email.value("status", for: card) == "waiting" ? "Waiting" : "To do", systemImage: "checkmark.circle")
                                    }
                                }
                                HStack {
                                    Button { email.record("importance", "important", for: card) } label: {
                                        Label("Important", systemImage: email.value("importance", for: card) == "important" ? "star.fill" : "star")
                                    }.tint(email.value("importance", for: card) == "important" ? .orange : .accentColor)
                                    Button { email.record("importance", "notImportant", for: card) } label: { Text("Not important") }
                                    if email.value("importance", for: card) != "default" {
                                        Button("Reset") { email.record("importance", "default", for: card) }
                                    }
                                }.buttonStyle(.bordered)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.padding().frame(maxWidth: 820)
                    .frame(maxWidth: .infinity)
            }
            .task { email.reload() }
            .onReceive(refresh) { _ in email.reload() }
            .alert("Email tasks could not update", isPresented: Binding(get: { email.error != nil }, set: { if !$0 { email.error = nil } })) {
                Button("OK") { email.error = nil }
            } message: { Text(email.error ?? "") }
        }
    }
    private func displayDate(_ value: String) -> String {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = format.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        return date?.formatted(date: .abbreviated, time: .shortened) ?? value
    }
}
