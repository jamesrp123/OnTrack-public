import SwiftUI

struct TVRemotesView: View {
    @Binding var settings: HomeSettings
    var openApp: () -> Void
    @State private var selected: String = HomeStore.loadSettings().tvList.first?.id ?? ""
    @State private var editing: TVEntry?

    var tvs: [TVEntry] { settings.tvList }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("TV", selection: $selected) {
                    ForEach(tvs) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.segmented)
                if let tv = tvs.first(where: { $0.id == selected }) ?? tvs.first {
                    Group {
                        switch tv.brand {
                        case .lg: LGRemote(client: LGTVClient(entry: tv), edit: { editing = tv })
                        case .vizio: VizioRemote(client: VizioTVClient(entry: tv), edit: { editing = tv })
                        }
                    }
                    .id("\(tv.id)|\(tv.host)|\(tv.mac ?? "")")
                }
                Button("Open TV Remote app", action: openApp).font(.callout)
            }
            .padding()
        }
        .navigationTitle("TVs")
        .sheet(item: $editing) { tv in
            TVEditSheet(tv: tv) { updated in
                var list = settings.tvList
                if let i = list.firstIndex(where: { $0.id == updated.id }) { list[i] = updated }
                settings.tvs = list
                HomeStore.saveSettings(settings)
            }
        }
    }
}

struct TVEditSheet: View {
    @State var tv: TVEntry
    var onSave: (TVEntry) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $tv.name)
                    TextField("IP address, e.g. 192.168.1.40", text: $tv.host)
                        .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
                } footer: {
                    Text("Find it on the TV under Settings › Network (or in your router's app). Setting a fixed address for the TV in the router keeps it from changing.")
                }
                if tv.brand == .lg {
                    Section {
                        TextField("Wi-Fi MAC address (optional)", text: Binding(get: { tv.mac ?? "" }, set: { tv.mac = $0.isEmpty ? nil : $0 }))
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    } footer: {
                        Text("Only for turning the LG on. Also turn on Settings › General › Devices › Turn on via Wi-Fi on the TV. iOS may still block the wake signal; the TV's own remote always works.")
                    }
                }
                Section {
                    Button("Forget pairing on this phone", role: .destructive) {
                        HomeKeychain.set(nil as Data?, for: tv.secretAccount)
                    }
                } footer: { Text("Pairing is saved on this phone only; each phone pairs with the TV once.") }
            }
            .navigationTitle(tv.brand.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(tv); dismiss() } }
            }
        }
    }
}

/// The shared remote layout. `press` and `choose` come from the brand's client.
struct RemotePad: View {
    var status: TVStatus
    var inputs: [TVInput]
    var press: (TVKey) async throws -> Void
    var choose: (TVInput) async throws -> Void
    @State private var error: String?

    var body: some View {
        VStack(spacing: 18) {
            if let error { Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange) }
            HStack(spacing: 24) {
                key(.powerOn, "power.circle", "On", tint: .green)
                key(.powerOff, "power", "Off", tint: .red)
                Spacer()
                Menu {
                    if inputs.isEmpty { Text("No inputs loaded yet") }
                    ForEach(inputs) { input in
                        Button(input.label) { run { try await choose(input) } }
                    }
                } label: {
                    Label("Input", systemImage: "rectangle.on.rectangle").padding(10)
                        .background(.background.secondary, in: Capsule())
                }
            }
            VStack(spacing: 6) {
                key(.up, "chevron.up")
                HStack(spacing: 6) {
                    key(.left, "chevron.left")
                    Button { run { try await press(.ok) } } label: {
                        Text("OK").font(.title3.bold()).frame(width: 76, height: 76)
                            .background(Color.accentColor.opacity(0.2), in: Circle())
                    }
                    key(.right, "chevron.right")
                }
                key(.down, "chevron.down")
            }
            VStack(spacing: 6) {
                HStack(spacing: 16) {
                    key(.rewind, "backward.fill", "Rew")
                    key(.play, "play.fill", "Play")
                    key(.pause, "pause.fill", "Pause")
                    key(.fastForward, "forward.fill", "FF")
                    key(.captions, "captions.bubble", "Subtitles")
                }
                ScrubBar(press: press)
            }
            HStack(spacing: 24) {
                key(.back, "arrow.uturn.backward", "Back")
                key(.home, "house", "Home")
                key(.mute, "speaker.slash", "Mute")
                key(.volumeDown, "speaker.minus", "Vol −")
                key(.volumeUp, "speaker.plus", "Vol +")
            }
        }
        .buttonStyle(.plain)
        .disabled(status == .needsAddress)
        .opacity(status == .needsAddress ? 0.4 : 1)
    }

    private func key(_ k: TVKey, _ symbol: String, _ label: String? = nil, tint: Color = .primary) -> some View {
        Button { run { try await press(k) } } label: {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.title3).foregroundStyle(tint)
                    .frame(width: 52, height: 52).background(.background.secondary, in: Circle())
                if let label { Text(label).font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .accessibilityLabel(label ?? k.rawValue)
    }

    private func run(_ work: @escaping () async throws -> Void) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task { @MainActor in
            do { try await work(); error = nil } catch { self.error = error.localizedDescription }
        }
    }
}

struct TVStatusLine: View {
    var status: TVStatus
    var name: String
    var edit: () -> Void

