import SwiftUI
import AuthenticationServices

@MainActor
final class SpotifyModel: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published var clientID = HomeKeychain.string(HomeKeychain.spotifyClientID)
    @Published var signedIn = SpotifyClient.tokens != nil
    @Published var now = SpotifyNowPlaying()
    @Published var devices: [SpotifyDevice] = []
    @Published var playlists: [SpotifyPlaylist] = []
    @Published var message: String?
    @Published var volume: Double = 50
    private var authSession: ASWebAuthenticationSession?
    private var volumeSend: Task<Void, Never>?

    var client: SpotifyClient? { clientID.map(SpotifyClient.init) }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        }
    }

    /// Saves the Client ID and reads it back. A changed ID signs out, since tokens belong to one app.
    func saveClientID(_ id: String?) {
        let cleaned = id.map { $0.filter { !$0.isWhitespace } }.flatMap { $0.isEmpty ? nil : $0 }
        let changed = cleaned != clientID
        let saved = HomeKeychain.set(cleaned, for: HomeKeychain.spotifyClientID)
        clientID = HomeKeychain.string(HomeKeychain.spotifyClientID)
        if !saved || clientID != cleaned {
            message = "The Client ID could not be saved on this phone. Try again."
        } else if cleaned != nil {
            message = changed ? "Client ID saved. Sign in to Spotify." : nil
        }
        if changed || cleaned == nil { signOut() }
    }

    func signOut() {
        SpotifyClient.tokens = nil
        signedIn = false; now = SpotifyNowPlaying(); devices = []; playlists = []
    }

    func signIn() {
        guard let clientID else { message = SpotifyError.noClientID.message; return }
        let verifier = Spotify.codeVerifier()
        let state = UUID().uuidString
        guard let url = Spotify.authorizeURL(clientID: clientID, challenge: Spotify.codeChallenge(for: verifier), state: state) else { return }
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: Spotify.callbackScheme) { [weak self] callback, error in
            Task { @MainActor in
                guard let self else { return }
                if let error, (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin { self.message = error.localizedDescription }
                guard let callback, let result = Spotify.parseCallback(callback, state: state) else { return }
                switch result {
                case .denied(let reason): self.message = "Spotify sign-in was not completed (\(reason))."
                case .code(let code):
                    do {
                        try await SpotifyClient(clientID: clientID).exchange(code: code, verifier: verifier)
                        self.signedIn = true; self.message = nil
                        await self.refresh(full: true)
                    } catch { self.show(error) }
                }
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        authSession = session
        session.start()
    }

    func show(_ error: Error) {
        let e = error as? SpotifyError
        message = e?.message ?? error.localizedDescription
        if e == .signedOut { signedIn = false }
    }

    func refresh(full: Bool = false) async {
        guard let client, signedIn else { return }
        do {
            now = try await client.nowPlaying()
            if let v = now.device?.volume { volume = Double(v) }
            devices = try await client.devices()
            if full || playlists.isEmpty { playlists = try await client.playlists() }
            message = nil
        } catch { show(error) }
    }

    /// One tap on the quieter or louder icon. Moves the slider at once and sends the level shortly after the
    /// last tap, so quick taps add up to one change.
    func stepVolume(up: Bool) {
        volume = Double(Spotify.steppedVolume(Int(volume.rounded()), up: up))
        volumeSend?.cancel()
        volumeSend = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await run(.volume(Int(volume)))
        }
    }

    func run(_ command: Spotify.Command) async {
        guard let client else { return }
        do {
            try await client.send(command)
            try? await Task.sleep(for: .milliseconds(400))
            await refresh()
        } catch { show(error) }
    }
}

struct SpotifyView: View {
    var openApp: () -> Void
    @StateObject private var model = SpotifyModel()
    @State private var idSheet = false

