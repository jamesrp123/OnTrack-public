import Foundation
import UserNotifications

enum Reminders {
    static func enable(_ done: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
            DispatchQueue.main.async { done(ok) }
        }
    }

    /// One evening reminder per day for the coming week, naming what is still open.
    static func requests(_ s: PlanState, now: Date) -> [UNNotificationRequest] {
        guard s.remindersOn else { return [] }
        var requests: [UNNotificationRequest] = []
        for offset in 0..<7 {
            let day = Day.add(offset, to: now)
            let open = s.remaining(on: day)
            guard !open.isEmpty else { continue }
            var c = Day.cal.dateComponents([.year, .month, .day], from: day)
            c.calendar = Day.cal
            c.hour = s.reminderHour
            c.minute = s.reminderMinute
            guard let fire = Day.cal.date(from: c), fire > now else { continue }
            let content = UNMutableNotificationContent()
            content.title = offset == 0 ? "Still open today" : "Planned today"
            content.body = open.map(\.short).joined(separator: ", ")
            content.sound = .default
            requests.append(UNNotificationRequest(identifier: "day-\(Day.key(day))", content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: c, repeats: false)))
        }
        return requests
    }

    // Acquire on a dispatch queue so competing app/extension refreshes never block
    // the Swift concurrency executor while notification-center calls are suspended.
    static func refresh() async throws {
        let url = try Persistence.fileURL()
        let fd: Int32 = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result { try Persistence.lock(url.appendingPathExtension("reminders.lock")) })
            }
        }
        defer { close(fd) }
        let desired = requests(try Persistence.read(url), now: Date())
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let ids = Set(desired.map(\.identifier))
        let obsolete = pending.map(\.identifier).filter { $0.hasPrefix("day-") && !ids.contains($0) }
        if !obsolete.isEmpty { center.removePendingNotificationRequests(withIdentifiers: obsolete) }
        for request in desired {
            let old = pending.first { $0.identifier == request.identifier }
            if old?.content.body == request.content.body, old?.content.title == request.content.title,
               (old?.trigger as? UNCalendarNotificationTrigger)?.dateComponents ==
                (request.trigger as? UNCalendarNotificationTrigger)?.dateComponents { continue }
            try await center.add(request)
        }
    }
}
