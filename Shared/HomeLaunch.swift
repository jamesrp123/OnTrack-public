import Foundation

/// House apps on the Home tab. On Track only opens them (or, for Govee, controls lights
/// through Govee's public API); it never places orders or changes anything in those apps.
enum HomeTileKind: String, Codable, CaseIterable, Identifiable {
    case govee, tvRemote, spotify, smartRent, amazon
    var id: String { rawValue }

    var title: String {
        switch self {
        case .govee: return "Govee lights"
        case .tvRemote: return "TVs"
        case .spotify: return "Spotify on Alexa"
        case .smartRent: return "SmartRent"
        case .amazon: return "Amazon"
        }
    }

    var subtitle: String {
        switch self {
        case .govee: return "Lights by room"
        case .tvRemote: return "LG and Vizio remotes"
        case .spotify: return "Play and pick the Echo"
        case .smartRent: return "Thermostat"
        case .amazon: return "Buy Again"
        }
    }

    var symbol: String {
        switch self {
        case .govee: return "lightbulb.2.fill"
        case .tvRemote: return "appletvremote.gen4.fill"
        case .spotify: return "hifispeaker.fill"
        case .smartRent: return "thermometer.medium"
        case .amazon: return "cart.fill"
        }
    }

    /// The Shortcuts shortcut used when no URL is known for the app.
    var defaultShortcutName: String? {
        switch self {
        case .tvRemote: return "Open TV Remote"
        case .smartRent: return "Open SmartRent"
        case .govee: return "Open Govee"
        default: return nil
        }
    }
}

/// What the user set for a tile in the edit sheet. Both fields optional so older files decode.
struct HomeTileConfig: Codable, Equatable {
    var kind: HomeTileKind
    var customURL: String?
    var shortcutName: String?
}

/// Home tab settings (`home-v1.json` in the app group; per device, never mirrored between phones).
/// Every field is optional or lossy so older and newer files keep decoding.
struct HomeSettings: Codable, Equatable {
    var tiles: [HomeTileConfig] = []
    /// TVs on this phone's Wi-Fi. Nil until first edited; then the defaults are saved.
    var tvs: [TVEntry]?
    /// Room the widget's Lights button switches; nil means every light.
    var lightsRoom: String?
    /// The widget's Lights button follows the room found nearest by Bluetooth (default on).
    var lightsFollowNearest: Bool?
    /// Room the last Bluetooth scan found nearest, or the room last switched in the app.
    var nearestRoom: String?
    /// Bluetooth name the user matched by hand -> Govee device ID.
    var bluetoothMatches: [String: String]?
    /// Lights the last Bluetooth scan heard strongest (device IDs, nearest first, at most 4).
    var nearestLights: [String]?
    /// Scene names shown as buttons on the large widget (at most 3).
    var widgetScenes: [String]?
    /// Room the user put each light in (Govee device ID -> room), from Lights > Rooms.
    var roomAssignments: [String: String]?

    init(tiles: [HomeTileConfig] = [], tvs: [TVEntry]? = nil, lightsRoom: String? = nil) {
        self.tiles = tiles; self.tvs = tvs; self.lightsRoom = lightsRoom
    }

    var followsNearest: Bool { lightsFollowNearest ?? true }

    /// Room the widget's Lights button switches right now (nil = every light).
    var widgetLightsRoom: String? { followsNearest ? (nearestRoom ?? lightsRoom) : lightsRoom }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = (try? container.decode([HomeLossy<HomeTileConfig>].self, forKey: .tiles)) ?? []
        tiles = raw.compactMap(\.value)
        let rawTVs = try? container.decodeIfPresent([HomeLossy<TVEntry>].self, forKey: .tvs)
        tvs = rawTVs?.compactMap(\.value)
        lightsRoom = try? container.decodeIfPresent(String.self, forKey: .lightsRoom)
        lightsFollowNearest = try? container.decodeIfPresent(Bool.self, forKey: .lightsFollowNearest)
        nearestRoom = try? container.decodeIfPresent(String.self, forKey: .nearestRoom)
        bluetoothMatches = try? container.decodeIfPresent([String: String].self, forKey: .bluetoothMatches)
        nearestLights = try? container.decodeIfPresent([String].self, forKey: .nearestLights)
        widgetScenes = try? container.decodeIfPresent([String].self, forKey: .widgetScenes)
        roomAssignments = try? container.decodeIfPresent([String: String].self, forKey: .roomAssignments)
    }

    var tvList: [TVEntry] { tvs ?? TVEntry.defaults }

    func config(for kind: HomeTileKind) -> HomeTileConfig {
        tiles.first { $0.kind == kind } ?? HomeTileConfig(kind: kind)
    }

    mutating func set(_ config: HomeTileConfig) {
        let clean = HomeTileConfig(kind: config.kind,
                                   customURL: config.customURL.trimmedOrNil,
                                   shortcutName: config.shortcutName.trimmedOrNil)
        tiles.removeAll { $0.kind == config.kind }
        if clean.customURL != nil || clean.shortcutName != nil { tiles.append(clean) }
    }
}

