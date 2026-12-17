import Foundation

// Govee Developer API v2 (https://developer.govee.com, checked 2026-12-15):
//   GET  /router/api/v1/user/devices   -> {code, message, data: [{sku, device, deviceName, type, capabilities}]}
//   POST /router/api/v1/device/control {requestId, payload: {sku, device, capability: {type, instance, value}}}
//   POST /router/api/v1/device/state   {requestId, payload: {sku, device}} -> payload.capabilities[].state.value
// Header Govee-API-Key. 10,000 requests a day per account; HTTP 429 when exceeded.
// Pure logic only (no networking) so the app, widget and tests share it.

/// Any JSON value, for fields whose type depends on the capability.
enum HomeJSON: Codable, Equatable {
    case null, bool(Bool), number(Double), string(String), array([HomeJSON]), object([String: HomeJSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([HomeJSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: HomeJSON].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    var int: Int? {
        switch self {
        case .number(let v): return Int(v)
        case .bool(let v): return v ? 1 : 0
        case .string(let s): return Int(s)
        default: return nil
        }
    }

    var bool: Bool? {
        switch self {
        case .bool(let v): return v
        case .number(let v): return v != 0
        case .string(let s): return ["true", "1", "on"].contains(s.lowercased()) ? true : (["false", "0", "off"].contains(s.lowercased()) ? false : nil)
        default: return nil
        }
    }

    var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let v): return v == v.rounded() ? String(Int(v)) : String(v)
        default: return nil
        }
    }

    subscript(key: String) -> HomeJSON? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    var array: [HomeJSON]? {
        if case .array(let a) = self { return a }
        return nil
    }
}

struct GoveeRange: Codable, Equatable {
    var min: Int
    var max: Int
}

struct GoveeCapability: Codable, Equatable {
    var type: String
    var instance: String
    var range: GoveeRange?

    private enum CodingKeys: String, CodingKey { case type, instance, parameters }
    private enum ParameterKeys: String, CodingKey { case range }

    init(type: String, instance: String, range: GoveeRange? = nil) {
        self.type = type; self.instance = instance; self.range = range
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decode(String.self, forKey: .type)
        instance = try c.decode(String.self, forKey: .instance)
        // parameters differ by capability (ENUM options, STRUCT fields...); only a flat range matters here.
        let p = try? c.nestedContainer(keyedBy: ParameterKeys.self, forKey: .parameters)
        range = (try? p?.decodeIfPresent(GoveeRange.self, forKey: .range)) ?? nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type, forKey: .type)
        try c.encode(instance, forKey: .instance)
        if let range {
            var p = c.nestedContainer(keyedBy: ParameterKeys.self, forKey: .parameters)
            try p.encode(range, forKey: .range)
        }
    }
}

struct GoveeDevice: Codable, Equatable, Identifiable {
    var sku: String
    var device: String
    var deviceName: String?
    var type: String?
    var capabilities: [GoveeCapability]

    var id: String { device }
    var name: String { deviceName.trimmedOrNil ?? sku }

    private enum CodingKeys: String, CodingKey { case sku, device, deviceName, type, capabilities }

    init(sku: String, device: String, deviceName: String?, type: String? = "devices.types.light", capabilities: [GoveeCapability]) {
        self.sku = sku; self.device = device; self.deviceName = deviceName; self.type = type; self.capabilities = capabilities
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sku = try c.decode(String.self, forKey: .sku)
        device = try c.decode(String.self, forKey: .device)
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName)
        type = try c.decodeIfPresent(String.self, forKey: .type)
        // One odd capability must not drop the device.
        let raw = (try? c.decode([HomeLossy<GoveeCapability>].self, forKey: .capabilities)) ?? []
        capabilities = raw.compactMap(\.value)
    }

    func capability(_ instance: String) -> GoveeCapability? { capabilities.first { $0.instance == instance } }
    var canSwitch: Bool { capability(Govee.powerSwitch) != nil }
    var brightnessRange: ClosedRange<Int>? {
        guard let cap = capability(Govee.brightness) else { return nil }
        let r = cap.range ?? GoveeRange(min: 1, max: 100)
        return r.min <= r.max ? r.min...r.max : nil
    }
    var canColor: Bool { capability(Govee.colorRgb) != nil }
}

