import Foundation

/// Govee cloud calls. Used by the app and by the widget's Lights button.
struct GoveeClient {
    var key: String

    static func stored() -> GoveeClient? { HomeKeychain.string(HomeKeychain.goveeKey).map(GoveeClient.init) }

    private func send(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error = Govee.error(status: status, body: data) { throw error }
            return data
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(error.code) {
            throw GoveeError.offline
        }
    }

    func devices() async throws -> [GoveeDevice] { try Govee.decodeDevices(await send(Govee.devicesRequest(key: key))) }

    func state(_ device: GoveeDevice) async throws -> GoveeDeviceState {
        try Govee.decodeState(await send(Govee.stateRequest(device, key: key)))
    }

    func send(_ command: Govee.Command, to device: GoveeDevice) async throws {
        _ = try await send(Govee.controlRequest(device, command, key: key))
    }

    /// Switches every light in a room (nil = all) and records the result in the widget cache.
    /// Returns how many lights did not respond.
    @discardableResult
    func setPower(_ on: Bool, room: String?, devices: [GoveeDevice]) async throws -> Int {
        let assigned = HomeStore.loadSettings().roomAssignments ?? [:]
        let targets = devices.filter { room == nil || Govee.room(of: $0, assigned: assigned).room == room }
        // Every light at once, so the room switches together.
        let results = await eachLight(targets) { device -> Error? in
            do { try await send(.power(on), to: device); return nil } catch { return error }
        }
        var cache = HomeStore.loadLights()
        var failed = 0
        var firstError: Error?
        for (device, error) in results {
            if let error { failed += 1; firstError = firstError ?? error } else { cache.power[device.device] = on }
        }
        HomeStore.saveLights(cache)
        if results.contains(where: { ($0.1 as? GoveeError) == .rateLimited }) { throw GoveeError.rateLimited }
        if failed > 0, failed == targets.count, let firstError { throw firstError }
        return failed
    }

    /// Runs `work` for every light at the same time (one light's own commands stay in order) and
    /// returns each light's result.
    func eachLight<T>(_ devices: [GoveeDevice], _ work: @escaping (GoveeDevice) async -> T) async -> [(GoveeDevice, T)] {
        await withTaskGroup(of: (GoveeDevice, T).self) { group in
            for device in devices { group.addTask { (device, await work(device)) } }
            var out: [(GoveeDevice, T)] = []
            for await result in group { out.append(result) }
            return out
        }
    }
}

extension GoveeClient {
    /// Dynamic and DIY scenes for one light, saved in the widget cache. Errors give an empty list.
    func scenes(for device: GoveeDevice) async -> [GoveeScene] {
        let list = await fetchScenes(device)
        var cache = HomeStore.loadLights()
        var all = cache.scenes ?? [:]; all[device.device] = list; cache.scenes = all
        HomeStore.saveLights(cache)
        return list
    }

    /// Dynamic and DIY scenes for one light, not saved.
    private func fetchScenes(_ device: GoveeDevice) async -> [GoveeScene] {
        var list: [GoveeScene] = []
        for diy in [false, true] {
            if let data = try? await send(Govee.scenesRequest(device, diy: diy, key: key)) { list += Govee.decodeScenes(data) }
        }
        return list
    }

    /// Runs a room preset (such as living-room Night) on every light in its room at once; returns how many
    /// lights took it. `assigned` are the rooms set in Lights > Rooms.
    @discardableResult
    func run(_ preset: Govee.Preset, devices: [GoveeDevice], assigned: [String: String]) async -> Int {
        var cache = HomeStore.loadLights()
        let missing = Govee.needsScenes(preset, devices: devices, assigned: assigned).filter { cache.scenes?[$0.device] == nil }
        if !missing.isEmpty {
            var all = cache.scenes ?? [:]
            for (device, list) in await eachLight(missing, { await fetchScenes($0) }) { all[device.device] = list }
            cache.scenes = all
            HomeStore.saveLights(cache)
        }
        let plan = Govee.commands(preset, devices: devices, scenes: cache.scenes ?? [:], assigned: assigned)
        let byID = Dictionary(plan.map { ($0.0.device, $0.1) }) { a, _ in a }
        let results = await eachLight(plan.map { $0.0 }) { device -> Bool in
            var ok = true
            for command in byID[device.device] ?? [] where (try? await send(command, to: device)) == nil { ok = false }
            return ok
        }
        var fresh = HomeStore.loadLights()
        var done = 0
        for (device, ok) in results where ok {
            done += 1
            if case .power(let on)? = byID[device.device]?.first { fresh.power[device.device] = on }
        }
        HomeStore.saveLights(fresh)
        return done
    }

