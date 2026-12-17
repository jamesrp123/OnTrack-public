import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String, file: String = #file, line: Int = #line) {
    if !ok { failures += 1; print("FAIL line \(line): \(what)") }
}
func json(_ text: String) -> Data { Data(text.utf8) }
func body(_ r: URLRequest) -> HomeJSON? { r.httpBody.flatMap { try? JSONDecoder().decode(HomeJSON.self, from: $0) } }

// MARK: launch tiles
do {
    let spotify = HomeLaunch.steps(for: HomeTileConfig(kind: .spotify))
    check(spotify.first == HomeLaunchStep(url: URL(string: "spotify:")!, mode: .ifInstalled), "spotify scheme first")
    check(spotify.last?.url == HomeLaunch.spotifyAppStore, "spotify falls back to the App Store")
    let amazon = HomeLaunch.steps(for: HomeTileConfig(kind: .amazon))
    check(amazon.map(\.mode) == [.universalLinkOnly, .open] && amazon[0].url.absoluteString == "https://www.amazon.com/gp/buyagain", "amazon buy again")
    let tv = HomeLaunch.steps(for: HomeTileConfig(kind: .tvRemote))
    check(tv.count == 1 && tv[0].url.absoluteString == "shortcuts://run-shortcut?name=Open%20TV%20Remote", "tv default shortcut \(tv)")
    let custom = HomeLaunch.steps(for: HomeTileConfig(kind: .smartRent, customURL: " smartrent:// ", shortcutName: nil))
    check(custom.map(\.url.absoluteString) == ["smartrent://"], "custom URL replaces the default shortcut")
    let named = HomeLaunch.steps(for: HomeTileConfig(kind: .smartRent, customURL: "not a url", shortcutName: "Thermostat"))
    check(named.map(\.url.absoluteString) == ["shortcuts://run-shortcut?name=Thermostat"], "bad URL ignored, shortcut used")
    check(HomeLaunch.steps(for: HomeTileConfig(kind: .govee)).isEmpty, "govee is in-app")
    check(HomeLaunch.goveeAppSteps(for: HomeTileConfig(kind: .govee)) == [HomeLaunchStep(url: HomeLaunch.shortcutURL(named: "Open Govee")!, mode: .open)], "govee app default shortcut")
    let goveeCustom = HomeLaunch.goveeAppSteps(for: HomeTileConfig(kind: .govee, customURL: "x-govee://", shortcutName: "Lights"))
    check(goveeCustom.count == 2 && goveeCustom[0].url.absoluteString == "x-govee://" && goveeCustom[1].url == HomeLaunch.shortcutURL(named: "Lights"), "govee app custom")

    var settings = HomeSettings()
    settings.set(HomeTileConfig(kind: .tvRemote, customURL: "  ", shortcutName: "Remote"))
    check(settings.config(for: .tvRemote).shortcutName == "Remote" && settings.config(for: .tvRemote).customURL == nil, "settings trim")
    settings.set(HomeTileConfig(kind: .tvRemote))
    check(settings.tiles.isEmpty, "empty config removed")
    let old = try! JSONDecoder().decode(HomeSettings.self, from: json(#"{"tiles":[{"kind":"spotify","customURL":"x:"},{"kind":"toaster"}],"future":1}"#))
    check(old.tiles.count == 1 && old.tvs == nil && old.tvList.count == 2, "lossy settings decode")
    check(old.tvList.map(\.name) == ["Living room LG", "Primary Bedroom (Vizio)"], "default TVs")
    let empty = try! JSONDecoder().decode(HomeSettings.self, from: json("{}"))
    check(empty == HomeSettings(), "empty settings decode")
}

// MARK: Govee
do {
    check(Govee.room(for: "BDR Lamp") == ("Bedroom", "Lamp"), "BDR prefix")
    check(Govee.room(for: "bdr-strip") == ("Bedroom", "strip"), "case-insensitive prefix")
    check(Govee.room(for: "Living Room TV backlight").room == "Living room", "living")
    check(Govee.room(for: "Table lamp") == ("Table lamp", "Table lamp"), "whole-name room keeps the name")
    check(Govee.room(for: "Floor lamp 2") == ("Floor lamp", "2"), "floor lamp")
    check(Govee.room(for: "Livingstone").room == "Other", "word break required")
    check(Govee.room(for: "Patio").room == "Other", "other")

    let list = json(#"""
    {"code":200,"message":"success","data":[
      {"sku":"H6008","device":"AA:01","deviceName":"Office Desk","type":"devices.types.light","capabilities":[
        {"type":"devices.capabilities.on_off","instance":"powerSwitch","parameters":{"dataType":"ENUM","options":[{"name":"on","value":1}]}},
        {"type":"devices.capabilities.range","instance":"brightness","parameters":{"unit":"unit.percent","dataType":"INTEGER","range":{"min":1,"max":100,"precision":1}}},
        {"type":"devices.capabilities.color_setting","instance":"colorRgb","parameters":{"dataType":"INTEGER","range":{"min":0,"max":16777215,"precision":1}}},
        {"type":"devices.capabilities.segment_color_setting","instance":"segmentedColorRgb","parameters":{"dataType":"STRUCT","fields":[]}},
        {"weird":true}
      ]},
      {"sku":"H6601","device":"AA:02","deviceName":"BDR Strip","capabilities":[{"type":"devices.capabilities.on_off","instance":"powerSwitch"}]},
      {"sku":"H5140","device":"AA:03","deviceName":"CO2","capabilities":[{"type":"devices.capabilities.property","instance":"sensorTemperature"}]},
      {"sku":"H6602","device":"AA:04","capabilities":[{"type":"devices.capabilities.on_off","instance":"powerSwitch"}]},
      {"broken":1}
    ]}
    """#)
    let devices = try! Govee.decodeDevices(list)
    check(devices.map(\.device) == ["AA:01", "AA:02", "AA:04"], "switchable devices only \(devices.map(\.device))")
    check(devices[0].brightnessRange == 1...100 && devices[0].canColor, "capabilities parsed")
    check(devices[1].brightnessRange == nil && !devices[1].canColor, "switch-only device")
    check(devices[2].name == "H6602", "name falls back to sku")
    let rooms = Govee.rooms(devices)
    check(rooms.map(\.name) == ["Bedroom", "Office", "Other"], "room order \(rooms.map(\.name))")

    let control = Govee.controlRequest(devices[0], .brightness(150), key: "K", requestId: "r1")
    check(control.url?.absoluteString == "https://openapi.api.govee.com/router/api/v1/device/control", "control url")
    check(control.httpMethod == "POST" && control.value(forHTTPHeaderField: "Govee-API-Key") == "K", "control headers")
    let b = body(control)
    check(b?["requestId"]?.string == "r1" && b?["payload"]?["sku"]?.string == "H6008", "control payload")
    check(b?["payload"]?["capability"]?["value"]?.int == 100 && b?["payload"]?["capability"]?["instance"]?.string == "brightness", "brightness clamped")
    let power = body(Govee.controlRequest(devices[1], .power(false), key: "K"))?["payload"]?["capability"]
    check(power?["type"]?.string == "devices.capabilities.on_off" && power?["value"]?.int == 0, "power off")
    check(body(Govee.controlRequest(devices[0], .color(Govee.rgb(red: 255, green: 128, blue: 0)), key: "K"))?["payload"]?["capability"]?["value"]?.int == 0xFF8000, "rgb")
    let devReq = Govee.devicesRequest(key: "K")
    check(devReq.httpMethod == "GET" && devReq.url?.absoluteString == "https://openapi.api.govee.com/router/api/v1/user/devices", "devices request")
    check(body(Govee.stateRequest(devices[0], key: "K", requestId: "s"))?["payload"]?["device"]?.string == "AA:01", "state request")

    let state = try! Govee.decodeState(json(#"{"requestId":"s","msg":"success","code":200,"payload":{"sku":"H6008","device":"AA:01","capabilities":[{"type":"devices.capabilities.online","instance":"online","state":{"value":true}},{"type":"devices.capabilities.on_off","instance":"powerSwitch","state":{"value":1}},{"type":"devices.capabilities.range","instance":"brightness","state":{"value":42}},{"type":"devices.capabilities.color_setting","instance":"colorRgb","state":{"value":16777215}}]}}"#))
    check(state == GoveeDeviceState(online: true, power: true, brightness: 42, color: 0xFFFFFF), "state decode \(state)")

    check(Govee.error(status: 429, body: Data()) == .rateLimited, "429")
    check(Govee.error(status: 401, body: Data()) == .badKey, "401")
    check(Govee.error(status: 200, body: json(#"{"code":200,"msg":"success"}"#)) == nil, "ok")
    check(Govee.error(status: 200, body: json(#"{"code":400,"msg":"device not found"}"#)) == .server("device not found"), "body error")
    check(Govee.error(status: 200, body: json(#"{"code":429,"message":"Too many"}"#)) == .rateLimited, "body 429")
}

// MARK: LG webOS
do {
    let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Shared/lg-webos-pairing.json"
    let pairing = try! JSONDecoder().decode(HomeJSON.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    let reg = try! JSONDecoder().decode(HomeJSON.self, from: json(LGWebOS.registerMessage(pairing: pairing, clientKey: "abc")))
    check(reg["type"]?.string == "register" && reg["payload"]?["client-key"]?.string == "abc", "register with key")
    check(reg["payload"]?["pairingType"]?.string == "PROMPT" && reg["payload"]?["manifest"]?["signed"] != nil, "signed manifest kept")
    let unsigned = try! JSONDecoder().decode(HomeJSON.self, from: json(LGWebOS.registerMessage(pairing: pairing, clientKey: nil, unsigned: true)))
    check(unsigned["payload"]?["manifest"]?["signed"] == nil && unsigned["payload"]?["client-key"] == nil, "unsigned register")
    check(unsigned["payload"]?["manifest"]?["permissions"]?.array?.contains(.string("CONTROL_MOUSE_AND_KEYBOARD")) == true, "unsigned adds permissions")
    check(LGWebOS.urls(host: "10.0.0.5").map(\.absoluteString) == ["wss://10.0.0.5:3001", "ws://10.0.0.5:3000"], "lg urls")

    let req = try! JSONDecoder().decode(HomeJSON.self, from: json(LGWebOS.request(LGWebOS.setMute, payload: ["mute": .bool(true)], id: "7")))
    check(req["uri"]?.string == "ssap://audio/setMute" && req["payload"]?["mute"]?.bool == true && req["id"]?.string == "7", "request")
    check(LGWebOS.button(.ok) == "type:button\nname:ENTER\n\n" && LGWebOS.button(.volumeUp) == nil, "buttons")

    check(LGWebOS.parse(#"{"type":"response","id":"register_0","payload":{"pairingType":"PROMPT","returnValue":true}}"#) == .prompt, "prompt")
    check(LGWebOS.parse(#"{"type":"registered","id":"register_0","payload":{"client-key":"KEY"}}"#) == .registered(clientKey: "KEY"), "registered")
    check(LGWebOS.parse(#"{"type":"error","id":"register_0","error":"403 cancelled"}"#) == .error(id: "register_0", message: "403 cancelled"), "error")
    check(LGWebOS.parse(#"{"type":"response","id":"3","payload":{"returnValue":false,"errorText":"no"}}"#) == .error(id: "3", message: "no"), "returnValue false")
    if case .response(let id, let payload)? = LGWebOS.parse(#"{"type":"response","id":"p","payload":{"returnValue":true,"socketPath":"wss://10.0.0.5:3001/resources/x/netinput.pointer.sock"}}"#) {
        check(id == "p" && LGWebOS.socketPath(payload)?.absoluteString.hasSuffix("netinput.pointer.sock") == true, "socket path")
    } else { check(false, "pointer response") }
    let inputs = LGWebOS.parseInputs(try! JSONDecoder().decode(HomeJSON.self, from: json(#"{"devices":[{"id":"HDMI_1","label":"HDMI 1"},{"id":"HDMI_2"}]}"#)))
    check(inputs == [TVInput(id: "HDMI_1", label: "HDMI 1"), TVInput(id: "HDMI_2", label: "HDMI_2")], "inputs")
    let apps = LGWebOS.parseApps(try! JSONDecoder().decode(HomeJSON.self, from: json(#"{"launchPoints":[{"id":"netflix","title":"Netflix"}]}"#)))
    check(apps == [TVInput(id: "netflix", label: "Netflix", isApp: true)], "apps")

    let packet = WakeOnLAN.magicPacket(mac: "a8:23:FE:01:02:03")
    check(packet?.count == 102 && packet?.prefix(6) == Data(repeating: 0xFF, count: 6) && packet?[6] == 0xA8 && packet?[101] == 0x03, "magic packet")
    check(WakeOnLAN.magicPacket(mac: "12:34") == nil, "bad mac")
    check(WakeOnLAN.subnetBroadcast(for: "192.168.1.42") == "192.168.1.255" && WakeOnLAN.subnetBroadcast(for: "tv.local") == nil, "broadcast")
    var tv = TVEntry(id: "a", name: "A", brand: .lg, host: " https://192.168.1.9:3001/ ")
    check(tv.cleanHost == "192.168.1.9", "host cleanup \(String(describing: tv.cleanHost))")
    tv.host = ""
    check(tv.cleanHost == nil, "blank host")
}

// MARK: Vizio
do {
    let key = body(VizioSmartCast.put(URL(string: "https://h:7345/key_command/")!, body: VizioSmartCast.keyBody(.volumeUp), token: "T"))
    let item = key?["KEYLIST"]?.array?.first
    check(item?["CODESET"]?.int == 5 && item?["CODE"]?.int == 1 && item?["ACTION"]?.string == "KEYPRESS", "vol up key")
    check(VizioSmartCast.code(.powerOff) == (11, 0) && VizioSmartCast.code(.ok) == (3, 2) && VizioSmartCast.code(.up) == (3, 8), "codes")
    let r = VizioSmartCast.put(URL(string: "https://h:7345/x")!, body: .null, token: "T")
    check(r.httpMethod == "PUT" && r.value(forHTTPHeaderField: "AUTH") == "T", "auth header")

    let start = VizioSmartCast.result(json(#"{"STATUS":{"RESULT":"SUCCESS","DETAIL":"Success"},"ITEM":{"PAIRING_REQ_TOKEN":96457,"CHALLENGE_TYPE":1}}"#))
    if case .success(let j) = start { check(VizioSmartCast.pairingChallenge(j)! == (1, 96457), "challenge") } else { check(false, "start") }
    let pair = VizioSmartCast.result(json(#"{"status":{"result":"success"},"item":{"AUTH_TOKEN":"Zabc"}}"#))
    if case .success(let j) = pair { check(VizioSmartCast.authToken(j) == "Zabc", "token (case-insensitive)") } else { check(false, "pair") }
    check(VizioSmartCast.result(json(#"{"STATUS":{"RESULT":"INVALID_PARAMETER"}}"#)) == .failure("The TV rejected the request (wrong PIN?)"), "wrong pin")
    let fin = body(VizioSmartCast.put(URL(string: "https://h/x")!, body: VizioSmartCast.finishPairingBody(pin: " 1234 ", challenge: 1, token: 9), token: nil))
    check(fin?["RESPONSE_VALUE"]?.string == "1234" && fin?["PAIRING_REQ_TOKEN"]?.int == 9, "finish body")

    let inputs = VizioSmartCast.inputs(try! JSONDecoder().decode(HomeJSON.self, from: json(#"{"ITEMS":[{"CNAME":"current_input","NAME":"Current"},{"CNAME":"hdmi1","NAME":"HDMI-1","HASHVAL":1,"VALUE":{"NAME":"Roku","METADATA":""}},{"CNAME":"cast","NAME":"CAST","VALUE":{"NAME":"CAST"}}]}"#)))
    check(inputs == [TVInput(id: "HDMI-1", label: "Roku (HDMI-1)"), TVInput(id: "CAST", label: "CAST")], "vizio inputs \(inputs)")
    let current = VizioSmartCast.currentInput(try! JSONDecoder().decode(HomeJSON.self, from: json(#"{"ITEMS":[{"HASHVAL":555,"VALUE":"HDMI-1"}]}"#)))
    check(current?.0 == "HDMI-1" && current?.1 == 555, "current input")
    let change = VizioSmartCast.changeInputBody(name: "HDMI-2", hashval: 555)
    check(change["REQUEST"]?.string == "MODIFY" && change["HASHVAL"]?.int == 555, "change input")
}

// MARK: Spotify
do {
    // RFC 7636 appendix B example.
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    check(Spotify.codeChallenge(for: verifier) == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "PKCE S256")
    check(Spotify.steppedVolume(47, up: true) == 57 && Spotify.steppedVolume(95, up: true) == 100
          && Spotify.steppedVolume(5, up: false) == 0 && Spotify.steppedVolume(50, up: false) == 40, "volume steps")
    check(Spotify.codeVerifier().count == 86 && !Spotify.codeVerifier().contains("="), "verifier length")
    let auth = Spotify.authorizeURL(clientID: "cid", challenge: "ch", state: "st")!.absoluteString
    check(auth.contains("code_challenge_method=S256") && auth.contains("redirect_uri=ontrack-home://spotify-callback") && auth.contains("scope=user-read-playback-state%20"), "authorize url \(auth)")
    check(Spotify.parseCallback(URL(string: "ontrack-home://spotify-callback?code=abc&state=st")!, state: "st") == .code("abc"), "callback")
    check(Spotify.parseCallback(URL(string: "ontrack-home://spotify-callback?code=abc&state=zz")!, state: "st") == nil, "state mismatch")
    check(Spotify.parseCallback(URL(string: "ontrack-home://spotify-callback?error=access_denied&state=st")!, state: "st") == .denied("access_denied"), "denied")
    let exchange = String(decoding: Spotify.exchangeRequest(code: "c", verifier: "v", clientID: "id").httpBody!, as: UTF8.self)
    check(exchange == "grant_type=authorization_code&code=c&redirect_uri=ontrack-home%3A%2F%2Fspotify-callback&client_id=id&code_verifier=v", exchange)
    let now = Date(timeIntervalSince1970: 1000)
    let t = Spotify.decodeTokens(json(#"{"access_token":"A","expires_in":3600}"#), previousRefresh: "R", now: now)
    check(t == SpotifyTokens(accessToken: "A", refreshToken: "R", expiresAt: now.addingTimeInterval(3600)), "refresh keeps old token")

    let vol = Spotify.commandRequest(.volume(140), token: "T")
    check(vol.url?.absoluteString == "https://api.spotify.com/v1/me/player/volume?volume_percent=100" && vol.httpMethod == "PUT", "volume")
    check(vol.value(forHTTPHeaderField: "Authorization") == "Bearer T", "bearer")
    let transfer = Spotify.commandRequest(.transfer(deviceID: "echo"), token: "T")
    check(transfer.url?.absoluteString == "https://api.spotify.com/v1/me/player" && body(transfer)?["device_ids"]?.array == [.string("echo")], "transfer")
    let play = Spotify.commandRequest(.play(contextURI: "spotify:playlist:1", deviceID: "d"), token: "T")
    check(play.url?.query == "device_id=d" && body(play)?["context_uri"]?.string == "spotify:playlist:1", "play playlist")
    check(Spotify.commandRequest(.next, token: "T").httpMethod == "POST", "next")

    check(Spotify.error(status: 401, body: Data()) == .signedOut, "401")
    check(Spotify.error(status: 403, body: json(#"{"error":{"status":403,"message":"Player command failed: Premium required","reason":"PREMIUM_REQUIRED"}}"#)) == .premiumRequired, "403 premium")
    check(Spotify.error(status: 404, body: json(#"{"error":{"status":404,"message":"Player command failed: No active device found","reason":"NO_ACTIVE_DEVICE"}}"#)) == .noActiveDevice, "404")
    check(Spotify.error(status: 403, body: json(#"{"error":{"status":403,"message":"Player command failed: Premium required","reason":"PREMIUM_REQUIRED"}}"#)) == .premiumRequired, "403 premium")
    check(Spotify.error(status: 403, body: json(#"{"error":{"status":403,"message":"User not registered in the Developer Dashboard"}}"#)) == .notAllowed, "403 allowlist")
    check(Spotify.error(status: 403, body: json("Check settings on developer.spotify.com/dashboard, the user may not be registered.")) == .notAllowed, "403 plain text")
    check(Spotify.error(status: 429, body: json(#"{"error":{"status":429,"message":"quota","reason":"QUOTA_EXCEEDED"}}"#)) == .quotaExceeded, "429 quota")
    check(Spotify.error(status: 429, body: Data()) == .rateLimited, "429 rate")
    check(!Spotify.scopes.contains("user-read-currently-playing"), "minimal scopes")
    let failed = Spotify.failureDetail(Spotify.request("GET", "me/player", token: "t"), status: 403, body: json("Forbidden\n"), scope: "a b")
    check(failed == "GET me/player → 403: Forbidden · scopes: a b", "failure detail \(failed)")
    check(Spotify.decodeTokens(json(#"{"access_token":"x","expires_in":3600,"scope":"user-read-playback-state"}"#))?.scope == "user-read-playback-state", "granted scope")
    check(Spotify.error(status: 204, body: Data()) == nil, "204 ok")

    let player = Spotify.decodeNowPlaying(json(#"{"device":{"id":"e1","is_active":true,"name":"Kitchen Echo","type":"Speaker","volume_percent":35},"is_playing":true,"item":{"name":"Song","artists":[{"name":"A"},{"name":"B"}],"album":{"images":[{"url":"https://i.scdn.co/image/x"}]}}}"#))
    check(player.track == "Song" && player.artist == "A, B" && player.isPlaying && player.device?.name == "Kitchen Echo" && player.device?.volume == 35, "now playing")
    check(player.artURL?.absoluteString == "https://i.scdn.co/image/x" && player.device?.symbol == "hifispeaker.fill", "art and symbol")
    check(Spotify.decodeNowPlaying(Data()) == SpotifyNowPlaying(), "204 empty")
    let devs = Spotify.decodeDevices(json(#"{"devices":[{"id":"1","is_active":false,"name":"Echo Dot","type":"Speaker","volume_percent":null},{"name":"no id"}]}"#))
    check(devs.count == 1 && devs[0].volume == nil, "devices")
    let lists = Spotify.decodePlaylists(json(#"{"items":[{"uri":"spotify:playlist:1","name":"Dinner","images":[]},{"name":"x"}]}"#))
    check(lists == [SpotifyPlaylist(uri: "spotify:playlist:1", name: "Dinner", imageURL: nil)], "playlists")
}

do {
    // Nearest Govee room from Bluetooth names and signal strength.
    check(GoveeNearby.parse("ihoment_H6199_8A3F")! == ("H6199", "8A3F"), "parse ihoment")
    check(GoveeNearby.parse("Govee_H6008_1c2d")! == ("H6008", "1C2D"), "parse lowercase tail")
    check(GoveeNearby.parse("Govee H6008") == nil && GoveeNearby.parse("Phone_X_1234") == nil, "non-govee names")
    check(GoveeNearby.parse("GVH6076_8A3F")! == ("H6076", "8A3F") && GoveeNearby.parse("GVH60761C2D")! == ("H6076", "1C2D"), "GV names")
    check(GoveeNearby.parse("H6047_00AB")! == ("H6047", "00AB"), "bare sku name")
    let kitchen = GoveeDevice(sku: "H6008", device: "AA:BB:CC:DD:EE:FF:1C:2D", deviceName: "Kitchen bulb", capabilities: [])
    let bedroom = GoveeDevice(sku: "H6199", device: "11:22:33:44:55:66:8A:3F", deviceName: "BDR strip", capabilities: [])
    let twin = GoveeDevice(sku: "H6008", device: "99:99:99:99:99:99:1C:2D", deviceName: "Office bulb", capabilities: [])
    check(GoveeNearby.match("Govee_H6008_1C2D", devices: [kitchen, bedroom])?.device == kitchen.device, "match by sku + tail")
    check(GoveeNearby.match("Govee_H6008_1C2D", devices: [kitchen, twin]) == nil, "ambiguous left unmatched")
    check(GoveeNearby.match("ihoment_H6199_FFFF", devices: [kitchen, bedroom])?.device == bedroom.device, "only one of that model")
    check(GoveeNearby.match("Govee_H6008_FFFF", devices: [kitchen, twin]) == nil, "two of that model, no tail match")
    check(GoveeNearby.match("Govee_H6008_1C2D", devices: [kitchen, twin], manual: ["Govee_H6008_1C2D": twin.device])?.device == twin.device, "hand match wins")
    let rooms = Govee.rooms([kitchen, bedroom])
    let heard = [GoveeHeard(name: "Govee_H6008_1C2D", rssi: -80), GoveeHeard(name: "ihoment_H6199_8A3F", rssi: -55),
                 GoveeHeard(name: "Govee_H6008_1C2D", rssi: -70), GoveeHeard(name: "Govee_H9999_0000", rssi: -30)]
    let sig = GoveeNearby.signals(heard, devices: [kitchen, bedroom])
    check(sig == [kitchen.device: -70, bedroom.device: -55], "best signal per light \(sig)")
    let near = GoveeNearby.nearestRoom(sig, rooms: rooms)
    check(near == Govee.room(for: bedroom.name).room, "nearest room \(String(describing: near))")
    check(GoveeNearby.nearestRoom([kitchen.device: -99], rooms: rooms) == nil, "noise ignored")
    check(GoveeNearby.ordered(rooms, nearest: near).first?.name == near, "nearest first")
    var s = HomeSettings(lightsRoom: "Kitchen")
    check(s.widgetLightsRoom == "Kitchen", "no scan yet: chosen room")
    s.nearestRoom = "BDR"
    check(s.widgetLightsRoom == "BDR", "follows nearest by default")
    s.lightsFollowNearest = false
    check(s.widgetLightsRoom == "Kitchen", "follow off: chosen room")
    let decoded = try! JSONDecoder().decode(HomeSettings.self, from: json(#"{"lightsRoom":"Kitchen","nearestRoom":"BDR","bluetoothMatches":{"a":"b"}}"#))
    check(decoded.widgetLightsRoom == "BDR" && decoded.bluetoothMatches == ["a": "b"], "settings decode")
}

check(Govee.level(0, in: 1...100) == 1 && Govee.level(60, in: 1...100) == 60 && Govee.level(100, in: 1...254) == 254 && Govee.level(150, in: 0...10) == 10, "brightness level")

do {
    check(GoveeNearby.nearestLights(["a": -50, "b": -55, "c": -70, "d": -98, "e": -60, "f": -61, "g": -52]) == ["a", "g", "b", "e"], "nearest 4 within 12 dB")
    check(GoveeNearby.nearestLights([:]).isEmpty, "none heard")
    let scenes = Govee.decodeScenes(json(#"{"code":200,"payload":{"capabilities":[{"type":"devices.capabilities.dynamic_scene","instance":"lightScene","parameters":{"dataType":"ENUM","options":[{"name":"Sunrise","value":{"paramId":4280,"id":3853}},{"name":"bad"}]}}]}}"#))
    check(scenes.count == 1 && scenes[0].name == "Sunrise" && scenes[0].instance == "lightScene", "decode scenes")
    let light = GoveeDevice(sku: "H6008", device: "AA:BB", deviceName: "Lamp", capabilities: [])
    let req = Govee.controlRequest(light, .scene(scenes[0]), key: "k", requestId: "r")
    check(body(req)?["payload"]?["capability"]?["value"]?["paramId"]?.int == 4280
          && body(req)?["payload"]?["capability"]?["type"]?.string == "devices.capabilities.dynamic_scene", "scene control body")
    check(Govee.scenesRequest(light, diy: true, key: "k").url?.path.hasSuffix("device/diy-scenes") == true, "diy scenes path")
}

do {
    func light(_ id: String, _ name: String) -> GoveeDevice { GoveeDevice(sku: "H6008", device: id, deviceName: name, capabilities: []) }
    check(Govee.guessRoom("TV Backlight") == "Living room" && Govee.guessRoom("Big Backlight") == "Living room", "backlights guess living room")
    check(Govee.guessRoom("Lamp plant") == "Living room" && Govee.guessRoom("Smart LED Bulb") == nil, "plant guess, plain bulb none")
    let tv = light("T", "TV Backlight"), bulb = light("B", "Smart LED Bulb"), bdr = light("R", "BDR Bulb 1")
    check(Govee.room(of: tv, assigned: [:]) == ("Living room", "TV Backlight", true), "guessed")
    check(Govee.room(of: bulb, assigned: [:]).room == "Other", "no guess is Other")
    check(Govee.room(of: bulb, assigned: ["B": "Nursery"]) == ("Nursery", "Smart LED Bulb", false), "assignment wins")
    check(Govee.room(of: bdr, assigned: [:]) == ("Bedroom", "Bulb 1", false), "prefix still works")
    check(Govee.room(of: light("X", "TV Backlight bedroom"), assigned: [:]) == ("Bedroom", "TV Backlight bedroom", false), "Govee app room wins over guess")
    check(Govee.room(of: light("Y", "Lamp plant"), assigned: [:]).room == "Office", "lamp plant in office")
    check(!Govee.isLight(GoveeDevice(sku: "H7126", device: "P", deviceName: "Air Purifier 2 Pro", type: "devices.types.air_purifier", capabilities: [])), "purifier not a light")
    let grouped = Govee.rooms([tv, bulb, bdr], assigned: ["B": "Nursery"])
    check(grouped.map(\.name) == ["Living room", "Bedroom", "Nursery"], "rooms by choice order \(grouped.map(\.name))")
}
check(LGWebOS.typingEdit(from: "net", to: "netf") == (0, "f") && LGWebOS.typingEdit(from: "netf", to: "net") == (1, "")
      && LGWebOS.typingEdit(from: "abc", to: "axy") == (2, "xy") && LGWebOS.typingEdit(from: "", to: "") == (0, ""), "typing edits")

do {
    let night = Govee.presets(for: "Living room").first!
    let star = GoveeDevice(sku: "H6091", device: "S", deviceName: "Star Light Projector", capabilities: [])
    let lamp = GoveeDevice(sku: "H6076", device: "L", deviceName: "Lantern Floor Lamp",
                           capabilities: [GoveeCapability(type: "devices.capabilities.color_setting", instance: "colorRgb"),
                                          GoveeCapability(type: "devices.capabilities.range", instance: "brightness", range: GoveeRange(min: 1, max: 100))])
    let other = GoveeDevice(sku: "H6008", device: "O", deviceName: "Wall Sconces", capabilities: [])
    let cmds = Govee.commands(night, devices: [star, lamp, other])
    check(cmds.count == 2 && cmds[0].1 == [.power(true)] && cmds[1].1 == [.power(true), .color(0xFF8A3D), .brightness(Govee.level(8, in: 1...100))], "living room Night")
    check(Govee.presets(for: "Living room").map(\.name) == ["Night", "Movie", "Relax", "Campfire", "Party", "Cozy", "Aurora", "Sunset", "Ocean"], "living room presets")
    check(Govee.presets(for: "Office").map(\.name) == ["Focus", "Evening", "Night", "Campfire", "Calm", "Wake up", "Reading", "Video call", "Rainy day"], "office presets")
    check(Govee.presets(for: "Bedroom").map(\.name) == ["Wind down", "Movie", "Sleep", "Campfire"], "bedroom presets")
    check(["Living room", "Office", "Bedroom"].allSatisfy { room in Govee.presets(for: room).prefix(4).contains { $0.name == "Campfire" } }, "campfire on the widget in every room")
    check(Govee.roomPresets.allSatisfy { $0.rest != nil }, "every preset sets the whole room")
    // Whole room: a light moved into the living room (or new) gets the preset's rest step; plugs, fans and other rooms don't.
    let extra = GoveeDevice(sku: "H6022", device: "E", deviceName: "Corner Bulb",
                            capabilities: [GoveeCapability(type: "devices.capabilities.color_setting", instance: "colorRgb")])
    let plug = GoveeDevice(sku: "H5086", device: "P", deviceName: "Circular Smart Plug", type: "devices.types.socket", capabilities: [])
    let fan = GoveeDevice(sku: "H7106", device: "F", deviceName: "Corner Fan", type: "devices.types.fan", capabilities: [])
    let moved = ["E": "Living room", "F": "Living room"]
    let whole = Govee.commands(night, devices: [star, lamp, other, extra, plug, fan], assigned: moved)
    check(whole.map { $0.0.device } == ["S", "L", "E"] && whole[2].1 == [.power(true), .color(0xFF8A3D)], "rest step for other room lights \(whole.map { $0.0.device })")
    check(Govee.commands(night, devices: [extra]).isEmpty, "unassigned light outside the room left alone")
    let movie = Govee.presets(for: "Living room")[1]
    check(Govee.commands(movie, devices: [extra], assigned: moved)[0].1 == [.power(false)], "movie turns other room lights off")
    let campfire = Govee.presets(for: "Living room").first { $0.name == "Campfire" }!
    let fireScene = GoveeScene(name: "Fireplace", type: "devices.capabilities.dynamic_scene", instance: "lightScene", value: .number(3))
    check(Govee.commands(campfire, devices: [lamp], scenes: ["L": [fireScene]])[0].1 == [.power(true), .scene(fireScene)], "campfire uses a fire scene")
    check(Govee.commands(campfire, devices: [lamp])[0].1 == [.power(true), .color(0xFF6A1F), .brightness(Govee.level(30, in: 1...100))], "campfire ember fallback")
    check(Govee.needsScenes(campfire, devices: [star, lamp, extra], assigned: moved).map(\.device) == ["S", "L"], "scene lists only where scenes are used")
    check(Set(Govee.roomPresets.map { $0.room + $0.name }).count == Govee.roomPresets.count, "preset names unique per room")
    check(Govee.roomPresets.allSatisfy { p in !p.steps.keys.contains { $0.contains("fan") || $0.contains("purifier") } }, "never the fan or purifier")
    let starry = GoveeScene(name: "Starry Sky", type: "devices.capabilities.dynamic_scene", instance: "lightScene", value: .number(7))
    let withScene = Govee.commands(night, devices: [star], scenes: ["S": [starry]])
    check(withScene[0].1 == [.power(true), .scene(starry)], "projector uses its Govee scene")
    check(Govee.commands(night, devices: [star])[0].1 == [.power(true)], "no scene: just on")
}

check(TVScrub.steps(1) == 60 && TVScrub.steps(-1) == -60 && TVScrub.steps(0.5) == 23 && TVScrub.steps(0.01) == 0, "scrub steps \(TVScrub.steps(0.5))")
check(TVScrub.label(-1) == "Back 10:00" && TVScrub.label(0) == "Drag to skip", "scrub label")
check(VizioSmartCast.code(.play) == (2, 3) && VizioSmartCast.code(.pause) == (2, 2), "vizio transport codes")
check(VizioSmartCast.code(.captions) == (4, 4) && LGWebOS.button(.captions) == "type:button\nname:CC\n\n", "subtitles key")

if failures > 0 { print("\(failures) home check(s) failed"); exit(1) }
print("Home checks passed")
