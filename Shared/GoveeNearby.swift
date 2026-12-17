import Foundation

// Which Govee room is nearest, from the lights' own Bluetooth advertising. Pure logic only (the
// scanner is App/GoveeNearbyScanner.swift) so tests can cover it.
// Govee lights advertise names like "ihoment_H6199_8A3F", "Govee_H6008_1C2D", "GBK_H6127_00AB" or
// "Minger_H6001_ABCD": a brand prefix, the model (SKU) and the last two bytes of the Bluetooth
// address. The Govee cloud device ID ("AB:CD:EF:12:34:56:8A:3F") usually ends with the same two
// bytes, so SKU plus those bytes identifies the light. Anything ambiguous or unknown is left for
// the user to match by hand (HomeSettings.bluetoothMatches).

/// One light heard over Bluetooth during a scan.
struct GoveeHeard: Equatable, Identifiable {
    var name: String
    var rssi: Int
    var id: String { name }
}

enum GoveeNearby {
    /// (sku, last-two-bytes hex) from a Govee Bluetooth name, or nil when it is not one. Handles
    /// "ihoment_H6199_8A3F", "Govee_H6008_1C2D", "GVH6076_8A3F", "GVH60761C2D" and "H6076_8A3F".
    static func parse(_ name: String) -> (sku: String, tail: String)? {
        let upper = name.uppercased().trimmingCharacters(in: .whitespaces)
        let pattern = #"(?:^|[_ ]|^GV|^GBK_?|^IHOMENT_?)(H[0-9A-Z]{4,5}?)[_ ]?([0-9A-F]{4})$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: upper, range: NSRange(upper.startIndex..., in: upper)),
              let skuRange = Range(m.range(at: 1), in: upper), let tailRange = Range(m.range(at: 2), in: upper) else { return nil }
        return (String(upper[skuRange]), String(upper[tailRange]))
    }

    /// Brand prefixes Govee uses in Bluetooth names, for names that do not parse but can be matched by hand.
    static func looksLikeGovee(_ name: String) -> Bool {
        let lower = name.lowercased()
        return ["govee", "ihoment", "gbk_", "minger", "gvh"].contains { lower.hasPrefix($0) }
    }

    /// The device a Bluetooth name belongs to: a hand match first, then SKU plus address tail when
    /// exactly one light fits.
    static func match(_ name: String, devices: [GoveeDevice], manual: [String: String] = [:]) -> GoveeDevice? {
        if let id = manual[name] { return devices.first { $0.device == id } }
        guard let (sku, tail) = parse(name) else { return nil }
        let sameModel = devices.filter { $0.sku.uppercased() == sku }
        let hits = sameModel.filter { $0.device.uppercased().filter(\.isHexDigit).hasSuffix(tail) }
        if hits.count == 1 { return hits[0] }
        // Some models put other bytes in the cloud ID; a model James has only one of still matches.
        return hits.isEmpty && sameModel.count == 1 ? sameModel[0] : nil
    }

    /// Strongest signal per device. Lights heard several times keep their best reading.
    static func signals(_ heard: [GoveeHeard], devices: [GoveeDevice], manual: [String: String] = [:]) -> [String: Int] {
        var out: [String: Int] = [:]
        for h in heard {
            guard let device = match(h.name, devices: devices, manual: manual) else { continue }
            out[device.device] = max(out[device.device] ?? Int.min, h.rssi)
        }
        return out
    }

    /// The room holding the strongest light, or nil when no heard light is matched.
    /// Readings weaker than -95 dBm are ignored as noise.
    static func nearestRoom(_ signals: [String: Int], rooms: [GoveeRoom]) -> String? {
        var best: (room: String, rssi: Int)?
        for room in rooms {
            for device in room.devices {
                guard let rssi = signals[device.device], rssi > -95, rssi < 0 else { continue }
                if best == nil || rssi > best!.rssi { best = (room.name, rssi) }
            }
        }
        return best?.room
    }

    /// The nearest lights: the strongest heard light and any within `spread` dB of it, strongest first,
    /// at most `limit`. Readings weaker than -95 dBm are ignored.
    static func nearestLights(_ signals: [String: Int], limit: Int = 4, spread: Int = 12) -> [String] {
        let usable = signals.filter { $0.value > -95 && $0.value < 0 }
        guard let best = usable.values.max() else { return [] }
        return usable.filter { $0.value >= best - spread }
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .prefix(limit).map(\.key)
    }

    /// Rooms with the nearest one first; the rest keep their usual order.
    static func ordered(_ rooms: [GoveeRoom], nearest: String?) -> [GoveeRoom] {
        guard let nearest, let i = rooms.firstIndex(where: { $0.name == nearest }) else { return rooms }
        var out = rooms
        out.insert(out.remove(at: i), at: 0)
        return out
    }
}
