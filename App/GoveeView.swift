import SwiftUI
import WidgetKit

@MainActor
final class GoveeModel: ObservableObject {
    @Published var hasKey = HomeKeychain.string(HomeKeychain.goveeKey) != nil
    @Published var rooms: [GoveeRoom] = []
    @Published var states: [String: GoveeDeviceState] = [:]
    @Published var loading = false
    @Published var message: String?
    @Published var scenes: [String: [GoveeScene]] = HomeStore.loadLights().scenes ?? [:]

    private var client: GoveeClient? { GoveeClient.stored() }

    init() {
        let cache = HomeStore.loadLights()
        rooms = Govee.rooms(cache.devices, assigned: HomeStore.loadSettings().roomAssignments ?? [:])
        for (id, on) in cache.power { states[id] = GoveeDeviceState(power: on) }
    }

    func saveKey(_ key: String?) {
        HomeKeychain.set(key, for: HomeKeychain.goveeKey)
        hasKey = key != nil
        if key == nil { rooms = []; states = [:]; HomeStore.saveLights(GoveeCache()) }
        Task { await refresh() }
    }

    func refresh() async {
        guard let client else { message = GoveeError.noKey.message; return }
        loading = true; defer { loading = false }
        do {
            let devices = try await client.devices()
            rooms = Govee.rooms(devices, assigned: HomeStore.loadSettings().roomAssignments ?? [:])
            message = devices.isEmpty ? "Govee returned no lights for this account." : nil
            await withTaskGroup(of: (String, GoveeDeviceState?).self) { group in
                for device in devices { group.addTask { (device.device, try? await client.state(device)) } }
                for await (id, state) in group { if let state { states[id] = state } }
            }
            saveCache(devices)
        } catch { show(error) }
    }

    private func saveCache(_ devices: [GoveeDevice]? = nil) {
        var cache = HomeStore.loadLights()
        if let devices { cache.devices = devices; cache.updated = Date() }
        for (id, state) in states { if let p = state.power { cache.power[id] = p } }
        HomeStore.saveLights(cache)
        WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackWidget")
    }

    private func show(_ error: Error) {
        message = (error as? GoveeError)?.message ?? error.localizedDescription
    }

    func send(_ command: Govee.Command, to device: GoveeDevice) async {
        guard let client else { return }
        do {
            try await client.send(command, to: device)
            var state = states[device.device] ?? GoveeDeviceState()
            switch command {
            case .power(let on): state.power = on
            case .brightness(let b): state.brightness = b; state.power = true
            case .color(let c): state.color = c; state.power = true
            case .scene: state.power = true
            }
            states[device.device] = state
            message = nil
            saveCache()
        } catch { show(error) }
    }

    func run(_ preset: Govee.Preset) async {
        guard let client else { return }
        let all = rooms.flatMap(\.devices)
        let assigned = HomeStore.loadSettings().roomAssignments ?? [:]
        let done = await client.run(preset, devices: all, assigned: assigned)
        for (device, commands) in Govee.commands(preset, devices: all, assigned: assigned) {
            if case .power(let on)? = commands.first { states[device.device, default: GoveeDeviceState()].power = on }
        }
        message = done == 0 ? "\(preset.name): none of its lights responded." : nil
        WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackWidget")
    }

    /// Re-groups the lights after the user changes rooms.
    func regroup() {
        rooms = Govee.rooms(rooms.flatMap(\.devices), assigned: HomeStore.loadSettings().roomAssignments ?? [:])
    }

    /// Fetches a light's dynamic and DIY scenes (two calls) and keeps them for the widget.
    func loadScenes(_ device: GoveeDevice) async {
        guard let client else { return }
        let list = await client.scenes(for: device)
        scenes[device.device] = list
        if list.isEmpty { message = "Govee returned no scenes for \(device.name)." }
    }

    func setRoom(_ room: GoveeRoom, on: Bool) async {
        guard let client else { return }
        do {
            let failed = try await client.setPower(on, room: room.name, devices: room.devices)
            for d in room.devices { states[d.device, default: GoveeDeviceState()].power = on }
            message = failed > 0 ? "\(failed) light(s) in \(room.name) did not respond." : nil
            saveCache()
        } catch { show(error) }
    }
}

struct GoveeView: View {
    @StateObject private var model = GoveeModel()
    @State private var keySheet = false
    @ObservedObject private var scanner = GoveeNearbyUpdater.shared.scanner
    @State private var settings = HomeStore.loadSettings()
    @State private var lightsRoom = HomeStore.loadSettings().lightsRoom

