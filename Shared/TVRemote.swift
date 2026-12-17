import Foundation

// Message building and parsing for the two TVs. Networking lives in App/TVRemoteClients.swift.
//
// LG webOS (SSAP): JSON over a WebSocket at wss://<ip>:3001 (self-signed LG certificate), older
// firmware ws://<ip>:3000. "register" with the pairing manifest (Shared/lg-webos-pairing.json, the
// standard manifest from the MIT-licensed lgtv2 project); the TV shows an accept prompt, then sends
// {"type":"registered","payload":{"client-key":...}}. Buttons go over a second socket from
// ssap://com.webos.service.networkinput/getPointerInputSocket as "type:button\nname:UP\n\n".
//
// Vizio SmartCast: HTTPS REST on port 7345 (older firmware 9000), self-signed certificate.
// PUT /pairing/start -> PIN on the TV -> PUT /pairing/pair -> AUTH_TOKEN, sent as header AUTH.
// Keys: PUT /key_command/ {"KEYLIST":[{"CODESET":c,"CODE":k,"ACTION":"KEYPRESS"}]} (codes from pyvizio).

enum TVBrand: String, Codable, CaseIterable, Identifiable {
    case lg, vizio
    var id: String { rawValue }
    var label: String { self == .lg ? "LG webOS" : "Vizio SmartCast" }
}

struct TVEntry: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var brand: TVBrand
    var host: String
    /// Wi-Fi MAC address, for Wake-on-LAN (LG power on). Optional.
    var mac: String?

    static let defaults: [TVEntry] = [
        TVEntry(id: "living-lg", name: "Living room LG", brand: .lg, host: ""),
        TVEntry(id: "primary-vizio", name: "Primary Bedroom (Vizio)", brand: .vizio, host: ""),
    ]

    /// The host as typed, without a scheme, path or port.
    var cleanHost: String? {
        var text = host.trimmingCharacters(in: .whitespacesAndNewlines)
        for scheme in ["https://", "http://", "wss://", "ws://"] where text.lowercased().hasPrefix(scheme) {
            text = String(text.dropFirst(scheme.count))
        }
        if let slash = text.firstIndex(of: "/") { text = String(text[..<slash]) }
        if let colon = text.firstIndex(of: ":"), text.filter({ $0 == ":" }).count == 1 { text = String(text[..<colon]) }
        return text.isEmpty ? nil : text
    }

    /// Keychain account for the pairing secret (LG client-key or Vizio auth token).
    var secretAccount: String { "tv.\(brand.rawValue).\(id)" }
}

enum TVKey: String, CaseIterable {
    case up, down, left, right, ok, back, home, volumeUp, volumeDown, mute, powerOff, powerOn
    case play, pause, rewind, fastForward
    /// Subtitles / closed captions on-off (the remote's CC key; the TV toggles, neither TV reports the state).
    case captions
}

/// The scrub slider: how many Left/Right presses a drag stands for. Most TV video players skip about
/// 10 s per press while their progress bar is showing. -1...1 maps to up to `maxSteps` presses either way,
/// on a curve so a small drag still nudges a few presses and a full drag goes about 10 minutes (James,
/// 2026-12-16: "more sensitive").
enum TVScrub {
    static let maxSteps = 60
    static let secondsPerStep = 10
    static let curve = 1.4
    static func steps(_ value: Double) -> Int {
        let v = max(-1, min(1, value))
        let s = (pow(abs(v), curve) * Double(maxSteps)).rounded()
        return v < 0 ? -Int(s) : Int(s)
    }
    static func label(_ value: Double) -> String {
        let s = steps(value) * secondsPerStep
        guard s != 0 else { return "Drag to skip" }
        return (s < 0 ? "Back " : "Ahead ") + String(format: "%d:%02d", abs(s) / 60, abs(s) % 60)
    }
}

struct TVInput: Equatable, Identifiable, Hashable {
    /// LG: input or app id. Vizio: the input NAME ("HDMI-1").
    var id: String
    var label: String
    var isApp = false
}

enum LGWebOS {
    static let securePort = 3001
    static let plainPort = 3000

