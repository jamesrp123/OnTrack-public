import Foundation
import Security

/// Home tab files in the app group, so the widget can read them. Per device; never synced.
enum HomeStore {
    static func url(_ name: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?.appendingPathComponent(name)
    }

    static func loadSettings() -> HomeSettings {
        guard let url = url("home-v1.json"), let data = try? Data(contentsOf: url) else { return HomeSettings() }
        return (try? JSONDecoder().decode(HomeSettings.self, from: data)) ?? HomeSettings()
    }

    static func saveSettings(_ settings: HomeSettings) {
        guard let url = url("home-v1.json"), let data = try? JSONEncoder().encode(settings) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func loadLights() -> GoveeCache {
        guard let url = url("home-govee-cache-v1.json"), let data = try? Data(contentsOf: url) else { return GoveeCache() }
        return (try? JSONDecoder().decode(GoveeCache.self, from: data)) ?? GoveeCache()
    }

    static func saveLights(_ cache: GoveeCache) {
        guard let url = url("home-govee-cache-v1.json"), let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// The last device list and on/off states seen, so the widget can toggle without listing devices.
struct GoveeCache: Codable, Equatable {
    var devices: [GoveeDevice] = []
    var power: [String: Bool] = [:]
    var updated: Date?
    /// Scenes per light (fetched in the app), so the widget can apply a scene by name.
    var scenes: [String: [GoveeScene]]?

    func devices(in room: String?, assigned: [String: String] = HomeStore.loadSettings().roomAssignments ?? [:]) -> [GoveeDevice] {
        guard let room else { return devices }
        return devices.filter { Govee.room(of: $0, assigned: assigned).room == room }
    }

    /// The lights the widget acts on: the nearest lights from the last Bluetooth scan while "Follow the
    /// nearest room" is on, else the widget room (nil = every light). Title says which.
    func widgetTargets(_ settings: HomeSettings) -> (title: String, devices: [GoveeDevice]) {
        let assigned = settings.roomAssignments ?? [:]
        if settings.followsNearest {
            // A real room is steadier than single lights: control the whole nearest room.
            if let room = settings.nearestRoom, room != Govee.otherRoom {
                let inRoom = devices(in: room, assigned: assigned).filter(Govee.isLight)
                if !inRoom.isEmpty { return ("\(room) · nearest", inRoom) }
            }
            if let ids = settings.nearestLights, !ids.isEmpty {
                let near = ids.compactMap { id in devices.first { $0.device == id } }.filter(Govee.isLight)
                if !near.isEmpty { return ("Nearest lights", near) }
            }
        }
        let room = settings.lightsRoom
        return (room.map { "\($0)" } ?? "All lights", devices(in: room, assigned: assigned).filter(Govee.isLight))
    }

    /// Scene names offered for the widget: every scene name known for any light, most common first.
    var sceneNames: [String] {
        var count: [String: Int] = [:]
        for list in (scenes ?? [:]).values { for name in Set(list.map(\.name)) { count[name, default: 0] += 1 } }
        return count.keys.sorted { (count[$0]!, $1) > (count[$1]!, $0) }
    }

    /// Scenes shown on the large widget: the user's picks, or until they pick, three chosen for them from
    /// the scenes the target lights share (preferring everyday ones such as Reading and Candlelight).
    func widgetScenes(_ settings: HomeSettings, for devices: [GoveeDevice]) -> [String] {
        let lists = devices.compactMap { scenes?[$0.device] }.filter { !$0.isEmpty }
        func available(_ name: String) -> Bool { lists.contains { $0.contains { $0.name == name } } }
        if let picked = settings.widgetScenes { return picked.filter(available).prefix(3).map { $0 } }
        var count: [String: Int] = [:]
        for list in lists { for name in Set(list.map(\.name)) { count[name, default: 0] += 1 } }
        let names = count.keys.sorted { (count[$0]!, $1) > (count[$1]!, $0) }
        let liked = GoveeCache.preferredScenes.compactMap { want in names.first { $0.caseInsensitiveCompare(want) == .orderedSame } }
        return Array((liked + names.filter { !liked.contains($0) }).prefix(3))
    }

    static let preferredScenes = ["Reading", "Candlelight", "Sunset", "Movie", "Relax", "Sleep", "Night", "Romantic", "Warm"]

    /// Any light in the room on (by the last known state).
    func anyOn(in room: String?) -> Bool { devices(in: room).contains { power[$0.device] == true } }
}

/// Secrets (Govee key, Spotify tokens, TV pairings) in the Keychain on this device.
/// The app group doubles as the keychain access group so the widget can read them; no extra
/// entitlement is needed. If that group is refused, the app's own default group is used.
enum HomeKeychain {
    static let service = "com.jamesplumb.ontrack.home"

    static let goveeKey = "govee.apiKey"
    static let spotifyClientID = "spotify.clientID"
    static let spotifyTokens = "spotify.tokens"

    private static func query(_ account: String, group: Bool) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        if group { q[kSecAttrAccessGroup as String] = appGroupID }
        return q
    }

    static func data(_ account: String) -> Data? {
        for group in [true, false] {
            var q = query(account, group: group)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data { return data }
        }
        return nil
    }

    static func string(_ account: String) -> String? { data(account).map { String(decoding: $0, as: UTF8.self) } }

    @discardableResult
    static func set(_ data: Data?, for account: String) -> Bool {
        for group in [true, false] { SecItemDelete(query(account, group: group) as CFDictionary) }
        guard let data else { return true }
        for group in [true, false] {
            var q = query(account, group: group)
            q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let status = SecItemAdd(q as CFDictionary, nil)
            if status == errSecSuccess { return true }
            if status != errSecMissingEntitlement { return false }
        }
        return false
    }

    @discardableResult
    static func set(_ text: String?, for account: String) -> Bool {
        set(text.trimmedOrNil.map { Data($0.utf8) }, for: account)
    }
}
