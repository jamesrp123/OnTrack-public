import AppIntents
import WidgetKit

/// Widget Lights button: switches the nearest room (last Bluetooth scan in the app), else the chosen room (or every light) through Govee's cloud.
/// Uses the last device list the app saved; if there is none, it does nothing (the app must be opened once).
struct HomeLightsIntent: AppIntent {
    static var title: LocalizedStringResource = "Switch Govee lights"

    init() {}

    func perform() async throws -> some IntentResult {
        guard let client = GoveeClient.stored() else { return .result() }
        let cache = HomeStore.loadLights()
        let devices = cache.widgetTargets(HomeStore.loadSettings()).devices
        guard !devices.isEmpty else { return .result() }
        let anyOn = devices.contains { cache.power[$0.device] == true }
        try? await client.setPower(!anyOn, room: nil, devices: devices)
        WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackWidget")
        return .result()
    }
}

/// Widget Spotify button: play/pause on the active device.
struct HomeSpotifyIntent: AppIntent {
    static var title: LocalizedStringResource = "Play or pause Spotify"

    init() {}

    func perform() async throws -> some IntentResult {
        guard let client = SpotifyClient.stored(), client.signedIn else { return .result() }
        _ = try? await client.togglePlayback()
        return .result()
    }
}

enum HomeLink {
    static let home = URL(string: "ontrack-home://home")!
    static let lights = URL(string: "ontrack-home://lights")!
    static let tv = URL(string: "ontrack-home://tv")!
    static let spotify = URL(string: "ontrack-home://spotify")!
    /// Opens the Govee Home app (through On Track, which follows HomeLaunch.goveeAppSteps).
    static let goveeApp = URL(string: "ontrack-home://govee-app")!
}

/// Large widget: turn the nearest room (see HomeSettings.widgetLightsRoom) on or off.
struct HomeRoomPowerIntent: AppIntent {
    static var title: LocalizedStringResource = "Set room lights on or off"
    @Parameter(title: "On") var on: Bool

    init() {}
    init(on: Bool) { self.on = on }

    func perform() async throws -> some IntentResult {
        guard let client = GoveeClient.stored() else { return .result() }
        let devices = HomeStore.loadLights().widgetTargets(HomeStore.loadSettings()).devices
        guard !devices.isEmpty else { return .result() }
        try? await client.setPower(on, room: nil, devices: devices)
        WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackWidget")
        return .result()
    }
}

/// Large widget: set every light in the nearest room to a brightness (percent of each light's range).
struct HomeRoomBrightnessIntent: AppIntent {
    static var title: LocalizedStringResource = "Set room brightness"
    @Parameter(title: "Percent") var percent: Int

    init() {}
    init(percent: Int) { self.percent = percent }

    func perform() async throws -> some IntentResult {
        guard let client = GoveeClient.stored() else { return .result() }
        try? await client.setBrightness(percent, devices: HomeStore.loadLights().widgetTargets(HomeStore.loadSettings()).devices)
        WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackWidget")
        return .result()
    }
}

/// Large widget: switch one light.
struct HomeLightToggleIntent: AppIntent {
    static var title: LocalizedStringResource = "Switch one light"
    @Parameter(title: "Light") var deviceID: String

    init() {}
    init(deviceID: String) { self.deviceID = deviceID }

    func perform() async throws -> some IntentResult {
        guard let client = GoveeClient.stored() else { return .result() }
        let cache = HomeStore.loadLights()
        guard let device = cache.devices.first(where: { $0.device == deviceID }) else { return .result() }
        let on = !(cache.power[deviceID] ?? false)
        if (try? await client.send(.power(on), to: device)) != nil {
            var fresh = HomeStore.loadLights(); fresh.power[deviceID] = on; HomeStore.saveLights(fresh)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackWidget")
        return .result()
    }
}

/// Large widget: apply a saved scene (by name) to the nearest lights that have it.
struct HomeSceneIntent: AppIntent {
    static var title: LocalizedStringResource = "Apply a light scene"
    @Parameter(title: "Scene") var name: String

    init() {}
    init(name: String) { self.name = name }

    func perform() async throws -> some IntentResult {
        guard let client = GoveeClient.stored() else { return .result() }
        await client.applyScene(named: name, to: HomeStore.loadLights().widgetTargets(HomeStore.loadSettings()).devices)
        WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackWidget")
        return .result()
    }
}

/// Runs one of On Track's room presets (Govee.roomPresets) on every light in its room at once.
struct HomePresetIntent: AppIntent {
    static var title: LocalizedStringResource = "Run a room preset"
    @Parameter(title: "Preset") var name: String
    @Parameter(title: "Room") var room: String

    init() {}
    init(name: String, room: String) { self.name = name; self.room = room }

    func perform() async throws -> some IntentResult {
        guard let client = GoveeClient.stored(),
              let preset = Govee.roomPresets.first(where: { $0.name == name && $0.room == room }) else { return .result() }
        await client.run(preset, devices: HomeStore.loadLights().devices, assigned: HomeStore.loadSettings().roomAssignments ?? [:])
        WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackWidget")
        return .result()
    }
}