    static func urls(host: String) -> [URL] {
        [URL(string: "wss://\(host):\(securePort)"), URL(string: "ws://\(host):\(plainPort)")].compactMap { $0 }
    }

    /// The register message. `manifest` is the decoded pairing JSON; `unsigned` drops the signed
    /// block for firmware that reports "blacklisted certificate detected".
    static func registerMessage(pairing: HomeJSON, clientKey: String?, unsigned: Bool = false, id: String = "register_0") -> String {
        guard case .object(var payload) = pairing else { return "" }
        if unsigned, case .object(var manifest)? = payload["manifest"] {
            manifest["signed"] = nil
            manifest["appVersion"] = .string("1.0")
            if case .array(var perms)? = manifest["permissions"] {
                for p in ["CONTROL_INPUT_TEXT", "CONTROL_MOUSE_AND_KEYBOARD"] where !perms.contains(.string(p)) { perms.append(.string(p)) }
                manifest["permissions"] = .array(perms)
            }
            payload["manifest"] = .object(manifest)
        }
        if let clientKey, !clientKey.isEmpty { payload["client-key"] = .string(clientKey) }
        return encode(.object(["type": .string("register"), "id": .string(id), "payload": .object(payload)]))
    }

    static func request(_ uri: String, payload: [String: HomeJSON]? = nil, id: String) -> String {
        var message: [String: HomeJSON] = ["type": .string("request"), "id": .string(id), "uri": .string(uri)]
        if let payload { message["payload"] = .object(payload) }
        return encode(.object(message))
    }

    static let turnOff = "ssap://system/turnOff"
    static let volumeUp = "ssap://audio/volumeUp"
    static let volumeDown = "ssap://audio/volumeDown"
    static let setMute = "ssap://audio/setMute"
    static let audioStatus = "ssap://audio/getStatus"
    static let inputs = "ssap://tv/getExternalInputList"
    static let switchInput = "ssap://tv/switchInput"
    static let launchPoints = "ssap://com.webos.applicationManager/listLaunchPoints"
    static let launch = "ssap://system.launcher/launch"
    static let pointerSocket = "ssap://com.webos.service.networkinput/getPointerInputSocket"
    static let mediaPlay = "ssap://media.controls/play"
    static let mediaPause = "ssap://media.controls/pause"
    static let mediaRewind = "ssap://media.controls/rewind"
    static let mediaFastForward = "ssap://media.controls/fastForward"
    // On-screen keyboard text (needs CONTROL_INPUT_TEXT, already in the pairing manifest). Works only
    // while a text field is focused on the TV.
    static let insertText = "ssap://com.webos.service.ime/insertText"
    static let deleteCharacters = "ssap://com.webos.service.ime/deleteCharacters"
    static let sendEnter = "ssap://com.webos.service.ime/sendEnterKey"

    /// What to send when a phone text field changes from `old` to `new`: characters to delete from the
    /// end, then text to insert.
    static func typingEdit(from old: String, to new: String) -> (delete: Int, insert: String) {
        let common = zip(old, new).prefix { $0 == $1 }.count
        return (old.count - common, String(new.dropFirst(common)))
    }

    /// A button on the pointer input socket.
    static func button(_ key: TVKey) -> String? {
        let name: String
        switch key {
        case .up: name = "UP"
        case .down: name = "DOWN"
        case .left: name = "LEFT"
        case .right: name = "RIGHT"
        case .ok: name = "ENTER"
        case .back: name = "BACK"
        case .home: name = "HOME"
        case .captions: name = "CC"
        default: return nil
        }
        return "type:button\nname:\(name)\n\n"
    }

    enum Incoming: Equatable {
        /// The TV is showing its accept prompt.
        case prompt
        case registered(clientKey: String)
        case response(id: String, payload: HomeJSON?)
        case error(id: String?, message: String)
    }

