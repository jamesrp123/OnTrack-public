import Foundation
import CryptoKit

// Spotify Web API with Authorization Code + PKCE (no client secret in the app).
// Authorize: https://accounts.spotify.com/authorize ; token: https://accounts.spotify.com/api/token
// Player: https://api.spotify.com/v1/me/player... Premium is required for playback control.

struct SpotifyTokens: Codable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
    /// Scopes Spotify actually granted (space-separated), for the error details line.
    var scope: String?

    var isExpired: Bool { expiresAt.timeIntervalSinceNow < 60 }
}

struct SpotifyDevice: Equatable, Identifiable {
    var id: String
    var name: String
    var type: String
    var isActive: Bool
    var volume: Int?
    var symbol: String {
        switch type.lowercased() {
        case "speaker": return "hifispeaker.fill"
        case "smartphone": return "iphone"
        case "computer": return "laptopcomputer"
        case "tv": return "tv"
        default: return "speaker.wave.2.fill"
        }
    }
}

struct SpotifyNowPlaying: Equatable {
    var track: String?
    var artist: String?
    var artURL: URL?
    var isPlaying = false
    var device: SpotifyDevice?
}

struct SpotifyPlaylist: Equatable, Identifiable {
    var id: String { uri }
    var uri: String
    var name: String
    var imageURL: URL?
}

enum SpotifyError: Error, Equatable {
    case noClientID, signedOut, premiumRequired, notAllowed, noActiveDevice, rateLimited, quotaExceeded, offline, server(String)

    var message: String {
        switch self {
        case .noClientID: return "Add your Spotify app's client ID to connect."
        case .signedOut: return "Sign in to Spotify again."
        case .premiumRequired: return "Spotify only allows playback control with a Premium account."
        case .noActiveDevice: return "No Spotify device is active. Pick one below, or say \"Alexa, play Spotify\" once."
        case .notAllowed: return "Spotify refused this account. Check that the Spotify app's owner has Premium and that this account is listed under User Management in the Spotify developer dashboard; then sign in again."
        case .rateLimited: return "Spotify asked On Track to slow down. Try again in a moment."
        case .quotaExceeded: return "This Spotify app has used up its request quota. Spotify controls will work again once the quota resets."
        case .offline: return "No internet connection."
        case .server(let text): return text.isEmpty ? "Spotify did not complete the request." : "Spotify: \(text)"
        }
    }
}

enum Spotify {
    static let redirectURI = "ontrack-home://spotify-callback"
    static let callbackScheme = "ontrack-home"
    static let scopes = ["user-read-playback-state", "user-modify-playback-state", "playlist-read-private"]
    static let api = URL(string: "https://api.spotify.com/v1/")!
    static let tokenURL = URL(string: "https://accounts.spotify.com/api/token")!

    // MARK: PKCE

    static func codeVerifier(randomBytes: [UInt8]? = nil) -> String {
        let bytes = randomBytes ?? (0..<64).map { _ in UInt8.random(in: 0...255) }
        return base64URL(Data(bytes))
    }