/// One way to open an app, tried in order until one succeeds.
struct HomeLaunchStep: Equatable {
    enum Mode: Equatable {
        /// Open only if `canOpenURL` says an installed app handles the scheme.
        case ifInstalled
        /// Open only as a universal link into the app (no Safari).
        case universalLinkOnly
        /// Open normally (Safari, App Store, Shortcuts).
        case open
    }
    var url: URL
    var mode: Mode
}

enum HomeLaunch {
    static let spotifyAppStore = URL(string: "https://apps.apple.com/app/id324684580")!
    static let amazonBuyAgain = URL(string: "https://www.amazon.com/gp/buyagain")!

    /// Opening the Govee Home app itself (the widget's room name, James 2026-12-16). Govee publishes no URL
    /// scheme, so: the App URL set under Home > Edit > Govee, then that shortcut, then a shortcut named
    /// "Open Govee" (one "Open App: Govee Home" action in Shortcuts).
    static func goveeAppSteps(for config: HomeTileConfig) -> [HomeLaunchStep] {
        var steps: [HomeLaunchStep] = []
        if let text = config.customURL.trimmedOrNil, let url = URL(string: text), url.scheme != nil {
            steps.append(HomeLaunchStep(url: url, mode: .open))
        }
        let name = config.shortcutName.trimmedOrNil ?? HomeTileKind.govee.defaultShortcutName!
        if let url = shortcutURL(named: name) { steps.append(HomeLaunchStep(url: url, mode: .open)) }
        return steps
    }

    /// URL schemes On Track asks `canOpenURL` about; they must be listed in
    /// LSApplicationQueriesSchemes in Config/App-Info.plist.
    static let queriedSchemes = ["spotify", "shortcuts"]

    static func shortcutURL(named name: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "shortcuts"
        parts.host = "run-shortcut"
        parts.queryItems = [URLQueryItem(name: "name", value: name)]
        return parts.url
    }

    /// The order of attempts for a tile. A custom URL always comes first, then a custom
    /// shortcut, then the built-in route for that app.
    static func steps(for config: HomeTileConfig) -> [HomeLaunchStep] {
        var steps: [HomeLaunchStep] = []
        if let text = config.customURL.trimmedOrNil, let url = URL(string: text), url.scheme != nil {
            steps.append(HomeLaunchStep(url: url, mode: .open))
        }
        if let name = config.shortcutName.trimmedOrNil, let url = shortcutURL(named: name) {
            steps.append(HomeLaunchStep(url: url, mode: .open))
        }
        switch config.kind {
        case .govee:
            break // controlled inside On Track
        // TVs are controlled inside On Track; these steps are the "Open TV Remote app" fallback.
        case .spotify:
            steps.append(HomeLaunchStep(url: URL(string: "spotify:")!, mode: .ifInstalled))
            steps.append(HomeLaunchStep(url: spotifyAppStore, mode: .open))
        case .amazon:
            steps.append(HomeLaunchStep(url: amazonBuyAgain, mode: .universalLinkOnly))
            steps.append(HomeLaunchStep(url: amazonBuyAgain, mode: .open))
        case .tvRemote, .smartRent:
            if config.customURL.trimmedOrNil == nil, config.shortcutName.trimmedOrNil == nil,
               let name = config.kind.defaultShortcutName, let url = shortcutURL(named: name) {
                steps.append(HomeLaunchStep(url: url, mode: .open))
            }
        }
        return steps
    }
}

extension Optional where Wrapped == String {
    var trimmedOrNil: String? {
        guard let text = self?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}
