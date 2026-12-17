import Foundation

/// Private, per-household values kept out of the public repository and loaded at runtime.
///
/// Source: `Personal.config` (JSON) bundled from `Shared/` when present. That file is gitignored here; the
/// owner keeps the real one in the private repository and copies it in with `Tools/link_personal.sh`.
/// Without it every value is nil and the app runs with generic defaults (profile "Partner", no seeded
/// pregnancy, no hosted timeline link, placeholder email account). See `Personal.example.config`.
struct PersonalConfig: Decodable, Sendable {
    /// Name of the second profile. It is also that profile's saved key, so set it to the name existing
    /// saved data uses or that data will not load.
    var partnerName: String?
    /// Due date (yyyy-MM-dd) seeded once per device into the family plan, and the number of babies.
    var familyDue: String?
    var familyBabies: Int?
    /// A done first-heartbeats milestone seeded once per device for twins.
    var firstHeartbeats: Milestone?
    /// Hosted copy of the family timeline, opened by "View original".
    var timelineURL: String?
    /// The only email account the Email tab accepts.
    var emailAccount: String?

    struct Milestone: Decodable, Sendable {
        var date: String
        var note: String?
    }

    static let shared: PersonalConfig = load()

    static var partnerName: String { shared.partnerName ?? "Partner" }
    static var emailAccount: String { shared.emailAccount ?? "you@example.edu" }

    static func load() -> PersonalConfig {
        guard let url = Bundle.main.url(forResource: "Personal", withExtension: "config"),
              let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(PersonalConfig.self, from: data) else { return PersonalConfig() }
        return config
    }
}