/// Decodes an element or yields nil, so one bad entry does not fail a whole array.
struct HomeLossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

/// A Govee light scene (dynamic "lightScene" or DIY "diyScene"); `value` is sent back unchanged to apply it.
struct GoveeScene: Codable, Equatable, Hashable, Identifiable {
    var name: String
    var type: String
    var instance: String
    var value: HomeJSON
    var id: String { instance + ":" + name }
    func hash(into h: inout Hasher) { h.combine(id) }
}

struct GoveeDeviceState: Equatable {
    var online: Bool?
    var power: Bool?
    var brightness: Int?
    var color: Int?
}

struct GoveeRoom: Equatable, Identifiable {
    var name: String
    var devices: [GoveeDevice]
    var id: String { name }
}

struct GoveeColor: Equatable, Identifiable {
    var name: String
    var rgb: Int
    var id: String { name }
    var red: Double { Double((rgb >> 16) & 0xFF) / 255 }
    var green: Double { Double((rgb >> 8) & 0xFF) / 255 }
    var blue: Double { Double(rgb & 0xFF) / 255 }
}

enum GoveeError: Error, Equatable {
    case noKey, badKey, rateLimited, offline, server(String)

    var message: String {
        switch self {
        case .noKey: return "Add your Govee API key to control the lights."
        case .badKey: return "Govee did not accept the API key. Check it in Govee settings."
        case .rateLimited: return "Govee's daily limit was reached (10,000 requests). Try again later, or use the Govee app for now."
        case .offline: return "No internet connection. The lights are controlled through Govee's cloud."
        case .server(let text): return text.isEmpty ? "Govee did not complete the request." : "Govee: \(text)"
        }
    }
}

enum Govee {
    static let base = URL(string: "https://openapi.api.govee.com/router/api/v1/")!
    static let powerSwitch = "powerSwitch"
    static let brightness = "brightness"
    static let colorRgb = "colorRgb"

    /// Room prefixes from the device names, in display order. Longest match wins.
    static let roomPrefixes: [(prefix: String, room: String)] = [
        ("BDR", "Bedroom"), ("Kitchen", "Kitchen"), ("Living", "Living room"), ("Office", "Office"),
        ("Table lamp", "Table lamp"), ("Floor lamp", "Floor lamp"),
    ]
    static let otherRoom = "Other"

    static let presets: [GoveeColor] = [
        GoveeColor(name: "Warm", rgb: 0xFFB46B), GoveeColor(name: "White", rgb: 0xFFFFFF),
        GoveeColor(name: "Red", rgb: 0xFF2A1A), GoveeColor(name: "Orange", rgb: 0xFF7A00),
        GoveeColor(name: "Green", rgb: 0x2ECC40), GoveeColor(name: "Blue", rgb: 0x1E64FF),
        GoveeColor(name: "Purple", rgb: 0x9B30FF),
    ]