    var body: some View {
        List {
            if model.clientID == nil {
                Section {
                    Label("Connect Spotify", systemImage: "music.note").font(.headline)
                    Text("1. Open developer.spotify.com › Dashboard › Create app (Web API).\n2. Add the redirect URI ontrack-home://spotify-callback.\n3. Copy the Client ID and paste it here, then sign in. Premium is needed to control playback.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Add Client ID") { idSheet = true }.buttonStyle(.borderedProminent)
                }
            } else if !model.signedIn {
                Section {
                    Button("Sign in to Spotify") { model.signIn() }.buttonStyle(.borderedProminent)
                    Text("Sign-in is saved on this phone only.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let message = model.message {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle").font(.callout)
                    if let detail = SpotifyClient.lastFailure {
                        Text(detail).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
            if model.signedIn {
                Section("Now playing") {
                    HStack(spacing: 12) {
                        AsyncImage(url: model.now.artURL) { $0.resizable().scaledToFill() } placeholder: {
                            Image(systemName: "music.note").font(.title).foregroundStyle(.secondary)
                        }
                        .frame(width: 64, height: 64).background(.background.secondary).clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.now.track ?? "Nothing playing").font(.headline).lineLimit(2)
                            if let artist = model.now.artist { Text(artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                            if let device = model.now.device {
                                Label(device.name, systemImage: device.symbol).font(.caption).foregroundStyle(.green)
                            }
                        }
                    }
                    HStack(spacing: 40) {
                        Spacer()
                        Button { Task { await model.run(.previous) } } label: { Image(systemName: "backward.fill") }
                        Button { Task { await model.run(model.now.isPlaying ? .pause : .play(contextURI: nil, deviceID: nil)) } } label: {
                            Image(systemName: model.now.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 44))
                        }
                        Button { Task { await model.run(.next) } } label: { Image(systemName: "forward.fill") }
                        Spacer()
                    }
                    .buttonStyle(.plain).font(.title2)
                    HStack {
                        // Tapping the speaker icons steps the volume down or up (James, 2026-12-17).
                        Button { model.stepVolume(up: false) } label: {
                            Image(systemName: "speaker.fill").frame(minWidth: 32, minHeight: 32)
                        }
                        .accessibilityLabel("Quieter")
                        Slider(value: $model.volume, in: 0...100, step: 1) { editing in
                            if !editing { Task { await model.run(.volume(Int(model.volume))) } }
                        }
                        .accessibilityLabel("Volume")
                        Button { model.stepVolume(up: true) } label: {
                            Image(systemName: "speaker.wave.3.fill").frame(minWidth: 32, minHeight: 32)
                        }
                        .accessibilityLabel("Louder")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
                Section {
                    ForEach(model.devices) { device in
                        HStack {
                            Label(device.name, systemImage: device.symbol)
                            Spacer()
                            if device.isActive { Text("Playing here").font(.caption).foregroundStyle(.green) }
                            else { Button("Play here") { Task { await model.run(.transfer(deviceID: device.id)) } } }
                        }
                    }
                } header: { Text("Speakers") } footer: {
                    Text("Say “Alexa, play Spotify” once if your Echo isn't listed; Echos only appear while awake or recently used.")
                }
                if !model.playlists.isEmpty {
                    Section("Quick playlists") {
                        ForEach(model.playlists) { list in
                            Button { Task { await model.run(.play(contextURI: list.uri, deviceID: model.now.device?.id)) } } label: {
                                Label(list.name, systemImage: "music.note.list")
                            }
                        }
                    }
                }
            }
            Section { Button("Open the Spotify app", action: openApp) }
            if let id = model.clientID {
                Section {
                    Button { idSheet = true } label: {
                        LabeledContent("Client ID", value: id.count > 12 ? "\(id.prefix(6))…\(id.suffix(4))" : id)
                    }
                    .font(.caption)
                } footer: {
                    Text(model.signedIn ? "Signed in on this phone." : "Not signed in yet.").font(.caption2)
                }
            }
        }
        .navigationTitle("Spotify on Alexa")
        .refreshable { await model.refresh(full: true) }
        .task { await model.refresh(full: true) }
        .toolbar {
            Menu {
                Button("Client ID") { idSheet = true }
                if model.signedIn { Button("Sign out on this phone", role: .destructive) { model.signOut() } }
            } label: { Image(systemName: "gearshape") }
        }
        .sheet(isPresented: $idSheet) {
            HomeSecretSheet(title: "Spotify Client ID", label: "Client ID",
                            help: ["From your app at developer.spotify.com. Its redirect URI must be ontrack-home://spotify-callback.",
                                   "Each phone enters it and signs in once (\(PersonalConfig.partnerName)'s phone signs in to her own account)."],
                            current: model.clientID, showsCurrent: true) { model.saveClientID($0) }
        }
    }
}
