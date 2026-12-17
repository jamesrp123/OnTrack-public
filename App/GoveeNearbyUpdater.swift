import Combine
import CoreBluetooth
import Foundation
import WidgetKit

/// Keeps the widget's "nearest lights" fresh: a short Bluetooth scan each time On Track comes to the
/// front (only once Bluetooth permission was already given on the Lights screen, so it never prompts),
/// and after every scan on the Lights screen. Widgets cannot scan, so they use the last saved result.
@MainActor
final class GoveeNearbyUpdater {
    static let shared = GoveeNearbyUpdater()
    let scanner = GoveeNearbyScanner()
    private var watch: AnyCancellable?

    private init() {
        watch = scanner.$status.sink { [weak self] status in
            guard status == .done else { return }
            Task { @MainActor in self?.save() }
        }
    }

    func scanIfAllowed() {
        guard CBCentralManager.authorization == .allowedAlways,
              HomeKeychain.string(HomeKeychain.goveeKey) != nil,
              !HomeStore.loadLights().devices.isEmpty,
              scanner.status != .scanning else { return }
        scanner.scan(seconds: 3)
    }

    /// Saves the nearest lights and room from the scan just finished. Nothing heard keeps the old result.
    func save() {
        let cache = HomeStore.loadLights()
        var settings = HomeStore.loadSettings()
        let signals = GoveeNearby.signals(scanner.heard, devices: cache.devices, manual: settings.bluetoothMatches ?? [:])
        let lights = GoveeNearby.nearestLights(signals)
        guard !lights.isEmpty else { return }
        let room = GoveeNearby.nearestRoom(signals, rooms: Govee.rooms(cache.devices, assigned: settings.roomAssignments ?? [:]))
        guard lights != settings.nearestLights || room != settings.nearestRoom else {
            Task { await loadMissingScenes() }
            return
        }
        settings.nearestLights = lights
        if let room { settings.nearestRoom = room }
        HomeStore.saveSettings(settings)
        WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackWidget")
        Task { await loadMissingScenes() }
    }

    /// Loads scenes for nearest lights that have none cached yet (two Govee calls per light), so the
    /// widget's scene buttons work without any setup.
    func loadMissingScenes() async {
        guard let client = GoveeClient.stored() else { return }
        let cache = HomeStore.loadLights()
        let targets = cache.widgetTargets(HomeStore.loadSettings()).devices.filter { cache.scenes?[$0.device] == nil }
        guard !targets.isEmpty else { return }
        for device in targets { _ = await client.scenes(for: device) }
        WidgetCenter.shared.reloadTimelines(ofKind: "OnTrackWidget")
    }
}