    static func room(for name: String) -> (room: String, short: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let lower = trimmed.lowercased()
        for entry in roomPrefixes.sorted(by: { $0.prefix.count > $1.prefix.count })
        where lower.hasPrefix(entry.prefix.lowercased()) {
            var rest = String(trimmed.dropFirst(entry.prefix.count))
            rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: " -_:·").union(.whitespaces))
            // "Living" must not swallow "Livingstone"; require a word break after the prefix.
            if let next = trimmed.dropFirst(entry.prefix.count).first, next.isLetter, next.isLowercase { continue }
            return (entry.room, rest.isEmpty ? trimmed : rest)
        }
        return (otherRoom, trimmed)
    }

    /// Rooms a light can be put in (Lights > Rooms), in display order.
    static let roomChoices = ["Living room", "Bedroom", "Kitchen", "Office", "Nursery", "Dining room", "Bathroom", "Hallway", otherRoom]

    /// James's rooms as set in the Govee Home app (screen recording, 2026-12-15). Govee's API does not
    /// return rooms, so these are the defaults; Lights > Rooms overrides them per phone. Keys are lowercased.
    static let homeRooms: [String: String] = [
        "lantern floor lamp": "Living room", "rgbwic string lights": "Living room", "circular smart plug": "Living room",
        "big backlight": "Living room", "star light projector": "Living room",
        "floor lamp plant": "Office", "floor lamp window": "Office", "lamp plant": "Office", "lamp window": "Office",
        "wall sconces": "Office", "uplighter floor lamp": "Office", "smart tower fan 2": "Office",
        "air purifier 2 pro": "Office", "tobas lights": "Office",
        "tv backlight bedroom": "Bedroom",
    ]

    /// Room presets On Track runs itself (no Govee scene needed). Each step names a light (lowercased,
    /// as in the Govee app) and what to do. Every other light in the preset's room (one added later, or
    /// moved there in Lights > Rooms) gets `rest`, so the whole room changes together (James, 2026-12-17).
    /// Plugs, fans and purifiers are only touched when named.
    struct Preset: Equatable {
        enum Step: Equatable {
            case on, off, color(Int, brightness: Int)
            /// The light's own Govee app scene, first name it has from the list; else the fallback step.
            indirect case scene([String], else: Step)
        }
        var name: String
        var symbol: String
        var room: String
        var steps: [String: Step]
        /// What any light in `room` that `steps` does not name does.
        var rest: Step? = nil
    }

    static let roomPresets: [Preset] = {
        let warm = 0xFFB46B, amber = 0xFF8A3D, cool = 0xF2F6FF, blue = 0x3A1F9E, violet = 0x6B2BFF
        let office = ["floor lamp plant", "floor lamp window", "lamp plant", "lamp window", "wall sconces", "uplighter floor lamp"]
        func all(_ names: [String], _ step: Preset.Step) -> [String: Preset.Step] {
            Dictionary(uniqueKeysWithValues: names.map { ($0, step) })
        }
        let calm: Preset.Step = .scene(["Forest", "Ocean", "Aurora"], else: .color(0x2FB58A, brightness: 35))
        let wake: Preset.Step = .scene(["Sunrise", "Morning", "Spring"], else: .color(0xFFE2B0, brightness: 70))
        let reading: Preset.Step = .scene(["Reading", "Study"], else: .color(0xFFE9C8, brightness: 85))
        let rainy: Preset.Step = .scene(["Rainy", "Rain", "Cloudy", "Snowing"], else: .color(0x8FA8C8, brightness: 30))
        // Campfire (James, 2026-12-17: "a nature/campfire type one"): low flickering firelight with
        // forest green and stars. Each light tries Govee's fire/forest scenes, else a fire or forest colour.
        let ember = 0xFF6A1F, forest = 0x2F8F4E
        let fire: Preset.Step = .scene(["Campfire", "Bonfire", "Fireplace", "Fire", "Candlelight"], else: .color(ember, brightness: 30))
        let woods: Preset.Step = .scene(["Forest", "Firefly", "Fireflies", "Jungle"], else: .color(forest, brightness: 20))
        let glow: Preset.Step = .color(ember, brightness: 25)
        let campfireLiving = Preset(name: "Campfire", symbol: "tent.fill", room: "Living room", steps: [
            "star light projector": .scene(["Starry Sky", "Galaxy", "Night"], else: .on),
            "lantern floor lamp": fire,
            "big backlight": .scene(["Campfire", "Bonfire", "Fire", "Fireplace"], else: .color(ember, brightness: 35)),
            "rgbwic string lights": .scene(["Firefly", "Fireflies", "Forest", "Campfire"], else: .color(forest, brightness: 20)),
        ], rest: glow)
        let campfireOffice = Preset(name: "Campfire", symbol: "tent.fill", room: "Office", steps: [
            "floor lamp plant": fire, "floor lamp window": fire,
            "lamp plant": woods, "lamp window": woods, "uplighter floor lamp": woods,
            "wall sconces": .color(ember, brightness: 15), "tobas lights": .on,
        ], rest: glow)
        let campfireBedroom = Preset(name: "Campfire", symbol: "tent.fill", room: "Bedroom",
                                     steps: ["tv backlight bedroom": fire], rest: glow)
        return [
            // Living room (James, 2026-12-15). Night first: it was his first ask.
            Preset(name: "Night", symbol: "moon.stars.fill", room: "Living room", steps: [
                "star light projector": .scene(["Starry Sky", "Galaxy", "Night", "Starry Night", "Aurora"], else: .on),
                "lantern floor lamp": .color(amber, brightness: 8),
                "big backlight": .scene(["Night", "Starry Sky", "Moonlight", "Aurora", "Ocean"], else: .color(blue, brightness: 12)),
                "rgbwic string lights": .scene(["Firefly", "Starry Sky", "Night", "Meteor"], else: .color(violet, brightness: 10)),
            ], rest: .color(amber, brightness: 8)),
            Preset(name: "Movie", symbol: "film.fill", room: "Living room", steps: [
                "star light projector": .off,
                "lantern floor lamp": .off,
                "big backlight": .scene(["Movie", "Cinema", "Theater"], else: .color(blue, brightness: 15)),
                "rgbwic string lights": .color(amber, brightness: 5),
            ], rest: .off),
            Preset(name: "Relax", symbol: "cup.and.saucer.fill", room: "Living room", steps: [
                "star light projector": .off,
                "lantern floor lamp": .color(warm, brightness: 45),
                "big backlight": .scene(["Candlelight", "Sunset", "Warm"], else: .color(amber, brightness: 30)),
                "rgbwic string lights": .scene(["Candlelight", "Fireplace", "Warm"], else: .color(warm, brightness: 30)),
            ], rest: .color(warm, brightness: 40)),
            campfireLiving,
            Preset(name: "Party", symbol: "party.popper.fill", room: "Living room", steps: [
                "star light projector": .scene(["Party", "Galaxy", "Aurora"], else: .on),
                "lantern floor lamp": .scene(["Party", "Rainbow", "Dynamic"], else: .color(0xFF2BD6, brightness: 70)),
                "big backlight": .scene(["Party", "Rainbow", "Dynamic", "Disco"], else: .color(violet, brightness: 80)),
                "rgbwic string lights": .scene(["Party", "Rainbow", "Carnival", "Christmas"], else: .color(0x2BC4FF, brightness: 80)),
            ], rest: .scene(["Party", "Rainbow", "Dynamic"], else: .color(violet, brightness: 70))),
            // Office (James, 2026-12-15). The fan and air purifier are never touched.
            Preset(name: "Focus", symbol: "brain.head.profile", room: "Office",
                   steps: all(office, .color(cool, brightness: 100)).merging(["tobas lights": .on]) { a, _ in a },
                   rest: .color(cool, brightness: 100)),
            Preset(name: "Evening", symbol: "sunset.fill", room: "Office",
                   steps: all(office, .color(warm, brightness: 45)).merging(["tobas lights": .on]) { a, _ in a },
                   rest: .color(warm, brightness: 45)),
            Preset(name: "Night", symbol: "moon.stars.fill", room: "Office", steps: [
                "floor lamp plant": .scene(["Night", "Moonlight"], else: .color(amber, brightness: 10)),
                "floor lamp window": .scene(["Night", "Moonlight"], else: .color(amber, brightness: 10)),
                "lamp plant": .color(amber, brightness: 8), "lamp window": .color(amber, brightness: 8),
                "wall sconces": .off, "uplighter floor lamp": .off, "tobas lights": .off,
            ], rest: .off),
            campfireOffice,
            Preset(name: "Calm", symbol: "leaf.fill", room: "Office",
                   steps: all(office, calm), rest: calm),
            // More sets built from Govee's own scenes (James, 2026-12-16: "several more pre made scenes ...
            // that seems like it'd go together"). Each light tries the names in order, else the colour.
            Preset(name: "Cozy", symbol: "flame.fill", room: "Living room", steps: [
                "star light projector": .off,
                "lantern floor lamp": .scene(["Candlelight", "Fireplace", "Warm"], else: .color(amber, brightness: 30)),
                "big backlight": .scene(["Fireplace", "Fire", "Candlelight"], else: .color(0xFF5A1F, brightness: 25)),
                "rgbwic string lights": .scene(["Fireplace", "Fire", "Candlelight", "Firefly"], else: .color(amber, brightness: 25)),
            ], rest: .color(amber, brightness: 30)),
            Preset(name: "Aurora", symbol: "sparkles", room: "Living room", steps: [
                "star light projector": .scene(["Aurora", "Galaxy", "Starry Sky"], else: .on),
                "lantern floor lamp": .color(0x2FB58A, brightness: 20),
                "big backlight": .scene(["Aurora", "Northern Lights", "Ocean"], else: .color(0x1FB5A8, brightness: 35)),
                "rgbwic string lights": .scene(["Aurora", "Northern Lights", "Starry Sky"], else: .color(violet, brightness: 30)),
            ], rest: .color(0x2FB58A, brightness: 20)),
            Preset(name: "Sunset", symbol: "sun.horizon.fill", room: "Living room", steps: [
                "star light projector": .off,
                "lantern floor lamp": .scene(["Sunset", "Sunset Glow"], else: .color(0xFF7A3D, brightness: 40)),
                "big backlight": .scene(["Sunset Glow", "Sunset", "Dusk"], else: .color(0xFF4F6B, brightness: 40)),
                "rgbwic string lights": .scene(["Sunset", "Sunset Glow", "Autumn"], else: .color(0xFF9A3D, brightness: 35)),
            ], rest: .color(0xFF7A3D, brightness: 40)),
            Preset(name: "Ocean", symbol: "water.waves", room: "Living room", steps: [
                "star light projector": .scene(["Ocean", "Aurora"], else: .on),
                "lantern floor lamp": .color(0x2B8CFF, brightness: 25),
                "big backlight": .scene(["Ocean", "Waterfall", "Deep Sea"], else: .color(0x1F5AFF, brightness: 35)),
                "rgbwic string lights": .scene(["Ocean", "Waterfall", "Snowing"], else: .color(0x2BC4FF, brightness: 30)),
            ], rest: .color(0x2B8CFF, brightness: 25)),
            Preset(name: "Wake up", symbol: "sunrise.fill", room: "Office", steps: all(office, wake), rest: wake),
            Preset(name: "Reading", symbol: "book.fill", room: "Office",
                   steps: all(office, reading).merging(["tobas lights": .on]) { a, _ in a }, rest: reading),
            Preset(name: "Video call", symbol: "video.fill", room: "Office",
                   steps: all(["floor lamp plant", "floor lamp window", "lamp plant", "lamp window"], .color(0xFFF2E0, brightness: 90))
                       .merging(["wall sconces": .color(warm, brightness: 40), "uplighter floor lamp": .color(0xFFF2E0, brightness: 70)]) { a, _ in a },
                   rest: .color(warm, brightness: 40)),
            Preset(name: "Rainy day", symbol: "cloud.rain.fill", room: "Office", steps: all(office, rainy), rest: rainy),
            // Bedroom (TV Backlight bedroom).
            Preset(name: "Wind down", symbol: "bed.double.fill", room: "Bedroom",
                   steps: ["tv backlight bedroom": .scene(["Candlelight", "Sunset", "Sleep"], else: .color(amber, brightness: 10))],
                   rest: .color(amber, brightness: 10)),
            Preset(name: "Movie", symbol: "film.fill", room: "Bedroom",
                   steps: ["tv backlight bedroom": .scene(["Movie", "Cinema", "Theater"], else: .color(blue, brightness: 15))], rest: .off),
            Preset(name: "Sleep", symbol: "moon.zzz.fill", room: "Bedroom", steps: ["tv backlight bedroom": .off], rest: .off),
            campfireBedroom,
        ]
    }()

    static func presets(for room: String?) -> [Preset] { roomPresets.filter { $0.room == room } }

    /// What a preset does to one light: its named step, else `rest` when the light is in the preset's room
    /// (plugs, fans and purifiers only when named), else nothing.
    static func step(for device: GoveeDevice, in preset: Preset, assigned: [String: String] = [:]) -> Preset.Step? {
        if let named = preset.steps[device.name.trimmingCharacters(in: .whitespaces).lowercased()] { return named }
        guard let rest = preset.rest, isLight(device), !isPlug(device),
              room(of: device, assigned: assigned).room == preset.room else { return nil }
        return rest
    }

    /// The commands a preset sends, per light it finds. `scenes` are each light's cached Govee scenes;
    /// `assigned` are the rooms set in Lights > Rooms.
    static func commands(_ preset: Preset, devices: [GoveeDevice], scenes: [String: [GoveeScene]] = [:],
                         assigned: [String: String] = [:]) -> [(GoveeDevice, [Command])] {
        devices.compactMap { device in
            guard let step = step(for: device, in: preset, assigned: assigned) else { return nil }
            return (device, commands(step, device: device, scenes: scenes[device.device] ?? []))
        }
    }

    static func commands(_ step: Preset.Step, device: GoveeDevice, scenes: [GoveeScene]) -> [Command] {
        switch step {
        case .on: return [.power(true)]
        case .off: return [.power(false)]
        case .color(let rgb, let b):
            var list: [Command] = [.power(true)]
            if device.canColor { list.append(.color(rgb)) }
            if let r = device.brightnessRange { list.append(.brightness(level(b, in: r))) }
            return list
        case .scene(let names, let fallback):
            for name in names {
                if let scene = scenes.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                    return [.power(true), .scene(scene)]
                }
            }
            return commands(fallback, device: device, scenes: [])
        }
    }

    /// Lights in a preset that use Govee scenes (their scene lists are loaded before it runs).
    static func needsScenes(_ preset: Preset, devices: [GoveeDevice], assigned: [String: String] = [:]) -> [GoveeDevice] {
        devices.filter { device in
            if case .scene? = step(for: device, in: preset, assigned: assigned) { return true }
            return false
        }
    }

    /// Devices that are not lights (fans, purifiers…) are left out of room and widget light controls.
    static func isLight(_ device: GoveeDevice) -> Bool {
        let type = device.type ?? ""
        return !["air_purifier", "fan", "heater", "humidifier", "dehumidifier", "kettle", "thermometer", "sensor"]
            .contains { type.contains($0) }
    }

    /// Smart plugs (what they power is unknown, so presets switch them only when named).
    static func isPlug(_ device: GoveeDevice) -> Bool {
        (device.type ?? "").contains("socket") || device.name.lowercased().contains("plug")
    }

    /// A room guessed from words in the name when it has no room prefix (TV and backlights go to the
    /// living room). Nil when nothing fits.
    static func guessRoom(_ name: String) -> String? {
        let lower = name.lowercased()
        let rules: [([String], String)] = [
            (["bdr", "bed", "master", "primary"], "Bedroom"),
            (["kitchen", "cabinet", "pantry"], "Kitchen"),
            (["office", "desk", "monitor"], "Office"),
            (["nursery", "baby", "crib"], "Nursery"),
            (["dining", "table lamp"], "Dining room"),
            (["bath", "vanity", "mirror"], "Bathroom"),
            (["hall", "entry", "stair"], "Hallway"),
            (["living", "tv", "backlight", "couch", "sofa", "floor lamp", "plant", "tower"], "Living room"),
        ]
        for (words, room) in rules where words.contains(where: { lower.contains($0) }) { return room }
        return nil
    }

    /// The room a light is in: the one the user set, else its name prefix (Kitchen…, BDR…), else a guess
    /// from its name, else Other. `guessed` says the room was not set by the user or a prefix.
    static func room(of device: GoveeDevice, assigned: [String: String]) -> (room: String, short: String, guessed: Bool) {
        let named = room(for: device.name)
        if let set = assigned[device.device] { return (set, named.room == otherRoom ? device.name : named.short, false) }
        if let home = homeRooms[device.name.trimmingCharacters(in: .whitespaces).lowercased()] { return (home, device.name, false) }
        if named.room != otherRoom, named.room != "Table lamp", named.room != "Floor lamp" { return (named.room, named.short, false) }
        if let guess = guessRoom(device.name) { return (guess, device.name, true) }
        return (otherRoom, device.name, false)
    }

    /// Devices grouped by room (set, prefix or guessed), in `roomChoices` order with any other room names
    /// after them and Other last; devices sorted by name.
    static func rooms(_ devices: [GoveeDevice], assigned: [String: String] = [:]) -> [GoveeRoom] {
        var buckets: [String: [GoveeDevice]] = [:]
        for device in devices { buckets[room(of: device, assigned: assigned).room, default: []].append(device) }
        let known = roomChoices.filter { $0 != otherRoom }
        let order = known + buckets.keys.filter { !known.contains($0) && $0 != otherRoom }.sorted() + [otherRoom]
        return order.compactMap { name in
            guard let list = buckets[name], !list.isEmpty else { return nil }
            return GoveeRoom(name: name, devices: list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }
    }

    /// `percent` (0-100) of a light's brightness range, at least its minimum.
    static func level(_ percent: Int, in range: ClosedRange<Int>) -> Int {
        let p = max(0, min(100, percent))
        return range.lowerBound + Int((Double(range.upperBound - range.lowerBound) * Double(p) / 100).rounded())
    }

    static func rgb(red: Int, green: Int, blue: Int) -> Int {
        (max(0, min(255, red)) << 16) | (max(0, min(255, green)) << 8) | max(0, min(255, blue))
    }

    // MARK: requests

    static func request(path: String, method: String, key: String, body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "Govee-API-Key")
        request.httpBody = body
        request.timeoutInterval = 15
        return request
    }

    static func devicesRequest(key: String) -> URLRequest { request(path: "user/devices", method: "GET", key: key) }

    static func stateRequest(_ device: GoveeDevice, key: String, requestId: String = UUID().uuidString) -> URLRequest {
        let body: HomeJSON = .object(["requestId": .string(requestId),
                                      "payload": .object(["sku": .string(device.sku), "device": .string(device.device)])])
        return request(path: "device/state", method: "POST", key: key, body: try? JSONEncoder().encode(body))
    }

    enum Command: Equatable {
        case power(Bool), brightness(Int), color(Int), scene(GoveeScene)
    }

    static func controlRequest(_ device: GoveeDevice, _ command: Command, key: String, requestId: String = UUID().uuidString) -> URLRequest {
        let type: String, instance: String, value: HomeJSON
        switch command {
        case .power(let on): type = "devices.capabilities.on_off"; instance = powerSwitch; value = .number(on ? 1 : 0)
        case .brightness(let level):
            type = "devices.capabilities.range"; instance = brightness
            let r = device.brightnessRange ?? 1...100
            value = .number(Double(min(max(level, r.lowerBound), r.upperBound)))
        case .color(let rgb):
            type = "devices.capabilities.color_setting"; instance = colorRgb; value = .number(Double(max(0, min(0xFFFFFF, rgb))))
        case .scene(let scene): type = scene.type; instance = scene.instance; value = scene.value
        }
        let body: HomeJSON = .object([
            "requestId": .string(requestId),
            "payload": .object([
                "sku": .string(device.sku), "device": .string(device.device),
                "capability": .object(["type": .string(type), "instance": .string(instance), "value": value]),
            ]),
        ])
        return request(path: "device/control", method: "POST", key: key, body: try? JSONEncoder().encode(body))
    }

    /// Dynamic scenes ("Get Dynamic Scene", POST device/scenes). DIY scenes use device/diy-scenes.
    static func scenesRequest(_ device: GoveeDevice, diy: Bool = false, key: String, requestId: String = UUID().uuidString) -> URLRequest {
        let body: HomeJSON = .object(["requestId": .string(requestId),
                                      "payload": .object(["sku": .string(device.sku), "device": .string(device.device)])])
        return request(path: diy ? "device/diy-scenes" : "device/scenes", method: "POST", key: key, body: try? JSONEncoder().encode(body))
    }

    /// Scene options from a capabilities array (a scenes reply's payload, or a device's own list).
    static func scenes(in capabilities: [HomeJSON]) -> [GoveeScene] {
        var out: [GoveeScene] = []
        for cap in capabilities {
            guard let type = cap["type"]?.string, type.hasSuffix("dynamic_scene") || type.hasSuffix("diy_scene"),
                  let instance = cap["instance"]?.string else { continue }
            for option in cap["parameters"]?["options"]?.array ?? [] {
                guard let name = option["name"]?.string, let value = option["value"] else { continue }
                out.append(GoveeScene(name: name, type: type, instance: instance, value: value))
            }
        }
        return out
    }

    static func decodeScenes(_ data: Data) -> [GoveeScene] {
        guard let json = try? JSONDecoder().decode(HomeJSON.self, from: data) else { return [] }
        return scenes(in: json["payload"]?["capabilities"]?.array ?? [])
    }

    // MARK: responses

    /// Maps an HTTP status and the body's own `code` to an error, or nil when it succeeded.
    static func error(status: Int, body: Data) -> GoveeError? {
        if status == 429 { return .rateLimited }
        if status == 401 || status == 403 { return .badKey }
        let json = try? JSONDecoder().decode(HomeJSON.self, from: body)
        let code = json?["code"]?.int ?? status
        let text = json?["message"]?.string ?? json?["msg"]?.string ?? ""
        if code == 429 { return .rateLimited }
        if code == 401 || code == 403 { return .badKey }
        if !(200..<300).contains(status) || code != 200 { return .server(text.isEmpty ? "error \(code)" : text) }
        return nil
    }

    static func decodeDevices(_ data: Data) throws -> [GoveeDevice] {
        struct Response: Decodable { var data: [HomeLossy<GoveeDevice>]? }
        let devices = try JSONDecoder().decode(Response.self, from: data).data?.compactMap(\.value) ?? []
        // Only devices that can at least be switched belong on the lights screen.
        return devices.filter(\.canSwitch)
    }

    static func decodeState(_ data: Data) throws -> GoveeDeviceState {
        let json = try JSONDecoder().decode(HomeJSON.self, from: data)
        var state = GoveeDeviceState()
        for cap in json["payload"]?["capabilities"]?.array ?? [] {
            let value = cap["state"]?["value"]
            switch cap["instance"]?.string {
            case "online": state.online = value?.bool
            case powerSwitch: state.power = value?.bool
            case brightness: state.brightness = value?.int
            case colorRgb: state.color = value?.int
            default: break
            }
        }
        return state
    }
}