    static func codeChallenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func authorizeURL(clientID: String, challenge: String, state: String) -> URL? {
        var parts = URLComponents(string: "https://accounts.spotify.com/authorize")
        parts?.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
            // Always show Spotify's account screen, so a different account remembered in Safari is visible.
            URLQueryItem(name: "show_dialog", value: "true"),
        ]
        return parts?.url
    }

    enum Callback: Equatable { case code(String), denied(String) }

    /// Reads the redirect. Nil when the state does not match.
    static func parseCallback(_ url: URL, state: String) -> Callback? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard item("state") == state else { return nil }
        if let code = item("code") { return .code(code) }
        return .denied(item("error") ?? "cancelled")
    }

    static func form(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").utf8)
    }

    static func tokenRequest(_ fields: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form(fields)
        return request
    }

    static func exchangeRequest(code: String, verifier: String, clientID: String) -> URLRequest {
        tokenRequest([("grant_type", "authorization_code"), ("code", code), ("redirect_uri", redirectURI),
                      ("client_id", clientID), ("code_verifier", verifier)])
    }

    static func refreshRequest(refreshToken: String, clientID: String) -> URLRequest {
        tokenRequest([("grant_type", "refresh_token"), ("refresh_token", refreshToken), ("client_id", clientID)])
    }

    /// Spotify may omit refresh_token on refresh; keep the old one then.
    static func decodeTokens(_ data: Data, previousRefresh: String? = nil, now: Date = Date()) -> SpotifyTokens? {
        guard let json = try? JSONDecoder().decode(HomeJSON.self, from: data),
              let access = json["access_token"]?.string else { return nil }
        let seconds = json["expires_in"]?.int ?? 3600
        return SpotifyTokens(accessToken: access, refreshToken: json["refresh_token"]?.string ?? previousRefresh,
                             expiresAt: now.addingTimeInterval(TimeInterval(seconds)), scope: json["scope"]?.string)
    }

    // MARK: player

    static func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: HomeJSON? = nil, token: String) -> URLRequest {
        var parts = URLComponents(url: api.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query }
        var request = URLRequest(url: parts.url!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(LGWebOS.encode(body).utf8)
        } else if method != "GET" {
            request.setValue("0", forHTTPHeaderField: "Content-Length")
        }
        request.timeoutInterval = 15
        return request
    }

    /// Volume change per tap on the speaker icons beside the volume slider (James, 2026-12-17).
    static let volumeStep = 10

    /// The volume after one tap on the quieter (`up` false) or louder icon, kept within 0–100.
    static func steppedVolume(_ current: Int, up: Bool) -> Int {
        min(100, max(0, current + (up ? volumeStep : -volumeStep)))
    }

    enum Command: Equatable {
        case play(contextURI: String?, deviceID: String?), pause, next, previous, volume(Int), transfer(deviceID: String)
    }

    static func commandRequest(_ command: Command, token: String) -> URLRequest {
        switch command {
        case .play(let uri, let device):
            return request("PUT", "me/player/play", query: device.map { [URLQueryItem(name: "device_id", value: $0)] } ?? [],
                           body: uri.map { .object(["context_uri": .string($0)]) }, token: token)
        case .pause: return request("PUT", "me/player/pause", token: token)
        case .next: return request("POST", "me/player/next", token: token)
        case .previous: return request("POST", "me/player/previous", token: token)
        case .volume(let v):
            return request("PUT", "me/player/volume", query: [URLQueryItem(name: "volume_percent", value: String(min(100, max(0, v))))], token: token)
        case .transfer(let id):
            return request("PUT", "me/player", body: .object(["device_ids": .array([.string(id)]), "play": .bool(true)]), token: token)
        }
    }

    /// One line for the screen when a call fails: method, path, status, Spotify's own words, granted scopes.
    /// Holds no token or account data.
    static func failureDetail(_ request: URLRequest, status: Int, body: Data, scope: String?) -> String {
        let path = request.url?.path.replacingOccurrences(of: "/v1/", with: "") ?? "?"
        let text = String(decoding: body.prefix(240), as: UTF8.self)
            .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return "\(request.httpMethod ?? "GET") \(path) → \(status)\(text.isEmpty ? " (empty reply)" : ": \(text)")"
            + " · scopes: \(scope?.isEmpty == false ? scope! : "none reported")"
    }

    static func error(status: Int, body: Data) -> SpotifyError? {
        if (200..<300).contains(status) { return nil }
        let json = try? JSONDecoder().decode(HomeJSON.self, from: body)
        // Spotify answers some 403s (account not on the app's User Management list) in plain text, not JSON.
        let plain = json == nil ? String(decoding: body.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let message = json?["error"]?["message"]?.string ?? json?["error_description"]?.string ?? plain
        let reason = json?["error"]?["reason"]?.string ?? ""
        switch status {
        case 401: return .signedOut
        case 403 where reason == "PREMIUM_REQUIRED" || message.lowercased().contains("premium"): return .premiumRequired
        case 404 where reason == "NO_ACTIVE_DEVICE" || message.lowercased().contains("device") || message.isEmpty: return .noActiveDevice
        case 403 where message.lowercased().contains("premium"): return .premiumRequired
        case 403: return .notAllowed
        case 429 where reason == "QUOTA_EXCEEDED": return .quotaExceeded
        case 429: return .rateLimited
        default: return .server(message.isEmpty ? "error \(status)" : message)
        }
    }

    static func device(_ json: HomeJSON?) -> SpotifyDevice? {
        guard let json, let id = json["id"]?.string, let name = json["name"]?.string else { return nil }
        return SpotifyDevice(id: id, name: name, type: json["type"]?.string ?? "", isActive: json["is_active"]?.bool ?? false,
                             volume: json["volume_percent"]?.int)
    }

    static func decodeDevices(_ data: Data) -> [SpotifyDevice] {
        let json = try? JSONDecoder().decode(HomeJSON.self, from: data)
        return (json?["devices"]?.array ?? []).compactMap { device($0) }
    }

    /// GET me/player. An empty body (HTTP 204) means nothing is playing.
    static func decodeNowPlaying(_ data: Data) -> SpotifyNowPlaying {
        guard !data.isEmpty, let json = try? JSONDecoder().decode(HomeJSON.self, from: data) else { return SpotifyNowPlaying() }
        let item = json["item"]
        let artists = (item?["artists"]?.array ?? []).compactMap { $0["name"]?.string }
        let images = item?["album"]?["images"]?.array ?? item?["images"]?.array ?? []
        let showName = item?["show"]?["name"]?.string
        return SpotifyNowPlaying(track: item?["name"]?.string,
                                 artist: artists.isEmpty ? showName : artists.joined(separator: ", "),
                                 artURL: images.first?["url"]?.string.flatMap(URL.init(string:)),
                                 isPlaying: json["is_playing"]?.bool ?? false,
                                 device: device(json["device"]))
    }

    static func decodePlaylists(_ data: Data) -> [SpotifyPlaylist] {
        let json = try? JSONDecoder().decode(HomeJSON.self, from: data)
        return (json?["items"]?.array ?? []).compactMap { item in
            guard let uri = item["uri"]?.string, let name = item["name"]?.string else { return nil }
            let image = item["images"]?.array?.first?["url"]?.string.flatMap(URL.init(string:))
            return SpotifyPlaylist(uri: uri, name: name, imageURL: image)
        }
    }
}