    static func parse(_ text: String) -> Incoming? {
        guard let json = try? JSONDecoder().decode(HomeJSON.self, from: Data(text.utf8)) else { return nil }
        let id = json["id"]?.string
        switch json["type"]?.string {
        case "registered":
            if let key = json["payload"]?["client-key"]?.string { return .registered(clientKey: key) }
            return .error(id: id, message: "The TV registered without a key")
        case "error":
            return .error(id: id, message: json["error"]?.string ?? "TV error")
        case "response":
            if json["payload"]?["pairingType"]?.string == "PROMPT" { return .prompt }
            if json["payload"]?["returnValue"]?.bool == false {
                return .error(id: id, message: json["payload"]?["errorText"]?.string ?? "The TV refused the command")
            }
            return .response(id: id ?? "", payload: json["payload"])
        default:
            return nil
        }
    }

    static func socketPath(_ payload: HomeJSON?) -> URL? {
        payload?["socketPath"]?.string.flatMap(URL.init(string:))
    }

    static func muted(_ payload: HomeJSON?) -> Bool? {
        payload?["mute"]?.bool ?? payload?["muteStatus"]?.bool ?? payload?["volumeStatus"]?["muteStatus"]?.bool
    }

    static func parseInputs(_ payload: HomeJSON?) -> [TVInput] {
        (payload?["devices"]?.array ?? []).compactMap { item in
            guard let id = item["id"]?.string else { return nil }
            return TVInput(id: id, label: item["label"]?.string ?? id)
        }
    }

    static func parseApps(_ payload: HomeJSON?) -> [TVInput] {
        (payload?["launchPoints"]?.array ?? []).compactMap { item in
            guard let id = item["id"]?.string else { return nil }
            return TVInput(id: id, label: item["title"]?.string ?? id, isApp: true)
        }
    }

    static func encode(_ json: HomeJSON) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(json)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

enum WakeOnLAN {
    /// 6 x 0xFF then the MAC 16 times (102 bytes). Nil when the MAC is not six hex octets.
    static func magicPacket(mac: String) -> Data? {
        let hex = mac.filter(\.isHexDigit)
        guard hex.count == 12 else { return nil }
        var octets: [UInt8] = []
        var index = hex.startIndex
        for _ in 0..<6 {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            octets.append(byte); index = next
        }
        return Data(Array(repeating: UInt8(0xFF), count: 6) + Array((0..<16).map { _ in octets }.joined()))
    }

    /// The /24 directed broadcast for an IPv4 address ("192.168.1.42" -> "192.168.1.255").
    static func subnetBroadcast(for host: String) -> String? {
        let parts = host.split(separator: ".")
        guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) else { return nil }
        return parts.prefix(3).joined(separator: ".") + ".255"
    }
}

enum VizioSmartCast {
    static let ports = [7345, 9000]
    static let deviceID = "ontrack-home-remote"
    static let deviceName = "On Track"

    static func url(host: String, port: Int, path: String) -> URL? {
        URL(string: "https://\(host):\(port)\(path)")
    }