    /// Applies the scene called `name` to each light that has one by that name, all at once; returns how many did.
    @discardableResult
    func applyScene(named name: String, to devices: [GoveeDevice]) async -> Int {
        let cache = HomeStore.loadLights()
        let results = await eachLight(devices) { device -> Bool in
            guard let scene = cache.scenes?[device.device]?.first(where: { $0.name == name }) else { return false }
            return (try? await send(.scene(scene), to: device)) != nil
        }
        let done = results.filter { $0.1 }.count
        if done > 0 { var fresh = HomeStore.loadLights(); for d in devices { fresh.power[d.device] = true }; HomeStore.saveLights(fresh) }
        return done
    }

    /// Sets each light to `percent` of its own brightness range (all at once) and marks it on in the widget cache.
    func setBrightness(_ percent: Int, devices: [GoveeDevice]) async throws {
        let results = await eachLight(devices.filter { $0.brightnessRange != nil }) { device -> Bool in
            (try? await send(.brightness(Govee.level(percent, in: device.brightnessRange!)), to: device)) != nil
        }
        var cache = HomeStore.loadLights()
        for (device, ok) in results where ok { cache.power[device.device] = true }
        HomeStore.saveLights(cache)
    }
}

/// Spotify Web API calls with token refresh. Tokens live in the Keychain on this device.
struct SpotifyClient {
    var clientID: String

    static func stored() -> SpotifyClient? { HomeKeychain.string(HomeKeychain.spotifyClientID).map(SpotifyClient.init) }

    static var tokens: SpotifyTokens? {
        get { HomeKeychain.data(HomeKeychain.spotifyTokens).flatMap { try? JSONDecoder().decode(SpotifyTokens.self, from: $0) } }
        set { HomeKeychain.set(newValue.flatMap { try? JSONEncoder().encode($0) }, for: HomeKeychain.spotifyTokens) }
    }

    /// Details of the last failed call, shown under the error on the Spotify screen.
    static var lastFailure: String?

    var signedIn: Bool { Self.tokens?.refreshToken != nil || Self.tokens?.isExpired == false }

    private func raw(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(error.code) {
            throw SpotifyError.offline
        }
    }

    func exchange(code: String, verifier: String) async throws {
        let (data, status) = try await raw(Spotify.exchangeRequest(code: code, verifier: verifier, clientID: clientID))
        guard (200..<300).contains(status), let tokens = Spotify.decodeTokens(data) else {
            throw Spotify.error(status: status == 200 ? 400 : status, body: data) ?? .server("sign-in failed")
        }
        Self.tokens = tokens
    }

    private func accessToken(forceRefresh: Bool = false) async throws -> String {
        guard let tokens = Self.tokens else { throw SpotifyError.signedOut }
        if !forceRefresh && !tokens.isExpired { return tokens.accessToken }
        guard let refresh = tokens.refreshToken else { throw SpotifyError.signedOut }
        let (data, status) = try await raw(Spotify.refreshRequest(refreshToken: refresh, clientID: clientID))
        guard (200..<300).contains(status), let fresh = Spotify.decodeTokens(data, previousRefresh: refresh) else {
            if status == 400 || status == 401 { Self.tokens = nil }
            throw SpotifyError.signedOut
        }
        Self.tokens = fresh
        return fresh.accessToken
    }

    /// Sends a request, refreshing the access token once on 401.
    private func call(_ make: (String) -> URLRequest) async throws -> Data {
        var request = make(try await accessToken())
        var (data, status) = try await raw(request)
        if status == 401 {
            request = make(try await accessToken(forceRefresh: true))
            (data, status) = try await raw(request)
        }
        if let error = Spotify.error(status: status, body: data) {
            var detail = Spotify.failureDetail(request, status: status, body: data, scope: Self.tokens?.scope)
            if status == 403, let token = Self.tokens?.accessToken,
               let (meData, meStatus) = try? await raw(Spotify.request("GET", "me", token: token)) {
                let me = try? JSONDecoder().decode(HomeJSON.self, from: meData)
                detail += " · signed in as: " + (me?["id"]?.string.map { "\($0) (\(me?["display_name"]?.string ?? "no name"))" } ?? "unknown, me → \(meStatus)")
            }
            Self.lastFailure = detail
            throw error
        }
        Self.lastFailure = nil
        return data
    }

    func nowPlaying() async throws -> SpotifyNowPlaying {
        Spotify.decodeNowPlaying(try await call { Spotify.request("GET", "me/player", token: $0) })
    }

    func devices() async throws -> [SpotifyDevice] {
        Spotify.decodeDevices(try await call { Spotify.request("GET", "me/player/devices", token: $0) })
    }

    func playlists() async throws -> [SpotifyPlaylist] {
        Spotify.decodePlaylists(try await call {
            Spotify.request("GET", "me/playlists", query: [URLQueryItem(name: "limit", value: "12")], token: $0)
        })
    }

    func send(_ command: Spotify.Command) async throws {
        _ = try await call { Spotify.commandRequest(command, token: $0) }
    }

    /// Play/pause on whatever device Spotify has active (the widget button).
    func togglePlayback() async throws -> Bool {
        let now = try await nowPlaying()
        if now.isPlaying { try await send(.pause); return false }
        try await send(.play(contextURI: nil, deviceID: nil))
        return true
    }
}
