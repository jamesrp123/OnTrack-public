import Foundation
import Network

/// Accepts the TV's self-signed certificate, but only for the one TV address this session talks to.
final class TVTrust: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    let host: String
    init(host: String) { self.host = host }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        trust(challenge, completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        trust(challenge, completionHandler)
    }

    private func trust(_ challenge: URLAuthenticationChallenge,
                       _ completion: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust, space.host == host, let trust = space.serverTrust {
            completion(.useCredential, URLCredential(trust: trust))
        } else {
            completion(.performDefaultHandling, nil)
        }
    }

    static func session(host: String, timeout: TimeInterval = 8) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: TVTrust(host: host), delegateQueue: nil)
    }
}

enum TVStatus: Equatable {
    case needsAddress, idle, connecting, waitingForTV(String), ready, failed(String)
}

struct TVFailure: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

func withTVTimeout<T>(_ seconds: Double, _ what: String, _ work: @escaping () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await work() }
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw TVFailure(message: what)
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}

// MARK: - LG webOS

@MainActor
final class LGTVClient: ObservableObject {
    @Published var status: TVStatus = .idle
    @Published var inputs: [TVInput] = []
    @Published var muted: Bool?

    let entry: TVEntry
    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var pointer: URLSessionWebSocketTask?
    private var waiting: [String: CheckedContinuation<HomeJSON?, Error>] = [:]
    private var registration: CheckedContinuation<Void, Error>?
    private var counter = 0
    private var triedUnsigned = false

    init(entry: TVEntry) {
        self.entry = entry
        status = entry.cleanHost == nil ? .needsAddress : .idle
    }

    var paired: Bool { HomeKeychain.string(entry.secretAccount) != nil }

    static let pairing: HomeJSON? = Bundle.main.url(forResource: "lg-webos-pairing", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(HomeJSON.self, from: $0) }

    func disconnect() {
        socket?.cancel(with: .goingAway, reason: nil); pointer?.cancel(with: .goingAway, reason: nil)
        socket = nil; pointer = nil
        session?.invalidateAndCancel(); session = nil
        for (_, c) in waiting { c.resume(throwing: TVFailure(message: "Disconnected")) }
        waiting = [:]
        if status == .ready || status == .connecting { status = .idle }
    }

    func connect() async {
        guard let host = entry.cleanHost else { status = .needsAddress; return }
        guard let pairing = Self.pairing else { status = .failed("The pairing manifest is missing from the app"); return }
        if status == .ready, socket != nil { return }
        disconnect()
        status = .connecting
        let session = TVTrust.session(host: host)
        self.session = session
        var lastError = "The TV did not answer at \(host). Is it on and on the same Wi-Fi?"
        for url in LGWebOS.urls(host: host) {
            let task = session.webSocketTask(with: url)
            task.maximumMessageSize = 4 << 20
            socket = task
            task.resume()
            triedUnsigned = false
            receive(task)
            do {
                try await register(pairing: pairing, unsigned: false)
                status = .ready
                await openPointer()
                await loadInputs()
                return
            } catch {
                lastError = (error as? TVFailure)?.message ?? lastError
                task.cancel(with: .goingAway, reason: nil)
                if (error as? TVFailure)?.message.contains("declined") == true { break }
            }
        }
        socket = nil
        status = .failed(lastError)
    }