    static func put(_ url: URL, body: HomeJSON, token: String? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue(token, forHTTPHeaderField: "AUTH") }
        request.httpBody = Data(LGWebOS.encode(body).utf8)
        request.timeoutInterval = 6
        return request
    }

    static func get(_ url: URL, token: String?) -> URLRequest {
        var request = URLRequest(url: url)
        if let token { request.setValue(token, forHTTPHeaderField: "AUTH") }
        request.timeoutInterval = 6
        return request
    }

    static func startPairingBody() -> HomeJSON {
        .object(["DEVICE_ID": .string(deviceID), "DEVICE_NAME": .string(deviceName)])
    }

    static func finishPairingBody(pin: String, challenge: Int, token: Int) -> HomeJSON {
        .object(["DEVICE_ID": .string(deviceID), "CHALLENGE_TYPE": .number(Double(challenge)),
                 "RESPONSE_VALUE": .string(pin.trimmingCharacters(in: .whitespaces)),
                 "PAIRING_REQ_TOKEN": .number(Double(token))])
    }

    static func cancelPairingBody() -> HomeJSON {
        .object(["DEVICE_ID": .string(deviceID), "DEVICE_NAME": .string(deviceName)])
    }

    /// (codeset, code) per key.
    static func code(_ key: TVKey) -> (Int, Int) {
        switch key {
        case .down: return (3, 0)
        case .left: return (3, 1)
        case .ok: return (3, 2)
        case .right: return (3, 7)
        case .up: return (3, 8)
        case .back: return (4, 0)
        case .home: return (4, 15)
        case .volumeDown: return (5, 0)
        case .volumeUp: return (5, 1)
        case .mute: return (5, 4)
        case .powerOff: return (11, 0)
        case .powerOn: return (11, 1)
        // Transport keys (codeset 2), as SmartCast remotes send them.
        case .fastForward: return (2, 0)
        case .rewind: return (2, 1)
        case .pause: return (2, 2)
        case .play: return (2, 3)
        // CC_TOGGLE in pyvizio's TV key codes.
        case .captions: return (4, 4)
        }
    }

    static func keyBody(_ key: TVKey) -> HomeJSON {
        let (set, code) = code(key)
        return .object(["KEYLIST": .array([.object(["CODESET": .number(Double(set)), "CODE": .number(Double(code)),
                                                     "ACTION": .string("KEYPRESS")])])])
    }

    static func changeInputBody(name: String, hashval: Int) -> HomeJSON {
        .object(["REQUEST": .string("MODIFY"), "VALUE": .string(name), "HASHVAL": .number(Double(hashval))])
    }

    static let inputsPath = "/menu_native/dynamic/tv_settings/devices/name_input"
    static let currentInputPath = "/menu_native/dynamic/tv_settings/devices/current_input"
    static let keyPath = "/key_command/"

    enum Result: Equatable {
        case success(HomeJSON)
        case failure(String)
    }

    /// Reads STATUS.RESULT (case-insensitive keys, as pyvizio does).
    static func result(_ data: Data) -> Result {
        guard let json = try? JSONDecoder().decode(HomeJSON.self, from: data) else { return .failure("The TV sent an unreadable reply") }
        let status = value(json, "STATUS")
        let result = status.flatMap { value($0, "RESULT") }?.string ?? ""
        if result.uppercased() == "SUCCESS" { return .success(json) }
        let detail = status.flatMap { value($0, "DETAIL") }?.string
        switch result.uppercased() {
        case "INVALID_PARAMETER": return .failure("The TV rejected the request (wrong PIN?)")
        case "BLOCKED": return .failure("The TV is busy with another pairing; try again")
        case "CHALLENGE_INCORRECT", "PAIRING_DENIED": return .failure("Wrong PIN")
        case "": return .failure("The TV did not answer")
        default: return .failure(detail ?? result.capitalized)
        }
    }

    static func value(_ json: HomeJSON, _ key: String) -> HomeJSON? {
        guard case .object(let o) = json else { return nil }
        return o.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
    }

    /// (challenge type, pairing request token) from /pairing/start.
    static func pairingChallenge(_ json: HomeJSON) -> (Int, Int)? {
        guard let item = value(json, "ITEM"),
              let token = value(item, "PAIRING_REQ_TOKEN")?.int else { return nil }
        return (value(item, "CHALLENGE_TYPE")?.int ?? 1, token)
    }

    static func authToken(_ json: HomeJSON) -> String? {
        value(json, "ITEM").flatMap { value($0, "AUTH_TOKEN") }?.string
    }

    static func inputs(_ json: HomeJSON) -> [TVInput] {
        (value(json, "ITEMS")?.array ?? []).compactMap { item in
            guard value(item, "CNAME")?.string != "current_input", let name = value(item, "NAME")?.string else { return nil }
            let meta = value(item, "VALUE")
            let friendly = meta.flatMap { value($0, "NAME") }?.string ?? meta?.string
            let label = (friendly.trimmedOrNil.map { $0 == name ? name : "\($0) (\(name))" }) ?? name
            return TVInput(id: name, label: label)
        }
    }

    /// (current input name, hashval) from current_input.
    static func currentInput(_ json: HomeJSON) -> (String, Int)? {
        guard let item = value(json, "ITEMS")?.array?.first, let hash = value(item, "HASHVAL")?.int else { return nil }
        return (value(item, "VALUE")?.string ?? "", hash)
    }
}