    var body: some View {
        HStack {
            switch status {
            case .needsAddress: Label("Add the TV's IP address", systemImage: "wifi.exclamationmark")
            case .idle: Label("Not connected", systemImage: "wifi")
            case .connecting: Label("Connecting…", systemImage: "wifi")
            case .waitingForTV(let text): Label(text, systemImage: "tv")
            case .ready: Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed(let text): Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            Spacer()
            Button("Settings", action: edit)
        }
        .font(.footnote)
    }
}

struct LGRemote: View {
    @StateObject var client: LGTVClient
    var edit: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            TVStatusLine(status: client.status, name: client.entry.name, edit: edit)
            if client.status != .ready && client.status != .needsAddress {
                Button(client.paired ? "Connect" : "Pair with the TV") { Task { await client.connect() } }
                    .buttonStyle(.borderedProminent)
                if !client.paired {
                    Text("The TV will ask to allow On Track; accept it with the TV remote. On Track then remembers this phone.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            RemotePad(status: client.status, inputs: client.inputs,
                      press: { try await client.press($0) }, choose: { try await client.choose($0) })
            if client.status == .ready { TVKeyboardBar(client: client) }
        }
        .task { if client.paired { await client.connect() } }
        .onDisappear { client.disconnect() }
    }
}

struct VizioRemote: View {
    @StateObject var client: VizioTVClient
    var edit: () -> Void
    @State private var pin = ""

    var body: some View {
        VStack(spacing: 14) {
            TVStatusLine(status: client.status, name: client.entry.name, edit: edit)
            if client.awaitingPIN {
                HStack {
                    TextField("PIN on the TV", text: $pin).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                    Button("Pair") { Task { await client.finishPairing(pin: pin) } }.buttonStyle(.borderedProminent)
                    Button("Cancel") { Task { await client.cancelPairing() } }
                }
            } else if !client.paired && client.status != .needsAddress {
                Button("Pair with the TV") { Task { await client.startPairing() } }.buttonStyle(.borderedProminent)
                Text("The TV shows a 4-digit PIN; type it here. On Track then remembers this phone.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            RemotePad(status: client.paired ? client.status : .needsAddress, inputs: client.inputs,
                      press: { try await client.press($0) }, choose: { try await client.choose($0) })
            Text("Typing from the phone works on the LG only for now. On the Vizio, use the TV's on-screen keyboard with the arrows and OK.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .task { if client.paired { await client.loadInputs() } }
    }
}

/// Types into the LG's focused text field as you type on the phone (letters added or removed are sent
/// one change at a time, in order). Return sends Enter on the TV and clears the field.
struct TVKeyboardBar: View {
    @ObservedObject var client: LGTVClient
    @State private var text = ""
    @State private var sent = ""
    @State private var queue: Task<Void, Never>?
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "keyboard").foregroundStyle(.secondary)
                TextField("Type on the TV", text: $text)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($focused)
                    .onSubmit { enqueue { try await client.enter() }; text = ""; sent = ""; focused = true }
                Button { enqueue { try await client.enter() }; text = ""; sent = "" } label: {
                    Image(systemName: "return")
                }
                .accessibilityLabel("Enter")
            }
            .padding(10)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(error ?? "Select a search box or text field on the TV first, then type here.")
                .font(.caption).foregroundStyle(error == nil ? Color.secondary : Color.orange)
        }
        .onChange(of: text) { _, new in
            let edit = LGWebOS.typingEdit(from: sent, to: new)
            sent = new
            guard edit.delete > 0 || !edit.insert.isEmpty else { return }
            enqueue { try await client.type(delete: edit.delete, insert: edit.insert) }
        }
    }

    private func enqueue(_ work: @escaping () async throws -> Void) {
        let previous = queue
        queue = Task { @MainActor in
            await previous?.value
            do { try await work(); error = nil }
            catch { self.error = (error as? TVFailure)?.message ?? error.localizedDescription }
        }
    }
}

/// Drag left or right to skip back or ahead in the video that is playing. Presses go to the TV while you
/// drag (about 12 a second), so the TV's bar moves with your finger; dragging back toward the middle undoes
/// the extra presses. The TVs do not report a video's position, so this works in Left/Right steps (about
/// 10 s each in most players). Springs back to the middle when you let go.
struct ScrubBar: View {
    var press: (TVKey) async throws -> Void
    @State private var value: Double = 0
    @State private var sent = 0
    @State private var sender: Task<Void, Never>?
    @State private var error: String?

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Image(systemName: "gobackward").foregroundStyle(.secondary)
                Slider(value: $value, in: -1...1) { editing in
                    if editing { start() } else { finish() }
                }
                Image(systemName: "goforward").foregroundStyle(.secondary)
            }
            Text(error ?? TVScrub.label(value))
                .font(.caption.monospacedDigit())
                .foregroundStyle(error == nil ? Color.secondary : Color.orange)
        }
        .padding(.horizontal)
    }

    /// Keeps sending presses until the TV has had as many as the slider asks for.
    private func start() {
        sent = 0; error = nil
        sender?.cancel()
        sender = Task { @MainActor in
            while !Task.isCancelled {
                let target = TVScrub.steps(value)
                if target != sent {
                    let forward = target > sent
                    do { try await press(forward ? .right : .left); sent += forward ? 1 : -1 }
                    catch { self.error = (error as? TVFailure)?.message ?? error.localizedDescription; break }
                    try? await Task.sleep(nanoseconds: 80_000_000)
                } else {
                    try? await Task.sleep(nanoseconds: 40_000_000)
                }
            }
        }
    }

    /// Lets the presses catch up with where the finger stopped, then springs back.
    private func finish() {
        let target = TVScrub.steps(value)
        Task { @MainActor in
            for _ in 0..<200 where sent != target && error == nil { try? await Task.sleep(nanoseconds: 40_000_000) }
            sender?.cancel(); sender = nil
            withAnimation { value = 0 }
            sent = 0
        }
    }
}