    private func register(pairing: HomeJSON, unsigned: Bool) async throws {
        guard let socket else { return }
        let text = LGWebOS.registerMessage(pairing: pairing, clientKey: HomeKeychain.string(entry.secretAccount), unsigned: unsigned)
        try await withTVTimeout(6, "Could not reach the TV") { try await socket.send(.string(text)) }
        // Up to 60 s for someone to accept the prompt on the TV.
        try await withTVTimeout(60, "The TV did not accept the pairing in time") { [weak self] in
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                Task { @MainActor in self?.registration = c }
            }
        }
    }

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, task === self.socket else { return }
                switch result {
                case .failure(let error):
                    self.registration?.resume(throwing: TVFailure(message: error.localizedDescription)); self.registration = nil
                    for (_, c) in self.waiting { c.resume(throwing: error) }
                    self.waiting = [:]
                    if self.status == .ready { self.status = .idle; self.socket = nil }
                case .success(let message):
                    if case .string(let text) = message { self.handle(text) }
                    self.receive(task)
                }
            }
        }
    }

    private func handle(_ text: String) {
        switch LGWebOS.parse(text) {
        case .prompt?:
            status = .waitingForTV("Accept the prompt on the TV with its remote.")
        case .registered(let key)?:
            HomeKeychain.set(key, for: entry.secretAccount)
            registration?.resume(); registration = nil
        case .error(let id, let message)?:
            if id == "register_0" || (id == nil && registration != nil) {
                if message.lowercased().contains("blacklisted"), !triedUnsigned, let pairing = Self.pairing {
                    triedUnsigned = true
                    if let socket { socket.send(.string(LGWebOS.registerMessage(pairing: pairing, clientKey: HomeKeychain.string(entry.secretAccount), unsigned: true))) { _ in } }
                    return
                }
                let declined = message.contains("403") || message.lowercased().contains("cancel")
                registration?.resume(throwing: TVFailure(message: declined ? "The pairing was declined on the TV" : message))
                registration = nil
            } else if let id, let c = waiting.removeValue(forKey: id) {
                c.resume(throwing: TVFailure(message: message))
            }
        case .response(let id, let payload)?:
            waiting.removeValue(forKey: id)?.resume(returning: payload)
        case nil:
            break
        }
    }

    @discardableResult
    private func request(_ uri: String, payload: [String: HomeJSON]? = nil) async throws -> HomeJSON? {
        if socket == nil || status != .ready { await connect() }
        guard let socket, status == .ready else { throw TVFailure(message: "Not connected to the TV") }
        counter += 1
        let id = "ot\(counter)"
        try await socket.send(.string(LGWebOS.request(uri, payload: payload, id: id)))
        return try await withTVTimeout(6, "The TV did not respond") { [weak self] in
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<HomeJSON?, Error>) in
                Task { @MainActor in self?.waiting[id] = c }
            }
        }
    }

    private func openPointer() async {
        guard let session, let payload = try? await request(LGWebOS.pointerSocket),
              let url = LGWebOS.socketPath(payload) else { return }
        let task = session.webSocketTask(with: url)
        task.resume()
        pointer = task
    }

    func loadInputs() async {
        let external = (try? await request(LGWebOS.inputs)).map(LGWebOS.parseInputs) ?? []
        let apps = (try? await request(LGWebOS.launchPoints)).map(LGWebOS.parseApps) ?? []
        inputs = external + apps
    }

    func press(_ key: TVKey) async throws {
        switch key {
        case .powerOn:
            try await wake()
        case .powerOff:
            try await request(LGWebOS.turnOff)
            disconnect(); status = .idle
        case .play: try await request(LGWebOS.mediaPlay)
        case .pause: try await request(LGWebOS.mediaPause)
        case .rewind: try await request(LGWebOS.mediaRewind)
        case .fastForward: try await request(LGWebOS.mediaFastForward)
        case .volumeUp: try await request(LGWebOS.volumeUp)
        case .volumeDown: try await request(LGWebOS.volumeDown)
        case .mute:
            let current = LGWebOS.muted(try await request(LGWebOS.audioStatus)) ?? muted ?? false
            try await request(LGWebOS.setMute, payload: ["mute": .bool(!current)])
            muted = !current
        default:
            guard let text = LGWebOS.button(key) else { return }
            if pointer == nil { await openPointer() }
            guard let pointer else { throw TVFailure(message: "The TV's button channel is not open") }
            try await pointer.send(.string(text))
        }
    }

    /// Typing into the field the TV has focused (search boxes, sign-in forms).
    func type(delete: Int, insert: String) async throws {
        if delete > 0 { try await request(LGWebOS.deleteCharacters, payload: ["count": .number(Double(delete))]) }
        if !insert.isEmpty { try await request(LGWebOS.insertText, payload: ["text": .string(insert), "replace": .number(0)]) }
    }

    func enter() async throws { try await request(LGWebOS.sendEnter) }

    func choose(_ input: TVInput) async throws {
        if input.isApp { try await request(LGWebOS.launch, payload: ["id": .string(input.id)]) }
        else { try await request(LGWebOS.switchInput, payload: ["inputId": .string(input.id)]) }
    }

    /// Wake-on-LAN, best effort. Unicast to the TV's address, then the /24 broadcast. iOS only lets
    /// apps with the multicast networking entitlement send broadcasts, which On Track does not have,
    /// so the broadcast is usually refused; the unicast only works while the router still knows the TV.
    func wake() async throws {
        guard let mac = entry.mac, let packet = WakeOnLAN.magicPacket(mac: mac) else {
            throw TVFailure(message: "Add the TV's Wi-Fi MAC address in its settings to try turning it on. Turn on \"Turn on via Wi-Fi\" on the TV too.")
        }
        guard let host = entry.cleanHost else { return }
        for target in [host, WakeOnLAN.subnetBroadcast(for: host)].compactMap({ $0 }) {
            let connection = NWConnection(host: NWEndpoint.Host(target), port: 9, using: .udp)
            connection.start(queue: .global())
            connection.send(content: packet, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

// MARK: - Vizio SmartCast

@MainActor
final class VizioTVClient: ObservableObject {
    @Published var status: TVStatus = .idle
    @Published var inputs: [TVInput] = []
    @Published var awaitingPIN = false

    let entry: TVEntry
    private var port: Int?
    private var challenge: (Int, Int)?
    private lazy var session = TVTrust.session(host: entry.cleanHost ?? "")

    init(entry: TVEntry) {
        self.entry = entry
        status = entry.cleanHost == nil ? .needsAddress : (HomeKeychain.string(entry.secretAccount) == nil ? .idle : .ready)
    }

    var paired: Bool { HomeKeychain.string(entry.secretAccount) != nil }
    private var token: String? { HomeKeychain.string(entry.secretAccount) }

    private func put(_ path: String, _ body: HomeJSON, auth: Bool = true) async throws -> HomeJSON {
        try await send { port in
            guard let host = self.entry.cleanHost, let url = VizioSmartCast.url(host: host, port: port, path: path) else { return nil }
            return VizioSmartCast.put(url, body: body, token: auth ? self.token : nil)
        }
    }

    private func get(_ path: String) async throws -> HomeJSON {
        try await send { port in
            guard let host = self.entry.cleanHost, let url = VizioSmartCast.url(host: host, port: port, path: path) else { return nil }
            return VizioSmartCast.get(url, token: self.token)
        }
    }

    /// Tries the remembered port, else 7345 then 9000.
    private func send(_ make: (Int) -> URLRequest?) async throws -> HomeJSON {
        guard entry.cleanHost != nil else { status = .needsAddress; throw TVFailure(message: "Add the TV's IP address") }
        var lastError: Error = TVFailure(message: "The TV did not answer. Is it on and on the same Wi-Fi?")
        for candidate in port.map({ [$0] }) ?? VizioSmartCast.ports {
            guard let request = make(candidate) else { continue }
            do {
                let (data, response) = try await session.data(for: request)
                port = candidate
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 401 || status == 403 {
                    HomeKeychain.set(nil as Data?, for: entry.secretAccount)
                    self.status = .idle
                    throw TVFailure(message: "The TV forgot this phone. Pair again.")
                }
                switch VizioSmartCast.result(data) {
                case .success(let json): return json
                case .failure(let message): throw TVFailure(message: message)
                }
            } catch let error as TVFailure {
                throw error
            } catch {
                lastError = TVFailure(message: "The TV did not answer at \(entry.cleanHost ?? ""). Is it on and on the same Wi-Fi?")
                _ = error
            }
        }
        throw lastError
    }

    func startPairing() async {
        status = .connecting
        do {
            let json = try await put("/pairing/start", VizioSmartCast.startPairingBody(), auth: false)
            guard let c = VizioSmartCast.pairingChallenge(json) else { throw TVFailure(message: "The TV did not start pairing") }
            challenge = c
            awaitingPIN = true
            status = .waitingForTV("Type the PIN shown on the TV.")
        } catch { status = .failed(error.localizedDescription) }
    }

    func finishPairing(pin: String) async {
        guard let (type, token) = challenge else { return }
        do {
            let json = try await put("/pairing/pair", VizioSmartCast.finishPairingBody(pin: pin, challenge: type, token: token), auth: false)
            guard let auth = VizioSmartCast.authToken(json) else { throw TVFailure(message: "The TV did not return a pairing token") }
            HomeKeychain.set(auth, for: entry.secretAccount)
            awaitingPIN = false; challenge = nil
            status = .ready
            await loadInputs()
        } catch { status = .failed(error.localizedDescription) }
    }

    func cancelPairing() async {
        awaitingPIN = false; challenge = nil
        _ = try? await put("/pairing/cancel", VizioSmartCast.cancelPairingBody(), auth: false)
        status = paired ? .ready : .idle
    }

    func press(_ key: TVKey) async throws {
        _ = try await put(VizioSmartCast.keyPath, VizioSmartCast.keyBody(key))
    }

    func loadInputs() async {
        guard let json = try? await get(VizioSmartCast.inputsPath) else { return }
        inputs = VizioSmartCast.inputs(json)
    }

    func choose(_ input: TVInput) async throws {
        guard let current = VizioSmartCast.currentInput(try await get(VizioSmartCast.currentInputPath)) else {
            throw TVFailure(message: "The TV did not report its current input")
        }
        _ = try await put(VizioSmartCast.currentInputPath, VizioSmartCast.changeInputBody(name: input.id, hashval: current.1))
    }
}
