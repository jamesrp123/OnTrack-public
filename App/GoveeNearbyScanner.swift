import CoreBluetooth
import Foundation

/// Listens a few seconds for Govee lights' Bluetooth advertising while the Lights screen is open.
/// Read-only: it never connects to a light. Widgets cannot use Bluetooth, so the widget follows the
/// room this finds the last time the app looked.
@MainActor
final class GoveeNearbyScanner: NSObject, ObservableObject, CBCentralManagerDelegate {
    enum Status: Equatable { case idle, scanning, done, bluetoothOff, denied, unsupported }

    @Published var status: Status = .idle
    @Published var heard: [GoveeHeard] = []

    private var central: CBCentralManager?
    private var pending = false
    private var stopTask: Task<Void, Never>?

    func scan(seconds: Double = 4) {
        heard = []
        pending = true
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        } else {
            startIfReady()
        }
        stopTask?.cancel()
        stopTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((seconds + 1) * 1_000_000_000))
            self?.finish()
        }
    }

    private func startIfReady() {
        guard let central, pending else { return }
        switch central.state {
        case .poweredOn:
            pending = false
            status = .scanning
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        case .poweredOff: status = .bluetoothOff; pending = false
        case .unauthorized: status = .denied; pending = false
        case .unsupported: status = .unsupported; pending = false
        default: break // .unknown / .resetting: wait for the next state update
        }
    }

    private func finish() {
        central?.stopScan()
        if status == .scanning || status == .idle { status = .done }
        pending = false
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in self.startIfReady() }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        let rssi = RSSI.intValue
        guard let name, rssi < 0, rssi != 127 else { return }
        Task { @MainActor in
            guard GoveeNearby.parse(name) != nil || GoveeNearby.looksLikeGovee(name) || self.isKnownManual(name) else { return }
            if let i = self.heard.firstIndex(where: { $0.name == name }) {
                self.heard[i].rssi = max(self.heard[i].rssi, rssi)
            } else {
                self.heard.append(GoveeHeard(name: name, rssi: rssi))
            }
        }
    }

    private func isKnownManual(_ name: String) -> Bool {
        HomeStore.loadSettings().bluetoothMatches?[name] != nil
    }
}