    private var manual: [String: String] { settings.bluetoothMatches ?? [:] }
    private var allDevices: [GoveeDevice] { model.rooms.flatMap(\.devices) }
    /// Room found nearest by this scan; nil while nothing matched.
    private var scannedRoom: String? {
        GoveeNearby.nearestRoom(GoveeNearby.signals(scanner.heard, devices: allDevices, manual: manual), rooms: model.rooms)
    }
    private var nearRoom: String? { scannedRoom ?? settings.nearestRoom }

    var body: some View {
        List {
            if !model.hasKey {
                Section {
                    Label("Add your Govee API key", systemImage: "key.fill").font(.headline)
                    Text("In the Govee Home app: Profile › Settings › Apply for API Key. Govee emails the key; paste it here once.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Add API key") { keySheet = true }.buttonStyle(.borderedProminent)
                }
            }
            if let message = model.message, model.hasKey {
                Section { Label(message, systemImage: "exclamationmark.triangle").font(.callout) }
            }
            if !model.rooms.isEmpty { nearbySection }
            ForEach(GoveeNearby.ordered(model.rooms, nearest: nearRoom)) { room in
                Section {
                    let presets = Govee.presets(for: room.name)
                    if !presets.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(presets, id: \.name) { preset in
                                    Button { Task { await model.run(preset) } } label: {
                                        Label(preset.name, systemImage: preset.symbol).font(.callout.weight(.semibold))
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                    ForEach(room.devices) { device in GoveeDeviceRow(device: device, model: model) }
                } header: {
                    HStack {
                        if room.name == nearRoom { Image(systemName: "location.fill").foregroundStyle(.tint) }
                        Text(room.name == nearRoom ? "\(room.name) · near you" : room.name)
                        Spacer()
                        Button("All on") { Task { await switchRoom(room, on: true) } }
                        Text("·")
                        Button("All off") { Task { await switchRoom(room, on: false) } }
                    }
                    .font(.caption.weight(.semibold))
                    .textCase(nil)
                }
            }
            if !model.rooms.isEmpty {
                Section {
                    Toggle("Follow the nearest lights", isOn: Binding(get: { settings.followsNearest },
                                                                     set: { v in update { $0.lightsFollowNearest = v } }))
                    Picker(settings.followsNearest ? "Until a room is found" : "Lights button switches", selection: $lightsRoom) {
                        Text("All lights").tag(String?.none)
                        ForEach(model.rooms) { Text($0.name).tag(Optional($0.name)) }
                    }
                    .onChange(of: lightsRoom) { _, room in
                        update { $0.lightsRoom = room }
                    }
                    NavigationLink {
                        LightRoomsView(model: model) { settings = HomeStore.loadSettings() }
                    } label: {
                        LabeledContent("Rooms", value: "\(model.rooms.filter { $0.name != Govee.otherRoom }.count) rooms")
                    }
                    NavigationLink {
                        WidgetScenesView(model: model, nearest: nearestDevices)
                    } label: {
                        LabeledContent("Widget scenes", value: settings.widgetScenes.map { $0.isEmpty ? "None" : $0.joined(separator: ", ") } ?? "Chosen for you")
                    }
                } header: {
                    Text("Widget")
                } footer: {
                    if settings.followsNearest {
                        Text("The widget controls the lights On Track last heard strongest over Bluetooth\(nearestDevices.isEmpty ? "" : " (now \(nearestDevices.map(\.name).joined(separator: ", ")))"). It checks again each time you open On Track.")
                    }
                }
            }
        }
        .navigationTitle("Lights")
        .overlay { if model.loading && model.rooms.isEmpty { ProgressView() } }
        .refreshable { await model.refresh() }
        .toolbar {
            Button { keySheet = true } label: { Image(systemName: "key") }.accessibilityLabel("Govee API key")
        }
        .task {
            if model.hasKey { await model.refresh() }
            Task { await GoveeNearbyUpdater.shared.loadMissingScenes(); model.scenes = HomeStore.loadLights().scenes ?? [:] }
            if !model.rooms.isEmpty { scanner.scan() }
        }
        .onChange(of: scanner.status) { _, status in
            if status == .done { settings = HomeStore.loadSettings() } // the updater saved the nearest lights
        }
        .sheet(isPresented: $keySheet) {
            HomeSecretSheet(title: "Govee API key", label: "API key",
                            help: ["Govee Home app › Profile › Settings › Apply for API Key.",
                                   "Each phone needs the key entered once (\(PersonalConfig.partnerName)'s phone sets up its own)."],
                            current: HomeKeychain.string(HomeKeychain.goveeKey)) { model.saveKey($0) }
        }
    }
}


extension GoveeView {
    var nearestDevices: [GoveeDevice] {
        (settings.nearestLights ?? []).compactMap { id in allDevices.first { $0.device == id } }
    }

    private func update(_ change: (inout HomeSettings) -> Void) {
        var fresh = HomeStore.loadSettings()
        change(&fresh)
        HomeStore.saveSettings(fresh)
        settings = fresh
        WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackWidget")
    }

    /// Switching a room by hand makes it the "near you" room when Bluetooth found nothing.
    private func switchRoom(_ room: GoveeRoom, on: Bool) async {
        await model.setRoom(room, on: on)
        if scannedRoom == nil, settings.nearestRoom != room.name { update { $0.nearestRoom = room.name } }
    }

    @ViewBuilder var nearbySection: some View {
        Section {
            HStack {
                Text(statusText).font(.callout).foregroundStyle(.secondary)
                Spacer()
                if scanner.status == .scanning { ProgressView() }
                else { Button("Scan again") { scanner.scan() } }
            }
            if !scanner.heard.isEmpty {
                DisclosureGroup("Heard \(scanner.heard.count) light\(scanner.heard.count == 1 ? "" : "s")") {
                    ForEach(scanner.heard.sorted { $0.rssi > $1.rssi }) { h in heardRow(h) }
                }
                .font(.callout)
            }
        } header: {
            Text("Nearby")
        }
    }

    private var statusText: String {
        switch scanner.status {
        case .idle, .scanning: return "Listening for lights nearby…"
        case .bluetoothOff: return "Bluetooth is off, so the room you last used is on top."
        case .denied: return "Bluetooth permission is off for On Track (Settings › On Track)."
        case .unsupported: return "This device can't listen for the lights."
        case .done:
            if let room = scannedRoom { return "Closest: \(room)." }
            if scanner.heard.isEmpty { return "No lights heard nearby\(settings.nearestRoom.map { "; showing \($0), used last" } ?? "")." }
            return "Heard lights but none matched yet. Match them below."
        }
    }

    @ViewBuilder private func heardRow(_ h: GoveeHeard) -> some View {
        let device = GoveeNearby.match(h.name, devices: allDevices, manual: manual)
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(device?.name ?? "Not matched").foregroundStyle(device == nil ? .secondary : .primary)
                Text("\(h.name) · \(h.rssi) dBm").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu(device == nil ? "Match" : "Change") {
                ForEach(allDevices) { d in
                    Button(d.name) { update { var m = $0.bluetoothMatches ?? [:]; m[h.name] = d.device; $0.bluetoothMatches = m } }
                }
                if manual[h.name] != nil {
                    Button("Clear match", role: .destructive) { update { $0.bluetoothMatches?[h.name] = nil } }
                }
            }
            .font(.caption)
        }
    }
}

struct GoveeDeviceRow: View {
    let device: GoveeDevice
    @ObservedObject var model: GoveeModel
    @State private var brightness: Double = 50
    @State private var dragging = false

    var state: GoveeDeviceState { model.states[device.device] ?? GoveeDeviceState() }

    @ViewBuilder private var sceneButtons: some View {
        let list = model.scenes[device.device] ?? []
        if list.isEmpty {
            Button("Load scenes") { Task { await model.loadScenes(device) } }
        } else {
            ForEach(list) { scene in
                Button(scene.name) { Task { await model.send(.scene(scene), to: device) } }
            }
            Button("Reload scenes") { Task { await model.loadScenes(device) } }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { state.power ?? false },
                                 set: { on in Task { await model.send(.power(on), to: device) } })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Govee.room(of: device, assigned: HomeStore.loadSettings().roomAssignments ?? [:]).short)
                    if state.online == false { Text("Offline").font(.caption).foregroundStyle(.secondary) }
                }
            }
            if let range = device.brightnessRange {
                HStack {
                    Image(systemName: "sun.min")
                    // Sends once when the finger lifts, so dragging does not spend the daily request limit.
                    Slider(value: $brightness, in: Double(range.lowerBound)...Double(range.upperBound), step: 1) { editing in
                        dragging = editing
                        if !editing { Task { await model.send(.brightness(Int(brightness)), to: device) } }
                    }
                    Image(systemName: "sun.max")
                }
                .foregroundStyle(.secondary)
            }
            HStack {
                Menu { sceneButtons } label: { Label("Scene", systemImage: "sparkles").font(.caption) }
                Spacer()
            }
            if device.canColor {
                HStack(spacing: 10) {
                    ForEach(Govee.presets) { preset in
                        Button { Task { await model.send(.color(preset.rgb), to: device) } } label: {
                            Circle().fill(Color(red: preset.red, green: preset.green, blue: preset.blue))
                                .frame(width: 26, height: 26)
                                .overlay(Circle().stroke(.secondary.opacity(0.4)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(preset.name)
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .contextMenu { sceneButtons }
        .onAppear { if let b = state.brightness { brightness = Double(b) } }
        .onChange(of: state.brightness) { _, b in if !dragging, let b { brightness = Double(b) } }
    }
}

/// Pick up to three scenes for the large widget. Names come from the scenes loaded for each light;
/// "Get scenes" loads them for the nearest lights (two Govee calls per light).
struct WidgetScenesView: View {
    @ObservedObject var model: GoveeModel
    var nearest: [GoveeDevice]
    @State private var chosen = HomeStore.loadSettings().widgetScenes ?? []
    @State private var loading = false

    private var names: [String] {
        var count: [String: Int] = [:]
        for list in model.scenes.values { for name in Set(list.map(\.name)) { count[name, default: 0] += 1 } }
        return count.keys.sorted { (count[$0]!, $1) > (count[$1]!, $0) }
    }

    var body: some View {
        List {
            Section {
                Button(loading ? "Getting scenes…" : "Get scenes for the nearest lights") {
                    loading = true
                    Task { for d in nearest { await model.loadScenes(d) }; loading = false }
                }
                .disabled(loading || nearest.isEmpty)
            } footer: {
                Text(nearest.isEmpty ? "Open Lights near your lights first so On Track knows which are nearest." :
                        "A scene button on the widget applies that scene to each nearby light that has one by the same name.")
            }
            Section {
                Button("Let On Track choose") {
                    chosen = []
                    var settings = HomeStore.loadSettings(); settings.widgetScenes = nil; HomeStore.saveSettings(settings)
                    WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackWidget")
                }
            } footer: { Text("Until you pick, the widget shows three everyday scenes your nearest lights share.") }
            Section("Up to 3 on the widget") {
                if names.isEmpty { Text("No scenes loaded yet.").foregroundStyle(.secondary) }
                ForEach(names, id: \.self) { name in
                    Button {
                        if let i = chosen.firstIndex(of: name) { chosen.remove(at: i) }
                        else if chosen.count < 3 { chosen.append(name) }
                        var settings = HomeStore.loadSettings(); settings.widgetScenes = chosen; HomeStore.saveSettings(settings)
                        WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackWidget")
                    } label: {
                        HStack {
                            Text(name).foregroundStyle(.primary)
                            Spacer()
                            if chosen.contains(name) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Widget scenes")
    }
}

/// Put each light in a room. Rooms already guessed from the names are shown as suggestions; saving a
/// choice (even the suggested one) makes it fixed. The nearest-room pick and the widget use these rooms.
struct LightRoomsView: View {
    @ObservedObject var model: GoveeModel
    var changed: () -> Void
    @State private var assigned = HomeStore.loadSettings().roomAssignments ?? [:]

    private var devices: [GoveeDevice] {
        model.rooms.flatMap(\.devices).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List {
            Section {
                ForEach(devices) { device in
                    let current = Govee.room(of: device, assigned: assigned)
                    Picker(selection: Binding(get: { current.room }, set: { set(device, $0) })) {
                        ForEach(Govee.roomChoices, id: \.self) { Text($0).tag($0) }
                        if !Govee.roomChoices.contains(current.room) { Text(current.room).tag(current.room) }
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(device.name)
                            if current.guessed { Text("Suggested from the name").font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                }
            } footer: {
                Text("On Track picks the room you're in from the lights' Bluetooth signals, then the widget controls that whole room. Rooms are saved on this phone only.")
            }
            Section {
                Button("Accept all suggestions") {
                    for d in devices where Govee.room(of: d, assigned: assigned).guessed { assigned[d.device] = Govee.room(of: d, assigned: assigned).room }
                    save()
                }
            }
        }
        .navigationTitle("Rooms")
    }

    private func set(_ device: GoveeDevice, _ room: String) {
        assigned[device.device] = room
        save()
    }

    private func save() {
        var settings = HomeStore.loadSettings()
        settings.roomAssignments = assigned
        // The nearest room is recomputed with the new rooms on the next scan.
        HomeStore.saveSettings(settings)
        model.regroup()
        changed()
        WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackWidget")
        GoveeNearbyUpdater.shared.scanIfAllowed()
    }
}
